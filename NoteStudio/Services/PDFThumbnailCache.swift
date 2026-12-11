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
            let inkStrokes = store.loadInkStrokes(noteID: noteID, pageID: pageID)
            let finalImage: UIImage
            if !inkStrokes.isEmpty {
                let pageBounds = page.bounds(for: .mediaBox)
                let renderRect = CGRect(origin: .zero, size: baseThumb.size)
                let renderer = UIGraphicsImageRenderer(size: baseThumb.size)
                finalImage = renderer.image { ctx in
                    baseThumb.draw(in: renderRect)
                    let cg = ctx.cgContext
                    cg.saveGState()
                    let sx = baseThumb.size.width / max(1.0, pageBounds.width)
                    let sy = baseThumb.size.height / max(1.0, pageBounds.height)
                    cg.scaleBy(x: sx, y: sy)
                    PenStrokeProcessor.drawStrokes(inkStrokes, in: cg)
                    cg.restoreGState()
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
