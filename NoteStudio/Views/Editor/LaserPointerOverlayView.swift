import CoreGraphics
import QuartzCore
import UIKit

final class LaserPointerOverlayView: UIView, UIGestureRecognizerDelegate {
    var laserStyle: LaserPointerStyle = .trail
    var laserColor: UIColor = UIColor(hex: "#FF2D55")
    var laserSize: CGFloat = CGFloat(AppSettings.defaultLaserSize)
    var trailDuration: TimeInterval = AppSettings.defaultLaserVanishDuration
    var onBecameActive: (() -> Void)?

    private struct MonolineLaserStroke {
        var points: [CGPoint]
        let shapeLayer: CAShapeLayer
    }

    private var strokes: [MonolineLaserStroke] = []
    private var isPenDown: Bool = false
    private var lastPenLiftTime: CFTimeInterval?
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

    static func acceptsTouchType(_ touchType: UITouch.TouchType) -> Bool {
        touchType == .pencil
    }

    /// Returns stroke opacity (`0...1`): persists at `1.0` while the pen is touching the screen,
    /// then holds and fades smoothly to `0.0` at `vanishDelay` seconds after the pen lifts.
    static func vanishOpacity(
        isPenDown: Bool,
        elapsedSinceLift: TimeInterval?,
        vanishDelay: TimeInterval
    ) -> CGFloat {
        if isPenDown {
            return 1.0
        }
        guard let elapsed = elapsedSinceLift else {
            return 1.0
        }
        let duration = max(0.2, vanishDelay)
        if elapsed >= duration {
            return 0.0
        }
        let fadeWindow = min(0.45, duration * 0.30)
        let holdWindow = max(0.0, duration - fadeWindow)
        if elapsed <= holdWindow {
            return 1.0
        }
        let progress = (elapsed - holdWindow) / max(0.001, fadeWindow)
        return CGFloat(max(0.0, min(1.0, 1.0 - progress)))
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = false

        let gesture = LaserTouchGesture(target: self, action: #selector(handleLaserGesture(_:)))
        gesture.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        gesture.delegate = self
        gesture.cancelsTouchesInView = true
        gesture.delaysTouchesBegan = false
        gesture.delaysTouchesEnded = false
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
            clearAll()
        }
    }

    func clearAll() {
        stopDisplayLink()
        isPenDown = false
        lastPenLiftTime = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for stroke in strokes {
            stroke.shapeLayer.removeFromSuperlayer()
        }
        CATransaction.commit()
        strokes.removeAll()
    }

    @objc private func handleLaserGesture(_ recognizer: LaserTouchGesture) {
        let pt = recognizer.trackedLocation(in: self)

        switch recognizer.state {
        case .began:
            onBecameActive?()
            isPenDown = true
            lastPenLiftTime = nil
            stopDisplayLink()

            let shapeLayer = CAShapeLayer()
            shapeLayer.fillColor = nil
            shapeLayer.strokeColor = laserColor.cgColor
            shapeLayer.lineWidth = max(1.0, laserSize)
            shapeLayer.lineCap = .round
            shapeLayer.lineJoin = .round
            shapeLayer.opacity = 1.0

            let points = [pt]
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for existing in strokes {
                existing.shapeLayer.opacity = 1.0
            }
            shapeLayer.path = HighlightStrokeProcessor.makeSmoothCGPath(for: points)
            layer.addSublayer(shapeLayer)
            CATransaction.commit()

            strokes.append(MonolineLaserStroke(points: points, shapeLayer: shapeLayer))

        case .changed:
            guard !strokes.isEmpty else { return }
            let coalesced = recognizer.coalescedLocations(in: self)
            let incoming = coalesced.isEmpty ? [pt] : coalesced

            var updated = false
            var current = strokes[strokes.count - 1]
            for samplePt in incoming {
                if let lastPt = current.points.last {
                    if hypot(samplePt.x - lastPt.x, samplePt.y - lastPt.y) >= 1.2 {
                        current.points.append(samplePt)
                        updated = true
                    }
                } else {
                    current.points.append(samplePt)
                    updated = true
                }
            }
            if updated {
                strokes[strokes.count - 1] = current
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                current.shapeLayer.path = HighlightStrokeProcessor.makeSmoothCGPath(for: current.points)
                CATransaction.commit()
            }

        case .ended, .cancelled, .failed:
            isPenDown = false
            if !strokes.isEmpty {
                lastPenLiftTime = CACurrentMediaTime()
                startDisplayLinkIfNeeded()
            }

        default:
            break
        }
    }

    private func startDisplayLinkIfNeeded() {
        guard displayLink == nil, window != nil else { return }
        let proxy = DisplayLinkProxy(target: self)
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
        if #available(iOS 15.0, *) {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        }
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    private func handleDisplayLinkTick(_ link: CADisplayLink) {
        guard !strokes.isEmpty else {
            lastPenLiftTime = nil
            stopDisplayLink()
            return
        }

        let now = CACurrentMediaTime()
        let elapsed = lastPenLiftTime.map { now - $0 }
        let opacity = Self.vanishOpacity(
            isPenDown: isPenDown,
            elapsedSinceLift: elapsed,
            vanishDelay: AppSettings.clampedLaserVanishDuration(trailDuration)
        )

        if opacity <= 0.001 {
            clearAll()
            return
        }

        let floatOpacity = Float(opacity)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for stroke in strokes where stroke.shapeLayer.opacity != floatOpacity {
            stroke.shapeLayer.opacity = floatOpacity
        }
        CATransaction.commit()
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        Self.acceptsTouchType(touch.type)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }
}

private final class LaserTouchGesture: UIGestureRecognizer {
    private var trackedTouch: UITouch?
    private var lastLocation: CGPoint = .zero
    private var latestCoalescedTouches: [UITouch] = []

    func trackedLocation(in targetView: UIView?) -> CGPoint {
        if let tracked = trackedTouch {
            return tracked.location(in: targetView)
        }
        return lastLocation
    }

    func coalescedLocations(in view: UIView?) -> [CGPoint] {
        latestCoalescedTouches.map { $0.location(in: view) }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard trackedTouch == nil else { return }
        guard let pencilTouch = touches.first(where: { LaserPointerOverlayView.acceptsTouchType($0.type) }) else {
            state = .failed
            return
        }
        StylusActivityTracker.shared.beginStylusTouch(source: self)
        trackedTouch = pencilTouch
        lastLocation = pencilTouch.location(in: view)
        latestCoalescedTouches = [pencilTouch]
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let tracked = trackedTouch, touches.contains(tracked) else { return }
        StylusActivityTracker.shared.recordStylusActivity(source: self)
        lastLocation = tracked.location(in: view)
        latestCoalescedTouches = event.coalescedTouches(for: tracked) ?? [tracked]
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        if let tracked = trackedTouch, touches.contains(tracked) {
            lastLocation = tracked.location(in: view)
            latestCoalescedTouches = [tracked]
            trackedTouch = nil
            StylusActivityTracker.shared.endStylusTouch(source: self)
            state = .ended
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        if let tracked = trackedTouch, touches.contains(tracked) {
            lastLocation = tracked.location(in: view)
            trackedTouch = nil
            latestCoalescedTouches.removeAll()
            StylusActivityTracker.shared.endStylusTouch(source: self)
            state = .cancelled
        }
    }

    override func reset() {
        super.reset()
        trackedTouch = nil
        latestCoalescedTouches.removeAll()
        StylusActivityTracker.shared.endStylusTouch(source: self)
    }
}
