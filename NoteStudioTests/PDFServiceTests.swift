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
}
