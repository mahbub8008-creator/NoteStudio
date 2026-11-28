import Foundation
import SwiftData
import UIKit
import UniformTypeIdentifiers

enum IncomingFileKind: Equatable, Sendable {
    case pdf
    case notePackage
    case officeOrText
    case image
    case unsupported
}

enum IncomingFileRouter {
    private static let officeAndTextExtensions: Set<String> = [
        "docx", "doc", "pptx", "ppt", "xlsx", "xls",
        "rtf", "rtfd", "html", "htm", "txt"
    ]

    private static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "webp"
    ]

    static func classify(url: URL) -> IncomingFileKind {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" {
            return .pdf
        }
        if ext == "notestudio" {
            return .notePackage
        }
        if officeAndTextExtensions.contains(ext) {
            return .officeOrText
        }
        if imageExtensions.contains(ext) {
            return .image
        }

        if let utType = UTType(filenameExtension: ext) {
            if utType.conforms(to: .pdf) {
                return .pdf
            }
            if utType.conforms(to: .image) {
                return .image
            }
            if utType.conforms(to: .rtf) || utType.conforms(to: .html) || utType.conforms(to: .plainText) {
                return .officeOrText
            }
        }
        return .unsupported
    }

    static func shouldCleanupInboxCopy(at url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let normalized = url.standardizedFileURL.path.replacingOccurrences(of: "\\", with: "/")
        return normalized.contains("/Documents/Inbox/")
    }

    @MainActor
    static func importIncomingFile(
        at url: URL,
        subject: SubjectFolder? = nil,
        officeImporter: OfficeImportService,
        store: NoteFileStore = .shared,
        context: ModelContext
    ) async throws -> NoteDocument {
        guard url.isFileURL else {
            throw PDFServiceError.unreadablePDF
        }

        let kind = classify(url: url)
        let imported: NoteDocument

        switch kind {
        case .pdf:
            imported = try await PDFService.importPDFAsync(
                from: url,
                subject: subject,
                store: store,
                context: context
            )

        case .notePackage:
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            imported = try store.importNotePackage(from: url, into: subject, context: context)
            PDFService.refreshThumbnailAsync(for: imported, store: store)

        case .officeOrText:
            imported = try await officeImporter.importDocument(
                from: url,
                subject: subject,
                store: store,
                context: context
            )

        case .image:
            let imageData: Data = try await Task.detached(priority: .userInitiated) {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                return try Data(contentsOf: url)
            }.value
            guard let uiImage = UIImage(data: imageData) else {
                throw PDFServiceError.unreadablePDF
            }
            let title = url.deletingPathExtension().lastPathComponent
            imported = try PDFService.importScannedImages(
                [uiImage],
                title: title.isEmpty ? "Imported Image" : title,
                subject: subject,
                store: store,
                context: context
            )

        case .unsupported:
            throw PDFServiceError.unreadablePDF
        }

        imported.lastOpenedAt = Date()
        try? context.save()

        if shouldCleanupInboxCopy(at: url) {
            try? FileManager.default.removeItem(at: url)
        }

        return imported
    }
}
