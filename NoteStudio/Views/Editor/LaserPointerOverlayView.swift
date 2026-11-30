import CoreGraphics
import QuartzCore
import UIKit

final class LaserPointerOverlayView: UIView, UIGestureRecognizerDelegate {
    var laserStyle: LaserPointerStyle = .trail {
        didSet { setNeedsDisplay() }
    }
    var laserColor: UIColor = UIColor(hex: "#FF2D55") {
        didSet { setNeedsDisplay() }
    }
    var laserSize: CGFloat = 14.0 {
        didSet { setNeedsDisplay() }
    }
    var trailDuration: TimeInterval = 0.9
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

    private let dotFadeDuration: CFTimeInterval = 0.22
    private let holdDwellBeforeFade: CFTimeInterval = 0.22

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

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = false
        contentMode = .redraw

        let gesture = LaserTouchGesture(target: self, action: #selector(handleLaserGesture(_:)))
        gesture.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        gesture.delegate = self
        gesture.cancelsTouchesInView = false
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
                if laserStyle == .trail {
                    let cutoff = now - max(0.35, trailDuration)
                    current.points.removeAll { $0.timestamp < cutoff }
                } else if laserStyle == .dot {
                    current.points = [LaserSample(location: pt, timestamp: now)]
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

        if laserStyle == .trail {
            // In Tail mode, continuously age points even on the active stroke so the comet chases the tip.
            let cutoff = now - safeTrailDuration
            for idx in strokes.indices {
                if strokes[idx].isActive {
                    if strokes[idx].points.count > 1 {
                        strokes[idx].points.removeAll { $0.timestamp < cutoff }
                    }
                } else {
                    strokes[idx].points.removeAll { $0.timestamp < cutoff }
                }
            }
            strokes.removeAll { !$0.isActive && $0.points.count < 2 }
        } else {
            strokes.removeAll { stroke in
                if stroke.isActive {
                    return false
                }
                guard let endedAt = stroke.endedAt else { return true }
                if laserStyle == .dot {
                    return (now - endedAt) >= dotFadeDuration
                }
                return (now - endedAt) >= (holdDwellBeforeFade + safeTrailDuration)
            }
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

        // 1. Render tapered neon ribbons for Tail and Hold modes
        if laserStyle != .dot {
            for stroke in strokes where stroke.points.count >= 2 {
                if laserStyle == .trail {
                    let cutoff = now - safeTrailDuration
                    let alive = stroke.points.filter { $0.timestamp >= cutoff }
                    guard alive.count >= 2 else { continue }
                    let alpha: CGFloat
                    if stroke.isActive {
                        alpha = 1.0
                    } else if let endedAt = stroke.endedAt {
                        let p = max(0.0, min(1.0, (now - endedAt) / safeTrailDuration))
                        alpha = CGFloat(pow(1.0 - p, 1.15))
                    } else {
                        alpha = 1.0
                    }
                    drawTaperedNeonRibbon(
                        points: alive.map(\.location),
                        alpha: alpha,
                        tailRadius: 0.0,
                        headRadius: max(3.5, laserSize * 0.42),
                        coreTailRadius: 0.0,
                        coreHeadRadius: max(1.6, laserSize * 0.20),
                        in: cg
                    )
                } else {
                    // Hold mode: stays full while holding, then dwells briefly and retracts & fades after lift
                    if stroke.isActive {
                        drawTaperedNeonRibbon(
                            points: stroke.points.map(\.location),
                            alpha: 1.0,
                            tailRadius: max(1.8, laserSize * 0.16),
                            headRadius: max(3.5, laserSize * 0.42),
                            coreTailRadius: max(0.8, laserSize * 0.08),
                            coreHeadRadius: max(1.6, laserSize * 0.20),
                            in: cg
                        )
                    } else if let endedAt = stroke.endedAt {
                        let elapsed = now - endedAt
                        let fadeElapsed = max(0.0, elapsed - holdDwellBeforeFade)
                        let progress = max(0.0, min(1.0, fadeElapsed / safeTrailDuration))
                        let alpha = CGFloat(pow(1.0 - progress, 1.35))
                        guard alpha > 0.01 else { continue }

                        let trimFraction = progress * progress * 0.78
                        let startIdx = min(stroke.points.count - 2, Int(Double(stroke.points.count - 1) * trimFraction))
                        let sliced = Array(stroke.points[startIdx...]).map(\.location)
                        guard sliced.count >= 2 else { continue }

                        let widthScale = CGFloat(1.0 - progress * 0.35)
                        drawTaperedNeonRibbon(
                            points: sliced,
                            alpha: alpha,
                            tailRadius: max(0.6, laserSize * 0.14 * widthScale),
                            headRadius: max(3.0, laserSize * 0.42 * widthScale),
                            coreTailRadius: 0.0,
                            coreHeadRadius: max(1.4, laserSize * 0.20 * widthScale),
                            in: cg
                        )
                    }
                }
            }
        }

        // 2. Render optical radial-gradient laser dot at active tip or Apple Pencil hover
        if let dot = activeDotPoint {
            let fadeFactor: CGFloat
            let scaleFactor: CGFloat
            if let endTime = lastTouchEndTimestamp {
                let progress = max(0.0, min(1.0, (now - endTime) / dotFadeDuration))
                fadeFactor = CGFloat(pow(1.0 - progress, 1.25))
                scaleFactor = CGFloat(1.0 - progress * 0.28)
            } else {
                fadeFactor = 1.0
                scaleFactor = 1.0
            }

            if fadeFactor > 0.01 {
                let baseRadius = (laserStyle == .dot) ? max(10.0, laserSize * 1.15) : max(8.0, laserSize * 0.85)
                drawOpticalLaserDot(at: dot, alpha: fadeFactor, radius: baseRadius * scaleFactor, in: cg)
            }
        } else if let hover = hoverPoint {
            drawOpticalLaserDot(at: hover, alpha: 0.78, radius: max(8.0, laserSize * 0.82), in: cg)
        }
    }

    private func drawTaperedNeonRibbon(
        points: [CGPoint],
        alpha: CGFloat,
        tailRadius: CGFloat,
        headRadius: CGFloat,
        coreTailRadius: CGFloat,
        coreHeadRadius: CGFloat,
        in cg: CGContext
    ) {
        let smoothed = smoothPolyline(points)
        guard let outerPath = makeTaperedRibbonPath(
            points: smoothed,
            tailRadius: tailRadius,
            headRadius: headRadius
        ) else {
            return
        }

        cg.saveGState()
        cg.setAlpha(alpha)
        cg.beginTransparencyLayer(auxiliaryInfo: nil)

        // Outer neon glow ribbon
        cg.saveGState()
        cg.setShadow(offset: .zero, blur: max(8.0, laserSize * 0.9), color: laserColor.withAlphaComponent(0.95).cgColor)
        cg.setFillColor(laserColor.cgColor)
        cg.addPath(outerPath)
        cg.fillPath()
        cg.restoreGState()

        // Inner white-hot tapered core ribbon
        if let corePath = makeTaperedRibbonPath(
            points: smoothed,
            tailRadius: coreTailRadius,
            headRadius: coreHeadRadius
        ) {
            cg.saveGState()
            cg.setShadow(offset: .zero, blur: 2.5, color: UIColor.white.withAlphaComponent(0.9).cgColor)
            cg.setFillColor(UIColor.white.cgColor)
            cg.addPath(corePath)
            cg.fillPath()
            cg.restoreGState()
        }

        cg.endTransparencyLayer()
        cg.restoreGState()
    }

    private func smoothPolyline(_ raw: [CGPoint]) -> [CGPoint] {
        guard raw.count >= 3 else { return raw }
        var filtered: [CGPoint] = [raw[0]]
        for pt in raw.dropFirst() {
            if let prev = filtered.last, hypot(pt.x - prev.x, pt.y - prev.y) >= 1.2 {
                filtered.append(pt)
            }
        }
        guard filtered.count >= 3 else { return filtered }

        var smoothed = filtered
        for i in 1..<(filtered.count - 1) {
            let p0 = filtered[i - 1]
            let p1 = filtered[i]
            let p2 = filtered[i + 1]
            smoothed[i] = CGPoint(
                x: p0.x * 0.25 + p1.x * 0.50 + p2.x * 0.25,
                y: p0.y * 0.25 + p1.y * 0.50 + p2.y * 0.25
            )
        }
        return smoothed
    }

    private func makeTaperedRibbonPath(
        points: [CGPoint],
        tailRadius: CGFloat,
        headRadius: CGFloat
    ) -> CGPath? {
        guard points.count >= 2 else { return nil }
        let count = points.count
        var leftSide: [CGPoint] = []
        var rightSide: [CGPoint] = []
        leftSide.reserveCapacity(count)
        rightSide.reserveCapacity(count)

        var lastNormal = CGVector(dx: 0, dy: 1)

        for i in 0..<count {
            let prev = points[max(0, i - 1)]
            let next = points[min(count - 1, i + 1)]
            let dx = next.x - prev.x
            let dy = next.y - prev.y
            let len = hypot(dx, dy)

            let normal: CGVector
            if len > 0.001 {
                normal = CGVector(dx: -dy / len, dy: dx / len)
                lastNormal = normal
            } else {
                normal = lastNormal
            }

            let t = CGFloat(i) / CGFloat(count - 1)
            let eased = pow(t, 0.8)
            let r = tailRadius + (headRadius - tailRadius) * eased
            let pt = points[i]

            leftSide.append(CGPoint(x: pt.x + normal.dx * r, y: pt.y + normal.dy * r))
            rightSide.append(CGPoint(x: pt.x - normal.dx * r, y: pt.y - normal.dy * r))
        }

        guard let firstLeft = leftSide.first, let headPt = points.last else { return nil }
        let path = CGMutablePath()
        path.move(to: firstLeft)

        for i in 1..<leftSide.count {
            path.addLine(to: leftSide[i])
        }

        // Smooth rounded head cap around the leading tip
        let prevPt = points[count - 2]
        let headDX = headPt.x - prevPt.x
        let headDY = headPt.y - prevPt.y
        let headLen = hypot(headDX, headDY)
        if headLen > 0.001, headRadius > 0.2 {
            let ux = headDX / headLen
            let uy = headDY / headLen
            let tipExtend = CGPoint(x: headPt.x + ux * headRadius, y: headPt.y + uy * headRadius)
            if let lastLeft = leftSide.last, let lastRight = rightSide.last {
                path.addQuadCurve(to: tipExtend, control: CGPoint(x: lastLeft.x + ux * headRadius * 0.55, y: lastLeft.y + uy * headRadius * 0.55))
                path.addQuadCurve(to: lastRight, control: CGPoint(x: lastRight.x + ux * headRadius * 0.55, y: lastRight.y + uy * headRadius * 0.55))
            }
        }

        for i in stride(from: rightSide.count - 1, through: 0, by: -1) {
            path.addLine(to: rightSide[i])
        }

        path.closeSubpath()
        return path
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
    private var latestCoalescedTouches: [UITouch] = []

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
        latestCoalescedTouches = [pencilTouch]
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let tracked = trackedTouch, touches.contains(tracked) else { return }
        StylusActivityTracker.shared.recordStylusActivity(source: self)
        latestCoalescedTouches = event.coalescedTouches(for: tracked) ?? [tracked]
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        if let tracked = trackedTouch, touches.contains(tracked) {
            latestCoalescedTouches = [tracked]
            trackedTouch = nil
            StylusActivityTracker.shared.endStylusTouch(source: self)
            state = .ended
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        if let tracked = trackedTouch, touches.contains(tracked) {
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
