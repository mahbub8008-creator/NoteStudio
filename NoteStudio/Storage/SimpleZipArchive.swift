import Foundation
import zlib

enum ZipArchiveError: LocalizedError {
    case invalidArchive
    case unsupportedCompression(UInt16)
    case crcMismatch(expected: UInt32, actual: UInt32)
    case compressionFailed(Int32)
    case decompressionFailed(Int32)
    case unsafePath(String)

    var errorDescription: String? {
        switch self {
        case .invalidArchive:
            return "The ZIP archive is malformed or incomplete."
        case .unsupportedCompression(let method):
            return "Unsupported ZIP compression method (\(method))."
        case .crcMismatch(let expected, let actual):
            return String(format: "ZIP CRC-32 mismatch (expected 0x%08X, got 0x%08X).", expected, actual)
        case .compressionFailed(let code):
            return "ZIP deflate failed with code \(code)."
        case .decompressionFailed(let code):
            return "ZIP inflate failed with code \(code)."
        case .unsafePath(let path):
            return "Unsafe ZIP entry path rejected: \(path)"
        }
    }
}

/// Minimal, self-contained ZIP creator and extractor powered by Apple's system zlib.
enum SimpleZipArchive {
    private struct CentralRecord {
        let pathData: Data
        let method: UInt16
        let crc32: UInt32
        let compressedSize: UInt32
        let uncompressedSize: UInt32
        let localHeaderOffset: UInt32
    }

    // MARK: - Create ZIP

    static func createZip(fromDirectory sourceDir: URL, to zipFileURL: URL) throws {
        let fm = FileManager.default
        let standardizedRoot = sourceDir.standardizedFileURL.path
        let enumerator = fm.enumerator(
            at: sourceDir,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        var fileEntries: [(relativePath: String, fileURL: URL)] = []
        while let itemURL = enumerator?.nextObject() as? URL {
            let values = try itemURL.resourceValues(forKeys: [.isRegularFileKey])
            guard values.isRegularFile == true else { continue }
            let itemPath = itemURL.standardizedFileURL.path
            guard itemPath.hasPrefix(standardizedRoot) else { continue }
            var rel = String(itemPath.dropFirst(standardizedRoot.count))
            if rel.hasPrefix("/") { rel.removeFirst() }
            guard !rel.isEmpty else { continue }
            fileEntries.append((rel, itemURL))
        }
        fileEntries.sort { $0.relativePath < $1.relativePath }

        var archiveData = Data()
        var centralRecords: [CentralRecord] = []

        for entry in fileEntries {
            let rawData = try Data(contentsOf: entry.fileURL)
            let crc = ieeeCRC32(rawData)
            let compressed = try rawDeflate(rawData)
            let useDeflate = compressed.count < rawData.count
            let payload = useDeflate ? compressed : rawData
            let method: UInt16 = useDeflate ? 8 : 0

            let pathData = Data(entry.relativePath.utf8)
            let localOffset = UInt32(archiveData.count)

            // Local file header (30 bytes + filename)
            archiveData.appendUInt32LE(0x04034B50)
            archiveData.appendUInt16LE(20) // version needed: 2.0
            archiveData.appendUInt16LE(0x0800) // UTF-8 filename flag
            archiveData.appendUInt16LE(method)
            archiveData.appendUInt16LE(0) // mod time
            archiveData.appendUInt16LE(0x5421) // mod date (2022-01-01)
            archiveData.appendUInt32LE(crc)
            archiveData.appendUInt32LE(UInt32(payload.count))
            archiveData.appendUInt32LE(UInt32(rawData.count))
            archiveData.appendUInt16LE(UInt16(pathData.count))
            archiveData.appendUInt16LE(0) // extra length
            archiveData.append(pathData)
            archiveData.append(payload)

            centralRecords.append(
                CentralRecord(
                    pathData: pathData,
                    method: method,
                    crc32: crc,
                    compressedSize: UInt32(payload.count),
                    uncompressedSize: UInt32(rawData.count),
                    localHeaderOffset: localOffset
                )
            )
        }

        let centralOffset = UInt32(archiveData.count)
        for rec in centralRecords {
            archiveData.appendUInt32LE(0x02014B50)
            archiveData.appendUInt16LE(20) // version made by
            archiveData.appendUInt16LE(20) // version needed
            archiveData.appendUInt16LE(0x0800) // UTF-8 flag
            archiveData.appendUInt16LE(rec.method)
            archiveData.appendUInt16LE(0)
            archiveData.appendUInt16LE(0x5421)
            archiveData.appendUInt32LE(rec.crc32)
            archiveData.appendUInt32LE(rec.compressedSize)
            archiveData.appendUInt32LE(rec.uncompressedSize)
            archiveData.appendUInt16LE(UInt16(rec.pathData.count))
            archiveData.appendUInt16LE(0) // extra length
            archiveData.appendUInt16LE(0) // comment length
            archiveData.appendUInt16LE(0) // disk number
            archiveData.appendUInt16LE(0) // internal attrs
            archiveData.appendUInt32LE(0) // external attrs
            archiveData.appendUInt32LE(rec.localHeaderOffset)
            archiveData.append(rec.pathData)
        }

        let centralSize = UInt32(archiveData.count) - centralOffset
        // End of Central Directory (22 bytes)
        archiveData.appendUInt32LE(0x06054B50)
        archiveData.appendUInt16LE(0) // disk number
        archiveData.appendUInt16LE(0) // central dir start disk
        archiveData.appendUInt16LE(UInt16(centralRecords.count))
        archiveData.appendUInt16LE(UInt16(centralRecords.count))
        archiveData.appendUInt32LE(centralSize)
        archiveData.appendUInt32LE(centralOffset)
        archiveData.appendUInt16LE(0) // comment length

        let parent = zipFileURL.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        try archiveData.write(to: zipFileURL, options: .atomic)
    }

    // MARK: - Extract ZIP

    static func extractZip(at zipFileURL: URL, to destinationDir: URL) throws {
        let data = try Data(contentsOf: zipFileURL)
        guard data.count >= 22 else { throw ZipArchiveError.invalidArchive }

        // Locate End of Central Directory signature (0x06054B50) near end of file
        let searchStart = max(0, data.count - 65557)
        var eocdOffset: Int?
        var idx = data.count - 22
        while idx >= searchStart {
            if data.readUInt32LE(at: idx) == 0x06054B50 {
                eocdOffset = idx
                break
            }
            idx -= 1
        }
        guard let eocd = eocdOffset else { throw ZipArchiveError.invalidArchive }

        let totalEntries = Int(data.readUInt16LE(at: eocd + 10))
        let centralOffset = Int(data.readUInt32LE(at: eocd + 16))
        guard centralOffset >= 0, centralOffset <= eocd else { throw ZipArchiveError.invalidArchive }

        let fm = FileManager.default
        try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)
        let destRoot = destinationDir.standardizedFileURL

        var cursor = centralOffset
        for _ in 0..<totalEntries {
            guard cursor + 46 <= data.count,
                  data.readUInt32LE(at: cursor) == 0x02014B50 else {
                throw ZipArchiveError.invalidArchive
            }
            let method = data.readUInt16LE(at: cursor + 10)
            let expectedCRC = data.readUInt32LE(at: cursor + 16)
            let compressedSize = Int(data.readUInt32LE(at: cursor + 20))
            let uncompressedSize = Int(data.readUInt32LE(at: cursor + 24))
            let nameLen = Int(data.readUInt16LE(at: cursor + 28))
            let extraLen = Int(data.readUInt16LE(at: cursor + 30))
            let commentLen = Int(data.readUInt16LE(at: cursor + 32))
            let localOffset = Int(data.readUInt32LE(at: cursor + 42))

            let nameStart = cursor + 46
            guard nameStart + nameLen <= data.count else { throw ZipArchiveError.invalidArchive }
            let relPath = String(data: data.subdata(in: nameStart..<(nameStart + nameLen)), encoding: .utf8) ?? ""
            cursor = nameStart + nameLen + extraLen + commentLen

            if relPath.isEmpty || relPath.hasSuffix("/") {
                continue
            }
            if relPath.hasPrefix("/") || relPath.contains("..") {
                throw ZipArchiveError.unsafePath(relPath)
            }

            let targetURL = destRoot.appendingPathComponent(relPath).standardizedFileURL
            guard targetURL.path.hasPrefix(destRoot.path + "/") || targetURL.path == destRoot.path else {
                throw ZipArchiveError.unsafePath(relPath)
            }

            guard localOffset + 30 <= data.count,
                  data.readUInt32LE(at: localOffset) == 0x04034B50 else {
                throw ZipArchiveError.invalidArchive
            }
            let localNameLen = Int(data.readUInt16LE(at: localOffset + 26))
            let localExtraLen = Int(data.readUInt16LE(at: localOffset + 28))
            let payloadStart = localOffset + 30 + localNameLen + localExtraLen
            let payloadEnd = payloadStart + compressedSize
            guard payloadEnd <= data.count else { throw ZipArchiveError.invalidArchive }
            let payload = data.subdata(in: payloadStart..<payloadEnd)

            let outputData: Data
            switch method {
            case 0:
                outputData = payload
            case 8:
                outputData = try rawInflate(payload, expectedSize: uncompressedSize)
            default:
                throw ZipArchiveError.unsupportedCompression(method)
            }

            let actualCRC = ieeeCRC32(outputData)
            if actualCRC != expectedCRC {
                throw ZipArchiveError.crcMismatch(expected: expectedCRC, actual: actualCRC)
            }

            try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try outputData.write(to: targetURL, options: .atomic)
        }
    }

    // MARK: - zlib Raw Deflate / Inflate & CRC-32

    private static func rawDeflate(_ input: Data) throws -> Data {
        if input.isEmpty { return Data() }
        var stream = z_stream()
        let initStatus = deflateInit2_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            Z_DEFLATED,
            -MAX_WBITS,
            8,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else {
            throw ZipArchiveError.compressionFailed(initStatus)
        }
        defer { deflateEnd(&stream) }

        var output = Data()
        let chunkSize = 32_768
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        try input.withUnsafeBytes { rawBuffer in
            guard let basePtr = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return }
            stream.next_in = UnsafeMutablePointer(mutating: basePtr)
            stream.avail_in = uInt(input.count)

            repeat {
                let status: Int32 = buffer.withUnsafeMutableBufferPointer { outPtr in
                    stream.next_out = outPtr.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    return deflate(&stream, Z_FINISH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    output.append(contentsOf: buffer.prefix(produced))
                }
                if status == Z_STREAM_ERROR {
                    throw ZipArchiveError.compressionFailed(status)
                }
            } while stream.avail_out == 0
        }
        return output
    }

    private static func rawInflate(_ input: Data, expectedSize: Int) throws -> Data {
        if expectedSize == 0 && input.isEmpty { return Data() }
        var stream = z_stream()
        let initStatus = inflateInit2_(
            &stream,
            -MAX_WBITS,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else {
            throw ZipArchiveError.decompressionFailed(initStatus)
        }
        defer { inflateEnd(&stream) }

        var output = Data(capacity: max(0, expectedSize))
        let chunkSize = 32_768
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        try input.withUnsafeBytes { rawBuffer in
            guard let basePtr = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return }
            stream.next_in = UnsafeMutablePointer(mutating: basePtr)
            stream.avail_in = uInt(input.count)

            var status: Int32 = Z_OK
            repeat {
                status = buffer.withUnsafeMutableBufferPointer { outPtr in
                    stream.next_out = outPtr.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    output.append(contentsOf: buffer.prefix(produced))
                }
                if status != Z_OK && status != Z_STREAM_END {
                    throw ZipArchiveError.decompressionFailed(status)
                }
            } while status != Z_STREAM_END && stream.avail_out == 0
        }
        return output
    }

    private static let crcTable: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()

    static func ieeeCRC32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            let idx = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = crcTable[idx] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }
}

private extension Data {
    mutating func appendUInt16LE(_ value: UInt16) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    mutating func appendUInt32LE(_ value: UInt32) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    func readUInt16LE(at offset: Int) -> UInt16 {
        UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
    }

    func readUInt32LE(at offset: Int) -> UInt32 {
        UInt32(self[offset])
            | (UInt32(self[offset + 1]) << 8)
            | (UInt32(self[offset + 2]) << 16)
            | (UInt32(self[offset + 3]) << 24)
    }
}
