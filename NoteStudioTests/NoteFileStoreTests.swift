import PencilKit
import SwiftData
import UIKit
import XCTest
@testable import NoteStudio

final class NoteFileStoreTests: XCTestCase {
    private var tempRoot: URL!
    private var store: NoteFileStore!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("NoteFileStoreTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        store = NoteFileStore(rootURL: tempRoot)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    func testDrawingAndOverlaysRoundTrip() throws {
        let noteID = UUID()
        let pageID = UUID()

        let ink = PKInk(.pen, color: .systemBlue)
        let pts = [
            PKStrokePoint(location: CGPoint(x: 10, y: 10), timeOffset: 0, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2),
            PKStrokePoint(location: CGPoint(x: 120, y: 80), timeOffset: 0.1, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        ]
        let stroke = PKStroke(ink: ink, path: PKStrokePath(controlPoints: pts, creationDate: Date()))
        let drawing = PKDrawing(strokes: [stroke])

        try store.saveDrawing(drawing, noteID: noteID, pageID: pageID)
        let loadedDrawing = store.loadDrawing(noteID: noteID, pageID: pageID)
        XCTAssertEqual(loadedDrawing.strokes.count, 1)

        let payload = PageOverlaysPayload(
            textBoxes: [
                TextBoxOverlay(
                    frame: CodableRect(x: 20, y: 30, width: 200, height: 90),
                    text: "Hello NoteStudio",
                    listStyle: .checklist,
                    checklistItems: [ChecklistEntry(text: "Verify persistence", isChecked: true)]
                )
            ],
            stickyNotes: [
                StickyNoteOverlay(frame: CodableRect(x: 50, y: 140, width: 180, height: 150), title: "Reminder", body: "Test body")
            ],
            tapeStrips: [
                TapeStripOverlay(frame: CodableRect(x: 10, y: 300, width: 120, height: 24), colorHex: "#F59E0B", pattern: .striped, isRevealed: false)
            ]
        )
        try store.saveOverlays(payload, noteID: noteID, pageID: pageID)
        let loadedPayload = store.loadOverlays(noteID: noteID, pageID: pageID)
        XCTAssertEqual(loadedPayload, payload)
    }

    func testSimpleZipArchiveRoundTrip() throws {
        let srcDir = tempRoot.appendingPathComponent("zip_src", isDirectory: true)
        let nestedDir = srcDir.appendingPathComponent("sub/folder", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)

        let textData = Data("NoteStudio ZIP test payload repeated repeated repeated".utf8)
        let binaryData = Data((0..<256).map { UInt8($0) })
        try textData.write(to: srcDir.appendingPathComponent("hello.txt"))
        try binaryData.write(to: nestedDir.appendingPathComponent("bytes.bin"))

        let zipURL = tempRoot.appendingPathComponent("archive.zip")
        try SimpleZipArchive.createZip(fromDirectory: srcDir, to: zipURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: zipURL.path))

        let dstDir = tempRoot.appendingPathComponent("zip_dst", isDirectory: true)
        try SimpleZipArchive.extractZip(at: zipURL, to: dstDir)

        XCTAssertEqual(try Data(contentsOf: dstDir.appendingPathComponent("hello.txt")), textData)
        XCTAssertEqual(try Data(contentsOf: dstDir.appendingPathComponent("sub/folder/bytes.bin")), binaryData)
    }

    @MainActor
    func testLibraryBackupAndRestoreRoundTrip() throws {
        let schema = Schema([NoteDivider.self, SubjectFolder.self, NoteTag.self, NoteDocument.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext

        let divider = NoteDivider(name: "Semester 1", sortOrder: 0)
        let subject = SubjectFolder(name: "Physics", colorHex: "#3B6EF6", iconName: "atom", sortOrder: 0, divider: divider)
        let tag = NoteTag(name: "Exam", colorHex: "#10B981")
        let note = NoteDocument(title: "Kinematics", kind: .blank, template: .gridSmall, theme: .cream, subject: subject)
        note.tags = [tag]
        context.insert(divider)
        context.insert(subject)
        context.insert(tag)
        context.insert(note)
        try context.save()

        let pageID = note.pages[0].id
        try store.saveOverlays(
            PageOverlaysPayload(stickyNotes: [StickyNoteOverlay(frame: CodableRect(x: 10, y: 10, width: 100, height: 100), title: "F=ma", body: "Newton")]),
            noteID: note.id,
            pageID: pageID
        )

        let backupZip = tempRoot.appendingPathComponent("backup.zip")
        _ = try store.exportLibraryBackupZip(context: context, to: backupZip)

        // Restore into a fresh in-memory container & fresh store
        let restoreRoot = tempRoot.appendingPathComponent("restored_store", isDirectory: true)
        let restoreStore = NoteFileStore(rootURL: restoreRoot)
        let container2 = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let context2 = container2.mainContext

        let restoredCount = try restoreStore.restoreLibraryBackupZip(from: backupZip, context: context2)
        XCTAssertEqual(restoredCount, 1)

        let fetchedNotes = try context2.fetch(FetchDescriptor<NoteDocument>())
        XCTAssertEqual(fetchedNotes.count, 1)
        XCTAssertEqual(fetchedNotes[0].title, "Kinematics")
        XCTAssertEqual(fetchedNotes[0].subject?.name, "Physics")
        XCTAssertEqual(fetchedNotes[0].subject?.divider?.name, "Semester 1")
        XCTAssertEqual(fetchedNotes[0].tags.first?.name, "Exam")

        let restoredOverlay = restoreStore.loadOverlays(noteID: note.id, pageID: pageID)
        XCTAssertEqual(restoredOverlay.stickyNotes.first?.title, "F=ma")
    }

    func testHighlightsRoundTripAndDuplication() throws {
        let noteID = UUID()
        let page1 = UUID()
        let page2 = UUID()

        let stroke = HighlightStroke(
            points: [HighlightPoint(x: 20, y: 40), HighlightPoint(x: 240, y: 40)],
            colorHex: "#FFE600",
            width: 24,
            opacity: 0.42,
            tipStyle: .flat,
            isStraightLine: true
        )
        try store.saveHighlights([stroke], noteID: noteID, pageID: page1)

        let loaded = store.loadHighlights(noteID: noteID, pageID: page1)
        XCTAssertEqual(loaded, [stroke])

        try store.duplicatePageAssets(noteID: noteID, sourcePageID: page1, targetPageID: page2)
        let duplicated = store.loadHighlights(noteID: noteID, pageID: page2)
        XCTAssertEqual(duplicated.count, 1)
        XCTAssertNotEqual(duplicated[0].id, stroke.id)
        XCTAssertEqual(duplicated[0].points, stroke.points)

        store.deletePageAssets(noteID: noteID, pageID: page1)
        XCTAssertTrue(store.loadHighlights(noteID: noteID, pageID: page1).isEmpty)
    }

    func testCustomPenInkStrokesRoundTripDuplicationAndLegacyPKMigration() throws {
        let noteID = UUID()
        let page1 = UUID()
        let page2 = UUID()
        let legacyPage = UUID()

        let penStroke = PenStroke(
            points: [
                PenPoint(x: 24, y: 36, pressure: 0.4, altitude: 1.1, azimuth: 0.2, timestamp: 0.0),
                PenPoint(x: 180, y: 92, pressure: 0.85, altitude: 0.9, azimuth: 0.25, timestamp: 0.12)
            ],
            colorHex: "#2563EB",
            width: 4.5,
            opacity: 1.0,
            style: .fountain,
            lineStyle: .solid,
            pressureSensitivity: 0.75,
            isStraightLine: false
        )
        try store.saveInkStrokes([penStroke], noteID: noteID, pageID: page1)

        let loaded = store.loadInkStrokes(noteID: noteID, pageID: page1)
        XCTAssertEqual(loaded, [penStroke])

        try store.duplicatePageAssets(noteID: noteID, sourcePageID: page1, targetPageID: page2)
        let duplicated = store.loadInkStrokes(noteID: noteID, pageID: page2)
        XCTAssertEqual(duplicated.count, 1)
        XCTAssertNotEqual(duplicated[0].id, penStroke.id)
        XCTAssertEqual(duplicated[0].points, penStroke.points)
        XCTAssertEqual(duplicated[0].style, .fountain)

        store.deletePageAssets(noteID: noteID, pageID: page1)
        XCTAssertTrue(store.loadInkStrokes(noteID: noteID, pageID: page1).isEmpty)

        // Legacy .pkdrawing file migrates transparently into custom PenStrokes and cleans up on save
        let pkInk = PKInk(.fountainPen, color: UIColor(hex: "#DC2626"))
        let pkPts = [
            PKStrokePoint(location: CGPoint(x: 15, y: 25), timeOffset: 0, size: CGSize(width: 5, height: 5), opacity: 1, force: 1.4, azimuth: 0, altitude: 1.2),
            PKStrokePoint(location: CGPoint(x: 95, y: 75), timeOffset: 0.08, size: CGSize(width: 5, height: 5), opacity: 1, force: 1.8, azimuth: 0, altitude: 1.2)
        ]
        let legacyDrawing = PKDrawing(strokes: [PKStroke(ink: pkInk, path: PKStrokePath(controlPoints: pkPts, creationDate: Date()))])
        try store.saveDrawing(legacyDrawing, noteID: noteID, pageID: legacyPage)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.drawingURL(noteID: noteID, pageID: legacyPage).path))

        let migrated = store.loadInkStrokes(noteID: noteID, pageID: legacyPage)
        XCTAssertEqual(migrated.count, 1)
        XCTAssertEqual(migrated[0].style, .fountain)
        XCTAssertEqual(migrated[0].colorHex, "#DC2626")
        XCTAssertEqual(migrated[0].points.count, 2)

        try store.saveInkStrokes(migrated, noteID: noteID, pageID: legacyPage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.drawingURL(noteID: noteID, pageID: legacyPage).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.inkURL(noteID: noteID, pageID: legacyPage).path))
    }

    func testBookmarksRoundTripToggleAndPageDeleteCleanup() throws {
        let noteID = UUID()
        let page1 = UUID()
        let page2 = UUID()

        let toggledOn = try store.toggleBookmark(noteID: noteID, pageID: page1, defaultTitle: "Page 1")
        XCTAssertEqual(toggledOn.count, 1)
        XCTAssertEqual(toggledOn[0].title, "Page 1")

        var custom = PageBookmark(pageID: page2, title: "Chapter 2", colorHex: "#EF4444")
        try store.upsertBookmark(custom, noteID: noteID)
        custom.title = "Chapter 2 (Key)"
        let updated = try store.upsertBookmark(custom, noteID: noteID)
        XCTAssertEqual(updated.count, 2)
        XCTAssertEqual(store.loadBookmarks(for: noteID).first(where: { $0.id == custom.id })?.title, "Chapter 2 (Key)")

        let toggledOff = try store.toggleBookmark(noteID: noteID, pageID: page1, defaultTitle: "Page 1")
        XCTAssertEqual(toggledOff.count, 1)

        store.deletePageAssets(noteID: noteID, pageID: page2)
        XCTAssertTrue(store.loadBookmarks(for: noteID).isEmpty)
    }

    func testNoteDocumentPagesCacheCoherenceAndThumbnailCache() throws {
        let p1 = PageMeta(id: UUID(), rotation: 0)
        let p2 = PageMeta(id: UUID(), rotation: 90)
        let note = NoteDocument(title: "Big PDF", kind: .pdf, pages: [p1, p2])
        XCTAssertEqual(note.pages.count, 2)
        XCTAssertEqual(note.pages[1].rotation, 90)

        let p3 = PageMeta(id: UUID(), rotation: 180)
        note.pages = [p1, p2, p3]
        XCTAssertEqual(note.pages.count, 3)
        XCTAssertEqual(note.pages[2].id, p3.id)

        // Direct JSON mutation invalidates the transient cache cleanly
        let encodedP1 = try JSONEncoder().encode([p1])
        note.pagesJSON = String(data: encodedP1, encoding: .utf8) ?? "[]"
        XCTAssertEqual(note.pages.count, 1)
        XCTAssertEqual(note.pages[0].id, p1.id)

        // Store thumbnail cache round-trip and cleanup
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24))
        let img = renderer.image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        }
        try store.saveThumbnail(img, noteID: note.id)
        XCTAssertNotNil(store.loadThumbnail(noteID: note.id))
        store.deleteNoteBundle(noteID: note.id)
        XCTAssertNil(store.loadThumbnail(noteID: note.id))
    }

    @MainActor
    func testAssignNoteToSubjectPersistence() throws {
        let schema = Schema([NoteDivider.self, SubjectFolder.self, NoteTag.self, NoteDocument.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext

        let subjectA = SubjectFolder(name: "Obstetrics", colorHex: "#3B6EF6", iconName: "book.closed.fill", sortOrder: 0)
        let subjectB = SubjectFolder(name: "Gynecology", colorHex: "#10B981", iconName: "folder.fill", sortOrder: 1)
        let note = NoteDocument(title: "Clinical Guide", kind: .pdf)
        context.insert(subjectA)
        context.insert(subjectB)
        context.insert(note)
        try context.save()

        XCTAssertNil(note.subject)

        note.subject = subjectA
        try context.save()
        XCTAssertEqual(note.subject?.id, subjectA.id)
        XCTAssertTrue(subjectA.notes.contains { $0.id == note.id })

        note.subject = subjectB
        try context.save()
        XCTAssertEqual(note.subject?.id, subjectB.id)
        XCTAssertFalse(subjectA.notes.contains { $0.id == note.id })
        XCTAssertTrue(subjectB.notes.contains { $0.id == note.id })

        note.subject = nil
        try context.save()
        XCTAssertNil(note.subject)
    }

    func testLastOpenedPagePersistenceReorderClampAndCleanup() throws {
        let p0 = PageMeta(id: UUID())
        let p1 = PageMeta(id: UUID())
        let p2 = PageMeta(id: UUID())
        let noteA = NoteDocument(title: "Note A", kind: .pdf, pages: [p0, p1, p2])

        let b0 = PageMeta(id: UUID())
        let b1 = PageMeta(id: UUID())
        let noteB = NoteDocument(title: "Note B", kind: .blank, pages: [b0, b1])

        // Fresh notes default to Page 1 (index 0)
        XCTAssertEqual(store.loadLastPageIndex(for: noteA), 0)
        XCTAssertEqual(store.loadLastPageIndex(for: noteB), 0)

        // Open Note A -> go to page 2 -> close -> open Note B -> go to page 1 -> close -> reopen Note A
        store.saveLastPageIndex(2, pageID: p2.id, for: noteA.id)
        store.saveLastPageIndex(1, pageID: b1.id, for: noteB.id)

        let diskStore = NoteFileStore(rootURL: tempRoot)
        XCTAssertEqual(diskStore.loadLastPageIndex(for: noteA), 2)
        XCTAssertEqual(diskStore.loadLastPageIndex(for: noteB), 1)

        // Reordering pages in Note A keeps tracking p2 by pageID
        noteA.pages = [p2, p0, p1]
        XCTAssertEqual(diskStore.loadLastPageIndex(for: noteA), 0)

        // Deleting the tracked page falls back cleanly to clamped index
        let p3 = PageMeta(id: UUID())
        let noteC = NoteDocument(title: "Note C", kind: .blank, pages: [p0, p3])
        store.saveLastPageIndex(5, pageID: UUID(), for: noteC.id)
        XCTAssertEqual(diskStore.loadLastPageIndex(for: noteC), 1)

        // Duplicating bundle resets view state for the copy
        let copyID = UUID()
        try store.duplicateNoteBundle(from: noteA.id, to: copyID)
        let copyNote = NoteDocument(id: copyID, title: "Copy", kind: .pdf, pages: [p2, p0, p1])
        XCTAssertEqual(diskStore.loadLastPageIndex(for: copyNote), 0)

        // Deleting note bundle clears saved view state
        store.deleteNoteBundle(noteID: noteA.id)
        XCTAssertNil(store.loadViewState(for: noteA.id))
    }

    func testWorkspaceSessionPersistenceAndRestoreOnLaunch() {
        let id1 = UUID()
        let id2 = UUID()
        let id3 = UUID()

        let ws = WorkspaceState(sessionStore: store)
        ws.openMultipleNotes([id1, id2, id3])
        ws.selectTab(id2)
        ws.splitRatio = 0.42
        ws.persistSession()

        // Fresh launch with all notes present restores exact open notes & split state
        let freshStore = NoteFileStore(rootURL: tempRoot)
        let restored = WorkspaceState(sessionStore: freshStore)
        let didRestore = restored.restoreLastSession(validNoteIDs: [id1, id2, id3])
        XCTAssertTrue(didRestore)
        XCTAssertTrue(restored.isPresented)
        XCTAssertEqual(restored.openNoteIDs, [id1, id2, id3])
        XCTAssertEqual(restored.primaryNoteID, id1)
        XCTAssertEqual(restored.secondaryNoteID, id2)
        XCTAssertEqual(restored.focusedPane, .secondary)
        XCTAssertEqual(restored.splitRatio, 0.42, accuracy: 0.001)

        // Deleted/trashed notes are filtered out on restore
        let filteredRestore = WorkspaceState(sessionStore: freshStore)
        XCTAssertTrue(filteredRestore.restoreLastSession(validNoteIDs: [id3]))
        XCTAssertEqual(filteredRestore.openNoteIDs, [id3])
        XCTAssertEqual(filteredRestore.primaryNoteID, id3)
        XCTAssertNil(filteredRestore.secondaryNoteID)

        // Explicit close all tabs persists empty state -> relaunch stays in library
        restored.closeTab(id1)
        restored.closeTab(id2)
        restored.closeTab(id3)
        let emptyRestore = WorkspaceState(sessionStore: freshStore)
        XCTAssertFalse(emptyRestore.restoreLastSession(validNoteIDs: [id1, id2, id3]))
        XCTAssertFalse(emptyRestore.isPresented)

        // Upgrade with no saved workspace_session.json falls back to most recently opened note
        freshStore.clearWorkspaceSession()
        let fallbackRestore = WorkspaceState(sessionStore: freshStore)
        XCTAssertTrue(fallbackRestore.restoreLastSession(validNoteIDs: [id1, id2], fallbackMostRecentNoteID: id2))
        XCTAssertEqual(fallbackRestore.primaryNoteID, id2)
        XCTAssertTrue(fallbackRestore.isPresented)
    }

    func testNoteViewStateZoomViewportRoundTripAndLegacyDecode() throws {
        let noteID = UUID()
        let page1 = UUID()
        let page2 = UUID()

        let saved = NoteViewState(
            lastPageIndex: 1,
            lastPageID: page2,
            zoomScale: 2.35,
            usesAutoScale: false,
            viewportAnchorX: 412.5,
            viewportAnchorY: 288.25
        )
        store.saveViewState(saved, for: noteID)

        let freshStore = NoteFileStore(rootURL: tempRoot)
        let loaded = try XCTUnwrap(freshStore.loadViewState(for: noteID))
        XCTAssertEqual(loaded, saved)

        // Updating page index on the same page preserves zoom and viewport anchor
        freshStore.saveLastPageIndex(1, pageID: page2, for: noteID)
        let samePage = try XCTUnwrap(freshStore.loadViewState(for: noteID))
        XCTAssertEqual(samePage.zoomScale, 2.35)
        XCTAssertEqual(samePage.usesAutoScale, false)
        XCTAssertEqual(samePage.viewportAnchorX, 412.5)
        XCTAssertEqual(samePage.viewportAnchorY, 288.25)

        // Navigating to a different page keeps zoom scale while clearing stale page anchor
        freshStore.saveLastPageIndex(0, pageID: page1, for: noteID)
        let movedPage = try XCTUnwrap(freshStore.loadViewState(for: noteID))
        XCTAssertEqual(movedPage.lastPageIndex, 0)
        XCTAssertEqual(movedPage.lastPageID, page1)
        XCTAssertEqual(movedPage.zoomScale, 2.35)
        XCTAssertEqual(movedPage.usesAutoScale, false)
        XCTAssertNil(movedPage.viewportAnchorX)
        XCTAssertNil(movedPage.viewportAnchorY)

        // saveZoomScale updates zoom while retaining page tracking
        freshStore.saveZoomScale(1.6, for: noteID, pageIndex: 0, pageID: page1)
        let updatedZoom = try XCTUnwrap(NoteFileStore(rootURL: tempRoot).loadViewState(for: noteID))
        XCTAssertEqual(updatedZoom.zoomScale, 1.6)
        XCTAssertEqual(updatedZoom.lastPageID, page1)

        // Legacy view_state.json (without zoom/anchor fields) decodes cleanly
        let legacyNoteID = UUID()
        try store.ensureNoteDirectories(for: legacyNoteID)
        let legacyJSON = """
        {
          "lastPageID": "\(page1.uuidString)",
          "lastPageIndex": 2
        }
        """
        try Data(legacyJSON.utf8).write(to: store.viewStateURL(for: legacyNoteID))
        let legacyLoaded = try XCTUnwrap(NoteFileStore(rootURL: tempRoot).loadViewState(for: legacyNoteID))
        XCTAssertEqual(legacyLoaded.lastPageIndex, 2)
        XCTAssertEqual(legacyLoaded.lastPageID, page1)
        XCTAssertNil(legacyLoaded.zoomScale)
        XCTAssertNil(legacyLoaded.usesAutoScale)
        XCTAssertNil(legacyLoaded.viewportAnchorX)
        XCTAssertNil(legacyLoaded.viewportAnchorY)
    }

    func testStickyNoteCollapsedRoundTripAndLegacyDecode() throws {
        let noteID = UUID()
        let pageID = UUID()
        let pen = PenStroke(
            points: [PenPoint(x: 10, y: 12), PenPoint(x: 80, y: 24)],
            colorHex: "#111827",
            width: 3.0,
            style: .pen
        )
        let hl = HighlightStroke(
            points: [HighlightPoint(x: 10, y: 30), HighlightPoint(x: 90, y: 30)],
            colorHex: "#FFE600",
            width: 14,
            opacity: 0.4
        )
        let img = ImageOverlay(frame: CodableRect(x: 12, y: 12, width: 120, height: 90), mediaFileName: "clip.png")
        let collapsed = StickyNoteOverlay(
            frame: CodableRect(x: 42, y: 88, width: 240, height: 200),
            title: "Key Idea",
            body: "Keep it simple",
            colorHex: "#C7F9CC",
            isLined: false,
            isCollapsed: true,
            collapsedIconSize: 42,
            inkStrokes: [pen],
            highlightStrokes: [hl],
            images: [img]
        )

        try store.saveOverlays(PageOverlaysPayload(stickyNotes: [collapsed]), noteID: noteID, pageID: pageID)
        let loaded = store.loadOverlays(noteID: noteID, pageID: pageID)
        XCTAssertEqual(loaded.stickyNotes.count, 1)
        XCTAssertEqual(loaded.stickyNotes[0], collapsed)
        XCTAssertTrue(loaded.stickyNotes[0].isCollapsed)
        XCTAssertEqual(loaded.stickyNotes[0].collapsedIconSize, 42, accuracy: 0.01)
        XCTAssertEqual(loaded.stickyNotes[0].inkStrokes.count, 1)
        XCTAssertEqual(loaded.stickyNotes[0].highlightStrokes.count, 1)
        XCTAssertEqual(loaded.stickyNotes[0].images.count, 1)

        // Older saved sticky notes without isCollapsed, collapsedIconSize, ink, or images default cleanly
        let legacyJSON = """
        {
          "stickyNotes": [
            {
              "id": "\(UUID().uuidString)",
              "frame": { "x": 16, "y": 24, "width": 200, "height": 150 },
              "title": "Legacy Sticky",
              "body": "Still loads",
              "colorHex": "#FFF3A8",
              "isLined": true
            }
          ]
        }
        """
        let decoded = try JSONDecoder().decode(PageOverlaysPayload.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.stickyNotes.count, 1)
        XCTAssertEqual(decoded.stickyNotes[0].title, "Legacy Sticky")
        XCTAssertFalse(decoded.stickyNotes[0].isCollapsed)
        XCTAssertEqual(decoded.stickyNotes[0].collapsedIconSize, StickyNoteOverlay.defaultCollapsedIconSize, accuracy: 0.01)
        XCTAssertTrue(decoded.stickyNotes[0].inkStrokes.isEmpty)
        XCTAssertTrue(decoded.stickyNotes[0].highlightStrokes.isEmpty)
        XCTAssertTrue(decoded.stickyNotes[0].images.isEmpty)
    }
}
