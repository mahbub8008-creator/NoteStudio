import CoreGraphics
import Foundation
import PDFKit
import PencilKit
import UIKit

final class PDFThumbnailCache: @unchecked Sendable {
    static let shared = PDFThumbnailCache()

    private let cache = NSCache<NSString, UIImage>()
    private let renderQueue = DispatchQueue(label: "com.notestudio.pdf.thumbnails", qos: .userInitiated)

    init() {
        cache.countLimit = 90
        cache.totalCostLimit = 32 * 1024 * 1024
    }

    func cacheKey(noteID: UUID, pageID: UUID, pageIndex: Int, rotation: Int, size: CGSize) -> NSString {
        "\(noteID.uuidString)-\(pageID.uuidString)-\(pageIndex)-\(rotation)-\(Int(size.width))x\(Int(size.height))" as NSString
    }

    func cachedThumbnail(
        noteID: UUID,
        pageID: UUID,
        pageIndex: Int,
        rotation: Int,
        size: CGSize
    ) -> UIImage? {
        cache.object(forKey: cacheKey(noteID: noteID, pageID: pageID, pageIndex: pageIndex, rotation: rotation, size: size))
    }

    func storeThumbnail(
        _ image: UIImage,
        noteID: UUID,
        pageID: UUID,
        pageIndex: Int,
        rotation: Int,
        size: CGSize
    ) {
        let key = cacheKey(noteID: noteID, pageID: pageID, pageIndex: pageIndex, rotation: rotation, size: size)
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        cache.setObject(image, forKey: key, cost: max(1, cost))
    }

    func renderThumbnail(
        document: PDFDocument,
        noteID: UUID,
        pageID: UUID,
        pageIndex: Int,
        rotation: Int,
        targetSize: CGSize,
        store: NoteFileStore = .shared,
        completion: @escaping @MainActor (UIImage?) -> Void
    ) {
        if let hit = cachedThumbnail(noteID: noteID, pageID: pageID, pageIndex: pageIndex, rotation: rotation, size: targetSize) {
            Task { @MainActor in
                completion(hit)
            }
            return
        }

        let box = DocumentBox(document)
        renderQueue.async { [weak self] in
            guard let self else { return }
            if let hit = self.cachedThumbnail(noteID: noteID, pageID: pageID, pageIndex: pageIndex, rotation: rotation, size: targetSize) {
                Task { @MainActor in
                    completion(hit)
                }
                return
            }

            let doc = box.document
            guard pageIndex >= 0, pageIndex < doc.pageCount, let page = doc.page(at: pageIndex) else {
                Task { @MainActor in
                    completion(nil)
                }
                return
            }

            let baseThumb = page.thumbnail(of: targetSize, for: .mediaBox)
            let drawingURL = store.drawingURL(noteID: noteID, pageID: pageID)
            let finalImage: UIImage
            if FileManager.default.fileExists(atPath: drawingURL.path),
               let drawing = try? PKDrawing(data: Data(contentsOf: drawingURL)),
               !drawing.strokes.isEmpty {
                let pageBounds = page.bounds(for: .mediaBox)
                let renderRect = CGRect(origin: .zero, size: baseThumb.size)
                let renderer = UIGraphicsImageRenderer(size: baseThumb.size)
                finalImage = renderer.image { _ in
                    baseThumb.draw(in: renderRect)
                    let ink = drawing.image(from: CGRect(origin: .zero, size: pageBounds.size), scale: 0.5)
                    ink.draw(in: renderRect)
                }
            } else {
                finalImage = baseThumb
            }

            self.storeThumbnail(
                finalImage,
                noteID: noteID,
                pageID: pageID,
                pageIndex: pageIndex,
                rotation: rotation,
                size: targetSize
            )
            Task { @MainActor in
                completion(finalImage)
            }
        }
    }

    func clearAll() {
        cache.removeAllObjects()
    }
}

private final class DocumentBox: @unchecked Sendable {
    let document: PDFDocument
    init(_ document: PDFDocument) {
        self.document = document
    }
}
