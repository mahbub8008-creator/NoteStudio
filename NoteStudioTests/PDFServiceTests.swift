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

    func testActiveOutlinePathVisibleNodesAndActiveBookmarkResolution() {
        let sec1_1 = PDFOutlineNode(id: "o-0-0", title: "1.1 Intro", pageIndex: 2, level: 1, children: [])
        let sec1_2_1 = PDFOutlineNode(id: "o-0-1-0", title: "1.2.1 Details", pageIndex: 8, level: 2, children: [])
        let sec1_2 = PDFOutlineNode(id: "o-0-1", title: "1.2 Core", pageIndex: 5, level: 1, children: [sec1_2_1])
        let ch1 = PDFOutlineNode(id: "o-0", title: "Chapter 1", pageIndex: 2, level: 0, children: [sec1_1, sec1_2])
        let ch2 = PDFOutlineNode(id: "o-1", title: "Chapter 2", pageIndex: 20, level: 0, children: [])
        let partGroup = PDFOutlineNode(id: "o-2", title: "Part II", pageIndex: nil, level: 0, children: [
            PDFOutlineNode(id: "o-2-0", title: "Chapter 3", pageIndex: 30, level: 1, children: [])
        ])
        let backToTOC = PDFOutlineNode(id: "o-3", title: "Table of Contents", pageIndex: 1, level: 0, children: [])
        let tree = [ch1, ch2, partGroup, backToTOC]

        // Before first outline page -> no active node
        XCTAssertTrue(PDFOutlineNode.activePath(in: tree, for: 0).isEmpty)

        // Exact page match prefers deepest child on same page
        XCTAssertEqual(PDFOutlineNode.activePath(in: tree, for: 2).map(\.id), ["o-0", "o-0-0"])

        // Intermediate page inside nested subsection returns full ancestor path
        let deepPath = PDFOutlineNode.activePath(in: tree, for: 14)
        XCTAssertEqual(deepPath.map(\.id), ["o-0", "o-0-1", "o-0-1-0"])

        // Container node with nil pageIndex is included in ancestor path for its child,
        // and out-of-order TOC link at end does not hijack the active section
        let groupPath = PDFOutlineNode.activePath(in: tree, for: 35)
        XCTAssertEqual(groupPath.map(\.id), ["o-2", "o-2-0"])

        // Visible nodes respects expandedIDs
        XCTAssertEqual(PDFOutlineNode.visibleNodes(in: tree, expandedIDs: []).map(\.id), ["o-0", "o-1", "o-2", "o-3"])
        let expandedAncestors = Set(deepPath.dropLast().map(\.id))
        let visibleWithActive = PDFOutlineNode.visibleNodes(in: tree, expandedIDs: expandedAncestors).map(\.id)
        XCTAssertTrue(visibleWithActive.contains("o-0-1-0"))
        XCTAssertFalse(visibleWithActive.contains("o-2-0"))

        // Active bookmark resolves exact match, nearest preceding bookmark, and nil before first
        let p2 = UUID(), p10 = UUID(), p25 = UUID()
        let pageIndexByID = [p2: 2, p10: 10, p25: 25]
        let bm1 = PageBookmark(pageID: p2, title: "Intro")
        let bm2 = PageBookmark(pageID: p10, title: "Midterm")
        let bm3 = PageBookmark(pageID: p25, title: "Final")
        let bookmarks = [bm1, bm2, bm3]

        XCTAssertNil(PageBookmark.activeBookmarkID(in: bookmarks, pageIndexByID: pageIndexByID, currentPageIndex: 1))
        XCTAssertEqual(PageBookmark.activeBookmarkID(in: bookmarks, pageIndexByID: pageIndexByID, currentPageIndex: 10), bm2.id)
        XCTAssertEqual(PageBookmark.activeBookmarkID(in: bookmarks, pageIndexByID: pageIndexByID, currentPageIndex: 18), bm2.id)
        XCTAssertEqual(PageBookmark.activeBookmarkID(in: bookmarks, pageIndexByID: pageIndexByID, currentPageIndex: 40), bm3.id)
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

    @MainActor
    func testIndividualPDFPageFitWidthScaleAndClamping() throws {
        // 1. Mixed-width PDF pages via UIGraphicsPDFRenderer
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 800))
        let pdfData = renderer.pdfData { ctx in
            ctx.beginPage(withBounds: CGRect(x: 0, y: 0, width: 400, height: 800), pageInfo: [:])
            ctx.beginPage(withBounds: CGRect(x: 0, y: 0, width: 1200, height: 800), pageInfo: [:])
        }
        let doc = try XCTUnwrap(PDFDocument(data: pdfData))
        let narrowPage = try XCTUnwrap(doc.page(at: 0))
        let widePage = try XCTUnwrap(doc.page(at: 1))

        let narrowScale = try XCTUnwrap(
            PDFAnnotatedCanvasView.fitWidthScaleFactor(
                for: narrowPage,
                availableWidth: 800,
                displayBox: .mediaBox,
                horizontalMargins: 8
            )
        )
        let wideScale = try XCTUnwrap(
            PDFAnnotatedCanvasView.fitWidthScaleFactor(
                for: widePage,
                availableWidth: 800,
                displayBox: .mediaBox,
                horizontalMargins: 8
            )
        )
        XCTAssertEqual(narrowScale, 800.0 / 408.0, accuracy: 0.0001)
        XCTAssertEqual(wideScale, 800.0 / 1208.0, accuracy: 0.0001)
        XCTAssertGreaterThan(narrowScale, wideScale)

        // 2. Page rotation handling
        let rotatedPage = PDFPage()
        rotatedPage.setBounds(CGRect(x: 0, y: 0, width: 612, height: 792), for: .mediaBox)
        for angle in [90, 270, -90] {
            rotatedPage.rotation = angle
            let visual = PDFAnnotatedCanvasView.visualPageSize(for: rotatedPage, displayBox: .mediaBox)
            XCTAssertEqual(visual.width, 792, accuracy: 0.001)
            XCTAssertEqual(visual.height, 612, accuracy: 0.001)
            let rotatedScale = try XCTUnwrap(
                PDFAnnotatedCanvasView.fitWidthScaleFactor(
                    for: rotatedPage,
                    availableWidth: 792,
                    displayBox: .mediaBox
                )
            )
            XCTAssertEqual(rotatedScale, 1.0, accuracy: 0.0001)
        }
        rotatedPage.rotation = 180
        let rotated180 = PDFAnnotatedCanvasView.visualPageSize(for: rotatedPage, displayBox: .mediaBox)
        XCTAssertEqual(rotated180.width, 612, accuracy: 0.001)
        XCTAssertEqual(rotated180.height, 792, accuracy: 0.001)

        // 3. Crop box smaller than media box
        let croppedPage = PDFPage()
        croppedPage.setBounds(CGRect(x: 0, y: 0, width: 612, height: 792), for: .mediaBox)
        croppedPage.setBounds(CGRect(x: 50, y: 50, width: 300, height: 500), for: .cropBox)
        let croppedScale = try XCTUnwrap(
            PDFAnnotatedCanvasView.fitWidthScaleFactor(
                for: croppedPage,
                availableWidth: 600,
                displayBox: .cropBox
            )
        )
        XCTAssertEqual(croppedScale, 2.0, accuracy: 0.0001)

        // 4. Invalid/zero availableWidth
        XCTAssertNil(PDFAnnotatedCanvasView.fitWidthScaleFactor(for: narrowPage, availableWidth: 0))
        XCTAssertNil(PDFAnnotatedCanvasView.fitWidthScaleFactor(for: narrowPage, availableWidth: -120))
        XCTAssertNil(PDFAnnotatedCanvasView.fitWidthScaleFactor(for: narrowPage, availableWidth: .nan))

        // 5. Point & contentOffset clamping
        let rect = CGRect(x: 50, y: 40, width: 300, height: 500)
        XCTAssertEqual(PDFAnnotatedCanvasView.clampedPoint(CGPoint(x: 10, y: 600), in: rect), CGPoint(x: 50, y: 540))
        XCTAssertEqual(PDFAnnotatedCanvasView.clampedPoint(CGPoint(x: 400, y: 10), in: rect), CGPoint(x: 350, y: 40))

        let insets = UIEdgeInsets(top: 12, left: 20, bottom: 16, right: 24)
        let widerOffset = PDFAnnotatedCanvasView.clampedContentOffset(
            CGPoint(x: 999, y: -50),
            contentSize: CGSize(width: 1400, height: 2000),
            boundsSize: CGSize(width: 800, height: 1000),
            adjustedContentInset: insets
        )
        XCTAssertEqual(widerOffset.x, 624, accuracy: 0.001)
        XCTAssertEqual(widerOffset.y, -12, accuracy: 0.001)

        let narrowerOffset = PDFAnnotatedCanvasView.clampedContentOffset(
            CGPoint(x: 500, y: 1500),
            contentSize: CGSize(width: 600, height: 800),
            boundsSize: CGSize(width: 800, height: 1000),
            adjustedContentInset: insets
        )
        XCTAssertEqual(narrowerOffset.x, -20, accuracy: 0.001)
        XCTAssertEqual(narrowerOffset.y, -12, accuracy: 0.001)
    }

    @MainActor
    func testPDFPageHorizontalLockAndEffectiveFitScale() throws {
        // 1. Uniform-width PDF uses PDFView's native size-to-fit scale and restores autoScales
        let uniform = try XCTUnwrap(
            PDFAnnotatedCanvasView.effectivePageFitScaleFactor(
                targetPageWidth: 612,
                maxDocumentPageWidth: 612,
                sizeToFitScaleFactor: 1.33,
                fallbackScaleFactor: 1.35
            )
        )
        XCTAssertEqual(uniform.scale, 1.33, accuracy: 0.0001)
        XCTAssertTrue(uniform.usesNativeAutoScales)

        // 2. Mixed-width PDF scales narrow page proportionally to widest page
        let mixed = try XCTUnwrap(
            PDFAnnotatedCanvasView.effectivePageFitScaleFactor(
                targetPageWidth: 600,
                maxDocumentPageWidth: 1200,
                sizeToFitScaleFactor: 0.65,
                fallbackScaleFactor: 1.3
            )
        )
        XCTAssertEqual(mixed.scale, 1.30, accuracy: 0.0001)
        XCTAssertFalse(mixed.usesNativeAutoScales)

        // 3. Horizontal lock centers & clamps when page fits screen (uniform contentSize <= boundsSize)
        let visibleBounds = CGRect(x: 0, y: 0, width: 834, height: 1194)
        let uniformLockedX = try XCTUnwrap(
            PDFAnnotatedCanvasView.lockedHorizontalContentOffsetX(
                currentOffsetX: 24,
                pageRectInPDFView: CGRect(x: -16, y: 0, width: 818, height: 1060),
                visibleBounds: visibleBounds,
                contentSize: CGSize(width: 834, height: 2400),
                boundsSize: CGSize(width: 834, height: 1194),
                adjustedContentInset: .zero
            )
        )
        XCTAssertEqual(uniformLockedX, 0, accuracy: 0.001)

        // 4. Horizontal lock centers narrow page inside wider mixed-width documentView
        let mixedLockedX = try XCTUnwrap(
            PDFAnnotatedCanvasView.lockedHorizontalContentOffsetX(
                currentOffsetX: 150,
                pageRectInPDFView: CGRect(x: 58, y: 0, width: 818, height: 1060),
                visibleBounds: visibleBounds,
                contentSize: CGSize(width: 1200, height: 2400),
                boundsSize: CGSize(width: 834, height: 1194),
                adjustedContentInset: .zero
            )
        )
        XCTAssertEqual(mixedLockedX, 200, accuracy: 0.001)

        // 5. Zoomed-in page wider than viewport returns nil so user can pan horizontally
        let zoomedX = PDFAnnotatedCanvasView.lockedHorizontalContentOffsetX(
            currentOffsetX: 120,
            pageRectInPDFView: CGRect(x: -120, y: 0, width: 1400, height: 1800),
            visibleBounds: visibleBounds,
            contentSize: CGSize(width: 1400, height: 3600),
            boundsSize: CGSize(width: 834, height: 1194),
            adjustedContentInset: .zero
        )
        XCTAssertNil(zoomedX)
    }

    @MainActor
    func testPDFViewportRestoreHelpersAndAutoScaleDetection() throws {
        // 1. Auto-scale detection distinguishes native fit from pinched custom zoom
        XCTAssertTrue(
            PDFAnnotatedCanvasView.shouldPersistAutoScale(
                autoScales: true,
                scaleFactor: 1.36,
                sizeToFitScaleFactor: 1.362
            )
        )
        XCTAssertFalse(
            PDFAnnotatedCanvasView.shouldPersistAutoScale(
                autoScales: true,
                scaleFactor: 2.5,
                sizeToFitScaleFactor: 1.36
            )
        )
        XCTAssertFalse(
            PDFAnnotatedCanvasView.shouldPersistAutoScale(
                autoScales: false,
                scaleFactor: 1.36,
                sizeToFitScaleFactor: 1.36
            )
        )
        XCTAssertFalse(
            PDFAnnotatedCanvasView.shouldPersistAutoScale(
                autoScales: true,
                scaleFactor: .nan,
                sizeToFitScaleFactor: 1.36
            )
        )

        // 2. Zoom clamping
        XCTAssertEqual(PDFAnnotatedCanvasView.clampedZoomScale(0.01), 0.05, accuracy: 0.0001)
        XCTAssertEqual(PDFAnnotatedCanvasView.clampedZoomScale(35.0), 20.0, accuracy: 0.0001)
        XCTAssertEqual(PDFAnnotatedCanvasView.clampedZoomScale(2.4), 2.4, accuracy: 0.0001)

        // 3. Exact viewport offset centering & clamping
        let visibleBounds = CGRect(x: 0, y: 0, width: 800, height: 1000)
        let centered = try XCTUnwrap(
            PDFAnnotatedCanvasView.viewportContentOffset(
                currentOffset: CGPoint(x: 0, y: 2000),
                anchorInView: CGPoint(x: 600, y: 750),
                visibleBounds: visibleBounds,
                contentSize: CGSize(width: 2000, height: 5000),
                boundsSize: CGSize(width: 800, height: 1000),
                adjustedContentInset: .zero
            )
        )
        XCTAssertEqual(centered.x, 200, accuracy: 0.001)
        XCTAssertEqual(centered.y, 2250, accuracy: 0.001)

        // Clamped when desired offset exceeds scrollable bounds
        let clampedEdge = try XCTUnwrap(
            PDFAnnotatedCanvasView.viewportContentOffset(
                currentOffset: CGPoint(x: 1100, y: 3900),
                anchorInView: CGPoint(x: 900, y: 1200),
                visibleBounds: visibleBounds,
                contentSize: CGSize(width: 2000, height: 5000),
                boundsSize: CGSize(width: 800, height: 1000),
                adjustedContentInset: .zero
            )
        )
        XCTAssertEqual(clampedEdge.x, 1200, accuracy: 0.001)
        XCTAssertEqual(clampedEdge.y, 4000, accuracy: 0.001)

        // Rejects zero-size or non-finite inputs
        XCTAssertNil(
            PDFAnnotatedCanvasView.viewportContentOffset(
                currentOffset: .zero,
                anchorInView: CGPoint(x: 100, y: 100),
                visibleBounds: .zero,
                contentSize: CGSize(width: 1000, height: 1000),
                boundsSize: .zero,
                adjustedContentInset: .zero
            )
        )
    }

    @MainActor
    func testPDFSearchEngineHelpersAndRealPDFSelection() throws {
        // 1. Initial match resolution picks first match on/after current page, else wraps to 0
        XCTAssertNil(PDFSearchEngine.initialMatchIndex(pageIndices: [], currentPageIndex: 0))
        XCTAssertEqual(PDFSearchEngine.initialMatchIndex(pageIndices: [1, 4, 4, 9], currentPageIndex: 0), 0)
        XCTAssertEqual(PDFSearchEngine.initialMatchIndex(pageIndices: [1, 4, 4, 9], currentPageIndex: 4), 1)
        XCTAssertEqual(PDFSearchEngine.initialMatchIndex(pageIndices: [1, 4, 4, 9], currentPageIndex: 5), 3)
        XCTAssertEqual(PDFSearchEngine.initialMatchIndex(pageIndices: [1, 4, 4, 9], currentPageIndex: 12), 0)

        // 2. Stepping wraps cleanly forward and backward
        XCTAssertNil(PDFSearchEngine.steppedMatchIndex(current: nil, delta: 1, count: 0))
        XCTAssertEqual(PDFSearchEngine.steppedMatchIndex(current: nil, delta: 1, count: 5), 0)
        XCTAssertEqual(PDFSearchEngine.steppedMatchIndex(current: nil, delta: -1, count: 5), 4)
        XCTAssertEqual(PDFSearchEngine.steppedMatchIndex(current: 4, delta: 1, count: 5), 0)
        XCTAssertEqual(PDFSearchEngine.steppedMatchIndex(current: 0, delta: -1, count: 5), 4)
        XCTAssertEqual(PDFSearchEngine.steppedMatchIndex(current: 2, delta: -1, count: 5), 1)

        // 3. Snippet normalization collapses whitespace and truncates cleanly
        XCTAssertEqual(
            PDFSearchEngine.normalizedSnippet(from: "  Line one\n\t  line   two \r\n line three  "),
            "Line one line two line three"
        )
        let truncated = PDFSearchEngine.normalizedSnippet(from: String(repeating: "a", count: 50), maxLength: 20)
        XCTAssertEqual(truncated.count, 20)
        XCTAssertTrue(truncated.hasSuffix("…"))

        // 4. Highlighted snippet preserves text and handles repeated/case-insensitive matches
        let highlighted = PDFSearchEngine.highlightedSnippet("Cell energy and CELL cycle", query: "cell")
        XCTAssertEqual(String(highlighted.characters), "Cell energy and CELL cycle")
        let emptyHighlight = PDFSearchEngine.highlightedSnippet("Plain text", query: "   ")
        XCTAssertEqual(String(emptyHighlight.characters), "Plain text")

        // 5. Real multi-page PDF text search + contextual snippet extraction
        let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)
        let pdfData = renderer.pdfData { ctx in
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 16),
                .foregroundColor: UIColor.black
            ]
            ctx.beginPage(withBounds: pageRect, pageInfo: [:])
            NSString(string: "Chapter 1: Introduction to cellular biology.").draw(
                in: CGRect(x: 40, y: 60, width: 520, height: 100),
                withAttributes: attrs
            )
            ctx.beginPage(withBounds: pageRect, pageInfo: [:])
            NSString(string: "The mitochondria generate ATP during respiration.").draw(
                in: CGRect(x: 40, y: 60, width: 520, height: 100),
                withAttributes: attrs
            )
        }
        let doc = try XCTUnwrap(PDFDocument(data: pdfData))
        let selections = doc.findString("MITOCHONDRIA", withOptions: [.caseInsensitive, .diacriticInsensitive])
        XCTAssertEqual(selections.count, 1)
        let matchPage = try XCTUnwrap(selections[0].pages.first)
        XCTAssertEqual(doc.index(for: matchPage), 1)
        let snippet = PDFSearchEngine.snippet(for: selections[0])
        XCTAssertTrue(snippet.lowercased().contains("mitochondria"))
    }
}
