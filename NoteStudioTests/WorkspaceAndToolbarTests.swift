import PDFKit
import PencilKit
import UIKit
import XCTest
@testable import NoteStudio

final class WorkspaceAndToolbarTests: XCTestCase {
    func testEraserAutoReturnsToPreviousPen() {
        let session = EditorSessionController()
        session.selectCanvasTool(.pen)
        session.selectCanvasTool(.eraser)
        XCTAssertEqual(session.activeCanvasTool, .eraser)
        XCTAssertTrue(session.currentPKTool is PKEraserTool)

        session.handleDidEndUsingTool(autoDeselectEraser: true)
        XCTAssertEqual(session.activeCanvasTool, .pen)
        XCTAssertTrue(session.currentPKTool is PKInkingTool)
    }

    func testEraserAutoReturnsToHighlighter() {
        let session = EditorSessionController()
        session.selectCanvasTool(.highlighter)
        session.selectCanvasTool(.eraser)
        session.handleDidEndUsingTool(autoDeselectEraser: true)
        XCTAssertEqual(session.activeCanvasTool, .highlighter)
    }

    func testEraserAutoReturnsToLasso() {
        let session = EditorSessionController()
        session.selectCanvasTool(.lasso)
        session.selectCanvasTool(.eraser)
        session.handleDidEndUsingTool(autoDeselectEraser: true)
        XCTAssertEqual(session.activeCanvasTool, .lasso)
        XCTAssertTrue(session.currentPKTool is PKLassoTool)
    }

    func testEraserStaysActiveWhenAutoReturnDisabled() {
        let session = EditorSessionController()
        session.selectCanvasTool(.pen)
        session.selectCanvasTool(.eraser)
        session.handleDidEndUsingTool(autoDeselectEraser: false)
        XCTAssertEqual(session.activeCanvasTool, .eraser)
        XCTAssertTrue(session.currentPKTool is PKEraserTool)
    }

    func testPencilDoubleTapTogglesBetweenEraserAndPreviousTool() {
        let session = EditorSessionController()
        session.selectCanvasTool(.highlighter)
        session.toggleEraserFromPencilDoubleTap()
        XCTAssertEqual(session.activeCanvasTool, .eraser)
        session.toggleEraserFromPencilDoubleTap()
        XCTAssertEqual(session.activeCanvasTool, .highlighter)
    }

    func testOpenMultiplePDFsOpensTabsAndSplitView() {
        let workspace = WorkspaceState()
        let id1 = UUID()
        let id2 = UUID()
        let id3 = UUID()

        workspace.openMultipleNotes([id1, id2, id3])
        XCTAssertTrue(workspace.isPresented)
        XCTAssertEqual(workspace.openNoteIDs, [id1, id2, id3])
        XCTAssertEqual(workspace.primaryNoteID, id1)
        XCTAssertEqual(workspace.secondaryNoteID, id2)
        XCTAssertTrue(workspace.isSplitActive)

        workspace.selectTab(id3)
        XCTAssertEqual(workspace.primaryNoteID, id3)

        workspace.closeSplit()
        XCTAssertFalse(workspace.isSplitActive)
        XCTAssertNil(workspace.secondaryNoteID)

        workspace.closeTab(id3)
        workspace.closeTab(id2)
        workspace.closeTab(id1)
        XCTAssertTrue(workspace.openNoteIDs.isEmpty)
        XCTAssertFalse(workspace.isPresented)
    }

    func testLassoModeLaserPointerAndHighlighterConfig() {
        let session = EditorSessionController()
        session.selectCanvasTool(.lasso)
        session.lassoMode = .box
        XCTAssertEqual(session.activeCanvasTool, .lasso)
        XCTAssertEqual(session.lassoMode, .box)

        session.lassoMode = .freeform
        XCTAssertTrue(session.currentPKTool is PKLassoTool)

        session.selectCanvasTool(.laser)
        session.laserStyle = .trail
        XCTAssertEqual(session.activeCanvasTool, .laser)
        XCTAssertEqual(session.laserStyle, .trail)
        session.laserStyle = .hold
        XCTAssertEqual(session.laserStyle, .hold)
        session.laserStyle = .dot
        XCTAssertEqual(session.laserStyle, .dot)
        session.laserSize = 18.0
        XCTAssertEqual(session.laserSize, 18.0)

        session.selectCanvasTool(.highlighter)
        session.highlighterTipStyle = .flat
        session.highlighterStraightLineMode = true
        XCTAssertEqual(session.highlighterTipStyle, .flat)
        XCTAssertTrue(session.highlighterStraightLineMode)
    }

    func testFloatingToolbarLayoutEngineSnapAndClamping() {
        let container = CGSize(width: 1024, height: 768)

        let topDrop = FloatingToolbarLayoutEngine.resolveDrop(center: CGPoint(x: 512, y: 30), containerSize: container)
        XCTAssertEqual(topDrop.dock, .top)

        let bottomDrop = FloatingToolbarLayoutEngine.resolveDrop(center: CGPoint(x: 512, y: 740), containerSize: container)
        XCTAssertEqual(bottomDrop.dock, .bottom)

        let leftDrop = FloatingToolbarLayoutEngine.resolveDrop(center: CGPoint(x: 32, y: 384), containerSize: container)
        XCTAssertEqual(leftDrop.dock, .left)

        let rightDrop = FloatingToolbarLayoutEngine.resolveDrop(center: CGPoint(x: 990, y: 384), containerSize: container)
        XCTAssertEqual(rightDrop.dock, .right)

        let centerDrop = FloatingToolbarLayoutEngine.resolveDrop(center: CGPoint(x: 512, y: 384), containerSize: container)
        XCTAssertEqual(centerDrop.dock, .floating)

        let clamped = FloatingToolbarLayoutEngine.clampedCenter(
            for: .floating,
            normalizedPoint: CGPoint(x: 0.99, y: 0.99),
            toolbarSize: CGSize(width: 400, height: 50),
            containerSize: container
        )
        XCTAssertLessThanOrEqual(clamped.x, container.width - 214)
        XCTAssertLessThanOrEqual(clamped.y, container.height - 39)

        let topCentered = FloatingToolbarLayoutEngine.clampedCenter(
            for: .top,
            normalizedPoint: CGPoint(x: 0.2, y: 0.1),
            toolbarSize: CGSize(width: 396, height: 78),
            containerSize: container
        )
        XCTAssertEqual(topCentered.x, container.width * 0.5, accuracy: 0.01)

        let bottomCentered = FloatingToolbarLayoutEngine.clampedCenter(
            for: .bottom,
            normalizedPoint: CGPoint(x: 0.8, y: 0.9),
            toolbarSize: CGSize(width: 396, height: 78),
            containerSize: container
        )
        XCTAssertEqual(bottomCentered.x, container.width * 0.5, accuracy: 0.01)

        let leftCentered = FloatingToolbarLayoutEngine.clampedCenter(
            for: .left,
            normalizedPoint: CGPoint(x: 0.1, y: 0.2),
            toolbarSize: CGSize(width: 78, height: 396),
            containerSize: container
        )
        XCTAssertEqual(leftCentered.y, container.height * 0.5, accuracy: 0.01)

        let rightCentered = FloatingToolbarLayoutEngine.clampedCenter(
            for: .right,
            normalizedPoint: CGPoint(x: 0.9, y: 0.8),
            toolbarSize: CGSize(width: 78, height: 396),
            containerSize: container
        )
        XCTAssertEqual(rightCentered.y, container.height * 0.5, accuracy: 0.01)
    }

    func testEraserSizeConfiguresPKEraserToolWidth() {
        let session = EditorSessionController()
        session.selectCanvasTool(.eraser)

        session.eraserStyle = .vector
        session.eraserWidth = 34.0
        if let eraser = session.currentPKTool as? PKEraserTool {
            XCTAssertEqual(eraser.eraserType, .vector)
            XCTAssertEqual(session.eraserWidth, 34.0, accuracy: 0.1)
        } else {
            XCTFail("Expected PKEraserTool for vector eraser")
        }

        session.eraserStyle = .bitmap
        session.eraserWidth = 48.0
        if let eraser = session.currentPKTool as? PKEraserTool {
            XCTAssertEqual(eraser.eraserType, .fixedWidthBitmap)
            XCTAssertEqual(eraser.width, 48.0, accuracy: 0.1)
        } else {
            XCTFail("Expected PKEraserTool for bitmap eraser")
        }
    }

    func testBoxLassoSelectionEngineSelectTranslateScaleRecolorDuplicateDelete() {
        let ink = PKInk(.pen, color: .black)
        let pts = [
            PKStrokePoint(location: CGPoint(x: 50, y: 50), timeOffset: 0, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2),
            PKStrokePoint(location: CGPoint(x: 110, y: 110), timeOffset: 0.1, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        ]
        let stroke = PKStroke(ink: ink, path: PKStrokePath(controlPoints: pts, creationDate: Date()))
        let drawing = PKDrawing(strokes: [stroke])

        let highlight = HighlightStroke(
            points: [HighlightPoint(x: 60, y: 80), HighlightPoint(x: 120, y: 80)],
            colorHex: "#FFE600",
            width: 20,
            opacity: 0.42
        )

        let marquee = CGRect(x: 40, y: 40, width: 100, height: 100)
        let inkSel = BoxLassoSelectionEngine.selectInkStrokeIndices(in: drawing, marqueeRect: marquee)
        let hlSel = BoxLassoSelectionEngine.selectHighlightIndices(in: [highlight], marqueeRect: marquee)
        XCTAssertEqual(inkSel, IndexSet(integer: 0))
        XCTAssertEqual(hlSel, IndexSet(integer: 0))

        let translated = BoxLassoSelectionEngine.translateSelection(
            drawing: drawing,
            inkIndices: inkSel,
            highlights: [highlight],
            highlightIndices: hlSel,
            delta: CGSize(width: 30, height: 20)
        )
        XCTAssertEqual(translated.1[0].points[0].x, 90, accuracy: 0.01)
        XCTAssertEqual(translated.1[0].points[0].y, 100, accuracy: 0.01)

        let recolored = BoxLassoSelectionEngine.recolorSelection(
            drawing: translated.0,
            inkIndices: inkSel,
            highlights: translated.1,
            highlightIndices: hlSel,
            colorHex: "#2563EB"
        )
        XCTAssertEqual(recolored.1[0].colorHex, "#2563EB")

        let duplicated = BoxLassoSelectionEngine.duplicateSelection(
            drawing: recolored.0,
            inkIndices: inkSel,
            highlights: recolored.1,
            highlightIndices: hlSel
        )
        XCTAssertEqual(duplicated.drawing.strokes.count, 2)
        XCTAssertEqual(duplicated.highlights.count, 2)

        let deleted = BoxLassoSelectionEngine.deleteSelection(
            drawing: duplicated.drawing,
            inkIndices: duplicated.newInkIndices,
            highlights: duplicated.highlights,
            highlightIndices: duplicated.newHighlightIndices
        )
        XCTAssertEqual(deleted.0.strokes.count, 1)
        XCTAssertEqual(deleted.1.count, 1)
    }

    func testUIColorHexStringAndCustomColorHistory() {
        XCTAssertEqual(UIColor(hex: "#2563EB").hexString, "#2563EB")
        XCTAssertEqual(UIColor.black.hexString, "#000000")
        XCTAssertEqual(UIColor.white.hexString, "#FFFFFF")

        let outOfRange = UIColor(red: 1.4, green: -0.2, blue: 0.5, alpha: 1.0)
        XCTAssertEqual(outOfRange.hexString, "#FF0080")

        let session = EditorSessionController()
        let palette = ["#111111", "#222222", "#333333", "#444444", "#555555", "#666666", "#777777"]
        for hex in palette {
            session.recordCustomColor(hex)
        }
        XCTAssertEqual(session.customColors.count, 6)
        XCTAssertEqual(session.customColors.first, "#777777")

        session.recordCustomColor("#222222")
        XCTAssertEqual(session.customColors.first, "#222222")
        XCTAssertEqual(session.customColors.count, 6)
    }

    func testToolbarContextRowExpandedPersistence() {
        let settings = AppSettings.shared
        let initial = settings.toolbarContextRowExpanded
        defer { settings.toolbarContextRowExpanded = initial }

        settings.toolbarContextRowExpanded = false
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "settings.toolbarContextRowExpanded"))

        settings.toolbarContextRowExpanded = true
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "settings.toolbarContextRowExpanded"))
    }

    func testKeepScreenAwakePersistence() {
        let settings = AppSettings.shared
        let initial = settings.keepScreenAwake
        defer { settings.keepScreenAwake = initial }

        settings.keepScreenAwake = true
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "settings.keepScreenAwake"))

        settings.keepScreenAwake = false
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "settings.keepScreenAwake"))
    }

    func testFloatingToolbarFreePositionAllowsAnyCornerAndEdge() {
        let container = CGSize(width: 1024, height: 768)
        let toolbarSize = CGSize(width: 396, height: 78)

        // Slightly top-left
        let topLeftNorm = FloatingToolbarLayoutEngine.resolveFreePosition(
            center: CGPoint(x: 240, y: 60),
            toolbarSize: toolbarSize,
            containerSize: container
        )
        XCTAssertEqual(topLeftNorm.x * container.width, 240, accuracy: 1.0)
        XCTAssertEqual(topLeftNorm.y * container.height, 60, accuracy: 1.0)

        // Slightly right-side near edge (clamped smoothly to inset without center snap)
        let rightSideNorm = FloatingToolbarLayoutEngine.resolveFreePosition(
            center: CGPoint(x: 990, y: 310),
            toolbarSize: toolbarSize,
            containerSize: container
        )
        let clampedRight = FloatingToolbarLayoutEngine.clampedCenter(
            for: .floating,
            normalizedPoint: rightSideNorm,
            toolbarSize: toolbarSize,
            containerSize: container,
            inset: 6
        )
        XCTAssertEqual(clampedRight.x, container.width - 6 - toolbarSize.width * 0.5, accuracy: 1.0)
        XCTAssertEqual(clampedRight.y, 310, accuracy: 1.0)
    }

    func testStudioThemeResolvesDistinctDarkAndLightTokens() {
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
        let lightTraits = UITraitCollection(userInterfaceStyle: .light)

        XCTAssertEqual(StudioTheme.uiCanvas.resolvedColor(with: darkTraits).hexString, "#0E1116")
        XCTAssertEqual(StudioTheme.uiCanvas.resolvedColor(with: lightTraits).hexString, "#E6EBF2")
        XCTAssertEqual(StudioTheme.uiSurfaceElevated.resolvedColor(with: darkTraits).hexString, "#1C222E")
        XCTAssertEqual(StudioTheme.uiSurfaceElevated.resolvedColor(with: lightTraits).hexString, "#FFFFFF")
        XCTAssertEqual(StudioTheme.uiAccent.resolvedColor(with: darkTraits).hexString, "#2DD4BF")
        XCTAssertEqual(StudioTheme.uiAccent.resolvedColor(with: lightTraits).hexString, "#0D9488")
    }

    func testHideStatusBarPersistence() {
        let settings = AppSettings.shared
        let initial = settings.hideStatusBar
        defer { settings.hideStatusBar = initial }

        settings.hideStatusBar = true
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "settings.hideStatusBar"))

        settings.hideStatusBar = false
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "settings.hideStatusBar"))
    }

    func testTopDockedToolbarAlignsWithTopInset() {
        let container = CGSize(width: 1024, height: 768)
        let toolbarSize = CGSize(width: 396, height: 42)

        let singlePaneCenter = FloatingToolbarLayoutEngine.clampedCenter(
            for: .top,
            normalizedPoint: CGPoint(x: 0.5, y: 0.5),
            toolbarSize: toolbarSize,
            containerSize: container,
            inset: 6,
            topInset: 6
        )
        XCTAssertEqual(singlePaneCenter.y - toolbarSize.height * 0.5, 6.0, accuracy: 0.01)

        let splitPaneCenter = FloatingToolbarLayoutEngine.clampedCenter(
            for: .top,
            normalizedPoint: CGPoint(x: 0.5, y: 0.5),
            toolbarSize: toolbarSize,
            containerSize: container,
            inset: 6,
            topInset: 34
        )
        XCTAssertEqual(splitPaneCenter.y - toolbarSize.height * 0.5, 34.0, accuracy: 0.01)
    }

    @MainActor
    func testLaserPointerAcceptsApplePencilOnly() {
        XCTAssertTrue(LaserPointerOverlayView.acceptsTouchType(.pencil))
        XCTAssertFalse(LaserPointerOverlayView.acceptsTouchType(.direct))
        XCTAssertFalse(LaserPointerOverlayView.acceptsTouchType(.indirect))
        XCTAssertFalse(LaserPointerOverlayView.acceptsTouchType(.indirectPointer))
    }

    @MainActor
    func testPalmRejectionAllowsThumbsAndRejectsPalms() {
        let settings = AppSettings.shared
        let initial = settings.palmRejectionSensitivity
        defer { settings.palmRejectionSensitivity = initial }

        settings.palmRejectionSensitivity = .high
        XCTAssertEqual(UserDefaults.standard.string(forKey: "settings.palmRejectionSensitivity"), PalmRejectionSensitivity.high.rawValue)

        settings.palmRejectionSensitivity = .medium
        XCTAssertEqual(UserDefaults.standard.string(forKey: "settings.palmRejectionSensitivity"), PalmRejectionSensitivity.medium.rawValue)

        let tracker = StylusActivityTracker.shared
        tracker.resetForTesting()
        defer { tracker.resetForTesting() }

        let source = NSObject()
        XCTAssertFalse(tracker.isStylusWriting(now: 10.0))
        tracker.beginStylusTouch(source: source, now: 10.0)
        XCTAssertTrue(tracker.isStylusWriting(now: 10.05))
        tracker.endStylusTouch(source: source, now: 10.10)
        XCTAssertTrue(tracker.isStylusWriting(now: 10.25))
        XCTAssertFalse(tracker.isStylusWriting(now: 10.50))

        // Active Apple Pencil writing rejects simultaneous palm touch
        XCTAssertEqual(
            PalmTouchClassifier.evaluateDirectTouch(
                sensitivity: .medium,
                location: CGPoint(x: 400, y: 500),
                startLocation: CGPoint(x: 400, y: 500),
                majorRadius: 10,
                isStylusWriting: true
            ),
            .reject
        )

        // Broad palm contact rejects anywhere on screen
        XCTAssertEqual(
            PalmTouchClassifier.evaluateDirectTouch(
                sensitivity: .medium,
                location: CGPoint(x: 400, y: 500),
                startLocation: CGPoint(x: 400, y: 500),
                majorRadius: 38,
                isStylusWriting: false
            ),
            .reject
        )

        // Thumb touches (even near screen edges) are allowed, not rejected
        XCTAssertEqual(
            PalmTouchClassifier.evaluateDirectTouch(
                sensitivity: .medium,
                location: CGPoint(x: 12, y: 512),
                startLocation: CGPoint(x: 12, y: 500),
                majorRadius: 18,
                isStylusWriting: false
            ),
            .allow
        )

        // Normal 1-finger vertical scroll is allowed
        XCTAssertEqual(
            PalmTouchClassifier.evaluateDirectTouch(
                sensitivity: .medium,
                location: CGPoint(x: 400, y: 516),
                startLocation: CGPoint(x: 400, y: 500),
                majorRadius: 11,
                isStylusWriting: false
            ),
            .allow
        )

        // Off sensitivity allows everything
        XCTAssertEqual(
            PalmTouchClassifier.evaluateDirectTouch(
                sensitivity: .off,
                location: CGPoint(x: 400, y: 500),
                startLocation: CGPoint(x: 400, y: 500),
                majorRadius: 45,
                isStylusWriting: true
            ),
            .allow
        )
    }

    func testToolbarScalePersistenceAndClamping() {
        let settings = AppSettings.shared
        let initial = settings.toolbarScale
        defer { settings.toolbarScale = initial }

        settings.toolbarScale = 1.4
        XCTAssertEqual(UserDefaults.standard.double(forKey: "settings.toolbarScale"), 1.4, accuracy: 0.0001)

        XCTAssertEqual(AppSettings.clampedToolbarScale(0.5), 0.8, accuracy: 0.0001)
        XCTAssertEqual(AppSettings.clampedToolbarScale(2.0), 1.6, accuracy: 0.0001)
        XCTAssertEqual(AppSettings.clampedToolbarScale(1.2), 1.2, accuracy: 0.0001)
        XCTAssertEqual(AppSettings.clampedToolbarScale(.nan), AppSettings.defaultToolbarScale, accuracy: 0.0001)
        XCTAssertGreaterThan(AppSettings.defaultToolbarScale, 1.0)
    }

    func testToolSettingsPersistAcrossAppRestart() throws {
        let suiteName = "NoteStudioTests.ToolPersist.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings1 = AppSettings(defaults: defaults)
        let session1 = EditorSessionController(settings: settings1)
        session1.penStyle = .fountain
        session1.penColorHex = "#2563EB"
        session1.penWidth = 6.5
        session1.highlighterColorHex = "#5EEB87"
        session1.highlighterWidth = 28.0
        session1.highlighterOpacity = 0.55
        session1.eraserStyle = .bitmap
        session1.lassoIncludeInk = false
        session1.lassoIncludeHighlights = true
        session1.laserColorHex = "#0EA5E9"
        session1.tapeColorHex = "#10B981"
        session1.tapePattern = .dotted
        session1.selectCanvasTool(.highlighter)
        session1.selectCanvasTool(.pen)

        // Simulate app restart with fresh AppSettings and EditorSessionController reading same UserDefaults
        let settings2 = AppSettings(defaults: defaults)
        let session2 = EditorSessionController(settings: settings2)

        XCTAssertEqual(session2.activeCanvasTool, .pen)
        XCTAssertEqual(session2.previousNonEraserTool, .pen)
        XCTAssertEqual(session2.toolMode, .draw)
        XCTAssertEqual(session2.penStyle, .fountain)
        XCTAssertEqual(session2.penColorHex, "#2563EB")
        XCTAssertEqual(session2.penWidth, 6.5, accuracy: 0.001)
        XCTAssertEqual(session2.highlighterColorHex, "#5EEB87")
        XCTAssertEqual(session2.highlighterWidth, 28.0, accuracy: 0.001)
        XCTAssertEqual(session2.highlighterOpacity, 0.55, accuracy: 0.001)
        XCTAssertEqual(session2.eraserStyle, .bitmap)
        XCTAssertFalse(session2.lassoIncludeInk)
        XCTAssertTrue(session2.lassoIncludeHighlights)
        XCTAssertEqual(session2.laserColorHex, "#0EA5E9")
        XCTAssertEqual(session2.tapeColorHex, "#10B981")
        XCTAssertEqual(session2.tapePattern, .dotted)

        let pkTool = try XCTUnwrap(session2.currentPKTool as? PKInkingTool)
        XCTAssertEqual(pkTool.inkType, .fountainPen)
        XCTAssertEqual(pkTool.color.hexString, "#2563EB")
        XCTAssertEqual(pkTool.width, 6.5, accuracy: 0.01)
    }

    func testThumbnailSizePersistenceAndDimensions() throws {
        let suiteName = "NoteStudioTests.ThumbnailSize.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings1 = AppSettings(defaults: defaults)
        XCTAssertEqual(settings1.notesThumbnailSize, .medium)
        XCTAssertEqual(settings1.pagesThumbnailSize, .medium)

        settings1.notesThumbnailSize = .large
        settings1.pagesThumbnailSize = .small

        let settings2 = AppSettings(defaults: defaults)
        XCTAssertEqual(settings2.notesThumbnailSize, .large)
        XCTAssertEqual(settings2.pagesThumbnailSize, .small)

        XCTAssertLessThan(ThumbnailSize.small.noteColumnMinimum, ThumbnailSize.medium.noteColumnMinimum)
        XCTAssertLessThan(ThumbnailSize.medium.noteColumnMinimum, ThumbnailSize.large.noteColumnMinimum)
        XCTAssertLessThan(ThumbnailSize.small.noteThumbnailHeight, ThumbnailSize.medium.noteThumbnailHeight)
        XCTAssertLessThan(ThumbnailSize.medium.noteThumbnailHeight, ThumbnailSize.large.noteThumbnailHeight)

        XCTAssertLessThan(ThumbnailSize.small.pageColumnMinimum, ThumbnailSize.medium.pageColumnMinimum)
        XCTAssertLessThan(ThumbnailSize.medium.pageColumnMinimum, ThumbnailSize.large.pageColumnMinimum)
        XCTAssertLessThan(ThumbnailSize.small.pageThumbnailHeight, ThumbnailSize.medium.pageThumbnailHeight)
        XCTAssertLessThan(ThumbnailSize.medium.pageThumbnailHeight, ThumbnailSize.large.pageThumbnailHeight)
        XCTAssertLessThan(ThumbnailSize.small.pageRenderSize.width, ThumbnailSize.medium.pageRenderSize.width)
        XCTAssertLessThan(ThumbnailSize.medium.pageRenderSize.width, ThumbnailSize.large.pageRenderSize.width)
    }

    func testFreeformPolygonLassoSelection() {
        let ink = PKInk(.pen, color: .black)
        let insideStroke = PKStroke(
            ink: ink,
            path: PKStrokePath(controlPoints: [
                PKStrokePoint(location: CGPoint(x: 50, y: 50), timeOffset: 0, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2),
                PKStrokePoint(location: CGPoint(x: 60, y: 55), timeOffset: 0.1, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
            ], creationDate: Date())
        )
        // Inside the triangle's bounding box (0..100, 0..100) but OUTSIDE the triangle itself
        let outsideStroke = PKStroke(
            ink: ink,
            path: PKStrokePath(controlPoints: [
                PKStrokePoint(location: CGPoint(x: 90, y: 10), timeOffset: 0, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2),
                PKStrokePoint(location: CGPoint(x: 95, y: 15), timeOffset: 0.1, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
            ], creationDate: Date())
        )
        let drawing = PKDrawing(strokes: [insideStroke, outsideStroke])

        let insideHighlight = HighlightStroke(
            points: [HighlightPoint(x: 40, y: 70), HighlightPoint(x: 60, y: 70)],
            colorHex: "#FFE600",
            width: 16,
            opacity: 0.42
        )
        let outsideHighlight = HighlightStroke(
            points: [HighlightPoint(x: 85, y: 12), HighlightPoint(x: 95, y: 12)],
            colorHex: "#FFE600",
            width: 16,
            opacity: 0.42
        )

        // Triangle: bottom-left (0,100), bottom-right (100,100), apex (50,0) -> (90,10) is outside
        let triangle = [CGPoint(x: 0, y: 100), CGPoint(x: 100, y: 100), CGPoint(x: 50, y: 0)]
        XCTAssertEqual(BoxLassoSelectionEngine.polygonBounds(triangle), CGRect(x: 0, y: 0, width: 100, height: 100))
        XCTAssertTrue(BoxLassoSelectionEngine.pointInPolygon(CGPoint(x: 50, y: 50), polygon: triangle))
        XCTAssertFalse(BoxLassoSelectionEngine.pointInPolygon(CGPoint(x: 90, y: 10), polygon: triangle))

        let selectedInk = BoxLassoSelectionEngine.selectInkStrokeIndices(in: drawing, polygon: triangle)
        let selectedHL = BoxLassoSelectionEngine.selectHighlightIndices(in: [insideHighlight, outsideHighlight], polygon: triangle)
        XCTAssertEqual(selectedInk, IndexSet(integer: 0))
        XCTAssertEqual(selectedHL, IndexSet(integer: 0))
    }

    @MainActor
    func testSelectionToolActivatesInBothModesAndCopiesCroppedScreenshot() throws {
        let suiteName = "NoteStudioTests.LassoSnapshot.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        let session = EditorSessionController(settings: settings)
        let pageView = SinglePageCanvasUIView(pageID: UUID())
        pageView.frame = CGRect(x: 0, y: 0, width: 300, height: 400)
        pageView.layoutIfNeeded()

        session.selectCanvasTool(.pen)
        pageView.applySessionConfig(session: session, settings: settings, isDarkPaper: false)
        XCTAssertTrue(pageView.isPenDrawingEnabled)

        session.selectCanvasTool(.lasso)
        session.lassoMode = .freeform
        pageView.applySessionConfig(session: session, settings: settings, isDarkPaper: false)
        XCTAssertFalse(pageView.boxLassoView.isHidden)
        XCTAssertTrue(pageView.boxLassoView.isUserInteractionEnabled)
        XCTAssertEqual(pageView.boxLassoView.lassoMode, .freeform)
        XCTAssertFalse(pageView.isPenDrawingEnabled)

        session.lassoMode = .box
        pageView.applySessionConfig(session: session, settings: settings, isDarkPaper: false)
        XCTAssertFalse(pageView.boxLassoView.isHidden)
        XCTAssertTrue(pageView.boxLassoView.isUserInteractionEnabled)
        XCTAssertEqual(pageView.boxLassoView.lassoMode, .box)
        XCTAssertFalse(pageView.isPenDrawingEnabled)

        // Render a PDF page whose top-left quadrant is red and the rest is white
        let pdfBounds = CGRect(x: 0, y: 0, width: 300, height: 400)
        let pdfData = UIGraphicsPDFRenderer(bounds: pdfBounds).pdfData { ctx in
            ctx.beginPage()
            ctx.cgContext.setFillColor(UIColor.white.cgColor)
            ctx.cgContext.fill(pdfBounds)
            ctx.cgContext.setFillColor(UIColor.red.cgColor)
            ctx.cgContext.fill(CGRect(x: 0, y: 0, width: 150, height: 200))
        }
        let pdfDoc = try XCTUnwrap(PDFDocument(data: pdfData))
        let pdfPage = try XCTUnwrap(pdfDoc.page(at: 0))

        pageView.showTemplateBackground = false
        pageView.snapshotPDFPageProvider = { (pdfPage, .cropBox) }

        // Copy top-left red region to pasteboard
        let copied = pageView.copyScreenshotToPasteboard(in: CGRect(x: 20, y: 20, width: 100, height: 80), scale: 2.0)
        XCTAssertTrue(copied)

        let pasted = try XCTUnwrap(UIPasteboard.general.image)
        let cgImage = try XCTUnwrap(pasted.cgImage)
        XCTAssertEqual(cgImage.width, 200)
        XCTAssertEqual(cgImage.height, 160)

        let redPixel = sampleRGB(in: cgImage, x: cgImage.width / 2, y: cgImage.height / 2)
        XCTAssertGreaterThan(redPixel.r, 200)
        XCTAssertLessThan(redPixel.g, 40)
        XCTAssertLessThan(redPixel.b, 40)

        // Capture bottom-right white region and verify non-flipped coordinate mapping
        let whiteShot = try XCTUnwrap(pageView.captureScreenshot(in: CGRect(x: 180, y: 240, width: 80, height: 80), scale: 2.0))
        let whiteCG = try XCTUnwrap(whiteShot.cgImage)
        let whitePixel = sampleRGB(in: whiteCG, x: whiteCG.width / 2, y: whiteCG.height / 2)
        XCTAssertGreaterThan(whitePixel.r, 220)
        XCTAssertGreaterThan(whitePixel.g, 220)
        XCTAssertGreaterThan(whitePixel.b, 220)

        // Out-of-bounds crop returns nil
        XCTAssertNil(pageView.captureScreenshot(in: CGRect(x: 500, y: 500, width: 50, height: 50), scale: 2.0))
    }

    @MainActor
    func testLaserMonolineVanishTimingAndCustomDurationPersistence() throws {
        // Persists at full opacity while Apple Pencil touches/holds the screen
        XCTAssertEqual(LaserPointerOverlayView.vanishOpacity(isPenDown: true, elapsedSinceLift: 0, vanishDelay: 3.0), 1.0, accuracy: 0.001)
        XCTAssertEqual(LaserPointerOverlayView.vanishOpacity(isPenDown: true, elapsedSinceLift: 12.0, vanishDelay: 3.0), 1.0, accuracy: 0.001)

        // Default 3s vanish after pen lifts
        XCTAssertEqual(LaserPointerOverlayView.vanishOpacity(isPenDown: false, elapsedSinceLift: 0.0, vanishDelay: 3.0), 1.0, accuracy: 0.001)
        XCTAssertEqual(LaserPointerOverlayView.vanishOpacity(isPenDown: false, elapsedSinceLift: 2.0, vanishDelay: 3.0), 1.0, accuracy: 0.001)
        let fadingOpacity = LaserPointerOverlayView.vanishOpacity(isPenDown: false, elapsedSinceLift: 2.8, vanishDelay: 3.0)
        XCTAssertGreaterThan(fadingOpacity, 0.0)
        XCTAssertLessThan(fadingOpacity, 1.0)
        XCTAssertEqual(LaserPointerOverlayView.vanishOpacity(isPenDown: false, elapsedSinceLift: 3.0, vanishDelay: 3.0), 0.0, accuracy: 0.001)
        XCTAssertEqual(LaserPointerOverlayView.vanishOpacity(isPenDown: false, elapsedSinceLift: 5.0, vanishDelay: 3.0), 0.0, accuracy: 0.001)

        // Custom vanish duration (e.g. 6.0s)
        XCTAssertEqual(LaserPointerOverlayView.vanishOpacity(isPenDown: false, elapsedSinceLift: 4.5, vanishDelay: 6.0), 1.0, accuracy: 0.001)
        XCTAssertEqual(LaserPointerOverlayView.vanishOpacity(isPenDown: false, elapsedSinceLift: 6.0, vanishDelay: 6.0), 0.0, accuracy: 0.001)

        // Single-point tap produces a visible monoline dot path
        let dotPath = HighlightStrokeProcessor.makeSmoothCGPath(for: [CGPoint(x: 40, y: 40)])
        XCTAssertFalse(dotPath.isEmpty)

        // Default 3.0s & custom duration persistence + clamping
        let suiteName = "NoteStudioTests.LaserVanish.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings1 = AppSettings(defaults: defaults)
        XCTAssertEqual(settings1.laserTrailDuration, 3.0, accuracy: 0.001)
        XCTAssertEqual(settings1.laserSize, 4.0, accuracy: 0.001)
        XCTAssertEqual(AppSettings.clampedLaserVanishDuration(0.1), 0.5, accuracy: 0.001)
        XCTAssertEqual(AppSettings.clampedLaserVanishDuration(30.0), 15.0, accuracy: 0.001)
        XCTAssertEqual(AppSettings.clampedLaserVanishDuration(.nan), 3.0, accuracy: 0.001)

        let session1 = EditorSessionController(settings: settings1)
        session1.laserTrailDuration = 6.5
        session1.laserSize = 5.0

        let settings2 = AppSettings(defaults: defaults)
        let session2 = EditorSessionController(settings: settings2)
        XCTAssertEqual(session2.laserTrailDuration, 6.5, accuracy: 0.001)
        XCTAssertEqual(session2.laserSize, 5.0, accuracy: 0.001)
    }

    @MainActor
    func testCustomPenSettingsLassoTransformsAndSnapshotRendering() throws {
        let suiteName = "NoteStudioTests.CustomPen.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings1 = AppSettings(defaults: defaults)
        let session1 = EditorSessionController(settings: settings1)
        session1.penStyle = .pencil
        session1.penPressureSensitivity = 0.85
        session1.penStraightLineMode = true

        let settings2 = AppSettings(defaults: defaults)
        let session2 = EditorSessionController(settings: settings2)
        XCTAssertEqual(session2.penStyle, .pencil)
        XCTAssertEqual(session2.penPressureSensitivity, 0.85, accuracy: 0.001)
        XCTAssertTrue(session2.penStraightLineMode)

        // Lasso selection, translate, scale (with proportional stroke width), recolor, duplicate, delete on PenStroke
        let penStroke = PenStroke(
            points: [PenPoint(x: 40, y: 40), PenPoint(x: 80, y: 40)],
            colorHex: "#DC2626",
            width: 8.0,
            style: .pen
        )
        let marquee = CGRect(x: 30, y: 25, width: 70, height: 35)
        let sel = BoxLassoSelectionEngine.selectPenStrokeIndices(in: [penStroke], marqueeRect: marquee)
        XCTAssertEqual(sel, IndexSet(integer: 0))

        let translated = BoxLassoSelectionEngine.translateSelection(
            inkStrokes: [penStroke],
            inkIndices: sel,
            highlights: [],
            highlightIndices: IndexSet(),
            delta: CGSize(width: 20, height: 15)
        )
        XCTAssertEqual(translated.0[0].points[0].x, 60, accuracy: 0.01)
        XCTAssertEqual(translated.0[0].points[0].y, 55, accuracy: 0.01)

        let scaled = BoxLassoSelectionEngine.scaleSelection(
            inkStrokes: translated.0,
            inkIndices: sel,
            highlights: [],
            highlightIndices: IndexSet(),
            anchor: CGPoint(x: 60, y: 55),
            scaleX: 1.5,
            scaleY: 1.5
        )
        XCTAssertEqual(scaled.0[0].width, 12.0, accuracy: 0.01)

        let recolored = BoxLassoSelectionEngine.recolorSelection(
            inkStrokes: scaled.0,
            inkIndices: sel,
            highlights: [],
            highlightIndices: IndexSet(),
            colorHex: "#FF0000"
        )
        XCTAssertEqual(recolored.0[0].colorHex, "#FF0000")

        let duplicated = BoxLassoSelectionEngine.duplicateSelection(
            inkStrokes: recolored.0,
            inkIndices: sel,
            highlights: [],
            highlightIndices: IndexSet()
        )
        XCTAssertEqual(duplicated.inkStrokes.count, 2)

        let deleted = BoxLassoSelectionEngine.deleteSelection(
            inkStrokes: duplicated.inkStrokes,
            inkIndices: duplicated.newInkIndices,
            highlights: [],
            highlightIndices: IndexSet()
        )
        XCTAssertEqual(deleted.0.count, 1)

        // Render custom red PenStroke in top-left quadrant of SinglePageCanvasUIView and verify exact pixel output & undo/redo
        let pageView = SinglePageCanvasUIView(pageID: UUID())
        pageView.frame = CGRect(x: 0, y: 0, width: 240, height: 240)
        pageView.applyTemplate(.blank, theme: .white)
        let curvyRed = PenStroke(
            points: (0...10).map { i in
                PenPoint(x: 20 + Double(i) * 8, y: 40 + (i.isMultiple(of: 2) ? 1.0 : -1.0), pressure: 0.7, timestamp: Double(i) * 0.02)
            },
            colorHex: "#FF0000",
            width: 14.0,
            style: .monoline
        )
        pageView.applyInkStrokes([curvyRed])
        pageView.layoutIfNeeded()
        XCTAssertFalse(pageView.penCanvasView.contentBounds.isEmpty)

        let shot = try XCTUnwrap(pageView.captureScreenshot(in: CGRect(x: 10, y: 10, width: 120, height: 120), scale: 2.0))
        let cg = try XCTUnwrap(shot.cgImage)
        // Stroke passes horizontally through (60, 40) -> local (50, 30) -> pixel (100, 60)
        let inkPixel = sampleRGB(in: cg, x: 100, y: 60)
        XCTAssertGreaterThan(inkPixel.r, 220)
        XCTAssertLessThan(inkPixel.g, 35)
        XCTAssertLessThan(inkPixel.b, 35)

        // Background away from stroke at local (50, 100) -> pixel (100, 200) remains white
        let bgPixel = sampleRGB(in: cg, x: 100, y: 200)
        XCTAssertGreaterThan(bgPixel.r, 235)
        XCTAssertGreaterThan(bgPixel.g, 235)
        XCTAssertGreaterThan(bgPixel.b, 235)

        // Snap last stroke straightens curvyRed and supports undo/redo
        XCTAssertTrue(pageView.snapLastStroke())
        XCTAssertTrue(pageView.inkStrokes[0].isStraightLine)
        pageView.performUndo()
        XCTAssertFalse(pageView.inkStrokes[0].isStraightLine)
        pageView.performRedo()
        XCTAssertTrue(pageView.inkStrokes[0].isStraightLine)
    }

    func testPenWidthPxConversionClampingAndPersistence() throws {
        let suiteName = "NoteStudioTests.PenWidthPx.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings1 = AppSettings(defaults: defaults)
        let session1 = EditorSessionController(settings: settings1)
        XCTAssertEqual(session1.penWidthPx, 5.0, accuracy: 0.001)
        XCTAssertEqual(session1.penWidth, 3.75, accuracy: 0.001)

        session1.selectCanvasTool(.pen)
        session1.penWidthPx = 8.0
        XCTAssertEqual(session1.penWidth, 6.0, accuracy: 0.001)
        let pkTool = try XCTUnwrap(session1.currentPKTool as? PKInkingTool)
        XCTAssertEqual(pkTool.width, 6.0, accuracy: 0.01)

        let session2 = EditorSessionController(settings: AppSettings(defaults: defaults))
        XCTAssertEqual(session2.penWidthPx, 8.0, accuracy: 0.001)
        XCTAssertEqual(session2.penWidth, 6.0, accuracy: 0.001)

        session2.penWidthPx = 0.0
        XCTAssertEqual(session2.penWidthPx, 1.0, accuracy: 0.001)
        XCTAssertEqual(session2.penWidth, 0.75, accuracy: 0.001)

        session2.penWidthPx = 99.0
        XCTAssertEqual(session2.penWidthPx, 32.0, accuracy: 0.001)
        XCTAssertEqual(session2.penWidth, 24.0, accuracy: 0.001)

        session2.penWidthPx = .nan
        XCTAssertEqual(session2.penWidthPx, 32.0, accuracy: 0.001)

        defaults.set(0.5, forKey: "settings.penWidth")
        let legacyMin = EditorSessionController(settings: AppSettings(defaults: defaults))
        XCTAssertEqual(legacyMin.penWidthPx, 1.0, accuracy: 0.001)
        XCTAssertEqual(legacyMin.penWidth, 0.75, accuracy: 0.001)

        defaults.set(30.0, forKey: "settings.penWidth")
        let legacyMax = EditorSessionController(settings: AppSettings(defaults: defaults))
        XCTAssertEqual(legacyMax.penWidthPx, 32.0, accuracy: 0.001)
        XCTAssertEqual(legacyMax.penWidth, 24.0, accuracy: 0.001)
    }

    @MainActor
    func testStickyNoteMovementCollapseResizeAndSettingsPersistence() throws {
        let pageSize = CGSize(width: 600, height: 800)
        var sticky = StickyNoteOverlay(
            frame: CodableRect(x: 100, y: 120, width: 220, height: 184),
            title: "Formulas",
            body: "F = ma\nE = mc^2",
            colorHex: "#FFF3A8",
            isLined: true,
            isCollapsed: false
        )

        // Freely moves anywhere on the page and clamps within page bounds
        sticky.move(by: CGSize(width: 90, height: -40), within: pageSize)
        XCTAssertEqual(sticky.frame.x, 190, accuracy: 0.01)
        XCTAssertEqual(sticky.frame.y, 80, accuracy: 0.01)

        sticky.move(by: CGSize(width: -500, height: 900), within: pageSize)
        XCTAssertEqual(sticky.frame.x, 0, accuracy: 0.01)
        XCTAssertEqual(sticky.frame.y, 800 - 184, accuracy: 0.01)

        // Collapsing shrinks displayRect to a square icon while preserving saved expanded size
        sticky.toggleCollapsed(within: pageSize)
        XCTAssertTrue(sticky.isCollapsed)
        XCTAssertEqual(sticky.displayRect.size, CGSize(width: StickyNoteOverlay.defaultCollapsedIconSize, height: StickyNoteOverlay.defaultCollapsedIconSize))
        XCTAssertEqual(sticky.frame.width, 220, accuracy: 0.01)
        XCTAssertEqual(sticky.frame.height, 184, accuracy: 0.01)

        // Collapsed icon is freely resizable (clamped to 16...96 pt)
        sticky.resizeCollapsedIcon(to: 48, within: pageSize)
        XCTAssertEqual(sticky.collapsedIconSize, 48, accuracy: 0.01)
        XCTAssertEqual(sticky.displayRect.size, CGSize(width: 48, height: 48))

        sticky.resizeCollapsedIcon(to: 4, within: pageSize)
        XCTAssertEqual(sticky.collapsedIconSize, StickyNoteOverlay.collapsedIconSizeRange.lowerBound, accuracy: 0.01)

        sticky.resizeCollapsedIcon(to: 200, within: pageSize)
        XCTAssertEqual(sticky.collapsedIconSize, StickyNoteOverlay.collapsedIconSizeRange.upperBound, accuracy: 0.01)

        sticky.resizeCollapsedIcon(to: 28, within: pageSize)

        // Collapsed sticky note icon can be dragged right up to the far margin
        sticky.move(by: CGSize(width: 600, height: 400), within: pageSize)
        XCTAssertEqual(sticky.frame.x, Double(pageSize.width) - 28, accuracy: 0.01)
        XCTAssertEqual(sticky.frame.y, Double(pageSize.height) - 28, accuracy: 0.01)

        // Growing collapsed icon while at far margin keeps it inside page bounds
        sticky.resizeCollapsedIcon(to: 52, within: pageSize)
        XCTAssertEqual(sticky.frame.x, Double(pageSize.width) - 52, accuracy: 0.01)
        XCTAssertEqual(sticky.frame.y, Double(pageSize.height) - 52, accuracy: 0.01)

        // Expanding from the far edge nudges back inside page bounds cleanly
        sticky.toggleCollapsed(within: pageSize)
        XCTAssertFalse(sticky.isCollapsed)
        XCTAssertEqual(sticky.frame.x, Double(pageSize.width) - 220, accuracy: 0.01)
        XCTAssertEqual(sticky.frame.y, Double(pageSize.height) - 184, accuracy: 0.01)

        // Resizing expanded card respects minimum size and page bounds
        sticky.resize(by: CGSize(width: -150, height: -150), within: pageSize)
        XCTAssertEqual(sticky.frame.width, Double(StickyNoteOverlay.minExpandedSize.width), accuracy: 0.01)
        XCTAssertEqual(sticky.frame.height, Double(StickyNoteOverlay.minExpandedSize.height), accuracy: 0.01)

        // Embedded image auto-fit keeps aspect ratio inside sticky body
        let fitRect = sticky.fittedImageRect(for: CGSize(width: 800, height: 400))
        XCTAssertLessThanOrEqual(fitRect.width, sticky.frame.width - 16 + 0.01)
        XCTAssertGreaterThan(fitRect.width, fitRect.height)

        // Collapsed display title falls back from title -> first body line -> default
        XCTAssertEqual(sticky.collapsedDisplayTitle, "Formulas")
        sticky.title = "   "
        XCTAssertEqual(sticky.collapsedDisplayTitle, "F = ma")
        sticky.body = "\n  "
        XCTAssertEqual(sticky.collapsedDisplayTitle, "Sticky Note")

        // PDF container detects sticky note hits in draw mode (including collapsed icon + corner resize handle)
        let container = PDFPageOverlayContainer(pageID: UUID(), pageSize: pageSize)
        let expandedSticky = StickyNoteOverlay(
            frame: CodableRect(x: 40, y: 40, width: 200, height: 160),
            title: "Hint",
            body: "Check sign",
            isCollapsed: false
        )
        container.updateOverlayPayload(
            PageOverlaysPayload(stickyNotes: [expandedSticky]),
            noteID: UUID(),
            toolMode: .draw,
            tapeColorHex: "#F59E0B",
            tapePattern: .striped,
            onPayloadChange: { _ in }
        )
        XCTAssertTrue(container.containsStickyNote(at: CGPoint(x: 120, y: 150)))
        XCTAssertFalse(container.containsStickyNote(at: CGPoint(x: 400, y: 400)))

        var collapsedSticky = expandedSticky
        collapsedSticky.isCollapsed = true
        collapsedSticky.collapsedIconSize = 28
        container.updateOverlayPayload(
            PageOverlaysPayload(stickyNotes: [collapsedSticky]),
            noteID: UUID(),
            toolMode: .draw,
            tapeColorHex: "#F59E0B",
            tapePattern: .striped,
            onPayloadChange: { _ in }
        )
        XCTAssertTrue(container.containsStickyNote(at: CGPoint(x: 54, y: 54)))
        XCTAssertTrue(container.containsStickyNote(at: CGPoint(x: 74, y: 74)))
        XCTAssertFalse(container.containsStickyNote(at: CGPoint(x: 160, y: 160)))

        // Sticky media attachment loader handles images, PDFs, and text
        let sampleImg = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20)).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        }
        let imgData = try XCTUnwrap(sampleImg.pngData())
        if case .image(let outData, let ext) = StickyMediaController.readAttachment(data: imgData, fileExtension: "png", fileName: "fig.png") {
            XCTAssertFalse(outData.isEmpty)
            XCTAssertEqual(ext, "png")
        } else {
            XCTFail("Expected image attachment for PNG data")
        }

        if case .text(let parsed) = StickyMediaController.readAttachment(data: Data("Diagnosis: RA".utf8), fileExtension: "txt", fileName: "note.txt") {
            XCTAssertEqual(parsed, "Diagnosis: RA")
        } else {
            XCTFail("Expected text attachment for TXT data")
        }

        // Sticky note tool mode & style defaults (including icon size) persist across restart
        let suiteName = "NoteStudioTests.StickyPersist.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let session1 = EditorSessionController(settings: AppSettings(defaults: defaults))
        session1.selectMode(.stickyNote)
        session1.stickyNoteColorHex = "#CDE8FF"
        session1.stickyNoteLined = false
        session1.stickyNoteIconSize = 44

        let session2 = EditorSessionController(settings: AppSettings(defaults: defaults))
        XCTAssertEqual(session2.toolMode, .stickyNote)
        XCTAssertEqual(session2.stickyNoteColorHex, "#CDE8FF")
        XCTAssertFalse(session2.stickyNoteLined)
        XCTAssertEqual(session2.stickyNoteIconSize, 44, accuracy: 0.01)
    }

    private func sampleRGB(in cgImage: CGImage, x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8) {
        var pixel: [UInt8] = [0, 0, 0, 0]
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return (0, 0, 0)
        }
        ctx.draw(cgImage, in: CGRect(x: -x, y: -(cgImage.height - 1 - y), width: cgImage.width, height: cgImage.height))
        return (pixel[0], pixel[1], pixel[2])
    }
}
