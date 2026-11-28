import Combine
import Foundation
import PDFKit
import SwiftData
import UIKit
import UniformTypeIdentifiers
import WebKit

enum OfficeImportError: LocalizedError {
    case conversionFailed(String)

    var errorDescription: String? {
        switch self {
        case .conversionFailed(let message):
            return "Document import failed: \(message)"
        }
    }
}

/// Converts Office documents (.docx, .pptx, .xlsx), RTF, HTML, and plain text to paginated PDFs offline via WKWebView.
@MainActor
final class OfficeImportService: NSObject, ObservableObject, WKNavigationDelegate {
    static let supportedContentTypes: [UTType] = {
        var types: [UTType] = [.pdf, .rtf, .rtfd, .plainText, .html]
        for ext in ["docx", "doc", "pptx", "ppt", "xlsx", "xls"] {
            if let t = UTType(filenameExtension: ext) {
                types.append(t)
            }
        }
        return types
    }()

    private var webView: WKWebView?
    private var continuation: CheckedContinuation<Void, Error>?

    func importDocument(
        from externalURL: URL,
        subject: SubjectFolder? = nil,
        store: NoteFileStore = .shared,
        context: ModelContext
    ) async throws -> NoteDocument {
        let ext = externalURL.pathExtension.lowercased()
        if ext == "pdf" {
            return try await PDFService.importPDFAsync(from: externalURL, subject: subject, store: store, context: context)
        }

        let accessed = externalURL.startAccessingSecurityScopedResource()
        defer { if accessed { externalURL.stopAccessingSecurityScopedResource() } }

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("OfficeStage_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let stagedURL = tempDir.appendingPathComponent(externalURL.lastPathComponent)
        if FileManager.default.fileExists(atPath: stagedURL.path) {
            try FileManager.default.removeItem(at: stagedURL)
        }
        try FileManager.default.copyItem(at: externalURL, to: stagedURL)

        let rawPDFData = try await renderFileToPDF(fileURL: stagedURL, readAccessURL: tempDir)
        let paginatedData = paginateTallPDFIfNeeded(rawPDFData)

        let title = externalURL.deletingPathExtension().lastPathComponent
        return try PDFService.importPDFData(
            paginatedData,
            title: title.isEmpty ? "Imported Document" : title,
            subject: subject,
            store: store,
            context: context
        )
    }

    private func renderFileToPDF(fileURL: URL, readAccessURL: URL) async throws -> Data {
        let config = WKWebViewConfiguration()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 612, height: 792), configuration: config)
        view.navigationDelegate = self
        self.webView = view
        defer { self.webView = nil }

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            self.continuation = cont
            view.loadFileURL(fileURL, allowingReadAccessTo: readAccessURL)

            // Safety timeout in case WebKit stalls on an exotic file
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                if let pending = self?.continuation {
                    self?.continuation = nil
                    pending.resume(throwing: OfficeImportError.conversionFailed("Timed out rendering document."))
                }
            }
        }

        let pdfConfig = WKPDFConfiguration()
        return try await view.pdf(configuration: pdfConfig)
    }

    /// WebKit's WKWebView.pdf() often creates a single tall continuous page; slice it cleanly into Letter pages.
    private func paginateTallPDFIfNeeded(_ data: Data) -> Data {
        guard let doc = PDFDocument(data: data),
              doc.pageCount == 1,
              let onlyPage = doc.page(at: 0) else {
            return data
        }
        let bounds = onlyPage.bounds(for: .mediaBox)
        let targetPageHeight: CGFloat = 792
        guard bounds.height > targetPageHeight * 1.15 else {
            return data
        }

        let pageWidth = max(612, bounds.width)
        let pageCount = Int(ceil(bounds.height / targetPageHeight))
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: pageWidth, height: targetPageHeight))

        return renderer.pdfData { ctx in
            for idx in 0..<pageCount {
                let pageRect = CGRect(x: 0, y: 0, width: pageWidth, height: targetPageHeight)
                ctx.beginPage(withBounds: pageRect, pageInfo: [:])
                let cg = ctx.cgContext
                cg.saveGState()
                // Draw slice in PDF bottom-up coordinates
                let yOffsetFromBottom = bounds.height - CGFloat(idx + 1) * targetPageHeight
                cg.translateBy(x: 0, y: targetPageHeight)
                cg.scaleBy(x: 1, y: -1)
                cg.translateBy(x: 0, y: -yOffsetFromBottom)
                onlyPage.draw(with: .mediaBox, to: cg)
                cg.restoreGState()
            }
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        continuation?.resume()
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }
}
