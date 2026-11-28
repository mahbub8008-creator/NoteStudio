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
    case laser

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .pen: return "Pen"
        case .highlighter: return "Highlighter"
        case .eraser: return "Eraser"
        case .lasso: return "Lasso"
        case .laser: return "Laser"
        }
    }
}

@Observable
final class EditorSessionController {
    private let registeredCanvases = NSHashTable<PKCanvasView>.weakObjects()
    private let registeredPageViews = NSHashTable<SinglePageCanvasUIView>.weakObjects()
    weak var activeCanvasView: PKCanvasView?
    weak var activeSinglePageView: SinglePageCanvasUIView?

    var activeCanvasTool: CustomCanvasTool = .pen {
        didSet { applyCurrentToolToAllCanvases() }
    }

    private(set) var previousNonEraserTool: CustomCanvasTool = .pen

    var toolMode: EditorToolMode = .draw {
        didSet { applyCurrentToolToAllCanvases() }
    }

    var penStyle: CustomPenStyle = .pen {
        didSet { applyCurrentToolToAllCanvases() }
    }

    var penColorHex: String = "#111827" {
        didSet { applyCurrentToolToAllCanvases() }
    }

    var penWidth: CGFloat = 3.5 {
        didSet { applyCurrentToolToAllCanvases() }
    }

    var highlighterColorHex: String = "#FFE600" {
        didSet { applyCurrentToolToAllCanvases() }
    }

    var highlighterWidth: CGFloat = 20.0 {
        didSet { applyCurrentToolToAllCanvases() }
    }

    var highlighterOpacity: CGFloat = 0.42 {
        didSet { applyCurrentToolToAllCanvases() }
    }

    var highlighterTipStyle: HighlightTipStyle = AppSettings.shared.highlighterTipStyle {
        didSet {
            AppSettings.shared.highlighterTipStyle = highlighterTipStyle
            applyCurrentToolToAllCanvases()
        }
    }

    var highlighterStraightLineMode: Bool = AppSettings.shared.highlighterStraightLineMode {
        didSet {
            AppSettings.shared.highlighterStraightLineMode = highlighterStraightLineMode
            applyCurrentToolToAllCanvases()
        }
    }

    var eraserStyle: EraserStyle = .vector {
        didSet { applyCurrentToolToAllCanvases() }
    }

    var eraserTarget: EraserTarget = AppSettings.shared.eraserTarget {
        didSet {
            AppSettings.shared.eraserTarget = eraserTarget
            applyCurrentToolToAllCanvases()
        }
    }

    var eraserWidth: CGFloat = CGFloat(AppSettings.shared.eraserWidth) {
        didSet {
            AppSettings.shared.eraserWidth = Double(eraserWidth)
            applyCurrentToolToAllCanvases()
        }
    }

    var lassoMode: LassoMode = AppSettings.shared.lassoMode {
        didSet {
            AppSettings.shared.lassoMode = lassoMode
            applyCurrentToolToAllCanvases()
        }
    }

    var lassoIncludeInk: Bool = true {
        didSet { applyCurrentToolToAllCanvases() }
    }

    var lassoIncludeHighlights: Bool = true {
        didSet { applyCurrentToolToAllCanvases() }
    }

    var laserStyle: LaserPointerStyle = AppSettings.shared.laserStyle {
        didSet {
            AppSettings.shared.laserStyle = laserStyle
            applyCurrentToolToAllCanvases()
        }
    }

    var laserColorHex: String = "#FF2D55" {
        didSet { applyCurrentToolToAllCanvases() }
    }

    var laserSize: CGFloat = CGFloat(AppSettings.shared.laserSize) {
        didSet {
            AppSettings.shared.laserSize = Double(laserSize)
            applyCurrentToolToAllCanvases()
        }
    }

    var laserTrailDuration: Double = AppSettings.shared.laserTrailDuration {
        didSet {
            AppSettings.shared.laserTrailDuration = laserTrailDuration
            applyCurrentToolToAllCanvases()
        }
    }

    var tapeColorHex: String = "#F59E0B"
    var tapePattern: TapePattern = .striped

    var customColors: [String] = AppSettings.shared.customToolColors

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
            if eraserStyle == .vector {
                return PKEraserTool(.vector)
            } else {
                let clamped = min(64.0, max(6.0, eraserWidth))
                return PKEraserTool(.fixedWidthBitmap, width: clamped)
            }
        case .lasso, .laser:
            return PKLassoTool()
        }
    }

    func selectCanvasTool(_ tool: CustomCanvasTool) {
        toolMode = .draw
        if tool != .eraser && tool != .laser {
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
        if let singlePageView, !registeredPageViews.contains(singlePageView) {
            registeredPageViews.add(singlePageView)
        }
        canvasView.drawingPolicy = pencilOnly ? .pencilOnly : .anyInput
        canvasView.tool = currentPKTool
        canvasView.isRulerActive = isRulerActive
        singlePageView?.applySessionConfig(session: self, settings: AppSettings.shared)
        if makeActive || activeCanvasView == nil {
            activeCanvasView = canvasView
            if let singlePageView {
                activeSinglePageView = singlePageView
            }
        }
    }

    func unregisterCanvas(
        _ canvasView: PKCanvasView,
        singlePageView: SinglePageCanvasUIView? = nil
    ) {
        registeredCanvases.remove(canvasView)
        if let singlePageView {
            registeredPageViews.remove(singlePageView)
        }
        if activeCanvasView === canvasView {
            activeCanvasView = nil
        }
        if let singlePageView, activeSinglePageView === singlePageView {
            activeSinglePageView = nil
        }
    }

    func applyCurrentToolToAllCanvases() {
        let tool = currentPKTool
        for canvas in registeredCanvases.allObjects {
            canvas.tool = tool
            canvas.isRulerActive = isRulerActive
        }
        for pageView in registeredPageViews.allObjects {
            pageView.applySessionConfig(session: self, settings: AppSettings.shared)
        }
    }

    func updateDrawingPolicy(pencilOnly: Bool) {
        let policy: PKCanvasViewDrawingPolicy = pencilOnly ? .pencilOnly : .anyInput
        for canvas in registeredCanvases.allObjects {
            canvas.drawingPolicy = policy
        }
        for pageView in registeredPageViews.allObjects {
            pageView.pencilOnlyDrawing = pencilOnly
        }
    }

    func undo() {
        if let pageView = activeSinglePageView {
            pageView.performUndo()
        } else {
            activeCanvasView?.undoManager?.undo()
        }
    }

    func redo() {
        if let pageView = activeSinglePageView {
            pageView.performRedo()
        } else {
            activeCanvasView?.undoManager?.redo()
        }
    }

    @discardableResult
    func snapLastStroke() -> Bool {
        activeSinglePageView?.snapLastStroke() ?? false
    }

    func recordCustomColor(_ hex: String) {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let normalized = trimmed.hasPrefix("#") ? trimmed : "#\(trimmed)"
        guard normalized.count == 7 else { return }
        var updated = customColors.filter { $0.uppercased() != normalized }
        updated.insert(normalized, at: 0)
        if updated.count > 6 {
            updated = Array(updated.prefix(6))
        }
        customColors = updated
        AppSettings.shared.customToolColors = updated
    }
}
