import Foundation
import Observation
import PencilKit
import UIKit

enum CustomPenStyle: String, Codable, CaseIterable, Identifiable, Sendable {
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
    private let settings: AppSettings
    private let registeredPageViews = NSHashTable<SinglePageCanvasUIView>.weakObjects()
    weak var activeSinglePageView: SinglePageCanvasUIView?

    var activeCanvasTool: CustomCanvasTool {
        didSet {
            settings.activeCanvasTool = activeCanvasTool
            applyCurrentToolToAllCanvases()
        }
    }

    private(set) var previousNonEraserTool: CustomCanvasTool {
        didSet {
            settings.previousNonEraserTool = previousNonEraserTool
        }
    }

    var toolMode: EditorToolMode {
        didSet {
            settings.toolMode = toolMode
            applyCurrentToolToAllCanvases()
        }
    }

    var penStyle: CustomPenStyle {
        didSet {
            settings.penStyle = penStyle
            applyCurrentToolToAllCanvases()
        }
    }

    var penColorHex: String {
        didSet {
            settings.penColorHex = penColorHex
            applyCurrentToolToAllCanvases()
        }
    }

    var penWidth: CGFloat {
        didSet {
            settings.penWidth = Double(penWidth)
            applyCurrentToolToAllCanvases()
        }
    }

    var penWidthPx: CGFloat {
        get {
            let raw = Double(penWidth) / AppSettings.pointsPerPixel
            return CGFloat(min(max(raw, AppSettings.penWidthPxRange.lowerBound), AppSettings.penWidthPxRange.upperBound))
        }
        set {
            guard newValue.isFinite else { return }
            let clamped = min(max(Double(newValue), AppSettings.penWidthPxRange.lowerBound), AppSettings.penWidthPxRange.upperBound)
            penWidth = CGFloat(clamped * AppSettings.pointsPerPixel)
        }
    }

    var penPressureSensitivity: Double {
        didSet {
            let clamped = min(1.0, max(0.0, penPressureSensitivity))
            if penPressureSensitivity != clamped {
                penPressureSensitivity = clamped
                return
            }
            settings.penPressureSensitivity = clamped
            applyCurrentToolToAllCanvases()
        }
    }

    var penStraightLineMode: Bool {
        didSet {
            settings.penStraightLineMode = penStraightLineMode
            if isRulerActive != penStraightLineMode {
                isRulerActive = penStraightLineMode
            }
            applyCurrentToolToAllCanvases()
        }
    }

    var highlighterColorHex: String {
        didSet {
            settings.highlighterColorHex = highlighterColorHex
            applyCurrentToolToAllCanvases()
        }
    }

    var highlighterWidth: CGFloat {
        didSet {
            settings.highlighterWidth = Double(highlighterWidth)
            applyCurrentToolToAllCanvases()
        }
    }

    var highlighterOpacity: CGFloat {
        didSet {
            settings.highlighterOpacity = Double(highlighterOpacity)
            applyCurrentToolToAllCanvases()
        }
    }

    var highlighterTipStyle: HighlightTipStyle {
        didSet {
            settings.highlighterTipStyle = highlighterTipStyle
            applyCurrentToolToAllCanvases()
        }
    }

    var highlighterStraightLineMode: Bool {
        didSet {
            settings.highlighterStraightLineMode = highlighterStraightLineMode
            applyCurrentToolToAllCanvases()
        }
    }

    var eraserStyle: EraserStyle {
        didSet {
            settings.eraserStyle = eraserStyle
            applyCurrentToolToAllCanvases()
        }
    }

    var eraserTarget: EraserTarget {
        didSet {
            settings.eraserTarget = eraserTarget
            applyCurrentToolToAllCanvases()
        }
    }

    var eraserWidth: CGFloat {
        didSet {
            settings.eraserWidth = Double(eraserWidth)
            applyCurrentToolToAllCanvases()
        }
    }

    var lassoMode: LassoMode {
        didSet {
            settings.lassoMode = lassoMode
            applyCurrentToolToAllCanvases()
        }
    }

    var lassoIncludeInk: Bool {
        didSet {
            settings.lassoIncludeInk = lassoIncludeInk
            applyCurrentToolToAllCanvases()
        }
    }

    var lassoIncludeHighlights: Bool {
        didSet {
            settings.lassoIncludeHighlights = lassoIncludeHighlights
            applyCurrentToolToAllCanvases()
        }
    }

    var laserStyle: LaserPointerStyle {
        didSet {
            settings.laserStyle = laserStyle
            applyCurrentToolToAllCanvases()
        }
    }

    var laserColorHex: String {
        didSet {
            settings.laserColorHex = laserColorHex
            applyCurrentToolToAllCanvases()
        }
    }

    var laserSize: CGFloat {
        didSet {
            settings.laserSize = Double(laserSize)
            applyCurrentToolToAllCanvases()
        }
    }

    var laserTrailDuration: Double {
        didSet {
            settings.laserTrailDuration = laserTrailDuration
            applyCurrentToolToAllCanvases()
        }
    }

    var tapeColorHex: String {
        didSet {
            settings.tapeColorHex = tapeColorHex
        }
    }

    var tapePattern: TapePattern {
        didSet {
            settings.tapePattern = tapePattern
        }
    }

    var stickyNoteColorHex: String {
        didSet {
            settings.stickyNoteColorHex = stickyNoteColorHex
        }
    }

    var stickyNoteLined: Bool {
        didSet {
            settings.stickyNoteLined = stickyNoteLined
        }
    }

    var stickyNoteIconSize: Double {
        didSet {
            let clamped = StickyNoteOverlay.clampedCollapsedIconSize(stickyNoteIconSize)
            if stickyNoteIconSize != clamped {
                stickyNoteIconSize = clamped
                return
            }
            settings.stickyNoteIconSize = clamped
        }
    }

    var customColors: [String]

    var isRulerActive: Bool = false {
        didSet {
            if penStraightLineMode != isRulerActive {
                penStraightLineMode = isRulerActive
            }
            applyCurrentToolToAllCanvases()
        }
    }

    init(settings: AppSettings = .shared) {
        self.settings = settings
        self.activeCanvasTool = settings.activeCanvasTool
        self.previousNonEraserTool = settings.previousNonEraserTool
        self.toolMode = settings.toolMode
        self.penStyle = settings.penStyle
        self.penColorHex = settings.penColorHex
        self.penWidth = CGFloat(settings.penWidth)
        self.penPressureSensitivity = settings.penPressureSensitivity
        self.penStraightLineMode = settings.penStraightLineMode
        self.isRulerActive = settings.penStraightLineMode
        self.highlighterColorHex = settings.highlighterColorHex
        self.highlighterWidth = CGFloat(settings.highlighterWidth)
        self.highlighterOpacity = CGFloat(settings.highlighterOpacity)
        self.highlighterTipStyle = settings.highlighterTipStyle
        self.highlighterStraightLineMode = settings.highlighterStraightLineMode
        self.eraserStyle = settings.eraserStyle
        self.eraserTarget = settings.eraserTarget
        self.eraserWidth = CGFloat(settings.eraserWidth)
        self.lassoMode = settings.lassoMode
        self.lassoIncludeInk = settings.lassoIncludeInk
        self.lassoIncludeHighlights = settings.lassoIncludeHighlights
        self.laserStyle = settings.laserStyle
        self.laserColorHex = settings.laserColorHex
        self.laserSize = CGFloat(settings.laserSize)
        self.laserTrailDuration = settings.laserTrailDuration
        self.tapeColorHex = settings.tapeColorHex
        self.tapePattern = settings.tapePattern
        self.stickyNoteColorHex = settings.stickyNoteColorHex
        self.stickyNoteLined = settings.stickyNoteLined
        self.stickyNoteIconSize = settings.stickyNoteIconSize
        self.customColors = settings.customToolColors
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

    func registerPageView(
        _ singlePageView: SinglePageCanvasUIView,
        pencilOnly: Bool,
        makeActive: Bool = false
    ) {
        if !registeredPageViews.contains(singlePageView) {
            registeredPageViews.add(singlePageView)
        }
        singlePageView.pencilOnlyDrawing = pencilOnly
        singlePageView.applySessionConfig(session: self, settings: settings)
        if makeActive || activeSinglePageView == nil {
            if let previous = activeSinglePageView, previous !== singlePageView {
                previous.clearSelection()
            }
            activeSinglePageView = singlePageView
        }
    }

    func unregisterPageView(_ singlePageView: SinglePageCanvasUIView) {
        registeredPageViews.remove(singlePageView)
        if activeSinglePageView === singlePageView {
            activeSinglePageView = nil
        }
    }

    func applyCurrentToolToAllCanvases() {
        for pageView in registeredPageViews.allObjects {
            pageView.applySessionConfig(session: self, settings: settings)
        }
    }

    func updateDrawingPolicy(pencilOnly: Bool) {
        for pageView in registeredPageViews.allObjects {
            pageView.pencilOnlyDrawing = pencilOnly
        }
    }

    func undo() {
        activeSinglePageView?.performUndo()
    }

    func redo() {
        activeSinglePageView?.performRedo()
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
        settings.customToolColors = updated
    }
}
