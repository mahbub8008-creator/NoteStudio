import PDFKit
import PencilKit
import SwiftData
import UIKit
import XCTest
@testable import NoteStudio

final class PDFServiceTests: XCTestCase {
    private var tempRoot: URL!
    private var store: NoteFileStore!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("PDFServiceTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        store = NoteFileStore(rootURL: tempRoot)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    @MainActor
    func testPageCRUDAndFlattenedExport() throws {
        let note = NoteDocument(
            title: "Geometry",
            kind: .blank,
            template: .gridMedium,
            theme: .white
        )
        XCTAssertEqual(note.pages.count, 1)

        // Insert a second blank page
        let p2 = try PDFService.insertBlankPage(into: note, afterIndex: 0, store: store)
        XCTAssertEqual(note.pages.count, 2)
        XCTAssertEqual(note.pages[1].id, p2.id)

        // Save a drawing and a highlight on page 2 and verify both follow page 2 when moved to index 0
        let ink = PKInk(.pen, color: .black)
        let pts = [
            PKStrokePoint(location: CGPoint(x: 20, y: 20), timeOffset: 0, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2),
            PKStrokePoint(location: CGPoint(x: 150, y: 150), timeOffset: 0.1, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        ]
        let drawing = PKDrawing(strokes: [PKStroke(ink: ink, path: PKStrokePath(controlPoints: pts, creationDate: Date()))])
        try store.saveDrawing(drawing, noteID: note.id, pageID: p2.id)

        let highlight = HighlightStroke(
            points: [HighlightPoint(x: 20, y: 80), HighlightPoint(x: 220, y: 80)],
            colorHex: "#FFE600",
            width: 22,
            opacity: 0.42,
            tipStyle: .rounded,
            isStraightLine: true
        )
        try store.saveHighlights([highlight], noteID: note.id, pageID: p2.id)

        try PDFService.movePage(in: note, from: 1, to: 0, store: store)
        XCTAssertEqual(note.pages[0].id, p2.id)
        XCTAssertEqual(store.loadDrawing(noteID: note.id, pageID: note.pages[0].id).strokes.count, 1)
        XCTAssertEqual(store.loadHighlights(noteID: note.id, pageID: note.pages[0].id).count, 1)

        // Rotate and duplicate
        try PDFService.rotatePage(in: note, at: 0, clockwise: true, store: store)
        XCTAssertEqual(note.pages[0].rotation, 90)
        _ = try PDFService.duplicatePage(in: note, at: 0, store: store)
        XCTAssertEqual(note.pages.count, 3)

        // Delete page 2
        try PDFService.deletePage(in: note, at: 2, store: store)
        XCTAssertEqual(note.pages.count, 2)

        // Flattened PDF export
        let pdfData = try PDFService.exportFlattenedPDF(note: note, store: store)
        XCTAssertEqual(String(data: pdfData.prefix(4), encoding: .ascii), "%PDF")
        let exportedDoc = PDFDocument(data: pdfData)
        XCTAssertEqual(exportedDoc?.pageCount, 2)
    }

    func testExtractPDFOutlineHierarchyAndSearch() {
        let doc = PDFDocument()
        for idx in 0..<3 {
            let page = PDFPage()
            doc.insert(page, at: idx)
        }

        let root = PDFOutline()
        let chapter1 = PDFOutline()
        chapter1.label = "Chapter 1: Physiology"
        chapter1.destination = PDFDestination(page: doc.page(at: 0)!, at: CGPoint(x: 0, y: 700))

        let section1 = PDFOutline()
        section1.label = "1.1 Homeostasis"
        section1.action = PDFActionGoTo(destination: PDFDestination(page: doc.page(at: 1)!, at: CGPoint(x: 0, y: 700)))
        chapter1.insertChild(section1, at: 0)

        let chapter2 = PDFOutline()
        chapter2.label = "Chapter 2: Anatomy"
        chapter2.destination = PDFDestination(page: doc.page(at: 2)!, at: CGPoint(x: 0, y: 700))

        root.insertChild(chapter1, at: 0)
        root.insertChild(chapter2, at: 1)
        doc.outlineRoot = root

        let extracted = PDFService.extractOutline(from: doc)
        XCTAssertEqual(extracted.count, 2)
        XCTAssertEqual(extracted[0].title, "Chapter 1: Physiology")
        XCTAssertEqual(extracted[0].pageIndex, 0)
        XCTAssertEqual(extracted[0].children.count, 1)
        XCTAssertEqual(extracted[0].children[0].title, "1.1 Homeostasis")
        XCTAssertEqual(extracted[0].children[0].pageIndex, 1)
        XCTAssertEqual(extracted[1].pageIndex, 2)

        let filtered = PDFOutlineNode.flattened(extracted, matching: "homeostasis")
        XCTAssertEqual(filtered.count, 1)
        XCTAssertEqual(filtered[0].title, "1.1 Homeostasis")
    }

    @MainActor
    func testImportPDFAsyncAndThumbnailCache() async throws {
        let doc = PDFDocument()
        for idx in 0..<5 {
            doc.insert(PDFPage(), at: idx)
        }
        let pdfURL = tempRoot.appendingPathComponent("LargeSample.pdf")
        XCTAssertTrue(doc.write(to: pdfURL))

        let schema = Schema([NoteDivider.self, SubjectFolder.self, NoteTag.self, NoteDocument.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])

        let imported = try await PDFService.importPDFAsync(
            from: pdfURL,
            store: store,
            context: container.mainContext
        )
        XCTAssertEqual(imported.title, "LargeSample")
        XCTAssertEqual(imported.pages.count, 5)
        XCTAssertNotNil(store.loadThumbnail(noteID: imported.id))

        let cache = PDFThumbnailCache()
        let img = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 52)).image { _ in }
        cache.storeThumbnail(
            img,
            noteID: imported.id,
            pageID: imported.pages[0].id,
            pageIndex: 0,
            rotation: 0,
            size: CGSize(width: 240, height: 310)
        )
        XCTAssertNotNil(
            cache.cachedThumbnail(
                noteID: imported.id,
                pageID: imported.pages[0].id,
                pageIndex: 0,
                rotation: 0,
                size: CGSize(width: 240, height: 310)
            )
        )
        cache.clearAll()
        XCTAssertNil(
            cache.cachedThumbnail(
                noteID: imported.id,
                pageID: imported.pages[0].id,
                pageIndex: 0,
                rotation: 0,
                size: CGSize(width: 240, height: 310)
            )
        )
    }

    @MainActor
    func testIncomingFileRouterClassificationAndImport() async throws {
        XCTAssertEqual(IncomingFileRouter.classify(url: URL(fileURLWithPath: "/tmp/Guide.PDF")), .pdf)
        XCTAssertEqual(IncomingFileRouter.classify(url: URL(fileURLWithPath: "/tmp/Deck.notestudio")), .notePackage)
        XCTAssertEqual(IncomingFileRouter.classify(url: URL(fileURLWithPath: "/tmp/Notes.docx")), .officeOrText)
        XCTAssertEqual(IncomingFileRouter.classify(url: URL(fileURLWithPath: "/tmp/Readme.txt")), .officeOrText)
        XCTAssertEqual(IncomingFileRouter.classify(url: URL(fileURLWithPath: "/tmp/Page.png")), .image)
        XCTAssertEqual(IncomingFileRouter.classify(url: URL(fileURLWithPath: "/tmp/Archive.bin")), .unsupported)

        XCTAssertTrue(IncomingFileRouter.shouldCleanupInboxCopy(at: URL(fileURLWithPath: "/var/mobile/Containers/Data/Application/123/Documents/Inbox/Guide.pdf")))
        XCTAssertFalse(IncomingFileRouter.shouldCleanupInboxCopy(at: URL(fileURLWithPath: "/var/mobile/Containers/Data/Application/123/Documents/Guide.pdf")))

        let doc = PDFDocument()
        doc.insert(PDFPage(), at: 0)
        doc.insert(PDFPage(), at: 1)
        let incomingURL = tempRoot.appendingPathComponent("SharedGuide.pdf")
        XCTAssertTrue(doc.write(to: incomingURL))

        let schema = Schema([NoteDivider.self, SubjectFolder.self, NoteTag.self, NoteDocument.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let importer = OfficeImportService()

        let imported = try await IncomingFileRouter.importIncomingFile(
            at: incomingURL,
            officeImporter: importer,
            store: store,
            context: container.mainContext
        )
        XCTAssertEqual(imported.title, "SharedGuide")
        XCTAssertEqual(imported.kind, .pdf)
        XCTAssertEqual(imported.pages.count, 2)
    }
}
