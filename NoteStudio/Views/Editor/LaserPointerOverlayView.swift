import QuartzCore
import UIKit

final class LaserPointerOverlayView: UIView, UIGestureRecognizerDelegate {
    var laserStyle: LaserPointerStyle = .trail
    var laserColor: UIColor = UIColor(hex: "#FF2D55") {
        didSet { setNeedsDisplay() }
    }
    var trailDuration: TimeInterval = 1.2
    var pencilOnly: Bool = true
    var onBecameActive: (() -> Void)?

    private struct LaserPointSample {
        let location: CGPoint
        let timestamp: CFTimeInterval
        let strokeID: Int
    }

    private var trailSamples: [LaserPointSample] = []
    private var currentStrokeID: Int = 0

    private var activeDotPoint: CGPoint?
    private var previousDotPoint: CGPoint?
    private var lastTouchEndTimestamp: CFTimeInterval?
    private var hoverPoint: CGPoint?

    private var displayLink: CADisplayLink?
    private var singleTouchGesture: LaserTouchGesture?

    private final class DisplayLinkProxy: NSObject {
        weak var target: LaserPointerOverlayView?
        init(target: LaserPointerOverlayView) {
            self.target = target
        }
        @objc func tick(_ link: CADisplayLink) {
            MainActor.assumeIsolated {
                target?.handleDisplayLinkTick(link)
            }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw

        let gesture = LaserTouchGesture(target: self, action: #selector(handleLaserGesture(_:)))
        gesture.delegate = self
        gesture.cancelsTouchesInView = true
        gesture.delaysTouchesBegan = false
        gesture.delaysTouchesEnded = false
        gesture.shouldAcceptTouch = { [weak self] touch in
            guard let self else { return false }
            return !self.pencilOnly || touch.type == .pencil
        }
        addGestureRecognizer(gesture)
        self.singleTouchGesture = gesture
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        displayLink?.invalidate()
        displayLink = nil
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            stopDisplayLink()
        }
    }

    func updateHover(at point: CGPoint?) {
        hoverPoint = point
        if point != nil {
            startDisplayLinkIfNeeded()
        }
        setNeedsDisplay()
    }

    func clearAll() {
        trailSamples.removeAll()
        activeDotPoint = nil
        previousDotPoint = nil
        lastTouchEndTimestamp = nil
        hoverPoint = nil
        stopDisplayLink()
        setNeedsDisplay()
    }

    @objc private func handleLaserGesture(_ recognizer: LaserTouchGesture) {
        let pt = recognizer.location(in: self)
        let now = CACurrentMediaTime()

        switch recognizer.state {
        case .began:
            onBecameActive?()
            currentStrokeID += 1
            previousDotPoint = pt
            activeDotPoint = pt
            lastTouchEndTimestamp = nil
            if laserStyle == .trail {
                trailSamples.append(LaserPointSample(location: pt, timestamp: now, strokeID: currentStrokeID))
            }
            startDisplayLinkIfNeeded()
            setNeedsDisplay()

        case .changed:
            previousDotPoint = activeDotPoint ?? pt
            activeDotPoint = pt
            if laserStyle == .trail {
                if let last = trailSamples.last, last.strokeID == currentStrokeID {
                    if hypot(pt.x - last.location.x, pt.y - last.location.y) >= 1.5 {
                        trailSamples.append(LaserPointSample(location: pt, timestamp: now, strokeID: currentStrokeID))
                    }
                } else {
                    trailSamples.append(LaserPointSample(location: pt, timestamp: now, strokeID: currentStrokeID))
                }
            }
            startDisplayLinkIfNeeded()
            setNeedsDisplay()

        case .ended, .cancelled, .failed:
            lastTouchEndTimestamp = now
            startDisplayLinkIfNeeded()
            setNeedsDisplay()

        default:
            break
        }
    }

    private func startDisplayLinkIfNeeded() {
        guard displayLink == nil, window != nil else { return }
        let proxy = DisplayLinkProxy(target: self)
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    private func handleDisplayLinkTick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        let cutoff = now - max(0.35, trailDuration)
        trailSamples.removeAll { $0.timestamp < cutoff }

        if let endTime = lastTouchEndTimestamp, now - endTime > 0.45 {
            activeDotPoint = nil
            previousDotPoint = nil
            lastTouchEndTimestamp = nil
        }

        setNeedsDisplay()

        let isActivelyTouching = (singleTouchGesture?.state == .began || singleTouchGesture?.state == .changed)
        if !isActivelyTouching && trailSamples.isEmpty && activeDotPoint == nil && hoverPoint == nil {
            stopDisplayLink()
        }
    }

    override func draw(_ rect: CGRect) {
        guard let cg = UIGraphicsGetCurrentContext() else { return }
        let now = CACurrentMediaTime()

        // 1. Draw fading trail segments (if any remain, even after switching style/tool)
        if trailSamples.count >= 2 {
            cg.saveGState()
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            let safeDuration = max(0.35, trailDuration)

            for i in 1..<trailSamples.count {
                let a = trailSamples[i - 1]
                let b = trailSamples[i]
                guard a.strokeID == b.strokeID else { continue }
                let age = now - b.timestamp
                let life = max(0.0, min(1.0, 1.0 - (age / safeDuration)))
                guard life > 0.01 else { continue }

                let width = CGFloat(2.0 + 7.5 * life)

                // Outer glow
                cg.setStrokeColor(laserColor.withAlphaComponent(CGFloat(0.42 * life)).cgColor)
                cg.setLineWidth(width * 2.1)
                cg.move(to: a.location)
                cg.addLine(to: b.location)
                cg.strokePath()

                // Bright colored body
                cg.setStrokeColor(laserColor.withAlphaComponent(CGFloat(0.88 * life)).cgColor)
                cg.setLineWidth(width)
                cg.move(to: a.location)
                cg.addLine(to: b.location)
                cg.strokePath()

                // Hot white core
                cg.setStrokeColor(UIColor.white.withAlphaComponent(CGFloat(0.85 * life)).cgColor)
                cg.setLineWidth(max(1.2, width * 0.42))
                cg.move(to: a.location)
                cg.addLine(to: b.location)
                cg.strokePath()
            }
            cg.restoreGState()
        }

        // 2. Draw active or fading dot (plus subtle motion comet in dot mode)
        if let dot = activeDotPoint {
            let fadeFactor: CGFloat
            if let endTime = lastTouchEndTimestamp {
                fadeFactor = CGFloat(max(0.0, min(1.0, 1.0 - ((now - endTime) / 0.45))))
            } else {
                fadeFactor = 1.0
            }

            if fadeFactor > 0.01 {
                if laserStyle == .dot, let prev = previousDotPoint {
                    let dist = hypot(dot.x - prev.x, dot.y - prev.y)
                    if dist > 3.0 {
                        cg.saveGState()
                        cg.setLineCap(.round)
                        cg.setStrokeColor(laserColor.withAlphaComponent(0.35 * fadeFactor).cgColor)
                        cg.setLineWidth(10.0)
                        cg.move(to: prev)
                        cg.addLine(to: dot)
                        cg.strokePath()
                        cg.restoreGState()
                    }
                }
                drawGlowDot(at: dot, alpha: fadeFactor, radius: 13.0, in: cg)
            }
        } else if let hover = hoverPoint {
            drawGlowDot(at: hover, alpha: 0.72, radius: 10.0, in: cg)
        }
    }

    private func drawGlowDot(at point: CGPoint, alpha: CGFloat, radius: CGFloat, in cg: CGContext) {
        cg.saveGState()

        // Outer ambient halo
        let outerRect = CGRect(x: point.x - radius * 1.4, y: point.y - radius * 1.4, width: radius * 2.8, height: radius * 2.8)
        cg.setFillColor(laserColor.withAlphaComponent(0.24 * alpha).cgColor)
        cg.fillEllipse(in: outerRect)

        // Mid glow ring
        let midR = radius * 0.78
        let midRect = CGRect(x: point.x - midR, y: point.y - midR, width: midR * 2, height: midR * 2)
        cg.setFillColor(laserColor.withAlphaComponent(0.82 * alpha).cgColor)
        cg.fillEllipse(in: midRect)

        // Hot white core
        let coreR = radius * 0.34
        let coreRect = CGRect(x: point.x - coreR, y: point.y - coreR, width: coreR * 2, height: coreR * 2)
        cg.setFillColor(UIColor.white.withAlphaComponent(0.96 * alpha).cgColor)
        cg.fillEllipse(in: coreRect)

        cg.restoreGState()
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }
}

private final class LaserTouchGesture: UIGestureRecognizer {
    var shouldAcceptTouch: ((UITouch) -> Bool)?
    private var trackedTouch: UITouch?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if (event.allTouches?.count ?? touches.count) > 1 {
            trackedTouch = nil
            state = .failed
            return
        }
        guard let first = touches.first else {
            state = .failed
            return
        }
        if let shouldAcceptTouch, !shouldAcceptTouch(first) {
            state = .failed
            return
        }
        trackedTouch = first
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        if (event.allTouches?.count ?? touches.count) > 1 {
            trackedTouch = nil
            state = .cancelled
            return
        }
        if let tracked = trackedTouch, touches.contains(tracked) {
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        if let tracked = trackedTouch, touches.contains(tracked) {
            trackedTouch = nil
            state = .ended
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        trackedTouch = nil
        state = .cancelled
    }

    override func reset() {
        super.reset()
        trackedTouch = nil
    }
}
