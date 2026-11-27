import Foundation
import Observation
import PencilKit
import UIKit

enum CustomPenStyle: String, CaseIterable, Identifiable {
    case pen
    case monoline
    case fountain
    case pencil

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .pen: return "Ballpoint"
        case .monoline: return "Monoline"
        case .fountain: return "Fountain"
        case .pencil: return "Pencil"
        }
    }

    var iconName: String {
        switch self {
        case .pen: return "pencil.tip"
        case .monoline: return "line.diagonal"
        case .fountain: return "paintbrush.pointed"
        case .pencil: return "pencil"
        }
    }

    var pkInkType: PKInkingTool.InkType {
        switch self {
        case .pen: return .pen
        case .monoline: return .monoline
        case .fountain: return .fountainPen
        case .pencil: return .pencil
        }
    }
}

enum EraserStyle: String, CaseIterable, Identifiable {
    case vector
    case bitmap

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .vector: return "Whole Stroke"
        case .bitmap: return "Pixel"
        }
    }
}

enum CustomCanvasTool: String, CaseIterable, Identifiable {
    case pen
    case highlighter
    case eraser
    case lasso

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .pen: return "Pen"
        case .highlighter: return "Highlighter"
        case .eraser: return "Eraser"
        case .lasso: return "Lasso"
        }
    }
}

@Observable
final class EditorSessionController {
    private let registeredCanvases = NSHashTable<PKCanvasView>.weakObjects()
    weak var activeCanvasView: PKCanvasView?
    weak var activeSinglePageView: SinglePageCanvasUIView?

    var activeCanvasTool: CustomCanvasTool = .pen {
        didSet { applyCurrentToolToAllCanvases() }
    }

    private(set) var previousNonEraserTool: CustomCanvasTool = .pen

    var toolMode: EditorToolMode = .draw

    var penStyle: CustomPenStyle = .pen {
        didSet { applyCurrentToolToAllCanvases() }
    }

    var penColorHex: String = "#111827" {
        didSet { applyCurrentToolToAllCanvases() }
    }

    var penWidth: CGFloat = 3.5 {
        didSet { applyCurrentToolToAllCanvases() }
    }

    var highlighterColorHex: String = "#FACC15" {
        didSet { applyCurrentToolToAllCanvases() }
    }

    var highlighterWidth: CGFloat = 18.0 {
        didSet { applyCurrentToolToAllCanvases() }
    }

    var highlighterOpacity: CGFloat = 0.38 {
        didSet { applyCurrentToolToAllCanvases() }
    }

    var eraserStyle: EraserStyle = .vector {
        didSet { applyCurrentToolToAllCanvases() }
    }

    var tapeColorHex: String = "#F59E0B"
    var tapePattern: TapePattern = .striped

    var isRulerActive: Bool = false {
        didSet { applyCurrentToolToAllCanvases() }
    }

    var currentPKTool: PKTool {
        switch activeCanvasTool {
        case .pen:
            return PKInkingTool(penStyle.pkInkType, color: UIColor(hex: penColorHex), width: penWidth)
        case .highlighter:
            return PKInkingTool(
                .marker,
                color: UIColor(hex: highlighterColorHex).withAlphaComponent(highlighterOpacity),
                width: highlighterWidth
            )
        case .eraser:
            return PKEraserTool(eraserStyle == .vector ? .vector : .bitmap)
        case .lasso:
            return PKLassoTool()
        }
    }

    func selectCanvasTool(_ tool: CustomCanvasTool) {
        toolMode = .draw
        if tool != .eraser {
            previousNonEraserTool = tool
        }
        activeCanvasTool = tool
        applyCurrentToolToAllCanvases()
    }

    func selectMode(_ mode: EditorToolMode) {
        toolMode = mode
    }

    func toggleEraserFromPencilDoubleTap() {
        if activeCanvasTool == .eraser && toolMode == .draw {
            selectCanvasTool(previousNonEraserTool)
        } else {
            selectCanvasTool(.eraser)
        }
    }

    func handleDidEndUsingTool(autoDeselectEraser: Bool) {
        guard toolMode == .draw, activeCanvasTool == .eraser, autoDeselectEraser else { return }
        activeCanvasTool = previousNonEraserTool
        applyCurrentToolToAllCanvases()
    }

    func registerCanvas(
        _ canvasView: PKCanvasView,
        singlePageView: SinglePageCanvasUIView? = nil,
        pencilOnly: Bool,
        makeActive: Bool = false
    ) {
        if !registeredCanvases.contains(canvasView) {
            registeredCanvases.add(canvasView)
        }
        canvasView.drawingPolicy = pencilOnly ? .pencilOnly : .anyInput
        canvasView.tool = currentPKTool
        canvasView.isRulerActive = isRulerActive
        if makeActive || activeCanvasView == nil {
            activeCanvasView = canvasView
            if let singlePageView {
                activeSinglePageView = singlePageView
            }
        }
    }

    func applyCurrentToolToAllCanvases() {
        let tool = currentPKTool
        for canvas in registeredCanvases.allObjects {
            canvas.tool = tool
            canvas.isRulerActive = isRulerActive
        }
    }

    func updateDrawingPolicy(pencilOnly: Bool) {
        let policy: PKCanvasViewDrawingPolicy = pencilOnly ? .pencilOnly : .anyInput
        for canvas in registeredCanvases.allObjects {
            canvas.drawingPolicy = policy
        }
    }

    func undo() {
        activeCanvasView?.undoManager?.undo()
    }

    func redo() {
        activeCanvasView?.undoManager?.redo()
    }

    @discardableResult
    func snapLastStroke() -> Bool {
        activeSinglePageView?.snapLastStroke() ?? false
    }
}
