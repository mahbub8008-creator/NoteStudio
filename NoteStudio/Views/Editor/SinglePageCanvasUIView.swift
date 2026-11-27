import PencilKit
import UIKit

final class SinglePageCanvasUIView: UIView, PKCanvasViewDelegate, UIPencilInteractionDelegate, UIGestureRecognizerDelegate {
    let pageID: UUID
    let templateView = PaperTemplateUIView()
    let canvasView = PKCanvasView()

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

    var onDrawingChanged: ((PKDrawing) -> Void)?
    var onCanvasBecameActive: ((PKCanvasView) -> Void)?
    var onStrokeApproachedEdge: ((CGRect) -> Void)?

    private var isProgrammaticUpdate = false
    private var lastSubmittedStrokeCount = 0
    private var activeStrokeEndedAt: Date?
    private var previousInkTool: PKTool = PKInkingTool(.pen, color: .label, width: 4)

    private let hoverRingLayer = CAShapeLayer()
    private var touchTrackerGesture: StrokeHoldTrackerGesture?

    init(pageID: UUID) {
        self.pageID = pageID
        super.init(frame: .zero)
        setupHierarchy()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupHierarchy() {
        backgroundColor = .clear
        templateView.translatesAutoresizingMaskIntoConstraints = false
        canvasView.translatesAutoresizingMaskIntoConstraints = false

        addSubview(templateView)
        addSubview(canvasView)

        NSLayoutConstraint.activate([
            templateView.topAnchor.constraint(equalTo: topAnchor),
            templateView.leadingAnchor.constraint(equalTo: leadingAnchor),
            templateView.trailingAnchor.constraint(equalTo: trailingAnchor),
            templateView.bottomAnchor.constraint(equalTo: bottomAnchor),

            canvasView.topAnchor.constraint(equalTo: topAnchor),
            canvasView.leadingAnchor.constraint(equalTo: leadingAnchor),
            canvasView.trailingAnchor.constraint(equalTo: trailingAnchor),
            canvasView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        canvasView.backgroundColor = .clear
        canvasView.isOpaque = false
        canvasView.delegate = self

        let pencilInteraction = UIPencilInteraction()
        pencilInteraction.delegate = self
        canvasView.addInteraction(pencilInteraction)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        canvasView.addGestureRecognizer(hover)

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

        hoverRingLayer.fillColor = UIColor.clear.cgColor
        hoverRingLayer.strokeColor = UIColor.systemBlue.withAlphaComponent(0.55).cgColor
        hoverRingLayer.lineWidth = 1.25
        hoverRingLayer.isHidden = true
        layer.addSublayer(hoverRingLayer)
    }

    func applyDrawing(_ drawing: PKDrawing) {
        isProgrammaticUpdate = true
        defer { isProgrammaticUpdate = false }
        canvasView.drawing = drawing
        lastSubmittedStrokeCount = drawing.strokes.count
    }

    func applyTemplate(_ template: PaperTemplate, theme: PaperTheme) {
        templateView.template = template
        templateView.theme = theme
        if showTemplateBackground {
            backgroundColor = theme.backgroundColor
        }
    }

    /// Manually converts the most recent stroke into a snapped geometric shape if recognized.
    @discardableResult
    func snapLastStroke() -> Bool {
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
        onDrawingChanged?(canvasView.drawing)
        return true
    }

    // MARK: - PKCanvasViewDelegate

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        onCanvasBecameActive?(canvasView)
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !isProgrammaticUpdate else { return }

        var strokes = canvasView.drawing.strokes
        if strokes.count > lastSubmittedStrokeCount, let latest = strokes.last {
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

            // Replace raw stroke only when a transform actually modified it
            if snappedShape || stabilizationStrength > 0.02 || inkLineStyle != .solid {
                strokes.removeLast()
                strokes.append(contentsOf: transformed)
                isProgrammaticUpdate = true
                canvasView.drawing = PKDrawing(strokes: strokes)
                isProgrammaticUpdate = false
            }
        }

        lastSubmittedStrokeCount = canvasView.drawing.strokes.count
        onDrawingChanged?(canvasView.drawing)

        if let lastBounds = canvasView.drawing.strokes.last?.renderBounds {
            onStrokeApproachedEdge?(lastBounds)
        }
    }

    // MARK: - UIPencilInteractionDelegate (1.6)

    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        guard doubleTapTogglesEraser else { return }
        if canvasView.tool is PKEraserTool {
            canvasView.tool = previousInkTool
        } else {
            previousInkTool = canvasView.tool
            canvasView.tool = PKEraserTool(.vector)
        }
    }

    // MARK: - Hover Ring (1.6)

    @objc private func handleHover(_ recognizer: UIHoverGestureRecognizer) {
        guard showHoverPreview else {
            hoverRingLayer.isHidden = true
            return
        }
        switch recognizer.state {
        case .began, .changed:
            let pt = recognizer.location(in: self)
            let width: CGFloat
            if let ink = canvasView.tool as? PKInkingTool {
                width = max(6, ink.width)
                hoverRingLayer.strokeColor = ink.color.withAlphaComponent(0.65).cgColor
            } else {
                width = 18
                hoverRingLayer.strokeColor = UIColor.systemGray.withAlphaComponent(0.65).cgColor
            }
            let rect = CGRect(x: pt.x - width / 2, y: pt.y - width / 2, width: width, height: width)
            hoverRingLayer.path = UIBezierPath(ovalIn: rect).cgPath
            hoverRingLayer.isHidden = false
        default:
            hoverRingLayer.isHidden = true
        }
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }
}

/// Lightweight simultaneous touch observer that detects when the user pauses at the end of a stroke
/// (shape-recognition hold gesture) without interfering with PencilKit drawing.
private final class StrokeHoldTrackerGesture: UIGestureRecognizer {
    var onHoldFinished: ((Bool) -> Void)?

    private var lastPoint: CGPoint = .zero
    private var lastMovedAt: Date = Date()

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if let pt = touches.first?.location(in: view) {
            lastPoint = pt
            lastMovedAt = Date()
        }
        state = .possible
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let pt = touches.first?.location(in: view) else { return }
        if hypot(pt.x - lastPoint.x, pt.y - lastPoint.y) > 4.5 {
            lastPoint = pt
            lastMovedAt = Date()
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        let heldDuration = Date().timeIntervalSince(lastMovedAt)
        onHoldFinished?(heldDuration >= 0.28)
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        onHoldFinished?(false)
        state = .failed
    }
}
