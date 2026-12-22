import CoreGraphics
import Foundation
import Observation

enum ThumbnailSize: String, Codable, CaseIterable, Identifiable, Sendable {
    case small
    case medium
    case large

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        }
    }

    var iconName: String {
        switch self {
        case .small: return "square.grid.3x3"
        case .medium: return "square.grid.2x2"
        case .large: return "rectangle.grid.1x2"
        }
    }

    var noteColumnMinimum: CGFloat {
        switch self {
        case .small: return 130
        case .medium: return 200
        case .large: return 280
        }
    }

    var noteColumnMaximum: CGFloat {
        switch self {
        case .small: return 170
        case .medium: return 260
        case .large: return 380
        }
    }

    var noteGridSpacing: CGFloat {
        switch self {
        case .small: return 12
        case .medium: return 18
        case .large: return 22
        }
    }

    var noteThumbnailHeight: CGFloat {
        switch self {
        case .small: return 125
        case .medium: return 190
        case .large: return 275
        }
    }

    var pageColumnMinimum: CGFloat {
        switch self {
        case .small: return 105
        case .medium: return 155
        case .large: return 270
        }
    }

    var pageColumnMaximum: CGFloat {
        switch self {
        case .small: return 135
        case .medium: return 200
        case .large: return 420
        }
    }

    var pageGridSpacing: CGFloat {
        switch self {
        case .small: return 10
        case .medium: return 14
        case .large: return 20
        }
    }

    var pageThumbnailHeight: CGFloat {
        switch self {
        case .small: return 125
        case .medium: return 195
        case .large: return 340
        }
    }

    var pageRenderSize: CGSize {
        switch self {
        case .small: return CGSize(width: 180, height: 230)
        case .medium: return CGSize(width: 240, height: 310)
        case .large: return CGSize(width: 480, height: 620)
        }
    }
}

@Observable
final class AppSettings {
    static let shared = AppSettings()

    private let defaults: UserDefaults

    var defaultTemplate: PaperTemplate {
        didSet { defaults.set(defaultTemplate.rawValue, forKey: Keys.defaultTemplate) }
    }

    var defaultTheme: PaperTheme {
        didSet { defaults.set(defaultTheme.rawValue, forKey: Keys.defaultTheme) }
    }

    var defaultPaperSize: PaperSize {
        didSet { defaults.set(defaultPaperSize.rawValue, forKey: Keys.defaultPaperSize) }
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

    static let laserVanishDurationRange: ClosedRange<Double> = 0.5...15.0
    static let defaultLaserVanishDuration: Double = 3.0
    static let laserSizeRange: ClosedRange<Double> = 1.0...20.0
    static let defaultLaserSize: Double = 4.0

    static func clampedLaserVanishDuration(_ value: Double) -> Double {
        guard value.isFinite else { return defaultLaserVanishDuration }
        return min(max(value, laserVanishDurationRange.lowerBound), laserVanishDurationRange.upperBound)
    }

    var laserStyle: LaserPointerStyle {
        didSet { defaults.set(laserStyle.rawValue, forKey: Keys.laserStyle) }
    }

    var laserSize: Double {
        didSet { defaults.set(laserSize, forKey: Keys.laserSize) }
    }

    var laserTrailDuration: Double {
        didSet { defaults.set(AppSettings.clampedLaserVanishDuration(laserTrailDuration), forKey: Keys.laserTrailDuration) }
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

    var activeCanvasTool: CustomCanvasTool {
        didSet { defaults.set(activeCanvasTool.rawValue, forKey: Keys.activeCanvasTool) }
    }

    var previousNonEraserTool: CustomCanvasTool {
        didSet { defaults.set(previousNonEraserTool.rawValue, forKey: Keys.previousNonEraserTool) }
    }

    var toolMode: EditorToolMode {
        didSet { defaults.set(toolMode.rawValue, forKey: Keys.toolMode) }
    }

    var penStyle: CustomPenStyle {
        didSet { defaults.set(penStyle.rawValue, forKey: Keys.penStyle) }
    }

    var penColorHex: String {
        didSet { defaults.set(penColorHex, forKey: Keys.penColorHex) }
    }

    static let pointsPerPixel: Double = 0.75 // 96-DPI: 1 px = 72/96 pt
    static let penWidthPxRange: ClosedRange<Double> = 1.0...32.0
    static let defaultPenWidthPx: Double = 5.0

    static var penWidthPtRange: ClosedRange<Double> {
        (penWidthPxRange.lowerBound * pointsPerPixel)...(penWidthPxRange.upperBound * pointsPerPixel)
    }

    static var defaultPenWidthPt: Double {
        defaultPenWidthPx * pointsPerPixel
    }

    var penWidth: Double {
        didSet { defaults.set(penWidth, forKey: Keys.penWidth) }
    }

    var penPressureSensitivity: Double {
        didSet { defaults.set(min(1.0, max(0.0, penPressureSensitivity)), forKey: Keys.penPressureSensitivity) }
    }

    var penStraightLineMode: Bool {
        didSet { defaults.set(penStraightLineMode, forKey: Keys.penStraightLineMode) }
    }

    var highlighterColorHex: String {
        didSet { defaults.set(highlighterColorHex, forKey: Keys.highlighterColorHex) }
    }

    var highlighterWidth: Double {
        didSet { defaults.set(highlighterWidth, forKey: Keys.highlighterWidth) }
    }

    var highlighterOpacity: Double {
        didSet { defaults.set(highlighterOpacity, forKey: Keys.highlighterOpacity) }
    }

    var eraserStyle: EraserStyle {
        didSet { defaults.set(eraserStyle.rawValue, forKey: Keys.eraserStyle) }
    }

    var lassoIncludeInk: Bool {
        didSet { defaults.set(lassoIncludeInk, forKey: Keys.lassoIncludeInk) }
    }

    var lassoIncludeHighlights: Bool {
        didSet { defaults.set(lassoIncludeHighlights, forKey: Keys.lassoIncludeHighlights) }
    }

    var laserColorHex: String {
        didSet { defaults.set(laserColorHex, forKey: Keys.laserColorHex) }
    }

    var tapeColorHex: String {
        didSet { defaults.set(tapeColorHex, forKey: Keys.tapeColorHex) }
    }

    var tapePattern: TapePattern {
        didSet { defaults.set(tapePattern.rawValue, forKey: Keys.tapePattern) }
    }

    var stickyNoteColorHex: String {
        didSet { defaults.set(stickyNoteColorHex, forKey: Keys.stickyNoteColorHex) }
    }

    var stickyNoteLined: Bool {
        didSet { defaults.set(stickyNoteLined, forKey: Keys.stickyNoteLined) }
    }

    var stickyNoteIconSize: Double {
        didSet { defaults.set(StickyNoteOverlay.clampedCollapsedIconSize(stickyNoteIconSize), forKey: Keys.stickyNoteIconSize) }
    }

    var notesThumbnailSize: ThumbnailSize {
        didSet { defaults.set(notesThumbnailSize.rawValue, forKey: Keys.notesThumbnailSize) }
    }

    var pagesThumbnailSize: ThumbnailSize {
        didSet { defaults.set(pagesThumbnailSize.rawValue, forKey: Keys.pagesThumbnailSize) }
    }

    var googleDriveClientID: String {
        didSet { defaults.set(googleDriveClientID, forKey: Keys.googleDriveClientID) }
    }

    var googleDriveAutoBackupEnabled: Bool {
        didSet { defaults.set(googleDriveAutoBackupEnabled, forKey: Keys.googleDriveAutoBackupEnabled) }
    }

    var googleDriveBackupFrequency: GoogleDriveBackupFrequency {
        didSet { defaults.set(googleDriveBackupFrequency.rawValue, forKey: Keys.googleDriveBackupFrequency) }
    }

    var googleDriveIncludePDFs: Bool {
        didSet { defaults.set(googleDriveIncludePDFs, forKey: Keys.googleDriveIncludePDFs) }
    }

    var googleDriveLastBackupDate: Date? {
        didSet {
            if let date = googleDriveLastBackupDate {
                defaults.set(date.timeIntervalSince1970, forKey: Keys.googleDriveLastBackupTimestamp)
            } else {
                defaults.removeObject(forKey: Keys.googleDriveLastBackupTimestamp)
            }
        }
    }

    private enum Keys {
        static let defaultTemplate = "settings.defaultTemplate"
        static let defaultTheme = "settings.defaultTheme"
        static let defaultPaperSize = "settings.defaultPaperSize"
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
        static let activeCanvasTool = "settings.activeCanvasTool"
        static let previousNonEraserTool = "settings.previousNonEraserTool"
        static let toolMode = "settings.toolMode"
        static let penStyle = "settings.penStyle"
        static let penColorHex = "settings.penColorHex"
        static let penWidth = "settings.penWidth"
        static let penPressureSensitivity = "settings.penPressureSensitivity"
        static let penStraightLineMode = "settings.penStraightLineMode"
        static let highlighterColorHex = "settings.highlighterColorHex"
        static let highlighterWidth = "settings.highlighterWidth"
        static let highlighterOpacity = "settings.highlighterOpacity"
        static let eraserStyle = "settings.eraserStyle"
        static let lassoIncludeInk = "settings.lassoIncludeInk"
        static let lassoIncludeHighlights = "settings.lassoIncludeHighlights"
        static let laserColorHex = "settings.laserColorHex"
        static let tapeColorHex = "settings.tapeColorHex"
        static let tapePattern = "settings.tapePattern"
        static let stickyNoteColorHex = "settings.stickyNoteColorHex"
        static let stickyNoteLined = "settings.stickyNoteLined"
        static let stickyNoteIconSize = "settings.stickyNoteIconSize"
        static let notesThumbnailSize = "settings.notesThumbnailSize"
        static let pagesThumbnailSize = "settings.pagesThumbnailSize"
        static let googleDriveClientID = "settings.googleDriveClientID"
        static let googleDriveAutoBackupEnabled = "settings.googleDriveAutoBackupEnabled"
        static let googleDriveBackupFrequency = "settings.googleDriveBackupFrequency"
        static let googleDriveIncludePDFs = "settings.googleDriveIncludePDFs"
        static let googleDriveLastBackupTimestamp = "settings.googleDriveLastBackupTimestamp"
        static let didAlignTopToolbarRowV1 = "settings.didAlignTopToolbarRowV1"
        static let didMigrateMonolineLaserV1 = "settings.didMigrateMonolineLaserV1"
    }

    private static func loadDouble(
        from defaults: UserDefaults,
        key: String,
        default defaultValue: Double,
        range: ClosedRange<Double>
    ) -> Double {
        guard defaults.object(forKey: key) != nil else { return defaultValue }
        let value = defaults.double(forKey: key)
        guard value.isFinite else { return defaultValue }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    private static func loadNonEmptyString(
        from defaults: UserDefaults,
        key: String,
        default defaultValue: String
    ) -> String {
        if let value = defaults.string(forKey: key), !value.isEmpty {
            return value
        }
        return defaultValue
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        let tmplRaw = defaults.string(forKey: Keys.defaultTemplate) ?? PaperTemplate.ruledNarrow.rawValue
        self.defaultTemplate = PaperTemplate(rawValue: tmplRaw) ?? .ruledNarrow

        let themeRaw = defaults.string(forKey: Keys.defaultTheme) ?? PaperTheme.white.rawValue
        self.defaultTheme = PaperTheme(rawValue: themeRaw) ?? .white

        let paperSizeRaw = defaults.string(forKey: Keys.defaultPaperSize) ?? PaperSize.letter.rawValue
        self.defaultPaperSize = PaperSize(rawValue: paperSizeRaw) ?? .letter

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

        self.laserSize = AppSettings.loadDouble(
            from: defaults,
            key: Keys.laserSize,
            default: AppSettings.defaultLaserSize,
            range: AppSettings.laserSizeRange
        )

        self.laserTrailDuration = AppSettings.loadDouble(
            from: defaults,
            key: Keys.laserTrailDuration,
            default: AppSettings.defaultLaserVanishDuration,
            range: AppSettings.laserVanishDurationRange
        )

        self.customToolColors = defaults.stringArray(forKey: Keys.customToolColors) ?? []

        if defaults.object(forKey: Keys.toolbarContextRowExpanded) == nil {
            self.toolbarContextRowExpanded = true
        } else {
            self.toolbarContextRowExpanded = defaults.bool(forKey: Keys.toolbarContextRowExpanded)
        }

        self.keepScreenAwake = defaults.bool(forKey: Keys.keepScreenAwake)
        self.hideStatusBar = defaults.bool(forKey: Keys.hideStatusBar)

        let activeToolRaw = defaults.string(forKey: Keys.activeCanvasTool) ?? CustomCanvasTool.pen.rawValue
        self.activeCanvasTool = CustomCanvasTool(rawValue: activeToolRaw) ?? .pen

        let prevToolRaw = defaults.string(forKey: Keys.previousNonEraserTool) ?? CustomCanvasTool.pen.rawValue
        let parsedPrevTool = CustomCanvasTool(rawValue: prevToolRaw) ?? .pen
        self.previousNonEraserTool = (parsedPrevTool == .eraser || parsedPrevTool == .laser) ? .pen : parsedPrevTool

        let toolModeRaw = defaults.string(forKey: Keys.toolMode) ?? EditorToolMode.draw.rawValue
        self.toolMode = EditorToolMode(rawValue: toolModeRaw) ?? .draw

        let penStyleRaw = defaults.string(forKey: Keys.penStyle) ?? CustomPenStyle.pen.rawValue
        self.penStyle = CustomPenStyle(rawValue: penStyleRaw) ?? .pen

        self.penColorHex = AppSettings.loadNonEmptyString(from: defaults, key: Keys.penColorHex, default: "#111827")
        self.penWidth = AppSettings.loadDouble(
            from: defaults,
            key: Keys.penWidth,
            default: AppSettings.defaultPenWidthPt,
            range: AppSettings.penWidthPtRange
        )
        self.penPressureSensitivity = AppSettings.loadDouble(from: defaults, key: Keys.penPressureSensitivity, default: 0.65, range: 0.0...1.0)
        self.penStraightLineMode = defaults.object(forKey: Keys.penStraightLineMode) == nil
            ? false
            : defaults.bool(forKey: Keys.penStraightLineMode)

        self.highlighterColorHex = AppSettings.loadNonEmptyString(from: defaults, key: Keys.highlighterColorHex, default: "#FFE600")
        self.highlighterWidth = AppSettings.loadDouble(from: defaults, key: Keys.highlighterWidth, default: 20.0, range: 4.0...64.0)
        self.highlighterOpacity = AppSettings.loadDouble(from: defaults, key: Keys.highlighterOpacity, default: 0.42, range: 0.10...0.90)

        let eraserStyleRaw = defaults.string(forKey: Keys.eraserStyle) ?? EraserStyle.vector.rawValue
        self.eraserStyle = EraserStyle(rawValue: eraserStyleRaw) ?? .vector

        self.lassoIncludeInk = defaults.object(forKey: Keys.lassoIncludeInk) == nil
            ? true
            : defaults.bool(forKey: Keys.lassoIncludeInk)
        self.lassoIncludeHighlights = defaults.object(forKey: Keys.lassoIncludeHighlights) == nil
            ? true
            : defaults.bool(forKey: Keys.lassoIncludeHighlights)

        self.laserColorHex = AppSettings.loadNonEmptyString(from: defaults, key: Keys.laserColorHex, default: "#FF2D55")
        self.tapeColorHex = AppSettings.loadNonEmptyString(from: defaults, key: Keys.tapeColorHex, default: "#F59E0B")

        let tapePatternRaw = defaults.string(forKey: Keys.tapePattern) ?? TapePattern.striped.rawValue
        self.tapePattern = TapePattern(rawValue: tapePatternRaw) ?? .striped

        self.stickyNoteColorHex = AppSettings.loadNonEmptyString(
            from: defaults,
            key: Keys.stickyNoteColorHex,
            default: StickyNoteOverlay.defaultColorHex
        )
        self.stickyNoteLined = defaults.object(forKey: Keys.stickyNoteLined) == nil
            ? true
            : defaults.bool(forKey: Keys.stickyNoteLined)
        self.stickyNoteIconSize = AppSettings.loadDouble(
            from: defaults,
            key: Keys.stickyNoteIconSize,
            default: StickyNoteOverlay.defaultCollapsedIconSize,
            range: StickyNoteOverlay.collapsedIconSizeRange
        )

        let notesThumbRaw = defaults.string(forKey: Keys.notesThumbnailSize) ?? ThumbnailSize.medium.rawValue
        self.notesThumbnailSize = ThumbnailSize(rawValue: notesThumbRaw) ?? .medium

        let pagesThumbRaw = defaults.string(forKey: Keys.pagesThumbnailSize) ?? ThumbnailSize.medium.rawValue
        self.pagesThumbnailSize = ThumbnailSize(rawValue: pagesThumbRaw) ?? .medium

        self.googleDriveClientID = defaults.string(forKey: Keys.googleDriveClientID) ?? ""
        self.googleDriveAutoBackupEnabled = defaults.bool(forKey: Keys.googleDriveAutoBackupEnabled)
        let gdFreqRaw = defaults.string(forKey: Keys.googleDriveBackupFrequency) ?? GoogleDriveBackupFrequency.daily.rawValue
        self.googleDriveBackupFrequency = GoogleDriveBackupFrequency(rawValue: gdFreqRaw) ?? .daily
        if defaults.object(forKey: Keys.googleDriveIncludePDFs) == nil {
            self.googleDriveIncludePDFs = true
        } else {
            self.googleDriveIncludePDFs = defaults.bool(forKey: Keys.googleDriveIncludePDFs)
        }
        if defaults.object(forKey: Keys.googleDriveLastBackupTimestamp) != nil {
            let ts = defaults.double(forKey: Keys.googleDriveLastBackupTimestamp)
            self.googleDriveLastBackupDate = ts > 0 ? Date(timeIntervalSince1970: ts) : nil
        } else {
            self.googleDriveLastBackupDate = nil
        }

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

        if !defaults.bool(forKey: Keys.didMigrateMonolineLaserV1) {
            defaults.set(true, forKey: Keys.didMigrateMonolineLaserV1)
            if defaults.object(forKey: Keys.laserTrailDuration) != nil {
                self.laserTrailDuration = AppSettings.defaultLaserVanishDuration
                defaults.set(self.laserTrailDuration, forKey: Keys.laserTrailDuration)
            }
            if defaults.object(forKey: Keys.laserSize) != nil {
                self.laserSize = AppSettings.defaultLaserSize
                defaults.set(self.laserSize, forKey: Keys.laserSize)
            }
        }
    }
}
