import Foundation
import Observation

@Observable
final class AppSettings {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    var defaultTemplate: PaperTemplate {
        didSet { defaults.set(defaultTemplate.rawValue, forKey: Keys.defaultTemplate) }
    }

    var defaultTheme: PaperTheme {
        didSet { defaults.set(defaultTheme.rawValue, forKey: Keys.defaultTheme) }
    }

    var pencilOnlyDrawing: Bool {
        didSet { defaults.set(pencilOnlyDrawing, forKey: Keys.pencilOnlyDrawing) }
    }

    var palmRejectionSensitivity: PalmRejectionSensitivity {
        didSet { defaults.set(palmRejectionSensitivity.rawValue, forKey: Keys.palmRejectionSensitivity) }
    }

    var autoShapeEnabled: Bool {
        didSet { defaults.set(autoShapeEnabled, forKey: Keys.autoShapeEnabled) }
    }

    var stabilizationStrength: Double {
        didSet { defaults.set(stabilizationStrength, forKey: Keys.stabilizationStrength) }
    }

    var inkLineStyle: InkLineStyle {
        didSet { defaults.set(inkLineStyle.rawValue, forKey: Keys.inkLineStyle) }
    }

    var doubleTapTogglesEraser: Bool {
        didSet { defaults.set(doubleTapTogglesEraser, forKey: Keys.doubleTapTogglesEraser) }
    }

    var showHoverPreview: Bool {
        didSet { defaults.set(showHoverPreview, forKey: Keys.showHoverPreview) }
    }

    var autoDeselectEraser: Bool {
        didSet { defaults.set(autoDeselectEraser, forKey: Keys.autoDeselectEraser) }
    }

    var toolbarDockPosition: ToolbarDockPosition {
        didSet { defaults.set(toolbarDockPosition.rawValue, forKey: Keys.toolbarDockPosition) }
    }

    var toolbarFloatingX: Double {
        didSet { defaults.set(toolbarFloatingX, forKey: Keys.toolbarFloatingX) }
    }

    var toolbarFloatingY: Double {
        didSet { defaults.set(toolbarFloatingY, forKey: Keys.toolbarFloatingY) }
    }

    var toolbarScale: Double {
        didSet { defaults.set(toolbarScale, forKey: Keys.toolbarScale) }
    }

    static let toolbarScaleRange: ClosedRange<Double> = 0.8...1.6
    static let defaultToolbarScale: Double = 1.2

    static func clampedToolbarScale(_ value: Double) -> Double {
        guard value.isFinite else { return defaultToolbarScale }
        return min(max(value, toolbarScaleRange.lowerBound), toolbarScaleRange.upperBound)
    }

    var highlighterTipStyle: HighlightTipStyle {
        didSet { defaults.set(highlighterTipStyle.rawValue, forKey: Keys.highlighterTipStyle) }
    }

    var highlighterStraightLineMode: Bool {
        didSet { defaults.set(highlighterStraightLineMode, forKey: Keys.highlighterStraightLineMode) }
    }

    var eraserTarget: EraserTarget {
        didSet { defaults.set(eraserTarget.rawValue, forKey: Keys.eraserTarget) }
    }

    var eraserWidth: Double {
        didSet { defaults.set(eraserWidth, forKey: Keys.eraserWidth) }
    }

    var lassoMode: LassoMode {
        didSet { defaults.set(lassoMode.rawValue, forKey: Keys.lassoMode) }
    }

    var laserStyle: LaserPointerStyle {
        didSet { defaults.set(laserStyle.rawValue, forKey: Keys.laserStyle) }
    }

    var laserSize: Double {
        didSet { defaults.set(laserSize, forKey: Keys.laserSize) }
    }

    var laserTrailDuration: Double {
        didSet { defaults.set(laserTrailDuration, forKey: Keys.laserTrailDuration) }
    }

    var customToolColors: [String] {
        didSet { defaults.set(customToolColors, forKey: Keys.customToolColors) }
    }

    var toolbarContextRowExpanded: Bool {
        didSet { defaults.set(toolbarContextRowExpanded, forKey: Keys.toolbarContextRowExpanded) }
    }

    var keepScreenAwake: Bool {
        didSet { defaults.set(keepScreenAwake, forKey: Keys.keepScreenAwake) }
    }

    var hideStatusBar: Bool {
        didSet { defaults.set(hideStatusBar, forKey: Keys.hideStatusBar) }
    }

    private enum Keys {
        static let defaultTemplate = "settings.defaultTemplate"
        static let defaultTheme = "settings.defaultTheme"
        static let pencilOnlyDrawing = "settings.pencilOnlyDrawing"
        static let palmRejectionSensitivity = "settings.palmRejectionSensitivity"
        static let autoShapeEnabled = "settings.autoShapeEnabled"
        static let stabilizationStrength = "settings.stabilizationStrength"
        static let inkLineStyle = "settings.inkLineStyle"
        static let doubleTapTogglesEraser = "settings.doubleTapTogglesEraser"
        static let showHoverPreview = "settings.showHoverPreview"
        static let autoDeselectEraser = "settings.autoDeselectEraser"
        static let toolbarDockPosition = "settings.toolbarDockPosition"
        static let toolbarFloatingX = "settings.toolbarFloatingX"
        static let toolbarFloatingY = "settings.toolbarFloatingY"
        static let toolbarScale = "settings.toolbarScale"
        static let highlighterTipStyle = "settings.highlighterTipStyle"
        static let highlighterStraightLineMode = "settings.highlighterStraightLineMode"
        static let eraserTarget = "settings.eraserTarget"
        static let eraserWidth = "settings.eraserWidth"
        static let lassoMode = "settings.lassoMode"
        static let laserStyle = "settings.laserStyle"
        static let laserSize = "settings.laserSize"
        static let laserTrailDuration = "settings.laserTrailDuration"
        static let customToolColors = "settings.customToolColors"
        static let toolbarContextRowExpanded = "settings.toolbarContextRowExpanded"
        static let keepScreenAwake = "settings.keepScreenAwake"
        static let hideStatusBar = "settings.hideStatusBar"
        static let didAlignTopToolbarRowV1 = "settings.didAlignTopToolbarRowV1"
    }

    init() {
        let tmplRaw = defaults.string(forKey: Keys.defaultTemplate) ?? PaperTemplate.ruledNarrow.rawValue
        self.defaultTemplate = PaperTemplate(rawValue: tmplRaw) ?? .ruledNarrow

        let themeRaw = defaults.string(forKey: Keys.defaultTheme) ?? PaperTheme.white.rawValue
        self.defaultTheme = PaperTheme(rawValue: themeRaw) ?? .white

        if defaults.object(forKey: Keys.pencilOnlyDrawing) == nil {
            self.pencilOnlyDrawing = true
        } else {
            self.pencilOnlyDrawing = defaults.bool(forKey: Keys.pencilOnlyDrawing)
        }

        let palmRaw = defaults.string(forKey: Keys.palmRejectionSensitivity) ?? PalmRejectionSensitivity.medium.rawValue
        self.palmRejectionSensitivity = PalmRejectionSensitivity(rawValue: palmRaw) ?? .medium

        if defaults.object(forKey: Keys.autoShapeEnabled) == nil {
            self.autoShapeEnabled = true
        } else {
            self.autoShapeEnabled = defaults.bool(forKey: Keys.autoShapeEnabled)
        }

        if defaults.object(forKey: Keys.stabilizationStrength) == nil {
            self.stabilizationStrength = 0.25
        } else {
            self.stabilizationStrength = defaults.double(forKey: Keys.stabilizationStrength)
        }

        let styleRaw = defaults.string(forKey: Keys.inkLineStyle) ?? InkLineStyle.solid.rawValue
        self.inkLineStyle = InkLineStyle(rawValue: styleRaw) ?? .solid

        if defaults.object(forKey: Keys.doubleTapTogglesEraser) == nil {
            self.doubleTapTogglesEraser = true
        } else {
            self.doubleTapTogglesEraser = defaults.bool(forKey: Keys.doubleTapTogglesEraser)
        }

        if defaults.object(forKey: Keys.showHoverPreview) == nil {
            self.showHoverPreview = true
        } else {
            self.showHoverPreview = defaults.bool(forKey: Keys.showHoverPreview)
        }

        if defaults.object(forKey: Keys.autoDeselectEraser) == nil {
            self.autoDeselectEraser = true
        } else {
            self.autoDeselectEraser = defaults.bool(forKey: Keys.autoDeselectEraser)
        }

        let dockRaw = defaults.string(forKey: Keys.toolbarDockPosition) ?? ToolbarDockPosition.top.rawValue
        self.toolbarDockPosition = ToolbarDockPosition(rawValue: dockRaw) ?? .top

        if defaults.object(forKey: Keys.toolbarFloatingX) == nil {
            self.toolbarFloatingX = 0.5
        } else {
            self.toolbarFloatingX = defaults.double(forKey: Keys.toolbarFloatingX)
        }

        if defaults.object(forKey: Keys.toolbarFloatingY) == nil {
            self.toolbarFloatingY = 0.08
        } else {
            self.toolbarFloatingY = defaults.double(forKey: Keys.toolbarFloatingY)
        }

        let tipRaw = defaults.string(forKey: Keys.highlighterTipStyle) ?? HighlightTipStyle.rounded.rawValue
        self.highlighterTipStyle = HighlightTipStyle(rawValue: tipRaw) ?? .rounded

        if defaults.object(forKey: Keys.highlighterStraightLineMode) == nil {
            self.highlighterStraightLineMode = false
        } else {
            self.highlighterStraightLineMode = defaults.bool(forKey: Keys.highlighterStraightLineMode)
        }

        let targetRaw = defaults.string(forKey: Keys.eraserTarget) ?? EraserTarget.all.rawValue
        self.eraserTarget = EraserTarget(rawValue: targetRaw) ?? .all

        if defaults.object(forKey: Keys.eraserWidth) == nil {
            self.eraserWidth = 18.0
        } else {
            self.eraserWidth = defaults.double(forKey: Keys.eraserWidth)
        }

        let lassoRaw = defaults.string(forKey: Keys.lassoMode) ?? LassoMode.freeform.rawValue
        self.lassoMode = LassoMode(rawValue: lassoRaw) ?? .freeform

        let laserRaw = defaults.string(forKey: Keys.laserStyle) ?? LaserPointerStyle.trail.rawValue
        self.laserStyle = LaserPointerStyle(rawValue: laserRaw) ?? .trail

        if defaults.object(forKey: Keys.laserSize) == nil {
            self.laserSize = 14.0
        } else {
            self.laserSize = defaults.double(forKey: Keys.laserSize)
        }

        if defaults.object(forKey: Keys.laserTrailDuration) == nil {
            self.laserTrailDuration = 0.9
        } else {
            self.laserTrailDuration = defaults.double(forKey: Keys.laserTrailDuration)
        }

        self.customToolColors = defaults.stringArray(forKey: Keys.customToolColors) ?? []

        if defaults.object(forKey: Keys.toolbarContextRowExpanded) == nil {
            self.toolbarContextRowExpanded = true
        } else {
            self.toolbarContextRowExpanded = defaults.bool(forKey: Keys.toolbarContextRowExpanded)
        }

        self.keepScreenAwake = defaults.bool(forKey: Keys.keepScreenAwake)
        self.hideStatusBar = defaults.bool(forKey: Keys.hideStatusBar)

        if defaults.object(forKey: Keys.toolbarScale) == nil {
            self.toolbarScale = AppSettings.defaultToolbarScale
        } else {
            self.toolbarScale = AppSettings.clampedToolbarScale(defaults.double(forKey: Keys.toolbarScale))
        }

        if !defaults.bool(forKey: Keys.didAlignTopToolbarRowV1) {
            defaults.set(true, forKey: Keys.didAlignTopToolbarRowV1)
            self.toolbarDockPosition = .top
            defaults.set(ToolbarDockPosition.top.rawValue, forKey: Keys.toolbarDockPosition)
        }
    }
}
