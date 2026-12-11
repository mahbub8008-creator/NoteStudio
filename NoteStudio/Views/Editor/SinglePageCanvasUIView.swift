import PDFKit
import SwiftUI
import UIKit

final class SinglePageCanvasUIView: UIView, UIPencilInteractionDelegate, UIGestureRecognizerDelegate {
    let pageID: UUID
    var noteID: UUID?
    let templateView = PaperTemplateUIView()
    let penCanvasView = CustomPenCanvasView()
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
            boxLassoView.pencilOnly = pencilOnlyDrawing
        }
    }

    var activeTool: CustomCanvasTool = .pen
    var penStyle: CustomPenStyle = .pen
    var penColorHex: String = "#111827"
    var penWidth: CGFloat = CGFloat(AppSettings.defaultPenWidthPt)
    var penPressureSensitivity: Double = 0.65
    var penStraightLineMode: Bool = false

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

    var onInkStrokesChanged: (([PenStroke]) -> Void)?
    var onHighlightsChanged: (([HighlightStroke]) -> Void)?
    var onPageBecameActive: (() -> Void)?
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

    var inkStrokes: [PenStroke] {
        penCanvasView.strokes
    }

    var highlightStrokes: [HighlightStroke] {
        highlightState.strokes
    }

    var isPenDrawingEnabled: Bool {
        penGesture?.isEnabled ?? false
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

    private let hoverRingLayer = CAShapeLayer()
    private var penGesture: CustomPenStrokeGesture?
    private var highlighterGesture: HighlighterStrokeGesture?
    private var eraserGesture: CanvasEraserGesture?
    private var doubleTapFitGesture: UITapGestureRecognizer?
    private let snapFeedbackGenerator = UIImpactFeedbackGenerator(style: .light)

    private let pageUndoManager = UndoManager()

    private var selectedInkIndices = IndexSet()
    private var selectedHighlightIndices = IndexSet()
    private var boxTransformSnapshot: ([PenStroke], [HighlightStroke])?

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
            if let scrollView = view as? UIScrollView {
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
        penCanvasView.translatesAutoresizingMaskIntoConstraints = false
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
        addSubview(penCanvasView)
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

            penCanvasView.topAnchor.constraint(equalTo: topAnchor),
            penCanvasView.leadingAnchor.constraint(equalTo: leadingAnchor),
            penCanvasView.trailingAnchor.constraint(equalTo: trailingAnchor),
            penCanvasView.bottomAnchor.constraint(equalTo: bottomAnchor),

            boxLassoView.topAnchor.constraint(equalTo: topAnchor),
            boxLassoView.leadingAnchor.constraint(equalTo: leadingAnchor),
            boxLassoView.trailingAnchor.constraint(equalTo: trailingAnchor),
            boxLassoView.bottomAnchor.constraint(equalTo: bottomAnchor),

            laserView.topAnchor.constraint(equalTo: topAnchor),
            laserView.leadingAnchor.constraint(equalTo: leadingAnchor),
            laserView.trailingAnchor.constraint(equalTo: trailingAnchor),
            laserView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        boxLassoView.isHidden = true
        laserView.isUserInteractionEnabled = false
        laserView.onBecameActive = { [weak self] in
            self?.onPageBecameActive?()
        }

        let pencilInteraction = UIPencilInteraction()
        pencilInteraction.delegate = self
        addInteraction(pencilInteraction)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)

        let customPen = CustomPenStrokeGesture(target: self, action: #selector(handlePenGesture(_:)))
        customPen.delegate = self
        customPen.cancelsTouchesInView = true
        customPen.delaysTouchesBegan = false
        customPen.delaysTouchesEnded = false
        customPen.shouldAcceptTouch = { [weak self] touch in
            self?.shouldAcceptCanvasToolTouch(touch) ?? false
        }
        customPen.onDwellHold = { [weak self] recognizer in
            self?.handlePenHoldSnap(recognizer)
        }
        addGestureRecognizer(customPen)
        self.penGesture = customPen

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

        let unifiedEraser = CanvasEraserGesture(target: self, action: #selector(handleEraserGesture(_:)))
        unifiedEraser.delegate = self
        unifiedEraser.cancelsTouchesInView = true
        unifiedEraser.delaysTouchesBegan = false
        unifiedEraser.delaysTouchesEnded = false
        unifiedEraser.isEnabled = false
        unifiedEraser.shouldAcceptTouch = { [weak self] touch in
            self?.shouldAcceptCanvasToolTouch(touch) ?? false
        }
        addGestureRecognizer(unifiedEraser)
        self.eraserGesture = unifiedEraser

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

    func applyInkStrokes(_ strokes: [PenStroke]) {
        penCanvasView.setStrokes(strokes)
        hasUnsavedDrawingChanges = false
        pageUndoManager.removeAllActions()
    }

    func applyHighlights(_ strokes: [HighlightStroke]) {
        highlightState.strokes = strokes
        highlightState.activeStroke = nil
        hasUnsavedHighlightChanges = false
        pageUndoManager.removeAllActions()
    }

    func setRenderZoomScale(_ zoomScale: CGFloat) {
        penCanvasView.setRenderZoomScale(zoomScale)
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
        penStyle = session.penStyle
        penColorHex = session.penColorHex
        penWidth = session.penWidth
        penPressureSensitivity = session.penPressureSensitivity
        penStraightLineMode = session.penStraightLineMode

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

        let isDrawMode = (session.toolMode == .draw)
        isUserInteractionEnabled = isDrawMode

        let isPenActive = isDrawMode && session.activeCanvasTool == .pen
        let isHighlighterActive = isDrawMode && session.activeCanvasTool == .highlighter
        let isEraserActive = isDrawMode && session.activeCanvasTool == .eraser
        let isLassoActive = isDrawMode && session.activeCanvasTool == .lasso
        let isLaserActive = isDrawMode && session.activeCanvasTool == .laser

        penGesture?.isEnabled = isPenActive
        highlighterGesture?.isEnabled = isHighlighterActive
        eraserGesture?.isEnabled = isEraserActive

        boxLassoView.lassoMode = session.lassoMode
        boxLassoView.isHidden = !isLassoActive
        boxLassoView.isUserInteractionEnabled = isLassoActive
        if !isLassoActive || previousLassoMode != session.lassoMode {
            clearBoxSelection()
        }

        laserView.isUserInteractionEnabled = isLaserActive
    }

    // MARK: - Unified Undo / Redo

    func performUndo() {
        pageUndoManager.undo()
        clearBoxSelection()
    }

    func performRedo() {
        pageUndoManager.redo()
        clearBoxSelection()
    }

    private func setInkStrokesWithUndo(_ newStrokes: [PenStroke], actionName: String) {
        let oldStrokes = penCanvasView.strokes
        guard oldStrokes != newStrokes else { return }
        applyInkStrokesState(newStrokes, notify: true)
        pageUndoManager.registerUndo(withTarget: self) { target in
            target.setInkStrokesWithUndo(oldStrokes, actionName: actionName)
        }
        pageUndoManager.setActionName(actionName)
    }

    private func applyInkStrokesState(_ strokes: [PenStroke], notify: Bool) {
        penCanvasView.setStrokes(strokes)
        if notify {
            hasUnsavedDrawingChanges = true
            onInkStrokesChanged?(strokes)
        }
    }

    private func setHighlightsWithUndo(_ newStrokes: [HighlightStroke], actionName: String) {
        let oldStrokes = highlightState.strokes
        guard oldStrokes != newStrokes else { return }
        applyHighlightsState(newStrokes, notify: true)
        pageUndoManager.registerUndo(withTarget: self) { target in
            target.setHighlightsWithUndo(oldStrokes, actionName: actionName)
        }
        pageUndoManager.setActionName(actionName)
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
        oldInk: [PenStroke],
        oldHighlights: [HighlightStroke],
        newInk: [PenStroke],
        newHighlights: [HighlightStroke],
        actionName: String
    ) {
        pageUndoManager.registerUndo(withTarget: self) { target in
            target.applyCombinedState(
                ink: oldInk,
                highlights: oldHighlights,
                counterpartInk: newInk,
                counterpartHighlights: newHighlights,
                actionName: actionName
            )
        }
        pageUndoManager.setActionName(actionName)
    }

    private func applyCombinedState(
        ink: [PenStroke],
        highlights: [HighlightStroke],
        counterpartInk: [PenStroke],
        counterpartHighlights: [HighlightStroke],
        actionName: String
    ) {
        let inkChanged = (ink != penCanvasView.strokes)
        let highlightsChanged = (highlights != highlightState.strokes)
        applyInkStrokesState(ink, notify: inkChanged)
        applyHighlightsState(highlights, notify: highlightsChanged)
        clearBoxSelection()

        pageUndoManager.registerUndo(withTarget: self) { target in
            target.applyCombinedState(
                ink: counterpartInk,
                highlights: counterpartHighlights,
                counterpartInk: ink,
                counterpartHighlights: highlights,
                actionName: actionName
            )
        }
        pageUndoManager.setActionName(actionName)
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

        guard let last = penCanvasView.strokes.last else { return false }
        var snappedStroke: PenStroke?
        if let recognized = ShapeAndInkProcessor.recognizePenShape(last) {
            snappedStroke = recognized.stroke
        } else if !last.isStraightLine,
                  let start = last.points.first,
                  let end = last.points.last,
                  hypot(end.x - start.x, end.y - start.y) >= 16.0 {
            var straight = last
            straight.points = PenStrokeProcessor.straightenedPoints(from: start, to: end, snapAxis: true)
            straight.isStraightLine = true
            snappedStroke = straight
        }

        guard let replacement = snappedStroke, replacement != last else { return false }
        var updated = penCanvasView.strokes
        updated[updated.count - 1] = replacement
        setInkStrokesWithUndo(updated, actionName: "Snap Shape")
        return true
    }

    // MARK: - Custom Pen Gesture Handling (240Hz Coalesced + Predicted Tail + Live Hold-to-Shape)

    private func makePenStroke(points: [PenPoint], isStraightLine: Bool) -> PenStroke {
        PenStroke(
            points: points,
            colorHex: penColorHex,
            width: Double(penWidth),
            opacity: 1.0,
            style: penStyle,
            lineStyle: inkLineStyle,
            pressureSensitivity: penPressureSensitivity,
            isStraightLine: isStraightLine
        )
    }

    @objc private func handlePenGesture(_ recognizer: CustomPenStrokeGesture) {
        switch recognizer.state {
        case .began:
            onPageBecameActive?()
            let initial = recognizer.sampleCurrentTouch(in: self)
            recognizer.beginStroke(with: initial, enableHoldTimer: autoShapeEnabled && !penStraightLineMode)
            let preview = makePenStroke(
                points: [initial],
                isStraightLine: penStraightLineMode
            )
            penCanvasView.setActiveStroke(preview)

        case .changed:
            let coalesced = recognizer.sampleCoalescedTouches(in: self)
            let currentSample = coalesced.last ?? recognizer.sampleCurrentTouch(in: self)

            if penStraightLineMode || recognizer.isLineSnapped {
                let startPt = recognizer.startSample
                let linePts = PenStrokeProcessor.straightenedPoints(from: startPt, to: currentSample, snapAxis: true)
                penCanvasView.setActiveStroke(makePenStroke(points: linePts, isStraightLine: true))
                return
            }

            if let lockedShape = recognizer.lockedClosedShape {
                penCanvasView.setActiveStroke(lockedShape)
                return
            }

            for rawSample in coalesced {
                let filtered: PenPoint
                if let prev = recognizer.samples.last {
                    filtered = PenStrokeProcessor.streamlinedPoint(
                        raw: rawSample,
                        previous: prev,
                        strength: stabilizationStrength
                    )
                } else {
                    filtered = rawSample
                }
                recognizer.appendFilteredSample(
                    filtered,
                    enableHoldTimer: autoShapeEnabled && !penStraightLineMode
                )
            }

            // Append transient hardware-predicted Apple Pencil samples for near-zero visual latency
            var previewPoints = recognizer.samples
            let predicted = recognizer.samplePredictedTouches(in: self)
            if !predicted.isEmpty, var prev = previewPoints.last {
                let predStrength = max(0.25, stabilizationStrength)
                for predRaw in predicted.prefix(2) {
                    let next = PenStrokeProcessor.streamlinedPoint(raw: predRaw, previous: prev, strength: predStrength)
                    previewPoints.append(next)
                    prev = next
                }
            }
            penCanvasView.setActiveStroke(makePenStroke(points: previewPoints, isStraightLine: false))

        case .ended:
            let finalTouchSample = recognizer.sampleCurrentTouch(in: self)
            let finalStroke: PenStroke

            if penStraightLineMode || recognizer.isLineSnapped {
                let linePts = PenStrokeProcessor.straightenedPoints(
                    from: recognizer.startSample,
                    to: finalTouchSample,
                    snapAxis: true
                )
                finalStroke = makePenStroke(points: linePts, isStraightLine: true)
            } else if let lockedShape = recognizer.lockedClosedShape {
                finalStroke = lockedShape
            } else {
                var rawSamples = recognizer.samples
                if let last = rawSamples.last,
                   hypot(finalTouchSample.x - last.x, finalTouchSample.y - last.y) >= 0.25 {
                    rawSamples.append(finalTouchSample)
                }
                let smoothed = PenStrokeProcessor.smoothFreehandPoints(rawSamples, strength: stabilizationStrength)
                finalStroke = makePenStroke(points: smoothed, isStraightLine: false)
            }

            guard !finalStroke.points.isEmpty else {
                penCanvasView.setActiveStroke(nil)
                return
            }

            let oldStrokes = penCanvasView.strokes
            penCanvasView.appendCommittedStroke(finalStroke)
            lastDrawnKind = .ink
            hasUnsavedDrawingChanges = true
            pageUndoManager.registerUndo(withTarget: self) { target in
                target.setInkStrokesWithUndo(oldStrokes, actionName: "Pen Stroke")
            }
            pageUndoManager.setActionName("Pen Stroke")
            onInkStrokesChanged?(penCanvasView.strokes)
            onStrokeApproachedEdge?(finalStroke.boundingBox)

        case .cancelled, .failed:
            penCanvasView.setActiveStroke(nil)

        default:
            break
        }
    }

    private func handlePenHoldSnap(_ recognizer: CustomPenStrokeGesture) {
        guard autoShapeEnabled,
              !penStraightLineMode,
              !recognizer.isLineSnapped,
              recognizer.lockedClosedShape == nil,
              recognizer.samples.count >= 3 else {
            return
        }

        let candidate = makePenStroke(points: recognizer.samples, isStraightLine: false)
        if let recognized = ShapeAndInkProcessor.recognizePenShape(candidate) {
            switch recognized.kind {
            case .line:
                recognizer.markLineSnapped()
            case .polygon, .ellipse:
                recognizer.lockClosedShape(recognized.stroke)
            }
            penCanvasView.setActiveStroke(recognized.stroke)
            snapFeedbackGenerator.impactOccurred()
        } else if HighlightStrokeProcessor.shouldStraightenOnHold(points: recognizer.samples.map(\.cgPoint)),
                  let current = recognizer.samples.last {
            recognizer.markLineSnapped()
            let linePts = PenStrokeProcessor.straightenedPoints(
                from: recognizer.startSample,
                to: current,
                snapAxis: true
            )
            penCanvasView.setActiveStroke(makePenStroke(points: linePts, isStraightLine: true))
            snapFeedbackGenerator.impactOccurred()
        }
    }

    // MARK: - Highlighter Gesture Handling

    @objc private func handleHighlighterGesture(_ recognizer: HighlighterStrokeGesture) {
        let pt = recognizer.location(in: self)

        switch recognizer.state {
        case .began:
            onPageBecameActive?()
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

    // MARK: - Unified Ink + Highlight Eraser Gesture Handling

    @objc private func handleEraserGesture(_ recognizer: CanvasEraserGesture) {
        let radius = max(3.5, eraserWidth * 0.5)
        let eraseInk = (eraserTarget != .highlighterOnly)
        let eraseHL = (eraserTarget != .inkOnly)

        switch recognizer.state {
        case .began:
            onPageBecameActive?()
            recognizer.preEraseInkSnapshot = penCanvasView.strokes
            recognizer.preEraseHighlightSnapshot = highlightState.strokes
            let pt = recognizer.location(in: self)
            recognizer.eraserPoints = [pt]
            applyLiveEraserPreview(recognizer: recognizer, radius: radius, eraseInk: eraseInk, eraseHL: eraseHL)

        case .changed:
            let samples = recognizer.coalescedLocations(in: self)
            let incoming = samples.isEmpty ? [recognizer.location(in: self)] : samples
            var didAppend = false
            for pt in incoming {
                if let last = recognizer.eraserPoints.last {
                    if hypot(pt.x - last.x, pt.y - last.y) >= 2.5 {
                        recognizer.eraserPoints.append(pt)
                        didAppend = true
                    }
                } else {
                    recognizer.eraserPoints.append(pt)
                    didAppend = true
                }
            }
            if didAppend {
                applyLiveEraserPreview(recognizer: recognizer, radius: radius, eraseInk: eraseInk, eraseHL: eraseHL)
            }

        case .ended:
            let oldInk = recognizer.preEraseInkSnapshot
            let oldHL = recognizer.preEraseHighlightSnapshot
            let finalInk = eraseInk
                ? PenStrokeProcessor.eraseStrokes(oldInk, along: recognizer.eraserPoints, style: eraserStyle, eraserRadius: radius)
                : oldInk
            let finalHL = eraseHL
                ? HighlightStrokeProcessor.eraseStrokes(oldHL, along: recognizer.eraserPoints, style: eraserStyle, eraserRadius: radius)
                : oldHL

            let inkChanged = (oldInk != finalInk)
            let hlChanged = (oldHL != finalHL)

            if inkChanged || hlChanged {
                applyInkStrokesState(finalInk, notify: inkChanged)
                applyHighlightsState(finalHL, notify: hlChanged)
                registerCombinedUndo(
                    oldInk: oldInk,
                    oldHighlights: oldHL,
                    newInk: finalInk,
                    newHighlights: finalHL,
                    actionName: "Erase"
                )
            }

            DispatchQueue.main.async { [weak self] in
                self?.onDidEndUsingTool?()
            }

        case .cancelled, .failed:
            applyInkStrokesState(recognizer.preEraseInkSnapshot, notify: false)
            applyHighlightsState(recognizer.preEraseHighlightSnapshot, notify: false)

        default:
            break
        }
    }

    private func applyLiveEraserPreview(
        recognizer: CanvasEraserGesture,
        radius: CGFloat,
        eraseInk: Bool,
        eraseHL: Bool
    ) {
        if eraseInk {
            let previewInk = PenStrokeProcessor.eraseStrokes(
                recognizer.preEraseInkSnapshot,
                along: recognizer.eraserPoints,
                style: eraserStyle,
                eraserRadius: radius
            )
            if previewInk != penCanvasView.strokes {
                applyInkStrokesState(previewInk, notify: false)
            }
        }
        if eraseHL {
            let previewHL = HighlightStrokeProcessor.eraseStrokes(
                recognizer.preEraseHighlightSnapshot,
                along: recognizer.eraserPoints,
                style: eraserStyle,
                eraserRadius: radius
            )
            if previewHL != highlightState.strokes {
                applyHighlightsState(previewHL, notify: false)
            }
        }
    }

    // MARK: - Box & Freeform Lasso Wiring

    private func wireBoxLassoCallbacks() {
        boxLassoView.onBecameActive = { [weak self] in
            self?.onPageBecameActive?()
        }

        boxLassoView.onRequestSelection = { [weak self] marquee in
            guard let self else { return false }
            self.selectedInkIndices = self.lassoIncludeInk
                ? BoxLassoSelectionEngine.selectPenStrokeIndices(in: self.penCanvasView.strokes, marqueeRect: marquee)
                : IndexSet()
            self.selectedHighlightIndices = self.lassoIncludeHighlights
                ? BoxLassoSelectionEngine.selectHighlightIndices(in: self.highlightState.strokes, marqueeRect: marquee)
                : IndexSet()
            return !self.selectedInkIndices.isEmpty || !self.selectedHighlightIndices.isEmpty
        }

        boxLassoView.onRequestFreeformSelection = { [weak self] polygon in
            guard let self else { return false }
            self.selectedInkIndices = self.lassoIncludeInk
                ? BoxLassoSelectionEngine.selectPenStrokeIndices(in: self.penCanvasView.strokes, polygon: polygon)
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
            self.boxTransformSnapshot = (self.penCanvasView.strokes, self.highlightState.strokes)
        }

        boxLassoView.onTranslateSelection = { [weak self] delta in
            guard let self else { return nil }
            let result = BoxLassoSelectionEngine.translateSelection(
                inkStrokes: self.penCanvasView.strokes,
                inkIndices: self.selectedInkIndices,
                highlights: self.highlightState.strokes,
                highlightIndices: self.selectedHighlightIndices,
                delta: delta
            )
            self.applyInkStrokesState(result.0, notify: false)
            self.applyHighlightsState(result.1, notify: false)
            return self.currentSelectionBounds()
        }

        boxLassoView.onScaleSelection = { [weak self] anchor, sx, sy in
            guard let self else { return nil }
            let result = BoxLassoSelectionEngine.scaleSelection(
                inkStrokes: self.penCanvasView.strokes,
                inkIndices: self.selectedInkIndices,
                highlights: self.highlightState.strokes,
                highlightIndices: self.selectedHighlightIndices,
                anchor: anchor,
                scaleX: sx,
                scaleY: sy
            )
            self.applyInkStrokesState(result.0, notify: false)
            self.applyHighlightsState(result.1, notify: false)
            return self.currentSelectionBounds()
        }

        boxLassoView.onEndTransformSelection = { [weak self] in
            guard let self, let snapshot = self.boxTransformSnapshot else { return }
            self.boxTransformSnapshot = nil
            let newInk = self.penCanvasView.strokes
            let newHighlights = self.highlightState.strokes
            let inkChanged = (snapshot.0 != newInk)
            let hlChanged = (snapshot.1 != newHighlights)
            guard inkChanged || hlChanged else { return }

            if inkChanged {
                self.hasUnsavedDrawingChanges = true
                self.onInkStrokesChanged?(newInk)
            }
            if hlChanged {
                self.hasUnsavedHighlightChanges = true
                self.onHighlightsChanged?(newHighlights)
            }
            self.registerCombinedUndo(
                oldInk: snapshot.0,
                oldHighlights: snapshot.1,
                newInk: newInk,
                newHighlights: newHighlights,
                actionName: "Transform Selection"
            )
        }

        boxLassoView.onRecolorSelection = { [weak self] hex in
            guard let self else { return }
            let oldInk = self.penCanvasView.strokes
            let oldHighlights = self.highlightState.strokes
            let result = BoxLassoSelectionEngine.recolorSelection(
                inkStrokes: oldInk,
                inkIndices: self.selectedInkIndices,
                highlights: oldHighlights,
                highlightIndices: self.selectedHighlightIndices,
                colorHex: hex
            )
            self.applyInkStrokesState(result.0, notify: result.0 != oldInk)
            self.applyHighlightsState(result.1, notify: result.1 != oldHighlights)
            self.registerCombinedUndo(
                oldInk: oldInk,
                oldHighlights: oldHighlights,
                newInk: result.0,
                newHighlights: result.1,
                actionName: "Recolor Selection"
            )
        }

        boxLassoView.onDuplicateSelection = { [weak self] in
            guard let self else { return nil }
            let oldInk = self.penCanvasView.strokes
            let oldHighlights = self.highlightState.strokes
            let result = BoxLassoSelectionEngine.duplicateSelection(
                inkStrokes: oldInk,
                inkIndices: self.selectedInkIndices,
                highlights: oldHighlights,
                highlightIndices: self.selectedHighlightIndices
            )
            self.selectedInkIndices = result.newInkIndices
            self.selectedHighlightIndices = result.newHighlightIndices
            self.applyInkStrokesState(result.inkStrokes, notify: result.inkStrokes != oldInk)
            self.applyHighlightsState(result.highlights, notify: result.highlights != oldHighlights)
            self.registerCombinedUndo(
                oldInk: oldInk,
                oldHighlights: oldHighlights,
                newInk: result.inkStrokes,
                newHighlights: result.highlights,
                actionName: "Duplicate Selection"
            )
            return self.currentSelectionBounds()
        }

        boxLassoView.onDeleteSelection = { [weak self] in
            guard let self else { return }
            let oldInk = self.penCanvasView.strokes
            let oldHighlights = self.highlightState.strokes
            let result = BoxLassoSelectionEngine.deleteSelection(
                inkStrokes: oldInk,
                inkIndices: self.selectedInkIndices,
                highlights: oldHighlights,
                highlightIndices: self.selectedHighlightIndices
            )
            self.selectedInkIndices.removeAll()
            self.selectedHighlightIndices.removeAll()
            self.applyInkStrokesState(result.0, notify: result.0 != oldInk)
            self.applyHighlightsState(result.1, notify: result.1 != oldHighlights)
            self.registerCombinedUndo(
                oldInk: oldInk,
                oldHighlights: oldHighlights,
                newInk: result.0,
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
            inkStrokes: penCanvasView.strokes,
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
            inkStrokes: penCanvasView.strokes,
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

    // MARK: - UIPencilInteractionDelegate

    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        guard doubleTapTogglesEraser else { return }
        onPencilDoubleTap?()
    }

    @objc private func handleDoubleTapFit(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        onDoubleTapFitToWindow?()
    }

    // MARK: - Hover Ring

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
                width = max(5, penWidth)
                hoverRingLayer.strokeColor = UIColor(hex: penColorHex).withAlphaComponent(0.72).cgColor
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
        return false
    }
}

// MARK: - Custom Pen 240Hz Coalesced & Predicted Touch Gesture

private final class CustomPenStrokeGesture: UIGestureRecognizer {
    var shouldAcceptTouch: ((UITouch) -> Bool)?
    var onDwellHold: ((CustomPenStrokeGesture) -> Void)?

    private(set) var startSample: PenPoint = PenPoint(x: 0, y: 0)
    private(set) var samples: [PenPoint] = []
    private(set) var isLineSnapped: Bool = false
    private(set) var lockedClosedShape: PenStroke?

    private var trackedTouch: UITouch?
    private var latestCoalescedTouches: [UITouch] = []
    private var latestPredictedTouches: [UITouch] = []
    private var strokeStartTimestamp: TimeInterval = 0
    private var lastDwellAnchor: CGPoint = .zero
    private var dwellTimer: Timer?

    deinit {
        dwellTimer?.invalidate()
    }

    func beginStroke(with initial: PenPoint, enableHoldTimer: Bool) {
        startSample = initial
        samples = [initial]
        lastDwellAnchor = initial.cgPoint
        isLineSnapped = false
        lockedClosedShape = nil
        if enableHoldTimer {
            scheduleDwellTimer()
        } else {
            dwellTimer?.invalidate()
        }
    }

    func appendFilteredSample(_ point: PenPoint, enableHoldTimer: Bool) {
        if let last = samples.last {
            if hypot(point.x - last.x, point.y - last.y) >= 0.35 {
                samples.append(point)
            }
        } else {
            samples.append(point)
        }

        if hypot(point.x - lastDwellAnchor.x, point.y - lastDwellAnchor.y) > 3.8 {
            lastDwellAnchor = point.cgPoint
            if enableHoldTimer && !isLineSnapped && lockedClosedShape == nil {
                scheduleDwellTimer()
            }
        }
    }

    func markLineSnapped() {
        isLineSnapped = true
        dwellTimer?.invalidate()
    }

    func lockClosedShape(_ shape: PenStroke) {
        lockedClosedShape = shape
        dwellTimer?.invalidate()
    }

    func sampleCurrentTouch(in targetView: UIView) -> PenPoint {
        guard let touch = trackedTouch else {
            return samples.last ?? startSample
        }
        return makeSample(from: touch, in: targetView)
    }

    func sampleCoalescedTouches(in targetView: UIView) -> [PenPoint] {
        latestCoalescedTouches.map { makeSample(from: $0, in: targetView) }
    }

    func samplePredictedTouches(in targetView: UIView) -> [PenPoint] {
        latestPredictedTouches.map { makeSample(from: $0, in: targetView) }
    }

    private func makeSample(from touch: UITouch, in targetView: UIView) -> PenPoint {
        let loc = touch.preciseLocation(in: targetView)
        let isPencil = (touch.type == .pencil)
        let pressure = PenStrokeProcessor.normalizedPressure(
            force: touch.force,
            maximumPossibleForce: touch.maximumPossibleForce,
            isPencil: isPencil
        )
        let altitude = isPencil ? Double(touch.altitudeAngle) : (.pi / 2.0)
        let azimuth = isPencil ? Double(touch.azimuthAngle(in: targetView)) : 0.0
        let relTime = max(0.0, touch.timestamp - strokeStartTimestamp)
        return PenPoint(
            loc,
            pressure: pressure,
            altitude: altitude,
            azimuth: azimuth,
            timestamp: relTime
        )
    }

    private func scheduleDwellTimer() {
        dwellTimer?.invalidate()
        dwellTimer = Timer.scheduledTimer(withTimeInterval: 0.26, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state == .began || self.state == .changed else { return }
                self.onDwellHold?(self)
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
            strokeStartTimestamp = pencil.timestamp
            latestCoalescedTouches = event.coalescedTouches(for: pencil) ?? [pencil]
            latestPredictedTouches = []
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
        strokeStartTimestamp = direct.timestamp
        latestCoalescedTouches = event.coalescedTouches(for: direct) ?? [direct]
        latestPredictedTouches = []
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let tracked = trackedTouch else { return }
        if tracked.type == .pencil {
            if touches.contains(tracked) {
                StylusActivityTracker.shared.recordStylusActivity(source: self)
                latestCoalescedTouches = event.coalescedTouches(for: tracked) ?? [tracked]
                latestPredictedTouches = event.predictedTouches(for: tracked) ?? []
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
            latestCoalescedTouches = event.coalescedTouches(for: tracked) ?? [tracked]
            latestPredictedTouches = event.predictedTouches(for: tracked) ?? []
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        if let tracked = trackedTouch, touches.contains(tracked) {
            dwellTimer?.invalidate()
            latestCoalescedTouches = event.coalescedTouches(for: tracked) ?? [tracked]
            latestPredictedTouches = []
            if tracked.type == .pencil {
                StylusActivityTracker.shared.endStylusTouch(source: self)
            }
            state = .ended
            trackedTouch = nil
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        if let tracked = trackedTouch, touches.contains(tracked) {
            dwellTimer?.invalidate()
            latestCoalescedTouches = []
            latestPredictedTouches = []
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
        latestCoalescedTouches.removeAll(keepingCapacity: true)
        latestPredictedTouches.removeAll(keepingCapacity: true)
        StylusActivityTracker.shared.endStylusTouch(source: self)
        samples.removeAll(keepingCapacity: true)
        isLineSnapped = false
        lockedClosedShape = nil
    }
}

// MARK: - Supporting Highlighter & Eraser Gestures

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

private final class CanvasEraserGesture: UIGestureRecognizer {
    var shouldAcceptTouch: ((UITouch) -> Bool)?
    var preEraseInkSnapshot: [PenStroke] = []
    var preEraseHighlightSnapshot: [HighlightStroke] = []
    var eraserPoints: [CGPoint] = []

    private var trackedTouch: UITouch?
    private var latestCoalescedTouches: [UITouch] = []

    func coalescedLocations(in targetView: UIView?) -> [CGPoint] {
        latestCoalescedTouches.map { $0.preciseLocation(in: targetView) }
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
                state = .cancelled
            }
            return
        }

        if let pencil = touches.first(where: { $0.type == .pencil }), shouldAcceptTouch?(pencil) ?? true {
            StylusActivityTracker.shared.beginStylusTouch(source: self)
            trackedTouch = pencil
            latestCoalescedTouches = event.coalescedTouches(for: pencil) ?? [pencil]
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
        latestCoalescedTouches = event.coalescedTouches(for: direct) ?? [direct]
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let tracked = trackedTouch else { return }
        if tracked.type == .pencil {
            if touches.contains(tracked) {
                StylusActivityTracker.shared.recordStylusActivity(source: self)
                latestCoalescedTouches = event.coalescedTouches(for: tracked) ?? [tracked]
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
            latestCoalescedTouches = event.coalescedTouches(for: tracked) ?? [tracked]
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        if let tracked = trackedTouch, touches.contains(tracked) {
            latestCoalescedTouches = event.coalescedTouches(for: tracked) ?? [tracked]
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
            latestCoalescedTouches = []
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
        latestCoalescedTouches.removeAll(keepingCapacity: true)
        StylusActivityTracker.shared.endStylusTouch(source: self)
        preEraseInkSnapshot.removeAll(keepingCapacity: true)
        preEraseHighlightSnapshot.removeAll(keepingCapacity: true)
        eraserPoints.removeAll(keepingCapacity: true)
    }
}
