import PencilKit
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
}
