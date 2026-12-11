import Foundation
import PencilKit
import UIKit

struct SavedSignature: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    let pngFileName: String
    let createdAt: Date
}

final class SignatureStore {
    static let shared = SignatureStore()

    let directoryURL: URL
    private let fm = FileManager.default

    static var defaultDirectoryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("NoteStudioData/Signatures", isDirectory: true)
    }

    init(directoryURL: URL = SignatureStore.defaultDirectoryURL) {
        self.directoryURL = directoryURL
        try? fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
    }

    private var indexURL: URL {
        directoryURL.appendingPathComponent("signatures.json")
    }

    func loadSignatures() -> [SavedSignature] {
        guard let data = try? Data(contentsOf: indexURL),
              let items = try? JSONDecoder().decode([SavedSignature].self, from: data) else {
            return []
        }
        return items.sorted { $0.createdAt > $1.createdAt }
    }

    func loadImage(for signature: SavedSignature) -> UIImage? {
        let url = directoryURL.appendingPathComponent(signature.pngFileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    func imageData(for signature: SavedSignature) -> Data? {
        let url = directoryURL.appendingPathComponent(signature.pngFileName)
        return try? Data(contentsOf: url)
    }

    @discardableResult
    func saveSignature(from strokes: [PenStroke], name: String) throws -> SavedSignature {
        try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        var rawBounds = CGRect.null
        for s in strokes {
            let b = s.boundingBox
            if !b.isNull && !b.isEmpty {
                rawBounds = rawBounds.union(b)
            }
        }
        let cropRect = (rawBounds.isNull || rawBounds.isEmpty)
            ? CGRect(x: 0, y: 0, width: 300, height: 120)
            : rawBounds.insetBy(dx: -12, dy: -12)
        let image = PenStrokeProcessor.renderImage(strokes: strokes, in: cropRect, scale: 3.0)
        return try saveSignatureImage(image, name: name)
    }

    @discardableResult
    func saveSignature(from drawing: PKDrawing, name: String) throws -> SavedSignature {
        try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let rawBounds = drawing.bounds
        let cropRect = rawBounds.isEmpty
            ? CGRect(x: 0, y: 0, width: 300, height: 120)
            : rawBounds.insetBy(dx: -12, dy: -12)
        let image = drawing.image(from: cropRect, scale: 3.0)
        return try saveSignatureImage(image, name: name)
    }

    private func saveSignatureImage(_ image: UIImage, name: String) throws -> SavedSignature {
        guard let pngData = image.pngData() else {
            throw CocoaError(.fileWriteUnknown)
        }

        let id = UUID()
        let fileName = "\(id.uuidString).png"
        try pngData.write(to: directoryURL.appendingPathComponent(fileName), options: .atomic)

        var list = loadSignatures()
        let saved = SavedSignature(
            id: id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Signature" : name,
            pngFileName: fileName,
            createdAt: Date()
        )
        list.insert(saved, at: 0)
        try persistIndex(list)
        return saved
    }

    func deleteSignature(_ signature: SavedSignature) {
        try? fm.removeItem(at: directoryURL.appendingPathComponent(signature.pngFileName))
        let updated = loadSignatures().filter { $0.id != signature.id }
        try? persistIndex(updated)
    }

    private func persistIndex(_ list: [SavedSignature]) throws {
        let data = try JSONEncoder().encode(list)
        try data.write(to: indexURL, options: .atomic)
    }
}
