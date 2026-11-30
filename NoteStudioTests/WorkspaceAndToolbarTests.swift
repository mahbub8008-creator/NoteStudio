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
    func testThumbRejectionClassifierAndSettingsPersistence() {
        let settings = AppSettings.shared
        let initial = settings.thumbRejectionSensitivity
        defer { settings.thumbRejectionSensitivity = initial }

        settings.thumbRejectionSensitivity = .high
        XCTAssertEqual(UserDefaults.standard.string(forKey: "settings.thumbRejectionSensitivity"), ThumbRejectionSensitivity.high.rawValue)

        settings.thumbRejectionSensitivity = .medium
        XCTAssertEqual(UserDefaults.standard.string(forKey: "settings.thumbRejectionSensitivity"), ThumbRejectionSensitivity.medium.rawValue)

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

        let bounds = CGRect(x: 0, y: 0, width: 834, height: 1194)

        // Active stylus rejects any direct touch
        XCTAssertEqual(
            ThumbTouchClassifier.evaluateDirectTouch(
                sensitivity: .medium,
                location: CGPoint(x: 400, y: 500),
                startLocation: CGPoint(x: 400, y: 500),
                bounds: bounds,
                majorRadius: 10,
                elapsed: 0.01,
                isStylusWriting: true
            ),
            .reject
        )

        // Large palm/thumb radius anywhere on screen rejects
        XCTAssertEqual(
            ThumbTouchClassifier.evaluateDirectTouch(
                sensitivity: .medium,
                location: CGPoint(x: 400, y: 500),
                startLocation: CGPoint(x: 400, y: 500),
                bounds: bounds,
                majorRadius: 26,
                elapsed: 0.01,
                isStylusWriting: false
            ),
            .reject
        )

        // Gripping thumb near bezel rejects via radius, dwell, or inward horizontal press
        XCTAssertEqual(
            ThumbTouchClassifier.evaluateDirectTouch(
                sensitivity: .medium,
                location: CGPoint(x: 14, y: 500),
                startLocation: CGPoint(x: 14, y: 500),
                bounds: bounds,
                majorRadius: 15,
                elapsed: 0.01,
                isStylusWriting: false
            ),
            .reject
        )
        XCTAssertEqual(
            ThumbTouchClassifier.evaluateDirectTouch(
                sensitivity: .medium,
                location: CGPoint(x: 14, y: 502),
                startLocation: CGPoint(x: 14, y: 500),
                bounds: bounds,
                majorRadius: 11,
                elapsed: 0.15,
                isStylusWriting: false
            ),
            .reject
        )
        XCTAssertEqual(
            ThumbTouchClassifier.evaluateDirectTouch(
                sensitivity: .medium,
                location: CGPoint(x: 26, y: 502),
                startLocation: CGPoint(x: 14, y: 500),
                bounds: bounds,
                majorRadius: 11,
                elapsed: 0.04,
                isStylusWriting: false
            ),
            .reject
        )

        // Normal 1-finger vertical scroll in center is allowed
        XCTAssertEqual(
            ThumbTouchClassifier.evaluateDirectTouch(
                sensitivity: .medium,
                location: CGPoint(x: 400, y: 516),
                startLocation: CGPoint(x: 400, y: 500),
                bounds: bounds,
                majorRadius: 11,
                elapsed: 0.03,
                isStylusWriting: false
            ),
            .allow
        )

        // Off sensitivity allows everything
        XCTAssertEqual(
            ThumbTouchClassifier.evaluateDirectTouch(
                sensitivity: .off,
                location: CGPoint(x: 14, y: 500),
                startLocation: CGPoint(x: 14, y: 500),
                bounds: bounds,
                majorRadius: 35,
                elapsed: 0.5,
                isStylusWriting: true
            ),
            .allow
        )
    }
}
