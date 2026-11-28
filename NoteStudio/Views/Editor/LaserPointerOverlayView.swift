import CoreGraphics
import QuartzCore
import UIKit

final class LaserPointerOverlayView: UIView, UIGestureRecognizerDelegate {
    var laserStyle: LaserPointerStyle = .trail
    var laserColor: UIColor = UIColor(hex: "#FF2D55") {
        didSet { setNeedsDisplay() }
    }
    var trailDuration: TimeInterval = 1.2
    var onBecameActive: (() -> Void)?

    private struct LaserSample {
        let location: CGPoint
        let timestamp: CFTimeInterval
    }

    private struct LaserStroke {
        let id: Int
        var points: [LaserSample]
        var isActive: Bool
        var endedAt: CFTimeInterval?
    }

    private var strokes: [LaserStroke] = []
    private var nextStrokeID: Int = 1

    private var activeDotPoint: CGPoint?
    private var lastTouchEndTimestamp: CFTimeInterval?
    private var hoverPoint: CGPoint?

    private var displayLink: CADisplayLink?
    private var singleTouchGesture: LaserTouchGesture?

    private let dotFadeDuration: CFTimeInterval = 0.35
    private let trailDwellBeforeFade: CFTimeInterval = 0.18
    private let dotCometWindow: CFTimeInterval = 0.18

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
        clipsToBounds = false
        contentMode = .redraw

        let gesture = LaserTouchGesture(target: self, action: #selector(handleLaserGesture(_:)))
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
        strokes.removeAll()
        activeDotPoint = nil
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
            activeDotPoint = pt
            lastTouchEndTimestamp = nil

            let strokeID = nextStrokeID
            nextStrokeID += 1
            let stroke = LaserStroke(
                id: strokeID,
                points: [LaserSample(location: pt, timestamp: now)],
                isActive: true,
                endedAt: nil
            )
            strokes.append(stroke)
            startDisplayLinkIfNeeded()
            setNeedsDisplay()

        case .changed:
            activeDotPoint = pt
            if var current = strokes.last, current.isActive {
                let coalesced = recognizer.coalescedLocations(in: self)
                let incoming = coalesced.isEmpty ? [pt] : coalesced
                for samplePt in incoming {
                    if let lastPt = current.points.last?.location {
                        if hypot(samplePt.x - lastPt.x, samplePt.y - lastPt.y) >= 1.5 {
                            current.points.append(LaserSample(location: samplePt, timestamp: now))
                        }
                    } else {
                        current.points.append(LaserSample(location: samplePt, timestamp: now))
                    }
                }
                if laserStyle == .dot {
                    let cutoff = now - dotCometWindow
                    current.points.removeAll { $0.timestamp < cutoff }
                } else {
                    let maxActiveAge = max(2.2, trailDuration + 1.0)
                    let cutoff = now - maxActiveAge
                    if current.points.count > 12 {
                        current.points.removeAll { $0.timestamp < cutoff }
                    }
                }
                strokes[strokes.count - 1] = current
            }
            startDisplayLinkIfNeeded()
            setNeedsDisplay()

        case .ended, .cancelled, .failed:
            lastTouchEndTimestamp = now
            if var current = strokes.last, current.isActive {
                current.isActive = false
                current.endedAt = now
                strokes[strokes.count - 1] = current
            }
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
        if #available(iOS 15.0, *) {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        }
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    private func handleDisplayLinkTick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        let safeTrailDuration = max(0.35, trailDuration)

        strokes.removeAll { stroke in
            if stroke.isActive {
                return false
            }
            guard let endedAt = stroke.endedAt else { return true }
            if laserStyle == .dot && stroke.points.count <= 2 {
                return (now - endedAt) >= dotFadeDuration
            }
            let totalLife = (laserStyle == .dot ? dotFadeDuration : (trailDwellBeforeFade + safeTrailDuration))
            return (now - endedAt) >= totalLife
        }

        if let endTime = lastTouchEndTimestamp, (now - endTime) >= dotFadeDuration {
            activeDotPoint = nil
            lastTouchEndTimestamp = nil
        }

        setNeedsDisplay()

        let isActivelyTouching = (singleTouchGesture?.state == .began || singleTouchGesture?.state == .changed)
        if !isActivelyTouching && strokes.isEmpty && activeDotPoint == nil && hoverPoint == nil {
            stopDisplayLink()
        }
    }

    override func draw(_ rect: CGRect) {
        guard let cg = UIGraphicsGetCurrentContext() else { return }
        let now = CACurrentMediaTime()
        let safeTrailDuration = max(0.35, trailDuration)

        // 1. Render continuous smooth Bezier trails (zero bead overlap)
        for stroke in strokes where stroke.points.count >= 2 {
            if stroke.isActive {
                let path = makeSmoothBezierPath(from: stroke.points.map(\.location))
                drawGlowingStrokePath(
                    path,
                    in: cg,
                    alpha: 1.0,
                    outerWidth: laserStyle == .dot ? 5.0 : 6.5,
                    coreWidth: laserStyle == .dot ? 2.0 : 2.8,
                    glowBlur: laserStyle == .dot ? 9.0 : 13.0
                )
            } else if let endedAt = stroke.endedAt {
                let elapsed = now - endedAt
                if laserStyle == .dot {
                    let progress = max(0.0, min(1.0, elapsed / dotFadeDuration))
                    let alpha = CGFloat(pow(1.0 - progress, 1.35))
                    guard alpha > 0.01 else { continue }
                    let startIdx = min(stroke.points.count - 1, Int(Double(stroke.points.count - 1) * progress * 0.8))
                    let sliced = Array(stroke.points[startIdx...]).map(\.location)
                    guard sliced.count >= 2 else { continue }
                    let path = makeSmoothBezierPath(from: sliced)
                    drawGlowingStrokePath(path, in: cg, alpha: alpha, outerWidth: 5.0, coreWidth: 2.0, glowBlur: 9.0)
                } else {
                    let fadeElapsed = max(0.0, elapsed - trailDwellBeforeFade)
                    let progress = max(0.0, min(1.0, fadeElapsed / safeTrailDuration))
                    let alpha = CGFloat(pow(1.0 - progress, 1.35))
                    guard alpha > 0.01 else { continue }

                    // Retract smoothly from tail toward head while fading
                    let trimFraction = progress * progress * 0.78
                    let startIdx = min(stroke.points.count - 2, Int(Double(stroke.points.count - 1) * trimFraction))
                    let sliced = Array(stroke.points[startIdx...]).map(\.location)
                    guard sliced.count >= 2 else { continue }

                    let path = makeSmoothBezierPath(from: sliced)
                    let widthScale = CGFloat(1.0 - progress * 0.35)
                    drawGlowingStrokePath(
                        path,
                        in: cg,
                        alpha: alpha,
                        outerWidth: 6.5 * widthScale,
                        coreWidth: 2.8 * widthScale,
                        glowBlur: 13.0 * widthScale
                    )
                }
            }
        }

        // 2. Render optical radial-gradient laser dot at active tip or Apple Pencil hover
        if let dot = activeDotPoint {
            let fadeFactor: CGFloat
            let scaleFactor: CGFloat
            if let endTime = lastTouchEndTimestamp {
                let progress = max(0.0, min(1.0, (now - endTime) / dotFadeDuration))
                fadeFactor = CGFloat(pow(1.0 - progress, 1.3))
                scaleFactor = CGFloat(1.0 - progress * 0.25)
            } else {
                fadeFactor = 1.0
                scaleFactor = 1.0
            }

            if fadeFactor > 0.01 {
                let baseRadius: CGFloat = (laserStyle == .dot) ? 16.0 : 12.5
                drawOpticalLaserDot(at: dot, alpha: fadeFactor, radius: baseRadius * scaleFactor, in: cg)
            }
        } else if let hover = hoverPoint {
            drawOpticalLaserDot(at: hover, alpha: 0.76, radius: 11.5, in: cg)
        }
    }

    private func drawGlowingStrokePath(
        _ path: CGPath,
        in cg: CGContext,
        alpha: CGFloat,
        outerWidth: CGFloat,
        coreWidth: CGFloat,
        glowBlur: CGFloat
    ) {
        cg.saveGState()
        cg.setAlpha(alpha)
        cg.beginTransparencyLayer(auxiliaryInfo: nil)
        cg.setLineCap(.round)
        cg.setLineJoin(.round)

        // Outer neon bloom pass
        cg.saveGState()
        cg.setShadow(offset: .zero, blur: glowBlur, color: laserColor.withAlphaComponent(0.95).cgColor)
        cg.setStrokeColor(laserColor.cgColor)
        cg.setLineWidth(outerWidth)
        cg.addPath(path)
        cg.strokePath()
        cg.restoreGState()

        // Inner white-hot core pass
        cg.saveGState()
        cg.setShadow(offset: .zero, blur: 2.5, color: UIColor.white.withAlphaComponent(0.9).cgColor)
        cg.setStrokeColor(UIColor.white.cgColor)
        cg.setLineWidth(coreWidth)
        cg.addPath(path)
        cg.strokePath()
        cg.restoreGState()

        cg.endTransparencyLayer()
        cg.restoreGState()
    }

    private func drawOpticalLaserDot(at point: CGPoint, alpha: CGFloat, radius: CGFloat, in cg: CGContext) {
        cg.saveGState()
        cg.setAlpha(alpha)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let whiteCore = UIColor.white.cgColor
        let tintedCore = blendedWithWhite(laserColor, whiteAmount: 0.55).withAlphaComponent(0.92).cgColor
        let saturatedGlow = laserColor.withAlphaComponent(0.68).cgColor
        let clearEdge = laserColor.withAlphaComponent(0.0).cgColor

        let colors = [whiteCore, tintedCore, saturatedGlow, clearEdge] as CFArray
        let locations: [CGFloat] = [0.0, 0.24, 0.54, 1.0]

        if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) {
            cg.drawRadialGradient(
                gradient,
                startCenter: point,
                startRadius: 0,
                endCenter: point,
                endRadius: radius,
                options: [.drawsAfterEndLocation]
            )
        }

        // Crisp specular center dot
        let coreR = max(2.2, radius * 0.22)
        let coreRect = CGRect(x: point.x - coreR, y: point.y - coreR, width: coreR * 2, height: coreR * 2)
        cg.setFillColor(UIColor.white.withAlphaComponent(0.98).cgColor)
        cg.fillEllipse(in: coreRect)

        cg.restoreGState()
    }

    private func blendedWithWhite(_ color: UIColor, whiteAmount: CGFloat) -> UIColor {
        var r: CGFloat = 1, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        let t = max(0, min(1, whiteAmount))
        return UIColor(
            red: r + (1.0 - r) * t,
            green: g + (1.0 - g) * t,
            blue: b + (1.0 - b) * t,
            alpha: a
        )
    }

    private func makeSmoothBezierPath(from pts: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = pts.first else { return path }

        if pts.count == 1 {
            path.move(to: first)
            path.addLine(to: CGPoint(x: first.x + 0.5, y: first.y + 0.5))
            return path
        }

        if pts.count == 2 {
            path.move(to: first)
            path.addLine(to: pts[1])
            return path
        }

        path.move(to: first)
        for i in 1..<(pts.count - 1) {
            let curr = pts[i]
            let next = pts[i + 1]
            let mid = CGPoint(x: (curr.x + next.x) * 0.5, y: (curr.y + next.y) * 0.5)
            path.addQuadCurve(to: mid, control: curr)
        }
        if let last = pts.last {
            path.addLine(to: last)
        }
        return path
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }
}

private final class LaserTouchGesture: UIGestureRecognizer {
    private var trackedTouch: UITouch?
    private var latestCoalescedTouches: [UITouch] = []

    func coalescedLocations(in view: UIView?) -> [CGPoint] {
        latestCoalescedTouches.map { $0.location(in: view) }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if (event.allTouches?.count ?? touches.count) > 1 {
            trackedTouch = nil
            latestCoalescedTouches.removeAll()
            state = .failed
            return
        }
        guard let first = touches.first else {
            state = .failed
            return
        }
        trackedTouch = first
        latestCoalescedTouches = [first]
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        if (event.allTouches?.count ?? touches.count) > 1 {
            trackedTouch = nil
            latestCoalescedTouches.removeAll()
            state = .cancelled
            return
        }
        if let tracked = trackedTouch, touches.contains(tracked) {
            latestCoalescedTouches = event.coalescedTouches(for: tracked) ?? [tracked]
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        if let tracked = trackedTouch, touches.contains(tracked) {
            latestCoalescedTouches = [tracked]
            trackedTouch = nil
            state = .ended
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        trackedTouch = nil
        latestCoalescedTouches.removeAll()
        state = .cancelled
    }

    override func reset() {
        super.reset()
        trackedTouch = nil
        latestCoalescedTouches.removeAll()
    }
}
