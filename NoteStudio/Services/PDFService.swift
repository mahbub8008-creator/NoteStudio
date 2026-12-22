import CoreGraphics
import Foundation
import PDFKit
import PencilKit
import SwiftData
import UIKit

enum PDFServiceError: LocalizedError {
    case unreadablePDF
    case invalidPageIndex
    case cannotDeleteLastPage
    case missingSourcePDF

    var errorDescription: String? {
        switch self {
        case .unreadablePDF:
            return "The selected PDF could not be opened."
        case .invalidPageIndex:
            return "The requested page index is out of range."
        case .cannotDeleteLastPage:
            return "A note must contain at least one page."
        case .missingSourcePDF:
            return "The underlying PDF document is missing."
        }
    }
}

enum PDFService {
    static let defaultPageSize = CGSize(width: 612, height: 792)

    // MARK: - Import

    @MainActor
    static func importPDF(
        from externalURL: URL,
        title: String? = nil,
        subject: SubjectFolder? = nil,
        store: NoteFileStore = .shared,
        context: ModelContext
    ) throws -> NoteDocument {
        let accessed = externalURL.startAccessingSecurityScopedResource()
        defer { if accessed { externalURL.stopAccessingSecurityScopedResource() } }

        guard let doc = PDFDocument(url: externalURL), doc.pageCount > 0 else {
            throw PDFServiceError.unreadablePDF
        }

        let noteID = UUID()
        try store.ensureNoteDirectories(for: noteID)
        let destPDF = store.sourcePDFURL(for: noteID)
        if FileManager.default.fileExists(atPath: destPDF.path) {
            try FileManager.default.removeItem(at: destPDF)
        }
        try FileManager.default.copyItem(at: externalURL, to: destPDF)

        let pages = (0..<doc.pageCount).map { _ in PageMeta(id: UUID(), rotation: 0) }
        let fallbackTitle = externalURL.deletingPathExtension().lastPathComponent
        let cleanTitle = (title ?? fallbackTitle).trimmingCharacters(in: .whitespacesAndNewlines)

        let note = NoteDocument(
            id: noteID,
            title: cleanTitle.isEmpty ? "Imported PDF" : cleanTitle,
            kind: .pdf,
            template: .blank,
            theme: .white,
            pages: pages,
            cachedPlainText: extractPlainText(from: doc, maxPages: 20),
            subject: subject
        )
        context.insert(note)
        try context.save()
        saveFirstPageThumbnail(from: doc, noteID: noteID, store: store)
        return note
    }

    @MainActor
    static func importPDFAsync(
        from externalURL: URL,
        title: String? = nil,
        subject: SubjectFolder? = nil,
        store: NoteFileStore = .shared,
        context: ModelContext
    ) async throws -> NoteDocument {
        let noteID = UUID()
        let fallbackTitle = externalURL.deletingPathExtension().lastPathComponent
        let cleanTitle = (title ?? fallbackTitle).trimmingCharacters(in: .whitespacesAndNewlines)
        let storeBox = SendableBox(store)

        let importedPayload: (pageCount: Int, previewText: String) = try await Task.detached(priority: .userInitiated) {
            let accessed = externalURL.startAccessingSecurityScopedResource()
            defer { if accessed { externalURL.stopAccessingSecurityScopedResource() } }

            let fileStore = storeBox.value
            try fileStore.ensureNoteDirectories(for: noteID)
            let destPDF = fileStore.sourcePDFURL(for: noteID)
            if FileManager.default.fileExists(atPath: destPDF.path) {
                try FileManager.default.removeItem(at: destPDF)
            }
            try FileManager.default.copyItem(at: externalURL, to: destPDF)

            guard let doc = PDFDocument(url: destPDF), doc.pageCount > 0 else {
                fileStore.deleteNoteBundle(noteID: noteID)
                throw PDFServiceError.unreadablePDF
            }

            let text = extractPlainText(from: doc, maxPages: 20)
            saveFirstPageThumbnail(from: doc, noteID: noteID, store: fileStore)
            return (doc.pageCount, text)
        }.value

        let pages = (0..<importedPayload.pageCount).map { _ in PageMeta(id: UUID(), rotation: 0) }
        let note = NoteDocument(
            id: noteID,
            title: cleanTitle.isEmpty ? "Imported PDF" : cleanTitle,
            kind: .pdf,
            template: .blank,
            theme: .white,
            pages: pages,
            cachedPlainText: importedPayload.previewText,
            subject: subject
        )
        context.insert(note)
        try context.save()
        return note
    }

    @MainActor
    static func importPDFData(
        _ data: Data,
        title: String,
        subject: SubjectFolder? = nil,
        store: NoteFileStore = .shared,
        context: ModelContext
    ) throws -> NoteDocument {
        guard let doc = PDFDocument(data: data), doc.pageCount > 0 else {
            throw PDFServiceError.unreadablePDF
        }
        let noteID = UUID()
        try store.ensureNoteDirectories(for: noteID)
        try data.write(to: store.sourcePDFURL(for: noteID), options: .atomic)

        let pages = (0..<doc.pageCount).map { idx in
            PageMeta(id: UUID(), rotation: doc.page(at: idx)?.rotation ?? 0)
        }
        let note = NoteDocument(
            id: noteID,
            title: title,
            kind: .pdf,
            template: .blank,
            theme: .white,
            pages: pages,
            cachedPlainText: extractPlainText(from: doc),
            subject: subject
        )
        context.insert(note)
        try context.save()
        refreshThumbnail(for: note, store: store)
        return note
    }

    @MainActor
    static func importScannedImages(
        _ images: [UIImage],
        title: String = "Scanned Document",
        subject: SubjectFolder? = nil,
        store: NoteFileStore = .shared,
        context: ModelContext
    ) throws -> NoteDocument {
        let validImages = images.filter { $0.size.width > 0 && $0.size.height > 0 }
        guard !validImages.isEmpty else { throw PDFServiceError.unreadablePDF }

        let pdfDoc = PDFDocument()
        for (idx, image) in validImages.enumerated() {
            if let page = PDFPage(image: image) {
                pdfDoc.insert(page, at: idx)
            }
        }
        guard let data = pdfDoc.dataRepresentation() else {
            throw PDFServiceError.unreadablePDF
        }
        return try importPDFData(data, title: title, subject: subject, store: store, context: context)
    }

    // MARK: - Page Management (3.2)

    @MainActor
    static func insertBlankPage(
        into note: NoteDocument,
        afterIndex: Int?,
        template: PaperTemplate? = nil,
        theme: PaperTheme? = nil,
        store: NoteFileStore = .shared
    ) throws -> PageMeta {
        var currentPages = note.pages
        let insertAt = min(max(0, (afterIndex ?? (currentPages.count - 1)) + 1), currentPages.count)
        let chosenTemplate = template ?? note.template
        let chosenTheme = theme ?? note.theme
        let newPage = PageMeta(id: UUID(), rotation: 0, templateOverride: template)

        if note.kind == .pdf {
            let pdfURL = store.sourcePDFURL(for: note.id)
            guard let doc = PDFDocument(url: pdfURL) else { throw PDFServiceError.missingSourcePDF }
            let targetSize = doc.page(at: max(0, min(insertAt - 1, doc.pageCount - 1)))?.bounds(for: .mediaBox).size ?? defaultPageSize
            let blankPDFData = renderSingleTemplatePDFPage(size: targetSize, template: chosenTemplate, theme: chosenTheme)
            if let blankDoc = PDFDocument(data: blankPDFData), let blankPage = blankDoc.page(at: 0) {
                doc.insert(blankPage, at: insertAt)
                doc.write(to: pdfURL)
            }
        }

        currentPages.insert(newPage, at: insertAt)
        note.pages = currentPages
        note.updatedAt = Date()
        return newPage
    }

    @MainActor
    static func duplicatePage(
        in note: NoteDocument,
        at index: Int,
        store: NoteFileStore = .shared
    ) throws -> PageMeta {
        var currentPages = note.pages
        guard currentPages.indices.contains(index) else { throw PDFServiceError.invalidPageIndex }

        let sourceMeta = currentPages[index]
        let newMeta = PageMeta(id: UUID(), rotation: sourceMeta.rotation, templateOverride: sourceMeta.templateOverride)

        if note.kind == .pdf {
            let pdfURL = store.sourcePDFURL(for: note.id)
            guard let doc = PDFDocument(url: pdfURL),
                  let srcPage = doc.page(at: index),
                  let copiedData = singlePagePDFData(from: srcPage),
                  let copiedDoc = PDFDocument(data: copiedData),
                  let copiedPage = copiedDoc.page(at: 0) else {
                throw PDFServiceError.missingSourcePDF
            }
            doc.insert(copiedPage, at: index + 1)
            doc.write(to: pdfURL)
        }

        try store.duplicatePageAssets(noteID: note.id, sourcePageID: sourceMeta.id, targetPageID: newMeta.id)
        currentPages.insert(newMeta, at: index + 1)
        note.pages = currentPages
        note.updatedAt = Date()
        return newMeta
    }

    @MainActor
    static func rotatePage(
        in note: NoteDocument,
        at index: Int,
        clockwise: Bool = true,
        store: NoteFileStore = .shared
    ) throws {
        var currentPages = note.pages
        guard currentPages.indices.contains(index) else { throw PDFServiceError.invalidPageIndex }

        let delta = clockwise ? 90 : -90
        currentPages[index].rotation = ((currentPages[index].rotation + delta) % 360 + 360) % 360

        if note.kind == .pdf {
            let pdfURL = store.sourcePDFURL(for: note.id)
            guard let doc = PDFDocument(url: pdfURL), let page = doc.page(at: index) else {
                throw PDFServiceError.missingSourcePDF
            }
            page.rotation = ((page.rotation + delta) % 360 + 360) % 360
            doc.write(to: pdfURL)
        }

        note.pages = currentPages
        note.updatedAt = Date()
        if index == 0 {
            refreshThumbnail(for: note, store: store)
        }
    }

    @MainActor
    static func movePage(
        in note: NoteDocument,
        from sourceIndex: Int,
        to destinationIndex: Int,
        store: NoteFileStore = .shared
    ) throws {
        var currentPages = note.pages
        guard currentPages.indices.contains(sourceIndex),
              currentPages.indices.contains(destinationIndex),
              sourceIndex != destinationIndex else {
            return
        }

        if note.kind == .pdf {
            let pdfURL = store.sourcePDFURL(for: note.id)
            guard let doc = PDFDocument(url: pdfURL),
                  let page = doc.page(at: sourceIndex) else {
                throw PDFServiceError.missingSourcePDF
            }
            doc.removePage(at: sourceIndex)
            doc.insert(page, at: destinationIndex)
            doc.write(to: pdfURL)
        }

        let moved = currentPages.remove(at: sourceIndex)
        currentPages.insert(moved, at: destinationIndex)
        note.pages = currentPages
        note.updatedAt = Date()
        if sourceIndex == 0 || destinationIndex == 0 {
            refreshThumbnail(for: note, store: store)
        }
    }

    @MainActor
    static func deletePage(
        in note: NoteDocument,
        at index: Int,
        store: NoteFileStore = .shared
    ) throws {
        var currentPages = note.pages
        guard currentPages.count > 1 else { throw PDFServiceError.cannotDeleteLastPage }
        guard currentPages.indices.contains(index) else { throw PDFServiceError.invalidPageIndex }

        if note.kind == .pdf {
            let pdfURL = store.sourcePDFURL(for: note.id)
            guard let doc = PDFDocument(url: pdfURL), index < doc.pageCount else {
                throw PDFServiceError.missingSourcePDF
            }
            doc.removePage(at: index)
            doc.write(to: pdfURL)
        }

        let removed = currentPages.remove(at: index)
        store.deletePageAssets(noteID: note.id, pageID: removed.id)
        note.pages = currentPages
        note.updatedAt = Date()
        if index == 0 {
            refreshThumbnail(for: note, store: store)
        }
    }

    // MARK: - Flattened PDF Export (3.4)

    @MainActor
    static func exportFlattenedPDF(
        note: NoteDocument,
        store: NoteFileStore = .shared,
        revealAllTape: Bool = false
    ) throws -> Data {
        let pages = note.pages
        let pdfDoc: PDFDocument? = (note.kind == .pdf) ? PDFDocument(url: store.sourcePDFURL(for: note.id)) : nil

        let pageSize = note.paperSize.size
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize))
        let data = renderer.pdfData { ctx in
            for (idx, pageMeta) in pages.enumerated() {
                autoreleasepool {
                    let inkStrokes = store.loadInkStrokes(noteID: note.id, pageID: pageMeta.id)
                    let highlights = store.loadHighlights(noteID: note.id, pageID: pageMeta.id)
                    let overlays = store.loadOverlays(noteID: note.id, pageID: pageMeta.id)

                    let baseRect: CGRect
                    if note.kind == .whiteboard {
                        let wbSize = overlays.whiteboardSize ?? CGSize(width: 2400, height: 1800)
                        baseRect = CGRect(origin: .zero, size: wbSize)
                    } else if let pdfPage = pdfDoc?.page(at: idx) {
                        let sz = pdfPage.bounds(for: .mediaBox).size
                        baseRect = CGRect(origin: .zero, size: sz)
                    } else if pageMeta.rotation == 90 || pageMeta.rotation == 270 {
                        baseRect = CGRect(x: 0, y: 0, width: pageSize.height, height: pageSize.width)
                    } else {
                        baseRect = CGRect(origin: .zero, size: pageSize)
                    }

                    ctx.beginPage(withBounds: baseRect, pageInfo: [:])
                    let cg = ctx.cgContext

                    if let pdfPage = pdfDoc?.page(at: idx) {
                        cg.saveGState()
                        cg.translateBy(x: 0, y: baseRect.height)
                        cg.scaleBy(x: 1, y: -1)
                        pdfPage.draw(with: .mediaBox, to: cg)
                        cg.restoreGState()
                    } else {
                        let template = pageMeta.templateOverride ?? note.template
                        PaperTemplateRenderer.draw(template: template, theme: note.theme, in: baseRect, context: cg)
                    }

                    // Draw Notability-style highlights behind ink so pen stays crisp and PDF text stays legible
                    if !highlights.isEmpty {
                        let isDarkPaper = (note.kind != .pdf && note.theme.isDark)
                        drawHighlights(highlights, in: cg, isDarkPaper: isDarkPaper)
                    }

                    // Draw custom vector pen ink
                    if !inkStrokes.isEmpty {
                        PenStrokeProcessor.drawStrokes(inkStrokes, in: cg, clipBounds: baseRect)
                    }

                    // Draw overlays in order: Images -> Stickers -> StickyNotes -> TextBoxes -> Tape
                    drawPageOverlays(overlays, noteID: note.id, store: store, revealAllTape: revealAllTape, context: cg)
                }
            }
        }
        return data
    }

    // MARK: - Selection Region Screenshot

    @MainActor
    static func renderPageRegionSnapshot(
        cropRect: CGRect,
        pageBounds: CGRect,
        pdfPage: PDFPage? = nil,
        pdfDisplayBox: PDFDisplayBox = .cropBox,
        template: PaperTemplate? = nil,
        theme: PaperTheme = .white,
        highlights: [HighlightStroke] = [],
        inkStrokes: [PenStroke] = [],
        drawing: PKDrawing = PKDrawing(),
        overlays: PageOverlaysPayload? = nil,
        noteID: UUID? = nil,
        store: NoteFileStore = .shared,
        isDarkPaper: Bool = false,
        scale: CGFloat = 2.0
    ) -> UIImage? {
        let clamped = cropRect.integral.intersection(pageBounds)
        guard !clamped.isNull, !clamped.isEmpty, clamped.width >= 2, clamped.height >= 2 else {
            return nil
        }

        // Cap bitmap dimensions so large whiteboard crops stay memory-safe
        let maxPixelDimension: CGFloat = 4096
        let maxSide = max(clamped.width, clamped.height)
        let effectiveScale = min(max(1.0, scale), maxPixelDimension / max(1, maxSide))

        let format = UIGraphicsImageRendererFormat()
        format.scale = effectiveScale
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: clamped.size, format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            let outputRect = CGRect(origin: .zero, size: clamped.size)

            if pdfPage != nil {
                UIColor.white.setFill()
            } else {
                theme.backgroundColor.setFill()
            }
            cg.fill(outputRect)

            cg.saveGState()
            cg.translateBy(x: -clamped.minX, y: -clamped.minY)

            if let pdfPage {
                let resolvedBox: PDFDisplayBox = {
                    let b = pdfPage.bounds(for: pdfDisplayBox)
                    return (b.width > 0 && b.height > 0) ? pdfDisplayBox : .mediaBox
                }()
                let visualSize = PDFAnnotatedCanvasView.visualPageSize(for: pdfPage, displayBox: resolvedBox)
                cg.saveGState()
                cg.scaleBy(
                    x: pageBounds.width / max(1, visualSize.width),
                    y: pageBounds.height / max(1, visualSize.height)
                )
                cg.translateBy(x: 0, y: visualSize.height)
                cg.scaleBy(x: 1, y: -1)
                pdfPage.draw(with: resolvedBox, to: cg)
                cg.restoreGState()
            } else if let template {
                PaperTemplateRenderer.draw(template: template, theme: theme, in: pageBounds, context: cg)
            }

            if !highlights.isEmpty {
                drawHighlights(highlights, in: cg, isDarkPaper: isDarkPaper)
            }

            if !inkStrokes.isEmpty {
                PenStrokeProcessor.drawStrokes(inkStrokes, in: cg, clipBounds: clamped)
            } else if !drawing.strokes.isEmpty {
                let traits = UITraitCollection(userInterfaceStyle: isDarkPaper ? .dark : .light)
                var inkImage: UIImage?
                traits.performAsCurrent {
                    inkImage = drawing.image(from: clamped, scale: effectiveScale)
                }
                inkImage?.draw(in: clamped)
            }

            if let overlays, let noteID {
                drawPageOverlays(overlays, noteID: noteID, store: store, revealAllTape: false, context: cg)
            }

            cg.restoreGState()
        }
    }

    // MARK: - Thumbnails & Indexing

    @MainActor
    static func refreshThumbnailAsync(for note: NoteDocument, store: NoteFileStore = .shared) {
        guard let firstPage = note.pages.first else { return }
        let noteID = note.id
        let kind = note.kind
        let template = firstPage.templateOverride ?? note.template
        let theme = note.theme
        let paperSize = note.paperSize
        let firstPageID = firstPage.id
        let storeBox = SendableBox(store)

        DispatchQueue.global(qos: .utility).async {
            renderAndSaveThumbnail(
                noteID: noteID,
                kind: kind,
                template: template,
                theme: theme,
                paperSize: paperSize,
                firstPageID: firstPageID,
                store: storeBox.value
            )
        }
    }

    @MainActor
    static func refreshThumbnail(for note: NoteDocument, store: NoteFileStore = .shared) {
        guard let firstPage = note.pages.first else { return }
        renderAndSaveThumbnail(
            noteID: note.id,
            kind: note.kind,
            template: firstPage.templateOverride ?? note.template,
            theme: note.theme,
            paperSize: note.paperSize,
            firstPageID: firstPage.id,
            store: store
        )
    }

    private static func saveFirstPageThumbnail(from doc: PDFDocument, noteID: UUID, store: NoteFileStore) {
        guard let page = doc.page(at: 0) else { return }
        let thumbSize = CGSize(width: 240, height: 310)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: thumbSize, format: format)
        let image = renderer.image { _ in
            let rect = CGRect(origin: .zero, size: thumbSize)
            let pageThumb = page.thumbnail(of: thumbSize, for: .mediaBox)
            pageThumb.draw(in: rect)
        }
        try? store.saveThumbnail(image, noteID: noteID)
    }

    private static func renderAndSaveThumbnail(
        noteID: UUID,
        kind: NoteKind,
        template: PaperTemplate,
        theme: PaperTheme,
        paperSize: PaperSize,
        firstPageID: UUID,
        store: NoteFileStore
    ) {
        let pageSize = paperSize.size
        let thumbHeight: CGFloat = 310
        let thumbSize = kind == .blank
            ? CGSize(width: (thumbHeight * pageSize.width / pageSize.height).rounded(), height: thumbHeight)
            : CGSize(width: 240, height: thumbHeight)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: thumbSize, format: format)

        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            let rect = CGRect(origin: .zero, size: thumbSize)
            if kind == .pdf,
               let doc = PDFDocument(url: store.sourcePDFURL(for: noteID)),
               let page = doc.page(at: 0) {
                let pageThumb = page.thumbnail(of: thumbSize, for: .mediaBox)
                pageThumb.draw(in: rect)
            } else {
                PaperTemplateRenderer.draw(
                    template: template,
                    theme: theme,
                    in: rect,
                    context: cg
                )
            }

            let sourceSize = kind == .whiteboard ? CGSize(width: 2000, height: 2000) : pageSize
            let highlights = store.loadHighlights(noteID: noteID, pageID: firstPageID)
            if !highlights.isEmpty {
                cg.saveGState()
                let scaleX = thumbSize.width / max(1, sourceSize.width)
                let scaleY = thumbSize.height / max(1, sourceSize.height)
                cg.scaleBy(x: scaleX, y: scaleY)
                let isDarkPaper = (kind != .pdf && theme.isDark)
                drawHighlights(highlights, in: cg, isDarkPaper: isDarkPaper)
                cg.restoreGState()
            }

            let inkStrokes = store.loadInkStrokes(noteID: noteID, pageID: firstPageID)
            if !inkStrokes.isEmpty {
                cg.saveGState()
                let scaleX = thumbSize.width / max(1, sourceSize.width)
                let scaleY = thumbSize.height / max(1, sourceSize.height)
                cg.scaleBy(x: scaleX, y: scaleY)
                PenStrokeProcessor.drawStrokes(inkStrokes, in: cg)
                cg.restoreGState()
            }
        }
        try? store.saveThumbnail(image, noteID: noteID)
    }

    static func extractPlainText(from doc: PDFDocument, maxPages: Int = 20) -> String {
        var chunks: [String] = []
        let limit = min(doc.pageCount, max(1, maxPages))
        for i in 0..<limit {
            if let text = doc.page(at: i)?.string, !text.isEmpty {
                chunks.append(text)
            }
        }
        return chunks.joined(separator: "\n")
    }

    // MARK: - PDF Outline Extraction

    @MainActor
    static func extractOutline(for note: NoteDocument, store: NoteFileStore = .shared) -> [PDFOutlineNode] {
        guard note.kind == .pdf,
              let doc = PDFDocument(url: store.sourcePDFURL(for: note.id)) else {
            return []
        }
        return extractOutline(from: doc)
    }

    static func extractOutline(from doc: PDFDocument) -> [PDFOutlineNode] {
        guard let root = doc.outlineRoot else { return [] }
        var visited = Set<ObjectIdentifier>()
        var nodeCount = 0
        return collectOutlineChildren(
            of: root,
            in: doc,
            level: 0,
            prefix: "outline",
            visited: &visited,
            nodeCount: &nodeCount
        )
    }

    private static func collectOutlineChildren(
        of parent: PDFOutline,
        in doc: PDFDocument,
        level: Int,
        prefix: String,
        visited: inout Set<ObjectIdentifier>,
        nodeCount: inout Int
    ) -> [PDFOutlineNode] {
        guard level < 12, nodeCount < 2000 else { return [] }
        var result: [PDFOutlineNode] = []

        for idx in 0..<parent.numberOfChildren {
            guard nodeCount < 2000, let child = parent.child(at: idx) else { continue }
            let objID = ObjectIdentifier(child)
            guard !visited.contains(objID) else { continue }
            visited.insert(objID)
            nodeCount += 1

            let nodeID = "\(prefix)-\(idx)"
            let children = collectOutlineChildren(
                of: child,
                in: doc,
                level: level + 1,
                prefix: nodeID,
                visited: &visited,
                nodeCount: &nodeCount
            )

            let rawLabel = child.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if rawLabel.isEmpty && children.isEmpty {
                continue
            }

            let targetPage = child.destination?.page ?? (child.action as? PDFActionGoTo)?.destination.page
            let pageIndex: Int?
            if let targetPage {
                let resolved = doc.index(for: targetPage)
                pageIndex = (resolved == NSNotFound) ? nil : resolved
            } else {
                pageIndex = nil
            }

            result.append(
                PDFOutlineNode(
                    id: nodeID,
                    title: rawLabel.isEmpty ? "Untitled Section" : rawLabel,
                    pageIndex: pageIndex,
                    level: level,
                    children: children
                )
            )
        }
        return result
    }

    // MARK: - Private Drawing Helpers

    private static func drawPageOverlays(
        _ overlays: PageOverlaysPayload,
        noteID: UUID,
        store: NoteFileStore,
        revealAllTape: Bool,
        context cg: CGContext
    ) {
        for imgOverlay in overlays.images {
            if let uiImage = store.loadImage(noteID: noteID, fileName: imgOverlay.mediaFileName) {
                drawRotatedImage(uiImage, in: imgOverlay.frame.cgRect, degrees: imgOverlay.rotationDegrees, context: cg)
            }
        }

        for sticker in overlays.stickers {
            drawSticker(sticker, noteID: noteID, store: store, context: cg)
        }

        for sticky in overlays.stickyNotes {
            drawStickyNote(sticky, noteID: noteID, store: store, context: cg)
        }

        for box in overlays.textBoxes {
            drawTextBox(box)
        }

        for tape in overlays.tapeStrips where !(revealAllTape || tape.isRevealed) {
            drawTapeStrip(tape, context: cg)
        }
    }

    private static func drawHighlights(_ highlights: [HighlightStroke], in context: CGContext, isDarkPaper: Bool) {
        guard !highlights.isEmpty else { return }
        context.saveGState()
        context.setBlendMode(isDarkPaper ? .normal : .multiply)
        for stroke in highlights {
            context.saveGState()
            context.setAlpha(CGFloat(stroke.opacity))
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.setStrokeColor(UIColor(hex: stroke.colorHex).cgColor)
            context.setLineWidth(CGFloat(stroke.width))
            context.setLineCap(stroke.tipStyle == .flat ? .butt : .round)
            context.setLineJoin(.round)
            context.addPath(HighlightStrokeProcessor.makeSmoothCGPath(for: stroke))
            context.strokePath()
            context.endTransparencyLayer()
            context.restoreGState()
        }
        context.restoreGState()
    }

    private static func renderSingleTemplatePDFPage(size: CGSize, template: PaperTemplate, theme: PaperTheme) -> Data {
        let rect = CGRect(origin: .zero, size: size)
        return UIGraphicsPDFRenderer(bounds: rect).pdfData { ctx in
            ctx.beginPage(withBounds: rect, pageInfo: [:])
            PaperTemplateRenderer.draw(template: template, theme: theme, in: rect, context: ctx.cgContext)
        }
    }

    private static func singlePagePDFData(from page: PDFPage) -> Data? {
        let rect = CGRect(origin: .zero, size: page.bounds(for: .mediaBox).size)
        return UIGraphicsPDFRenderer(bounds: rect).pdfData { ctx in
            ctx.beginPage(withBounds: rect, pageInfo: [:])
            let cg = ctx.cgContext
            cg.saveGState()
            cg.translateBy(x: 0, y: rect.height)
            cg.scaleBy(x: 1, y: -1)
            page.draw(with: .mediaBox, to: cg)
            cg.restoreGState()
        }
    }

    private static func drawRotatedImage(_ image: UIImage, in rect: CGRect, degrees: Double, context: CGContext) {
        context.saveGState()
        context.translateBy(x: rect.midX, y: rect.midY)
        context.rotate(by: CGFloat(degrees * .pi / 180.0))
        let localRect = CGRect(x: -rect.width / 2, y: -rect.height / 2, width: rect.width, height: rect.height)
        image.draw(in: localRect)
        context.restoreGState()
    }

    private static func drawSticker(_ sticker: StickerOverlay, noteID: UUID, store: NoteFileStore, context: CGContext) {
        let rect = sticker.frame.cgRect
        if let customFile = sticker.customStickerFileName,
           let customImg = store.loadImage(noteID: noteID, fileName: customFile) {
            customImg.draw(in: rect)
            return
        }
        if let sym = sticker.symbolOrEmoji {
            if let sfImg = UIImage(systemName: sym)?.withTintColor(UIColor(hex: sticker.tintHex), renderingMode: .alwaysOriginal) {
                sfImg.draw(in: rect)
            } else {
                let fontSize = min(rect.width, rect.height) * 0.78
                let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: fontSize)]
                NSString(string: sym).draw(in: rect, withAttributes: attrs)
            }
        }
    }

    private static func drawStickyNote(
        _ sticky: StickyNoteOverlay,
        noteID: UUID,
        store: NoteFileStore,
        context: CGContext
    ) {
        let paperColor = UIColor(hex: sticky.colorHex)
        let isLight = paperColor.isLightColor
        let primaryInk = isLight ? UIColor(hex: "#1E293B") : UIColor(hex: "#F8FAFC")
        let secondaryInk = isLight ? UIColor(hex: "#334155") : UIColor(hex: "#E2E8F0")
        let headerTint = isLight ? UIColor.black.withAlphaComponent(0.065) : UIColor.white.withAlphaComponent(0.10)
        let lineTint = isLight ? UIColor.black.withAlphaComponent(0.09) : UIColor.white.withAlphaComponent(0.14)

        let truncatedStyle = NSMutableParagraphStyle()
        truncatedStyle.lineBreakMode = .byTruncatingTail

        if sticky.isCollapsed {
            let rect = sticky.displayRect
            let side = min(rect.width, rect.height)
            let cornerRadius = max(4, side * 0.22)
            context.saveGState()
            let path = UIBezierPath(roundedRect: rect, cornerRadius: cornerRadius)
            paperColor.setFill()
            path.fill()

            context.saveGState()
            path.addClip()
            drawStickyDogEar(in: rect, foldSize: max(4, side * 0.24), fillColor: headerTint, context: context)
            context.restoreGState()

            primaryInk.withAlphaComponent(0.24).setStroke()
            path.lineWidth = 1
            path.stroke()

            let symConfig = UIImage.SymbolConfiguration(pointSize: max(9, side * 0.48), weight: .semibold)
            if let icon = UIImage(systemName: "note.text", withConfiguration: symConfig)?
                .withTintColor(primaryInk.withAlphaComponent(0.84), renderingMode: .alwaysOriginal) {
                let iconSize = icon.size
                let maxDim = side * 0.58
                let scale = min(1.0, maxDim / max(1, max(iconSize.width, iconSize.height)))
                let drawSize = CGSize(width: iconSize.width * scale, height: iconSize.height * scale)
                let drawRect = CGRect(
                    x: rect.midX - drawSize.width * 0.5,
                    y: rect.midY - drawSize.height * 0.5,
                    width: drawSize.width,
                    height: drawSize.height
                )
                icon.draw(in: drawRect)
            }
            context.restoreGState()
            return
        }

        let rect = sticky.frame.cgRect
        let headerHeight: CGFloat = min(34, rect.height)
        context.saveGState()
        let path = UIBezierPath(roundedRect: rect, cornerRadius: 10)
        paperColor.setFill()
        path.fill()

        context.saveGState()
        path.addClip()

        headerTint.setFill()
        context.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: headerHeight))

        context.setStrokeColor(primaryInk.withAlphaComponent(0.12).cgColor)
        context.setLineWidth(0.75)
        context.move(to: CGPoint(x: rect.minX, y: rect.minY + headerHeight))
        context.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + headerHeight))
        context.strokePath()

        if sticky.isLined {
            context.setStrokeColor(lineTint.cgColor)
            context.setLineWidth(0.75)
            var y = rect.minY + headerHeight + 24
            while y < rect.maxY - 6 {
                context.move(to: CGPoint(x: rect.minX + 10, y: y))
                context.addLine(to: CGPoint(x: rect.maxX - 10, y: y))
                y += 20
            }
            context.strokePath()
        }

        let bodyRect = CGRect(
            x: rect.minX,
            y: rect.minY + headerHeight,
            width: rect.width,
            height: max(0, rect.height - headerHeight)
        )
        context.saveGState()
        context.clip(to: bodyRect)
        context.translateBy(x: bodyRect.minX, y: bodyRect.minY)

        for imgOverlay in sticky.images {
            if let uiImage = store.loadImage(noteID: noteID, fileName: imgOverlay.mediaFileName) {
                let targetRect = aspectFitRect(imageSize: uiImage.size, inside: imgOverlay.frame.cgRect)
                drawRotatedImage(uiImage, in: targetRect, degrees: imgOverlay.rotationDegrees, context: context)
            }
        }

        if !sticky.body.isEmpty {
            let bodyAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 12.5),
                .foregroundColor: secondaryInk
            ]
            NSString(string: sticky.body).draw(
                in: CGRect(x: 10, y: 6, width: max(0, bodyRect.width - 20), height: max(0, bodyRect.height - 14)),
                withAttributes: bodyAttrs
            )
        }

        if !sticky.highlightStrokes.isEmpty {
            drawHighlights(sticky.highlightStrokes, in: context, isDarkPaper: !isLight)
        }

        if !sticky.inkStrokes.isEmpty {
            PenStrokeProcessor.drawStrokes(
                sticky.inkStrokes,
                in: context,
                clipBounds: CGRect(origin: .zero, size: bodyRect.size)
            )
        }
        context.restoreGState()

        drawStickyDogEar(in: rect, foldSize: 15, fillColor: headerTint, context: context)
        context.restoreGState()

        primaryInk.withAlphaComponent(0.18).setStroke()
        path.lineWidth = 1
        path.stroke()

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: primaryInk,
            .paragraphStyle: truncatedStyle
        ]
        NSString(string: sticky.title).draw(
            in: CGRect(x: rect.minX + 10, y: rect.minY + 9, width: max(0, rect.width - 20), height: 18),
            withAttributes: titleAttrs
        )
        context.restoreGState()
    }

    private static func aspectFitRect(imageSize: CGSize, inside box: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, box.width > 0, box.height > 0 else {
            return box
        }
        let scale = min(box.width / imageSize.width, box.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(x: box.midX - w * 0.5, y: box.midY - h * 0.5, width: w, height: h)
    }

    private static func drawStickyDogEar(in rect: CGRect, foldSize: CGFloat, fillColor: UIColor, context: CGContext) {
        let f = min(foldSize, min(rect.width, rect.height) * 0.45)
        context.saveGState()
        context.setFillColor(fillColor.cgColor)
        context.beginPath()
        context.move(to: CGPoint(x: rect.maxX - f, y: rect.maxY))
        context.addLine(to: CGPoint(x: rect.maxX - f, y: rect.maxY - f))
        context.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - f))
        context.closePath()
        context.fillPath()
        context.restoreGState()
    }

    private static func drawTextBox(_ box: TextBoxOverlay) {
        let rect = box.frame.cgRect
        let baseFont: UIFont
        switch box.fontName {
        case "Serif":
            baseFont = UIFont(name: "Georgia", size: box.fontSize) ?? UIFont.systemFont(ofSize: box.fontSize)
        case "Mono":
            baseFont = UIFont.monospacedSystemFont(ofSize: box.fontSize, weight: box.isBold ? .bold : .regular)
        default:
            baseFont = UIFont.systemFont(ofSize: box.fontSize, weight: box.isBold ? .bold : .regular)
        }

        var finalFont = baseFont
        if box.isItalic, let desc = baseFont.fontDescriptor.withSymbolicTraits(
            box.isBold ? [.traitBold, .traitItalic] : [.traitItalic]
        ) {
            finalFont = UIFont(descriptor: desc, size: box.fontSize)
        }

        let renderedString: String
        switch box.listStyle {
        case .none:
            renderedString = box.text
        case .bullet:
            renderedString = box.text
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { "• \($0)" }
                .joined(separator: "\n")
        case .checklist:
            renderedString = box.checklistItems
                .map { ($0.isChecked ? "☑ " : "☐ ") + $0.text }
                .joined(separator: "\n")
        }

        let attrs: [NSAttributedString.Key: Any] = [
            .font: finalFont,
            .foregroundColor: UIColor(hex: box.colorHex)
        ]
        NSString(string: renderedString).draw(in: rect.insetBy(dx: 6, dy: 4), withAttributes: attrs)
    }

    private static func drawTapeStrip(_ tape: TapeStripOverlay, context: CGContext) {
        let rect = tape.frame.cgRect
        context.saveGState()
        let path = UIBezierPath(roundedRect: rect, cornerRadius: 4)
        UIColor(hex: tape.colorHex).setFill()
        path.fill()

        if tape.pattern == .striped {
            path.addClip()
            context.setStrokeColor(UIColor.white.withAlphaComponent(0.35).cgColor)
            context.setLineWidth(3)
            var x = rect.minX - rect.height
            while x < rect.maxX + rect.height {
                context.move(to: CGPoint(x: x, y: rect.maxY))
                context.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
                x += 12
            }
            context.strokePath()
        } else if tape.pattern == .dotted {
            path.addClip()
            context.setFillColor(UIColor.white.withAlphaComponent(0.45).cgColor)
            var y = rect.minY + 6
            while y < rect.maxY {
                var x = rect.minX + 6
                while x < rect.maxX {
                    context.fillEllipse(in: CGRect(x: x - 2, y: y - 2, width: 4, height: 4))
                    x += 12
                }
                y += 12
            }
        }
        context.restoreGState()
    }
}

private final class SendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) {
        self.value = value
    }
}
