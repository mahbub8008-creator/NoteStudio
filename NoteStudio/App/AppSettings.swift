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

    private enum Keys {
        static let defaultTemplate = "settings.defaultTemplate"
        static let defaultTheme = "settings.defaultTheme"
        static let pencilOnlyDrawing = "settings.pencilOnlyDrawing"
        static let autoShapeEnabled = "settings.autoShapeEnabled"
        static let stabilizationStrength = "settings.stabilizationStrength"
        static let inkLineStyle = "settings.inkLineStyle"
        static let doubleTapTogglesEraser = "settings.doubleTapTogglesEraser"
        static let showHoverPreview = "settings.showHoverPreview"
        static let autoDeselectEraser = "settings.autoDeselectEraser"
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
    }
}
