import PDFKit
import PencilKit
import SwiftUI
import UIKit

final class SinglePageCanvasUIView: UIView, PKCanvasViewDelegate, UIPencilInteractionDelegate, UIGestureRecognizerDelegate {
    let pageID: UUID
    var noteID: UUID?
    let templateView = PaperTemplateUIView()
    let canvasView = PKCanvasView()
    let laserView = LaserPointerOverlayView()
    let boxLassoView = BoxLassoOverlayView()

    private let highlightState = HighlighterRenderState()
    private var highlighterHost: UIHostingController<HighlighterRenderView>?

    var showTemplateBackground: Bool = true {
        didSet {
            templateView.isHidden = !showTemplateBackground
            backgroundColor = showTemplateBackground ? templateView.theme.backgroundColor : .clear
        }
    }

    var autoShapeEnabled: Bool = true
    var stabilizationStrength: Double = 0.25
    var inkLineStyle: InkLineStyle = .solid
    var doubleTapTogglesEraser: Bool = true
    var showHoverPreview: Bool = true
    var pencilOnlyDrawing: Bool = true {
        didSet {
            canvasView.drawingPolicy = pencilOnlyDrawing ? .pencilOnly : .anyInput
            boxLassoView.pencilOnly = pencilOnlyDrawing
        }
    }

    var activeTool: CustomCanvasTool = .pen
    var highlighterColorHex: String = "#FFE600"
    var highlighterWidth: CGFloat = 20.0
    var highlighterOpacity: CGFloat = 0.42
    var highlighterTipStyle: HighlightTipStyle = .rounded
    var highlighterStraightLineMode: Bool = false

    var eraserStyle: EraserStyle = .vector
    var eraserTarget: EraserTarget = .all
    var eraserWidth: CGFloat = 18.0

    var lassoMode: LassoMode = .freeform
    var lassoIncludeInk: Bool = true
    var lassoIncludeHighlights: Bool = true

    var onDrawingChanged: ((PKDrawing) -> Void)?
    var onHighlightsChanged: (([HighlightStroke]) -> Void)?
    var onCanvasBecameActive: ((PKCanvasView) -> Void)?
    var onDidEndUsingTool: (() -> Void)?
    var onPencilDoubleTap: (() -> Void)?
    var onDoubleTapFitToWindow: (() -> Void)? {
        didSet {
            doubleTapFitGesture?.isEnabled = (onDoubleTapFitToWindow != nil)
        }
    }
    var onStrokeApproachedEdge: ((CGRect) -> Void)?
    var snapshotPDFPageProvider: (() -> (page: PDFPage, displayBox: PDFDisplayBox)?)?
    var snapshotOverlaysProvider: (() -> (noteID: UUID, payload: PageOverlaysPayload)?)?

    var highlightStrokes: [HighlightStroke] {
        highlightState.strokes
    }

    private(set) var hasUnsavedDrawingChanges: Bool = false
    private(set) var hasUnsavedHighlightChanges: Bool = false

    func markSaved() {
        hasUnsavedDrawingChanges = false
        hasUnsavedHighlightChanges = false
    }

    private enum LastDrawnKind {
        case none
        case ink
        case highlight
    }

    private var lastDrawnKind: LastDrawnKind = .none
    private var isProgrammaticUpdate = false
    private var lastSubmittedStrokeCount = 0
    private var activeStrokeEndedAt: Date?

    private let hoverRingLayer = CAShapeLayer()
    private var touchTrackerGesture: StrokeHoldTrackerGesture?
    private var highlighterGesture: HighlighterStrokeGesture?
    private var highlightEraserGesture: HighlightEraserGesture?
    private var doubleTapFitGesture: UITapGestureRecognizer?

    private let fallbackUndoManager = UndoManager()
    private var activeUndoManager: UndoManager {
        canvasView.undoManager ?? fallbackUndoManager
    }

    private var selectedInkIndices = IndexSet()
    private var selectedHighlightIndices = IndexSet()
    private var boxTransformSnapshot: (PKDrawing, [HighlightStroke])?

    init(pageID: UUID) {
        self.pageID = pageID
        super.init(frame: .zero)
        setupHierarchy()
        wireBoxLassoCallbacks()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        var current = superview
        while let view = current {
            if let scrollView = view as? UIScrollView, !(scrollView is PKCanvasView) {
                let hasGuard = (scrollView.gestureRecognizers?.contains { $0 is PalmRejectionGestureRecognizer } ?? false)
                    || (scrollView.superview?.gestureRecognizers?.contains { $0 is PalmRejectionGestureRecognizer } ?? false)
                if !hasGuard {
                    PalmRejectionGestureRecognizer.installIfNeeded(on: scrollView)
                }
                break
            }
            current = view.superview
        }
    }

    private func shouldAcceptCanvasToolTouch(_ touch: UITouch) -> Bool {
        if touch.type == .pencil { return true }
        if pencilOnlyDrawing { return false }
        guard touch.type == .direct else { return true }
        let loc = touch.location(in: self)
        return PalmTouchClassifier.evaluateDirectTouch(
            sensitivity: AppSettings.shared.palmRejectionSensitivity,
            location: loc,
            startLocation: loc,
            majorRadius: touch.majorRadius,
            isStylusWriting: StylusActivityTracker.shared.isStylusWriting()
        ) != .reject
    }

    private func setupHierarchy() {
        backgroundColor = .clear
        templateView.translatesAutoresizingMaskIntoConstraints = false
        canvasView.translatesAutoresizingMaskIntoConstraints = false
        boxLassoView.translatesAutoresizingMaskIntoConstraints = false
        laserView.translatesAutoresizingMaskIntoConstraints = false

        let host = UIHostingController(rootView: HighlighterRenderView(state: highlightState))
        host.view.backgroundColor = .clear
        host.view.isOpaque = false
        host.view.isUserInteractionEnabled = false
        host.view.translatesAutoresizingMaskIntoConstraints = false
        self.highlighterHost = host

        addSubview(templateView)
        addSubview(host.view)
        addSubview(canvasView)
        addSubview(boxLassoView)
        addSubview(laserView)

        NSLayoutConstraint.activate([
            templateView.topAnchor.constraint(equalTo: topAnchor),
            templateView.leadingAnchor.constraint(equalTo: leadingAnchor),
            templateView.trailingAnchor.constraint(equalTo: trailingAnchor),
            templateView.bottomAnchor.constraint(equalTo: bottomAnchor),

            host.view.topAnchor.constraint(equalTo: topAnchor),
            host.view.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: bottomAnchor),

            canvasView.topAnchor.constraint(equalTo: topAnchor),
            canvasView.leadingAnchor.constraint(equalTo: leadingAnchor),
            canvasView.trailingAnchor.constraint(equalTo: trailingAnchor),
            canvasView.bottomAnchor.constraint(equalTo: bottomAnchor),

            boxLassoView.topAnchor.constraint(equalTo: topAnchor),
            boxLassoView.leadingAnchor.constraint(equalTo: leadingAnchor),
            boxLassoView.trailingAnchor.constraint(equalTo: trailingAnchor),
            boxLassoView.bottomAnchor.constraint(equalTo: bottomAnchor),

            laserView.topAnchor.constraint(equalTo: topAnchor),
            laserView.leadingAnchor.constraint(equalTo: leadingAnchor),
            laserView.trailingAnchor.constraint(equalTo: trailingAnchor),
            laserView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        canvasView.backgroundColor = .clear
        canvasView.isOpaque = false
        canvasView.delegate = self

        boxLassoView.isHidden = true
        laserView.isUserInteractionEnabled = false
        laserView.onBecameActive = { [weak self] in
            guard let self else { return }
            self.onCanvasBecameActive?(self.canvasView)
        }

        let pencilInteraction = UIPencilInteraction()
        pencilInteraction.delegate = self
        canvasView.addInteraction(pencilInteraction)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)

        let tracker = StrokeHoldTrackerGesture(target: self, action: nil)
        tracker.delegate = self
        tracker.cancelsTouchesInView = false
        tracker.delaysTouchesBegan = false
        tracker.delaysTouchesEnded = false
        tracker.onHoldFinished = { [weak self] heldLongEnough in
            self?.activeStrokeEndedAt = heldLongEnough ? Date() : nil
        }
        canvasView.addGestureRecognizer(tracker)
        self.touchTrackerGesture = tracker

        let hlGesture = HighlighterStrokeGesture(target: self, action: #selector(handleHighlighterGesture(_:)))
        hlGesture.delegate = self
        hlGesture.cancelsTouchesInView = true
        hlGesture.delaysTouchesBegan = false
        hlGesture.delaysTouchesEnded = false
        hlGesture.isEnabled = false
        hlGesture.shouldAcceptTouch = { [weak self] touch in
            self?.shouldAcceptCanvasToolTouch(touch) ?? false
        }
        hlGesture.onHoldStraightened = { [weak self] start, current in
            self?.updateLiveHighlighterPreview(from: start, to: current, straightLine: true)
        }
        addGestureRecognizer(hlGesture)
        self.highlighterGesture = hlGesture

        let hlEraser = HighlightEraserGesture(target: self, action: #selector(handleHighlightEraserGesture(_:)))
        hlEraser.delegate = self
        hlEraser.cancelsTouchesInView = false
        hlEraser.delaysTouchesBegan = false
        hlEraser.delaysTouchesEnded = false
        hlEraser.isEnabled = false
        hlEraser.shouldAcceptTouch = { [weak self] touch in
            self?.shouldAcceptCanvasToolTouch(touch) ?? false
        }
        addGestureRecognizer(hlEraser)
        self.highlightEraserGesture = hlEraser

        let doubleTapFit = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTapFit(_:)))
        doubleTapFit.numberOfTapsRequired = 2
        doubleTapFit.numberOfTouchesRequired = 1
        doubleTapFit.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        doubleTapFit.cancelsTouchesInView = false
        doubleTapFit.delaysTouchesBegan = false
        doubleTapFit.delaysTouchesEnded = false
        doubleTapFit.delegate = self
        doubleTapFit.isEnabled = (onDoubleTapFitToWindow != nil)
        addGestureRecognizer(doubleTapFit)
        self.doubleTapFitGesture = doubleTapFit

        hoverRingLayer.fillColor = UIColor.clear.cgColor
        hoverRingLayer.strokeColor = UIColor.systemBlue.withAlphaComponent(0.55).cgColor
        hoverRingLayer.lineWidth = 1.25
        hoverRingLayer.isHidden = true
        layer.addSublayer(hoverRingLayer)
    }

    func applyDrawing(_ drawing: PKDrawing) {
        applyDrawingInternal(drawing, markDirty: false)
    }

    private func applyDrawingInternal(_ drawing: PKDrawing, markDirty: Bool) {
        isProgrammaticUpdate = true
        defer { isProgrammaticUpdate = false }
        canvasView.drawing = drawing
        lastSubmittedStrokeCount = drawing.strokes.count
        if !markDirty {
            hasUnsavedDrawingChanges = false
        } else {
            hasUnsavedDrawingChanges = true
        }
    }

    func applyHighlights(_ strokes: [HighlightStroke]) {
        highlightState.strokes = strokes
        highlightState.activeStroke = nil
        hasUnsavedHighlightChanges = false
    }

    func applyTemplate(_ template: PaperTemplate, theme: PaperTheme) {
        templateView.template = template
        templateView.theme = theme
        highlightState.isDarkPaper = showTemplateBackground && theme.isDark
        if showTemplateBackground {
            backgroundColor = theme.backgroundColor
        }
    }

    func applySessionConfig(
        session: EditorSessionController,
        settings: AppSettings,
        isDarkPaper: Bool? = nil
    ) {
        autoShapeEnabled = settings.autoShapeEnabled
        stabilizationStrength = settings.stabilizationStrength
        inkLineStyle = settings.inkLineStyle
        doubleTapTogglesEraser = settings.doubleTapTogglesEraser
        showHoverPreview = settings.showHoverPreview
        pencilOnlyDrawing = settings.pencilOnlyDrawing

        if let isDarkPaper {
            highlightState.isDarkPaper = isDarkPaper
        }

        activeTool = session.activeCanvasTool
        highlighterColorHex = session.highlighterColorHex
        highlighterWidth = session.highlighterWidth
        highlighterOpacity = session.highlighterOpacity
        highlighterTipStyle = session.highlighterTipStyle
        highlighterStraightLineMode = session.highlighterStraightLineMode

        eraserStyle = session.eraserStyle
        eraserTarget = session.eraserTarget
        eraserWidth = session.eraserWidth

        let previousLassoMode = lassoMode
        lassoMode = session.lassoMode
        lassoIncludeInk = session.lassoIncludeInk
        lassoIncludeHighlights = session.lassoIncludeHighlights

        laserView.laserStyle = session.laserStyle
        laserView.laserColor = UIColor(hex: session.laserColorHex)
        laserView.laserSize = session.laserSize
        laserView.trailDuration = session.laserTrailDuration

        canvasView.tool = session.currentPKTool
        canvasView.isRulerActive = session.isRulerActive

        let isDrawMode = (session.toolMode == .draw)
        isUserInteractionEnabled = isDrawMode

        let isHighlighterActive = isDrawMode && session.activeCanvasTool == .highlighter
        let isHighlightEraserActive = isDrawMode && session.activeCanvasTool == .eraser && session.eraserTarget != .inkOnly
        let isLassoActive = isDrawMode && session.activeCanvasTool == .lasso
        let isLaserActive = isDrawMode && session.activeCanvasTool == .laser

        highlighterGesture?.isEnabled = isHighlighterActive
        highlightEraserGesture?.isEnabled = isHighlightEraserActive
        highlightEraserGesture?.cancelsTouchesInView = (session.eraserTarget == .highlighterOnly)

        boxLassoView.lassoMode = session.lassoMode
        boxLassoView.isHidden = !isLassoActive
        boxLassoView.isUserInteractionEnabled = isLassoActive
        if !isLassoActive || previousLassoMode != session.lassoMode {
            clearBoxSelection()
        }

        laserView.isUserInteractionEnabled = isLaserActive

        let enablePKCanvasGesture: Bool
        if !isDrawMode {
            enablePKCanvasGesture = false
        } else {
            switch session.activeCanvasTool {
            case .pen:
                enablePKCanvasGesture = true
            case .highlighter:
                enablePKCanvasGesture = false
            case .eraser:
                enablePKCanvasGesture = (session.eraserTarget != .highlighterOnly)
            case .lasso:
                enablePKCanvasGesture = false
            case .laser:
                enablePKCanvasGesture = false
            }
        }
        canvasView.drawingGestureRecognizer.isEnabled = enablePKCanvasGesture
    }

    // MARK: - Undo / Redo

    func performUndo() {
        activeUndoManager.undo()
        clearBoxSelection()
    }

    func performRedo() {
        activeUndoManager.redo()
        clearBoxSelection()
    }

    private func setHighlightsWithUndo(_ newStrokes: [HighlightStroke], actionName: String) {
        let oldStrokes = highlightState.strokes
        guard oldStrokes != newStrokes else { return }
        applyHighlightsState(newStrokes, notify: true)
        activeUndoManager.registerUndo(withTarget: self) { target in
            target.setHighlightsWithUndo(oldStrokes, actionName: actionName)
        }
        activeUndoManager.setActionName(actionName)
    }

    private func applyHighlightsState(_ strokes: [HighlightStroke], notify: Bool) {
        highlightState.strokes = strokes
        highlightState.activeStroke = nil
        if notify {
            hasUnsavedHighlightChanges = true
            onHighlightsChanged?(strokes)
        }
    }

    private func registerCombinedUndo(
        oldDrawing: PKDrawing,
        oldHighlights: [HighlightStroke],
        newDrawing: PKDrawing,
        newHighlights: [HighlightStroke],
        actionName: String
    ) {
        activeUndoManager.registerUndo(withTarget: self) { target in
            target.applyCombinedState(
                drawing: oldDrawing,
                highlights: oldHighlights,
                counterpartDrawing: newDrawing,
                counterpartHighlights: newHighlights,
                actionName: actionName
            )
        }
        activeUndoManager.setActionName(actionName)
    }

    private func applyCombinedState(
        drawing: PKDrawing,
        highlights: [HighlightStroke],
        counterpartDrawing: PKDrawing,
        counterpartHighlights: [HighlightStroke],
        actionName: String
    ) {
        applyDrawingInternal(drawing, markDirty: true)
        applyHighlightsState(highlights, notify: true)
        onDrawingChanged?(drawing)
        clearBoxSelection()

        activeUndoManager.registerUndo(withTarget: self) { target in
            target.applyCombinedState(
                drawing: counterpartDrawing,
                highlights: counterpartHighlights,
                counterpartDrawing: drawing,
                counterpartHighlights: highlights,
                actionName: actionName
            )
        }
        activeUndoManager.setActionName(actionName)
    }

    // MARK: - Snap Shape / Straighten

    @discardableResult
    func snapLastStroke() -> Bool {
        if lastDrawnKind == .highlight, var lastHighlight = highlightState.strokes.last, !lastHighlight.isStraightLine {
            guard let start = lastHighlight.points.first?.cgPoint,
                  let end = lastHighlight.points.last?.cgPoint,
                  hypot(end.x - start.x, end.y - start.y) >= 16.0 else {
                return false
            }
            lastHighlight.points = HighlightStrokeProcessor.straightenedPoints(from: start, to: end)
            lastHighlight.isStraightLine = true
            var updated = highlightState.strokes
            updated[updated.count - 1] = lastHighlight
            setHighlightsWithUndo(updated, actionName: "Straighten Highlight")
            return true
        }

        var strokes = canvasView.drawing.strokes
        guard let last = strokes.last,
              let snapped = ShapeAndInkProcessor.recognizeShapeIfApplicable(last) else {
            return false
        }
        let finalStrokes = ShapeAndInkProcessor.convertToStyledStrokes(snapped, style: inkLineStyle)
        strokes.removeLast()
        strokes.append(contentsOf: finalStrokes)
        isProgrammaticUpdate = true
        defer { isProgrammaticUpdate = false }
        canvasView.drawing = PKDrawing(strokes: strokes)
        lastSubmittedStrokeCount = strokes.count
        hasUnsavedDrawingChanges = true
        onDrawingChanged?(canvasView.drawing)
        return true
    }

    // MARK: - Highlighter Gesture Handling

    @objc private func handleHighlighterGesture(_ recognizer: HighlighterStrokeGesture) {
        let pt = recognizer.location(in: self)

        switch recognizer.state {
        case .began:
            onCanvasBecameActive?(canvasView)
            recognizer.beginStroke(at: pt)
            updateLiveHighlighterPreview(from: pt, to: pt, straightLine: highlighterStraightLineMode)

        case .changed:
            recognizer.appendPoint(pt)
            if recognizer.isStraightened || highlighterStraightLineMode {
                updateLiveHighlighterPreview(
                    from: recognizer.startPoint,
                    to: pt,
                    straightLine: true
                )
            } else {
                highlightState.activeStroke = HighlightStroke(
                    points: recognizer.rawPoints.map(HighlightPoint.init),
                    colorHex: highlighterColorHex,
                    width: Double(highlighterWidth),
                    opacity: Double(highlighterOpacity),
                    tipStyle: highlighterTipStyle,
                    isStraightLine: false
                )
            }

        case .ended:
            let finalPoints: [HighlightPoint]
            let isStraight = recognizer.isStraightened || highlighterStraightLineMode
            if isStraight {
                finalPoints = HighlightStrokeProcessor.straightenedPoints(from: recognizer.startPoint, to: pt)
            } else {
                finalPoints = HighlightStrokeProcessor.smoothFreehandPoints(recognizer.rawPoints, passes: 2)
            }
            highlightState.activeStroke = nil

            guard !finalPoints.isEmpty else { return }
            let newStroke = HighlightStroke(
                points: finalPoints,
                colorHex: highlighterColorHex,
                width: Double(highlighterWidth),
                opacity: Double(highlighterOpacity),
                tipStyle: highlighterTipStyle,
                isStraightLine: isStraight
            )
            var updated = highlightState.strokes
            updated.append(newStroke)
            lastDrawnKind = .highlight
            setHighlightsWithUndo(updated, actionName: "Highlight")
            onStrokeApproachedEdge?(newStroke.boundingBox)

        case .cancelled, .failed:
            highlightState.activeStroke = nil

        default:
            break
        }
    }

    private func updateLiveHighlighterPreview(from start: CGPoint, to end: CGPoint, straightLine: Bool) {
        let points: [HighlightPoint] = straightLine
            ? HighlightStrokeProcessor.straightenedPoints(from: start, to: end)
            : [HighlightPoint(start), HighlightPoint(end)]
        highlightState.activeStroke = HighlightStroke(
            points: points,
            colorHex: highlighterColorHex,
            width: Double(highlighterWidth),
            opacity: Double(highlighterOpacity),
            tipStyle: highlighterTipStyle,
            isStraightLine: straightLine
        )
    }

    // MARK: - Highlight Eraser Gesture Handling

    @objc private func handleHighlightEraserGesture(_ recognizer: HighlightEraserGesture) {
        let pt = recognizer.location(in: self)
        let radius = max(4.0, eraserWidth * 0.5)

        switch recognizer.state {
        case .began:
            onCanvasBecameActive?(canvasView)
            recognizer.preEraseSnapshot = highlightState.strokes
            recognizer.eraserPoints = [pt]
            let preview = HighlightStrokeProcessor.eraseStrokes(
                recognizer.preEraseSnapshot,
                along: recognizer.eraserPoints,
                style: eraserStyle,
                eraserRadius: radius
            )
            applyHighlightsState(preview, notify: false)

        case .changed:
            if let last = recognizer.eraserPoints.last, hypot(pt.x - last.x, pt.y - last.y) >= 3.0 {
                recognizer.eraserPoints.append(pt)
                let preview = HighlightStrokeProcessor.eraseStrokes(
                    recognizer.preEraseSnapshot,
                    along: recognizer.eraserPoints,
                    style: eraserStyle,
                    eraserRadius: radius
                )
                applyHighlightsState(preview, notify: false)
            }

        case .ended:
            let finalStrokes = HighlightStrokeProcessor.eraseStrokes(
                recognizer.preEraseSnapshot,
                along: recognizer.eraserPoints,
                style: eraserStyle,
                eraserRadius: radius
            )
            let oldStrokes = recognizer.preEraseSnapshot
            if oldStrokes != finalStrokes {
                applyHighlightsState(finalStrokes, notify: true)
                activeUndoManager.registerUndo(withTarget: self) { target in
                    target.setHighlightsWithUndo(oldStrokes, actionName: "Erase Highlight")
                }
                activeUndoManager.setActionName("Erase Highlight")
            }
            if eraserTarget == .highlighterOnly {
                DispatchQueue.main.async { [weak self] in
                    self?.onDidEndUsingTool?()
                }
            }

        case .cancelled, .failed:
            applyHighlightsState(recognizer.preEraseSnapshot, notify: false)

        default:
            break
        }
    }

    // MARK: - Box Lasso Wiring

    private func wireBoxLassoCallbacks() {
        boxLassoView.onBecameActive = { [weak self] in
            guard let self else { return }
            self.onCanvasBecameActive?(self.canvasView)
        }

        boxLassoView.onRequestSelection = { [weak self] marquee in
            guard let self else { return false }
            self.selectedInkIndices = self.lassoIncludeInk
                ? BoxLassoSelectionEngine.selectInkStrokeIndices(in: self.canvasView.drawing, marqueeRect: marquee)
                : IndexSet()
            self.selectedHighlightIndices = self.lassoIncludeHighlights
                ? BoxLassoSelectionEngine.selectHighlightIndices(in: self.highlightState.strokes, marqueeRect: marquee)
                : IndexSet()
            return !self.selectedInkIndices.isEmpty || !self.selectedHighlightIndices.isEmpty
        }

        boxLassoView.onRequestFreeformSelection = { [weak self] polygon in
            guard let self else { return false }
            self.selectedInkIndices = self.lassoIncludeInk
                ? BoxLassoSelectionEngine.selectInkStrokeIndices(in: self.canvasView.drawing, polygon: polygon)
                : IndexSet()
            self.selectedHighlightIndices = self.lassoIncludeHighlights
                ? BoxLassoSelectionEngine.selectHighlightIndices(in: self.highlightState.strokes, polygon: polygon)
                : IndexSet()
            return !self.selectedInkIndices.isEmpty || !self.selectedHighlightIndices.isEmpty
        }

        boxLassoView.onCopyScreenshot = { [weak self] rect in
            guard let self else { return false }
            return self.copyScreenshotToPasteboard(in: rect)
        }

        boxLassoView.onBeginTransformSelection = { [weak self] in
            guard let self else { return }
            self.boxTransformSnapshot = (self.canvasView.drawing, self.highlightState.strokes)
        }

        boxLassoView.onTranslateSelection = { [weak self] delta in
            guard let self else { return nil }
            let result = BoxLassoSelectionEngine.translateSelection(
                drawing: self.canvasView.drawing,
                inkIndices: self.selectedInkIndices,
                highlights: self.highlightState.strokes,
                highlightIndices: self.selectedHighlightIndices,
                delta: delta
            )
            self.applyDrawingInternal(result.0, markDirty: true)
            self.applyHighlightsState(result.1, notify: false)
            return self.currentSelectionBounds()
        }

        boxLassoView.onScaleSelection = { [weak self] anchor, sx, sy in
            guard let self else { return nil }
            let result = BoxLassoSelectionEngine.scaleSelection(
                drawing: self.canvasView.drawing,
                inkIndices: self.selectedInkIndices,
                highlights: self.highlightState.strokes,
                highlightIndices: self.selectedHighlightIndices,
                anchor: anchor,
                scaleX: sx,
                scaleY: sy
            )
            self.applyDrawingInternal(result.0, markDirty: true)
            self.applyHighlightsState(result.1, notify: false)
            return self.currentSelectionBounds()
        }

        boxLassoView.onEndTransformSelection = { [weak self] in
            guard let self, let snapshot = self.boxTransformSnapshot else { return }
            self.boxTransformSnapshot = nil
            let newDrawing = self.canvasView.drawing
            let newHighlights = self.highlightState.strokes
            guard snapshot.0.dataRepresentation() != newDrawing.dataRepresentation() || snapshot.1 != newHighlights else { return }
            self.hasUnsavedDrawingChanges = true
            self.hasUnsavedHighlightChanges = true
            self.registerCombinedUndo(
                oldDrawing: snapshot.0,
                oldHighlights: snapshot.1,
                newDrawing: newDrawing,
                newHighlights: newHighlights,
                actionName: "Transform Selection"
            )
            self.onDrawingChanged?(newDrawing)
            self.onHighlightsChanged?(newHighlights)
        }

        boxLassoView.onRecolorSelection = { [weak self] hex in
            guard let self else { return }
            let oldDrawing = self.canvasView.drawing
            let oldHighlights = self.highlightState.strokes
            let result = BoxLassoSelectionEngine.recolorSelection(
                drawing: oldDrawing,
                inkIndices: self.selectedInkIndices,
                highlights: oldHighlights,
                highlightIndices: self.selectedHighlightIndices,
                colorHex: hex
            )
            self.applyDrawingInternal(result.0, markDirty: true)
            self.applyHighlightsState(result.1, notify: true)
            self.onDrawingChanged?(result.0)
            self.registerCombinedUndo(
                oldDrawing: oldDrawing,
                oldHighlights: oldHighlights,
                newDrawing: result.0,
                newHighlights: result.1,
                actionName: "Recolor Selection"
            )
        }

        boxLassoView.onDuplicateSelection = { [weak self] in
            guard let self else { return nil }
            let oldDrawing = self.canvasView.drawing
            let oldHighlights = self.highlightState.strokes
            let result = BoxLassoSelectionEngine.duplicateSelection(
                drawing: oldDrawing,
                inkIndices: self.selectedInkIndices,
                highlights: oldHighlights,
                highlightIndices: self.selectedHighlightIndices
            )
            self.selectedInkIndices = result.newInkIndices
            self.selectedHighlightIndices = result.newHighlightIndices
            self.applyDrawingInternal(result.drawing, markDirty: true)
            self.applyHighlightsState(result.highlights, notify: true)
            self.onDrawingChanged?(result.drawing)
            self.registerCombinedUndo(
                oldDrawing: oldDrawing,
                oldHighlights: oldHighlights,
                newDrawing: result.drawing,
                newHighlights: result.highlights,
                actionName: "Duplicate Selection"
            )
            return self.currentSelectionBounds()
        }

        boxLassoView.onDeleteSelection = { [weak self] in
            guard let self else { return }
            let oldDrawing = self.canvasView.drawing
            let oldHighlights = self.highlightState.strokes
            let result = BoxLassoSelectionEngine.deleteSelection(
                drawing: oldDrawing,
                inkIndices: self.selectedInkIndices,
                highlights: oldHighlights,
                highlightIndices: self.selectedHighlightIndices
            )
            self.selectedInkIndices.removeAll()
            self.selectedHighlightIndices.removeAll()
            self.applyDrawingInternal(result.0, markDirty: true)
            self.applyHighlightsState(result.1, notify: true)
            self.onDrawingChanged?(result.0)
            self.registerCombinedUndo(
                oldDrawing: oldDrawing,
                oldHighlights: oldHighlights,
                newDrawing: result.0,
                newHighlights: result.1,
                actionName: "Delete Selection"
            )
        }

        boxLassoView.onCreateLink = { [weak self] rect in
            guard let self else { return }
            self.requestPageLink(for: rect)
        }

        boxLassoView.onClearSelection = { [weak self] in
            self?.selectedInkIndices.removeAll()
            self?.selectedHighlightIndices.removeAll()
        }
    }

    private func requestPageLink(for rect: CGRect) {
        guard let noteID, rect.width > 1, rect.height > 1 else { return }
        LinkController.shared.requestLink(
            noteID: noteID,
            pageID: pageID,
            rect: CodableRect(rect)
        )
    }

    private func currentSelectionBounds() -> CGRect? {
        BoxLassoSelectionEngine.selectionBounds(
            drawing: canvasView.drawing,
            inkIndices: selectedInkIndices,
            highlights: highlightState.strokes,
            highlightIndices: selectedHighlightIndices
        )
    }

    func clearSelection() {
        clearBoxSelection()
    }

    func captureScreenshot(in rect: CGRect, scale: CGFloat? = nil) -> UIImage? {
        let pdfSource = snapshotPDFPageProvider?()
        let overlaySource = snapshotOverlaysProvider?()
        let screenScale = traitCollection.displayScale > 0 ? traitCollection.displayScale : 2.0
        let targetScale = scale ?? max(2.0, screenScale)
        return PDFService.renderPageRegionSnapshot(
            cropRect: rect,
            pageBounds: bounds,
            pdfPage: pdfSource?.page,
            pdfDisplayBox: pdfSource?.displayBox ?? .cropBox,
            template: showTemplateBackground ? templateView.template : nil,
            theme: templateView.theme,
            highlights: highlightState.strokes,
            drawing: canvasView.drawing,
            overlays: overlaySource?.payload,
            noteID: overlaySource?.noteID,
            isDarkPaper: highlightState.isDarkPaper,
            scale: targetScale
        )
    }

    @discardableResult
    func copyScreenshotToPasteboard(in rect: CGRect, scale: CGFloat? = nil) -> Bool {
        guard let image = captureScreenshot(in: rect, scale: scale) else { return false }
        UIPasteboard.general.image = image
        return true
    }

    private func clearBoxSelection() {
        selectedInkIndices.removeAll()
        selectedHighlightIndices.removeAll()
        boxTransformSnapshot = nil
        boxLassoView.clearSelectionUI()
    }

    // MARK: - PKCanvasViewDelegate

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        onCanvasBecameActive?(canvasView)
    }

    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        DispatchQueue.main.async { [weak self] in
            self?.onDidEndUsingTool?()
        }
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !isProgrammaticUpdate else { return }

        var strokes = canvasView.drawing.strokes
        if strokes.count > lastSubmittedStrokeCount, let latest = strokes.last {
            lastDrawnKind = .ink
            var transformed: [PKStroke] = []
            let wasHeld: Bool
            if let endedAt = activeStrokeEndedAt, Date().timeIntervalSince(endedAt) < 0.75 {
                wasHeld = true
            } else {
                wasHeld = false
            }
            activeStrokeEndedAt = nil

            var working = latest
            var snappedShape = false
            if autoShapeEnabled && wasHeld,
               let shapeStroke = ShapeAndInkProcessor.recognizeShapeIfApplicable(working) {
                working = shapeStroke
                snappedShape = true
            }

            if !snappedShape && stabilizationStrength > 0.02 {
                working = ShapeAndInkProcessor.stabilizeStroke(working, strength: stabilizationStrength)
            }

            if inkLineStyle != .solid {
                transformed = ShapeAndInkProcessor.convertToStyledStrokes(working, style: inkLineStyle)
            } else {
                transformed = [working]
            }

            if snappedShape || stabilizationStrength > 0.02 || inkLineStyle != .solid {
                strokes.removeLast()
                strokes.append(contentsOf: transformed)
                isProgrammaticUpdate = true
                canvasView.drawing = PKDrawing(strokes: strokes)
                isProgrammaticUpdate = false
            }
        }

        lastSubmittedStrokeCount = canvasView.drawing.strokes.count
        hasUnsavedDrawingChanges = true
        onDrawingChanged?(canvasView.drawing)

        if let lastBounds = canvasView.drawing.strokes.last?.renderBounds {
            onStrokeApproachedEdge?(lastBounds)
        }
    }

    // MARK: - UIPencilInteractionDelegate

    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        guard doubleTapTogglesEraser else { return }
        onPencilDoubleTap?()
    }

    @objc private func handleDoubleTapFit(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        onDoubleTapFitToWindow?()
    }

    // MARK: - Hover Ring & Laser Hover

    @objc private func handleHover(_ recognizer: UIHoverGestureRecognizer) {
        guard showHoverPreview else {
            hoverRingLayer.isHidden = true
            return
        }

        switch recognizer.state {
        case .began, .changed:
            let pt = recognizer.location(in: self)
            let width: CGFloat
            switch activeTool {
            case .highlighter:
                width = max(8, highlighterWidth)
                hoverRingLayer.strokeColor = UIColor(hex: highlighterColorHex).withAlphaComponent(0.75).cgColor
            case .eraser:
                width = max(8.0, eraserWidth)
                hoverRingLayer.strokeColor = UIColor.systemGray.withAlphaComponent(0.65).cgColor
            case .lasso:
                width = 14
                hoverRingLayer.strokeColor = UIColor.systemBlue.withAlphaComponent(0.65).cgColor
            case .pen:
                if let ink = canvasView.tool as? PKInkingTool {
                    width = max(6, ink.width)
                    hoverRingLayer.strokeColor = ink.color.withAlphaComponent(0.65).cgColor
                } else {
                    width = 8
                    hoverRingLayer.strokeColor = UIColor.systemBlue.withAlphaComponent(0.55).cgColor
                }
            case .laser:
                width = max(6, laserView.laserSize)
                hoverRingLayer.strokeColor = laserView.laserColor.withAlphaComponent(0.65).cgColor
            }
            let rect = CGRect(x: pt.x - width / 2, y: pt.y - width / 2, width: width, height: width)
            hoverRingLayer.path = UIBezierPath(ovalIn: rect).cgPath
            hoverRingLayer.isHidden = false

        default:
            hoverRingLayer.isHidden = true
        }
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === doubleTapFitGesture {
            guard touch.type == .direct else { return false }
            if touch.view is UIControl || touch.view is UITextView || touch.view is UITextField {
                return false
            }
        }
        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        if gestureRecognizer === doubleTapFitGesture || otherGestureRecognizer === doubleTapFitGesture {
            if gestureRecognizer is PalmRejectionGestureRecognizer || otherGestureRecognizer is PalmRejectionGestureRecognizer {
                return false
            }
            return true
        }
        if gestureRecognizer === touchTrackerGesture || otherGestureRecognizer === touchTrackerGesture {
            return true
        }
        if (gestureRecognizer === highlightEraserGesture && otherGestureRecognizer === canvasView.drawingGestureRecognizer) ||
           (otherGestureRecognizer === highlightEraserGesture && gestureRecognizer === canvasView.drawingGestureRecognizer) {
            return eraserTarget == .all
        }
        return false
    }
}

// MARK: - Supporting Gesture Recognizers

private final class StrokeHoldTrackerGesture: UIGestureRecognizer {
    var onHoldFinished: ((Bool) -> Void)?

    private var trackedTouch: UITouch?
    private var lastPoint: CGPoint = .zero
    private var lastMovedAt: Date = Date()

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if let pencil = touches.first(where: { $0.type == .pencil }) {
            trackedTouch = pencil
            StylusActivityTracker.shared.beginStylusTouch(source: self)
            lastPoint = pencil.location(in: view)
            lastMovedAt = Date()
        } else if trackedTouch == nil, let first = touches.first {
            trackedTouch = first
            lastPoint = first.location(in: view)
            lastMovedAt = Date()
        }
        state = .possible
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let tracked = trackedTouch, touches.contains(tracked) else { return }
        if tracked.type == .pencil {
            StylusActivityTracker.shared.recordStylusActivity(source: self)
        }
        let pt = tracked.location(in: view)
        if hypot(pt.x - lastPoint.x, pt.y - lastPoint.y) > 4.5 {
            lastPoint = pt
            lastMovedAt = Date()
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        guard let tracked = trackedTouch, touches.contains(tracked) else { return }
        let heldDuration = Date().timeIntervalSince(lastMovedAt)
        if tracked.type == .pencil {
            StylusActivityTracker.shared.endStylusTouch(source: self)
        }
        trackedTouch = nil
        onHoldFinished?(heldDuration >= 0.28)
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        guard let tracked = trackedTouch, touches.contains(tracked) else { return }
        if tracked.type == .pencil {
            StylusActivityTracker.shared.endStylusTouch(source: self)
        }
        trackedTouch = nil
        onHoldFinished?(false)
        state = .failed
    }

    override func reset() {
        super.reset()
        trackedTouch = nil
        StylusActivityTracker.shared.endStylusTouch(source: self)
    }
}

private final class HighlighterStrokeGesture: UIGestureRecognizer {
    var shouldAcceptTouch: ((UITouch) -> Bool)?
    var onHoldStraightened: ((CGPoint, CGPoint) -> Void)?

    private(set) var startPoint: CGPoint = .zero
    private(set) var rawPoints: [CGPoint] = []
    private(set) var isStraightened: Bool = false

    private var trackedTouch: UITouch?
    private var lastMovedPoint: CGPoint = .zero
    private var dwellTimer: Timer?

    deinit {
        dwellTimer?.invalidate()
    }

    func beginStroke(at point: CGPoint) {
        startPoint = point
        lastMovedPoint = point
        rawPoints = [point]
        isStraightened = false
        scheduleDwellTimer()
    }

    func appendPoint(_ point: CGPoint) {
        if let last = rawPoints.last, hypot(point.x - last.x, point.y - last.y) >= 2.0 {
            rawPoints.append(point)
        }
        if hypot(point.x - lastMovedPoint.x, point.y - lastMovedPoint.y) > 4.5 {
            lastMovedPoint = point
            if !isStraightened {
                scheduleDwellTimer()
            }
        }
    }

    private func scheduleDwellTimer() {
        dwellTimer?.invalidate()
        dwellTimer = Timer.scheduledTimer(withTimeInterval: 0.24, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state == .began || self.state == .changed else { return }
                guard !self.isStraightened else { return }
                if HighlightStrokeProcessor.shouldStraightenOnHold(points: self.rawPoints),
                   let current = self.rawPoints.last {
                    self.isStraightened = true
                    self.onHoldStraightened?(self.startPoint, current)
                }
            }
        }
    }

    private func activeAcceptedDirectCount(in event: UIEvent, fallback: Set<UITouch>) -> Int {
        let all = event.allTouches ?? fallback
        return all.filter { touch in
            touch.type == .direct
                && touch.phase != .ended
                && touch.phase != .cancelled
                && (shouldAcceptTouch?(touch) ?? true)
        }.count
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if let tracked = trackedTouch {
            if tracked.type == .pencil {
                return
            }
            if touches.contains(where: { $0.type == .pencil }) || activeAcceptedDirectCount(in: event, fallback: touches) > 1 {
                trackedTouch = nil
                dwellTimer?.invalidate()
                state = .cancelled
            }
            return
        }

        if let pencil = touches.first(where: { $0.type == .pencil }), shouldAcceptTouch?(pencil) ?? true {
            StylusActivityTracker.shared.beginStylusTouch(source: self)
            trackedTouch = pencil
            state = .began
            return
        }

        guard let direct = touches.first(where: { shouldAcceptTouch?($0) ?? true }) else {
            state = .failed
            return
        }
        if activeAcceptedDirectCount(in: event, fallback: touches) > 1 {
            state = .failed
            return
        }
        trackedTouch = direct
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let tracked = trackedTouch else { return }
        if tracked.type == .pencil {
            if touches.contains(tracked) {
                StylusActivityTracker.shared.recordStylusActivity(source: self)
                state = .changed
            }
            return
        }
        if activeAcceptedDirectCount(in: event, fallback: touches) > 1 {
            trackedTouch = nil
            dwellTimer?.invalidate()
            state = .cancelled
            return
        }
        if touches.contains(tracked) {
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        if let tracked = trackedTouch, touches.contains(tracked) {
            dwellTimer?.invalidate()
            if tracked.type == .pencil {
                StylusActivityTracker.shared.endStylusTouch(source: self)
            }
            trackedTouch = nil
            state = .ended
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        if let tracked = trackedTouch, touches.contains(tracked) {
            dwellTimer?.invalidate()
            if tracked.type == .pencil {
                StylusActivityTracker.shared.endStylusTouch(source: self)
            }
            trackedTouch = nil
            state = .cancelled
        }
    }

    override func reset() {
        super.reset()
        dwellTimer?.invalidate()
        dwellTimer = nil
        trackedTouch = nil
        StylusActivityTracker.shared.endStylusTouch(source: self)
        rawPoints.removeAll(keepingCapacity: true)
        isStraightened = false
    }
}

private final class HighlightEraserGesture: UIGestureRecognizer {
    var shouldAcceptTouch: ((UITouch) -> Bool)?
    var preEraseSnapshot: [HighlightStroke] = []
    var eraserPoints: [CGPoint] = []
    private var trackedTouch: UITouch?

    private func activeAcceptedDirectCount(in event: UIEvent, fallback: Set<UITouch>) -> Int {
        let all = event.allTouches ?? fallback
        return all.filter { touch in
            touch.type == .direct
                && touch.phase != .ended
                && touch.phase != .cancelled
                && (shouldAcceptTouch?(touch) ?? true)
        }.count
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if let tracked = trackedTouch {
            if tracked.type == .pencil {
                return
            }
            if touches.contains(where: { $0.type == .pencil }) || activeAcceptedDirectCount(in: event, fallback: touches) > 1 {
                trackedTouch = nil
                state = .cancelled
            }
            return
        }

        if let pencil = touches.first(where: { $0.type == .pencil }), shouldAcceptTouch?(pencil) ?? true {
            StylusActivityTracker.shared.beginStylusTouch(source: self)
            trackedTouch = pencil
            state = .began
            return
        }

        guard let direct = touches.first(where: { shouldAcceptTouch?($0) ?? true }) else {
            state = .failed
            return
        }
        if activeAcceptedDirectCount(in: event, fallback: touches) > 1 {
            state = .failed
            return
        }
        trackedTouch = direct
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let tracked = trackedTouch else { return }
        if tracked.type == .pencil {
            if touches.contains(tracked) {
                StylusActivityTracker.shared.recordStylusActivity(source: self)
                state = .changed
            }
            return
        }
        if activeAcceptedDirectCount(in: event, fallback: touches) > 1 {
            trackedTouch = nil
            state = .cancelled
            return
        }
        if touches.contains(tracked) {
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        if let tracked = trackedTouch, touches.contains(tracked) {
            if tracked.type == .pencil {
                StylusActivityTracker.shared.endStylusTouch(source: self)
            }
            trackedTouch = nil
            state = .ended
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        if let tracked = trackedTouch, touches.contains(tracked) {
            if tracked.type == .pencil {
                StylusActivityTracker.shared.endStylusTouch(source: self)
            }
            trackedTouch = nil
            state = .cancelled
        }
    }

    override func reset() {
        super.reset()
        trackedTouch = nil
        StylusActivityTracker.shared.endStylusTouch(source: self)
        preEraseSnapshot.removeAll(keepingCapacity: true)
        eraserPoints.removeAll(keepingCapacity: true)
    }
}
