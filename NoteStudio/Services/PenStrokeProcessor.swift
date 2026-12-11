import CoreGraphics
import Foundation
import UIKit

struct PenRenderGeometry {
    let cgPath: CGPath
    let isFilledRibbon: Bool
    let lineWidth: CGFloat
    let dashPattern: [CGFloat]
    let opacity: CGFloat
    let colorHex: String
}

private final class PenGeometryCacheBox {
    let geometry: PenRenderGeometry
    init(_ geometry: PenRenderGeometry) {
        self.geometry = geometry
    }
}

enum PenStrokeProcessor {
    private static let geometryCache: NSCache<NSString, PenGeometryCacheBox> = {
        let cache = NSCache<NSString, PenGeometryCacheBox>()
        cache.countLimit = 2048
        return cache
    }()

    // MARK: - Stylus Hardware Normalization & Real-Time Streamline

    /// Maps UIKit's `UITouch.force` (where `1.0` = average touch force and `~6.67` = max Apple Pencil force)
    /// onto a natural `0.0...1.0` writing pressure curve so normal handwriting sits near `~0.5`.
    static func normalizedPressure(
        force: CGFloat,
        maximumPossibleForce: CGFloat,
        isPencil: Bool
    ) -> Double {
        guard isPencil, maximumPossibleForce > 0 else { return 0.5 }
        let scaled = min(1.0, max(0.0, Double(force) / 2.6))
        return min(1.0, max(0.06, pow(scaled, 0.80)))
    }

    /// Velocity-adaptive real-time streamline filter: damps hand tremor at slow speeds while
    /// tracking fast loops and flicks without lag or post-stroke jumping.
    static func streamlinedPoint(
        raw: PenPoint,
        previous: PenPoint,
        strength: Double
    ) -> PenPoint {
        let clamped = min(1.0, max(0.0, strength))
        guard clamped > 0.02 else { return raw }

        let dt = max(0.001, min(0.1, raw.timestamp - previous.timestamp))
        let dist = hypot(raw.x - previous.x, raw.y - previous.y)
        let speed = dist / dt // points per second

        let minAlpha = 1.0 - 0.80 * clamped
        let speedRamp = min(1.0, max(0.0, (speed - 90.0) / 850.0))
        let alpha = min(0.94, minAlpha + (0.94 - minAlpha) * speedRamp * 0.68)

        let x = previous.x + (raw.x - previous.x) * alpha
        let y = previous.y + (raw.y - previous.y) * alpha
        let pressure = previous.pressure * 0.28 + raw.pressure * 0.72
        let altitude = previous.altitude * 0.35 + raw.altitude * 0.65

        return PenPoint(
            x: x,
            y: y,
            pressure: pressure,
            altitude: altitude,
            azimuth: raw.azimuth,
            timestamp: raw.timestamp
        )
    }

    /// Corner- and endpoint-preserving post-smoothing pass that removes high-frequency digitizer
    /// quantization noise without dulling intentional sharp corners (e.g. '7', '4', 'A', 'Z').
    static func smoothFreehandPoints(_ points: [PenPoint], strength: Double) -> [PenPoint] {
        guard points.count >= 3 else { return points }
        let clamped = min(1.0, max(0.0, strength))
        let passes = clamped > 0.55 ? 2 : 1
        let baseWeight = 0.12 + 0.14 * clamped

        var current = deduplicatedPoints(points, minDistance: 0.35)
        guard current.count >= 3 else { return current }

        for _ in 0..<passes {
            var next = current
            for i in 1..<(current.count - 1) {
                let prev = current[i - 1]
                let curr = current[i]
                let after = current[i + 1]

                let v1x = curr.x - prev.x
                let v1y = curr.y - prev.y
                let v2x = after.x - curr.x
                let v2y = after.y - curr.y
                let len1 = hypot(v1x, v1y)
                let len2 = hypot(v2x, v2y)

                var cornerDamping = 1.0
                if len1 > 0.25 && len2 > 0.25 {
                    let cosTurn = (v1x * v2x + v1y * v2y) / (len1 * len2)
                    if cosTurn < 0.70 {
                        // Lock sharp corners (>= ~87 deg) and smoothly ramp 45..87 deg turns
                        let t = max(0.0, (cosTurn - 0.05) / 0.65)
                        cornerDamping = t * t
                    }
                }

                let w = baseWeight * cornerDamping
                let centerW = 1.0 - 2.0 * w
                next[i] = PenPoint(
                    x: prev.x * w + curr.x * centerW + after.x * w,
                    y: prev.y * w + curr.y * centerW + after.y * w,
                    pressure: prev.pressure * 0.15 + curr.pressure * 0.70 + after.pressure * 0.15,
                    altitude: curr.altitude,
                    azimuth: curr.azimuth,
                    timestamp: curr.timestamp
                )
            }
            current = next
        }
        return current
    }

    // MARK: - Straightening & Hold Snap

    static func straightenedPoints(from start: PenPoint, to end: PenPoint, snapAxis: Bool = true) -> [PenPoint] {
        let targetCG = snapAxis
            ? HighlightStrokeProcessor.snapEndpoint(end.cgPoint, from: start.cgPoint, angleThresholdDegrees: 6.0)
            : end.cgPoint
        let avgPressure = (start.pressure + end.pressure) * 0.5
        let avgAlt = (start.altitude + end.altitude) * 0.5
        return [
            PenPoint(start.cgPoint, pressure: avgPressure, altitude: avgAlt, azimuth: start.azimuth, timestamp: start.timestamp),
            PenPoint(targetCG, pressure: avgPressure, altitude: avgAlt, azimuth: end.azimuth, timestamp: max(start.timestamp + 0.05, end.timestamp))
        ]
    }

    // MARK: - Style Dynamics (Ballpoint, Monoline, Fountain, Pencil)

    static func effectiveOpacity(for stroke: PenStroke) -> CGFloat {
        let base = CGFloat(min(1.0, max(0.05, stroke.opacity)))
        guard stroke.style == .pencil, !stroke.points.isEmpty else {
            return base
        }
        let avgAlt = stroke.points.reduce(0.0) { $0 + $1.altitude } / Double(stroke.points.count)
        // Tilt factor: 0 when upright (>= 1.15 rad), 1 when tilted flat (<= 0.30 rad)
        let tilt = min(1.0, max(0.0, (1.15 - avgAlt) / 0.85))
        let sens = min(1.0, max(0.0, stroke.pressureSensitivity))
        let graphiteAlpha = 0.90 - 0.34 * tilt * sens
        return max(0.12, min(1.0, base * CGFloat(graphiteAlpha)))
    }

    static func pointRadii(for stroke: PenStroke) -> [CGFloat] {
        let pts = stroke.points
        guard !pts.isEmpty else { return [] }

        let baseRadius = max(0.25, CGFloat(stroke.width) * 0.5)
        let sens = CGFloat(min(1.0, max(0.0, stroke.pressureSensitivity)))

        if stroke.style == .monoline || stroke.lineStyle != .solid || sens <= 0.01 {
            return Array(repeating: baseRadius, count: pts.count)
        }

        // Precompute cumulative arc lengths and instantaneous speeds
        var cumulativeLen = Array(repeating: CGFloat(0), count: pts.count)
        var speeds = Array(repeating: CGFloat(0), count: pts.count)
        for i in 1..<pts.count {
            let d = CGFloat(hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y))
            cumulativeLen[i] = cumulativeLen[i - 1] + d
            let dt = CGFloat(max(0.001, pts[i].timestamp - pts[i - 1].timestamp))
            speeds[i] = d / dt
        }
        if pts.count >= 2 {
            speeds[0] = speeds[1]
        }
        let totalLen = cumulativeLen.last ?? 0

        var radii = Array(repeating: baseRadius, count: pts.count)
        let nibAngle: CGFloat = -0.66 // ~ -38 deg classic fountain pen nib angle

        for i in 0..<pts.count {
            let p = pts[i]
            let pressure = CGFloat(p.pressure)
            let speedNorm = min(1.0, max(0.0, (speeds[i] - 180.0) / 1400.0))

            var factor: CGFloat = 1.0
            switch stroke.style {
            case .monoline:
                factor = 1.0

            case .pen:
                // Ballpoint: responsive pressure + subtle high-speed slimming + crisp flick taper
                let pressureMod = 1.0 + (pressure - 0.5) * 0.68 * sens
                let velocityMod = 1.0 - 0.18 * speedNorm * sens
                factor = pressureMod * velocityMod

            case .fountain:
                // Calligraphic Fountain: angled nib direction + rich pressure swell + liquid flow
                let dir = tangentDirection(at: i, in: pts)
                let strokeAngle = atan2(dir.y, dir.x)
                let nibCross = abs(sin(strokeAngle - nibAngle))
                let nibMod = 1.0 + (nibCross - 0.5) * 0.78 * sens
                let pressureMod = 1.0 + (pressure - 0.5) * 0.85 * sens
                let velocityMod = 1.0 - 0.20 * speedNorm * sens
                factor = max(0.34, nibMod * pressureMod * velocityMod)

            case .pencil:
                // Graphite Pencil: crisp point when upright, broad shading stroke when tilted
                let tilt = CGFloat(min(1.0, max(0.0, (1.15 - p.altitude) / 0.85)))
                let tiltWiden = 1.0 + tilt * 1.15 * sens
                let pressureMod = 1.0 + (pressure - 0.5) * 0.50 * sens
                factor = tiltWiden * pressureMod
            }

            // Natural entry/exit taper on fast open freehand strokes (skip for straight lines and closed shapes)
            let isClosedLoop = pts.count >= 4
                && hypot(pts[pts.count - 1].x - pts[0].x, pts[pts.count - 1].y - pts[0].y) <= Double(max(2.5, baseRadius * 2.5))
            if !stroke.isStraightLine && !isClosedLoop && totalLen > 10.0 && (stroke.style == .pen || stroke.style == .fountain) {
                let taperZone = min(12.0, totalLen * 0.20)
                if taperZone > 1.5 {
                    let distFromStart = cumulativeLen[i]
                    let distFromEnd = totalLen - cumulativeLen[i]
                    let edgeDist = min(distFromStart, distFromEnd)
                    if edgeDist < taperZone {
                        let edgeT = edgeDist / taperZone // 0 at tip -> 1 inside stroke
                        let minTipRatio = max(0.36, 1.0 - (0.35 + 0.35 * speedNorm) * sens)
                        let smoothT = edgeT * edgeT * (3.0 - 2.0 * edgeT)
                        factor *= (minTipRatio + (1.0 - minTipRatio) * smoothT)
                    }
                }
            }

            radii[i] = max(0.25, baseRadius * factor)
        }

        // Smooth interior radius transitions so liquid ink never exhibits width stair-stepping
        if radii.count >= 4 {
            var smoothed = radii
            for i in 1..<(radii.count - 1) {
                smoothed[i] = radii[i - 1] * 0.22 + radii[i] * 0.56 + radii[i + 1] * 0.22
            }
            radii = smoothed
        }

        return radii
    }

    // MARK: - Vector Render Geometry & Ribbon Mesh

    static func makeRenderGeometry(for stroke: PenStroke, cacheable: Bool = false) -> PenRenderGeometry {
        let key: NSString? = cacheable ? cacheKey(for: stroke) : nil
        if let key, let hit = geometryCache.object(forKey: key) {
            return hit.geometry
        }

        let opacity = effectiveOpacity(for: stroke)
        let width = max(0.5, CGFloat(stroke.width))
        let geometry: PenRenderGeometry

        if stroke.lineStyle != .solid || stroke.style == .monoline {
            let centerPath = HighlightStrokeProcessor.makeSmoothCGPath(
                for: stroke.points.map(\.cgPoint),
                isStraightLine: stroke.isStraightLine
            )
            let dashes: [CGFloat]
            switch stroke.lineStyle {
            case .solid:
                dashes = []
            case .dashed:
                dashes = [max(6.0, width * 3.0), max(5.0, width * 2.1)]
            case .dotted:
                dashes = [0.5, max(5.0, width * 2.3)]
            }
            geometry = PenRenderGeometry(
                cgPath: centerPath,
                isFilledRibbon: false,
                lineWidth: width,
                dashPattern: dashes,
                opacity: opacity,
                colorHex: stroke.colorHex
            )
        } else {
            let ribbonPath = makeVariableWidthRibbonPath(for: stroke)
            geometry = PenRenderGeometry(
                cgPath: ribbonPath,
                isFilledRibbon: true,
                lineWidth: width,
                dashPattern: [],
                opacity: opacity,
                colorHex: stroke.colorHex
            )
        }

        if let key {
            geometryCache.setObject(PenGeometryCacheBox(geometry), forKey: key)
        }
        return geometry
    }

    /// Builds a single closed variable-width quadratic-Bezier ribbon `CGPath` with uniform
    /// non-zero winding across all subpaths (zero joint overlaps, zero miter spikes).
    static func makeVariableWidthRibbonPath(for stroke: PenStroke) -> CGPath {
        let path = CGMutablePath()
        guard !stroke.points.isEmpty else { return path }

        if stroke.isStraightLine, let first = stroke.points.first, let last = stroke.points.last {
            let twoPtStroke = PenStroke(
                id: stroke.id,
                points: [first, last],
                colorHex: stroke.colorHex,
                width: stroke.width,
                opacity: stroke.opacity,
                style: stroke.style,
                lineStyle: stroke.lineStyle,
                pressureSensitivity: stroke.pressureSensitivity,
                isStraightLine: true
            )
            let r = pointRadii(for: twoPtStroke)
            appendRibbonSegment(points: [first.cgPoint, last.cgPoint], radii: r, to: path)
            return path
        }

        let filtered = deduplicatedStroke(stroke, minDistance: 0.35)
        let cgPts = filtered.points.map(\.cgPoint)
        let radii = pointRadii(for: filtered)

        guard cgPts.count >= 2 else {
            if let p = cgPts.first {
                appendOrientedCircle(center: p, radius: radii.first ?? max(0.5, CGFloat(stroke.width) * 0.5), to: path)
            }
            return path
        }

        // Split into smooth sub-ribbons at sharp cusps (> ~95 deg turn) so tight reversals get clean round caps
        var segmentStart = 0
        for i in 1..<(cgPts.count - 1) {
            let v1 = CGPoint(x: cgPts[i].x - cgPts[i - 1].x, y: cgPts[i].y - cgPts[i - 1].y)
            let v2 = CGPoint(x: cgPts[i + 1].x - cgPts[i].x, y: cgPts[i + 1].y - cgPts[i].y)
            let l1 = hypot(v1.x, v1.y)
            let l2 = hypot(v2.x, v2.y)
            if l1 > 0.1 && l2 > 0.1 {
                let dot = (v1.x * v2.x + v1.y * v2.y) / (l1 * l2)
                if dot < -0.10 {
                    let subPts = Array(cgPts[segmentStart...i])
                    let subRadii = Array(radii[segmentStart...i])
                    appendRibbonSegment(points: subPts, radii: subRadii, to: path)
                    segmentStart = i
                }
            }
        }

        let tailPts = Array(cgPts[segmentStart..<cgPts.count])
        let tailRadii = Array(radii[segmentStart..<radii.count])
        appendRibbonSegment(points: tailPts, radii: tailRadii, to: path)
        return path
    }

    private static func appendRibbonSegment(points: [CGPoint], radii: [CGFloat], to path: CGMutablePath) {
        guard let first = points.first else { return }
        let r0 = radii.first ?? 1.0

        if points.count == 1 {
            appendOrientedCircle(center: first, radius: r0, to: path)
            return
        }

        let totalDist = hypot(points.last!.x - first.x, points.last!.y - first.y)
        if points.count == 2 && totalDist < 0.35 {
            appendOrientedCircle(center: first, radius: max(r0, radii.last ?? r0), to: path)
            return
        }

        let n = points.count
        var normals = Array(repeating: CGPoint(x: 0, y: 1), count: n)
        var tangents = Array(repeating: CGPoint(x: 1, y: 0), count: n)

        for i in 0..<n {
            let dir: CGPoint
            if i == 0 {
                dir = unitVector(from: points[0], to: points[1])
            } else if i == n - 1 {
                dir = unitVector(from: points[n - 2], to: points[n - 1])
            } else {
                let d1 = unitVector(from: points[i - 1], to: points[i])
                let d2 = unitVector(from: points[i], to: points[i + 1])
                let sum = CGPoint(x: d1.x + d2.x, y: d1.y + d2.y)
                let len = hypot(sum.x, sum.y)
                dir = len > 1e-4 ? CGPoint(x: sum.x / len, y: sum.y / len) : d2
            }
            tangents[i] = dir
            normals[i] = CGPoint(x: -dir.y, y: dir.x)
        }

        var leftRail = Array(repeating: CGPoint.zero, count: n)
        var rightRail = Array(repeating: CGPoint.zero, count: n)
        for i in 0..<n {
            let r = radii[i]
            leftRail[i] = CGPoint(x: points[i].x + normals[i].x * r, y: points[i].y + normals[i].y * r)
            rightRail[i] = CGPoint(x: points[i].x - normals[i].x * r, y: points[i].y - normals[i].y * r)
        }

        path.move(to: leftRail[0])
        if n == 2 {
            path.addLine(to: leftRail[1])
        } else {
            for i in 1..<(n - 1) {
                let mid = CGPoint(
                    x: (leftRail[i].x + leftRail[i + 1].x) * 0.5,
                    y: (leftRail[i].y + leftRail[i + 1].y) * 0.5
                )
                path.addQuadCurve(to: mid, control: leftRail[i])
            }
            path.addLine(to: leftRail[n - 1])
        }

        // Semicircular end cap around points[n - 1] from +normal through +tangent to -normal
        let endCenter = points[n - 1]
        let endR = radii[n - 1]
        let endN = normals[n - 1]
        let endT = tangents[n - 1]
        let capSteps = 6
        for step in 1...capSteps {
            let theta = (.pi * CGFloat(step)) / CGFloat(capSteps)
            let c = cos(theta)
            let s = sin(theta)
            let pt = CGPoint(
                x: endCenter.x + (endN.x * c + endT.x * s) * endR,
                y: endCenter.y + (endN.y * c + endT.y * s) * endR
            )
            path.addLine(to: pt)
        }

        // Right rail back to start
        if n == 2 {
            path.addLine(to: rightRail[0])
        } else {
            for i in stride(from: n - 2, through: 1, by: -1) {
                let mid = CGPoint(
                    x: (rightRail[i].x + rightRail[i - 1].x) * 0.5,
                    y: (rightRail[i].y + rightRail[i - 1].y) * 0.5
                )
                path.addQuadCurve(to: mid, control: rightRail[i])
            }
            path.addLine(to: rightRail[0])
        }

        // Semicircular start cap around points[0] from -normal through -tangent back to +normal
        let startCenter = points[0]
        let startR = radii[0]
        let startN = normals[0]
        let startT = tangents[0]
        for step in 1..<capSteps {
            let theta = (.pi * CGFloat(step)) / CGFloat(capSteps)
            let c = cos(theta)
            let s = sin(theta)
            let pt = CGPoint(
                x: startCenter.x - (startN.x * c + startT.x * s) * startR,
                y: startCenter.y - (startN.y * c + startT.y * s) * startR
            )
            path.addLine(to: pt)
        }
        path.closeSubpath()
    }

    private static func appendOrientedCircle(center: CGPoint, radius: CGFloat, to path: CGMutablePath) {
        let r = max(0.3, radius)
        let steps = 12
        for i in 0...steps {
            let angle = -(.pi * 2.0 * CGFloat(i)) / CGFloat(steps)
            let pt = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
            if i == 0 {
                path.move(to: pt)
            } else {
                path.addLine(to: pt)
            }
        }
        path.closeSubpath()
    }

    // MARK: - CoreGraphics Vector Drawing & Offscreen Image Rendering

    static func drawStrokes(_ strokes: [PenStroke], in context: CGContext, clipBounds: CGRect? = nil) {
        guard !strokes.isEmpty else { return }
        for stroke in strokes {
            if let clipBounds, !stroke.boundingBox.intersects(clipBounds) {
                continue
            }
            drawStroke(stroke, in: context, cacheable: true)
        }
    }

    static func drawStroke(_ stroke: PenStroke, in context: CGContext, cacheable: Bool = true) {
        guard !stroke.points.isEmpty else { return }
        let geom = makeRenderGeometry(for: stroke, cacheable: cacheable)
        let cgColor = UIColor(hex: geom.colorHex).cgColor

        context.saveGState()
        context.setAlpha(geom.opacity)

        if geom.isFilledRibbon {
            context.setFillColor(cgColor)
            context.addPath(geom.cgPath)
            context.fillPath(using: .winding)
        } else {
            if geom.opacity < 0.995 {
                context.beginTransparencyLayer(auxiliaryInfo: nil)
            }
            context.setStrokeColor(cgColor)
            context.setLineWidth(geom.lineWidth)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            if !geom.dashPattern.isEmpty {
                context.setLineDash(phase: 0, lengths: geom.dashPattern)
            }
            context.addPath(geom.cgPath)
            context.strokePath()
            if geom.opacity < 0.995 {
                context.endTransparencyLayer()
            }
        }
        context.restoreGState()
    }

    static func renderImage(
        strokes: [PenStroke],
        in sourceRect: CGRect,
        scale: CGFloat = 2.0
    ) -> UIImage {
        guard sourceRect.width > 0, sourceRect.height > 0 else {
            return UIImage()
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(0.25, scale)
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: sourceRect.size, format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            cg.translateBy(x: -sourceRect.minX, y: -sourceRect.minY)
            drawStrokes(strokes, in: cg, clipBounds: sourceRect)
        }
    }

    // MARK: - Eraser Hit-Testing & Partial Pixel Split

    static func hitTest(
        stroke: PenStroke,
        near eraserPoints: [CGPoint],
        eraserRadius: CGFloat
    ) -> Bool {
        guard !eraserPoints.isEmpty, !stroke.points.isEmpty else { return false }

        let strokeHalfWidth = CGFloat(stroke.width) * 0.5
        let broadThreshold = eraserRadius + strokeHalfWidth * 1.6
        let eraserBounds = boundingBox(of: eraserPoints).insetBy(dx: -broadThreshold, dy: -broadThreshold)
        guard stroke.boundingBox.intersects(eraserBounds) else { return false }

        let strokePts = resampledPoints(for: stroke, step: 4.0)
        let threshold = eraserRadius + strokeHalfWidth

        for sp in strokePts {
            for ep in eraserPoints {
                if hypot(sp.x - ep.x, sp.y - ep.y) <= threshold {
                    return true
                }
            }
        }

        if strokePts.count >= 2 {
            for i in 0..<(strokePts.count - 1) {
                let a = strokePts[i]
                let b = strokePts[i + 1]
                for ep in eraserPoints {
                    if pointToSegmentDistance(ep, from: a, to: b) <= threshold {
                        return true
                    }
                }
            }
        }
        return false
    }

    static func eraseStrokes(
        _ strokes: [PenStroke],
        along eraserPoints: [CGPoint],
        style: EraserStyle,
        eraserRadius: CGFloat
    ) -> [PenStroke] {
        guard !eraserPoints.isEmpty else { return strokes }

        switch style {
        case .vector:
            return strokes.filter { !hitTest(stroke: $0, near: eraserPoints, eraserRadius: eraserRadius) }

        case .bitmap:
            var output: [PenStroke] = []
            for stroke in strokes {
                guard hitTest(stroke: stroke, near: eraserPoints, eraserRadius: eraserRadius) else {
                    output.append(stroke)
                    continue
                }

                let dense = resampledPenPoints(for: stroke, step: 3.0)
                let cutRadius = eraserRadius + CGFloat(stroke.width) * 0.45

                var activeRun: [PenPoint] = []
                for pt in dense {
                    let isErased = isPointNearEraserPath(pt.cgPoint, eraserPoints: eraserPoints, radius: cutRadius)
                    if isErased {
                        if activeRun.count >= 2 {
                            output.append(
                                PenStroke(
                                    id: UUID(),
                                    points: activeRun,
                                    colorHex: stroke.colorHex,
                                    width: stroke.width,
                                    opacity: stroke.opacity,
                                    style: stroke.style,
                                    lineStyle: stroke.lineStyle,
                                    pressureSensitivity: stroke.pressureSensitivity,
                                    isStraightLine: stroke.isStraightLine
                                )
                            )
                        }
                        activeRun.removeAll(keepingCapacity: true)
                    } else {
                        activeRun.append(pt)
                    }
                }

                if activeRun.count >= 2 {
                    output.append(
                        PenStroke(
                            id: UUID(),
                            points: activeRun,
                            colorHex: stroke.colorHex,
                            width: stroke.width,
                            opacity: stroke.opacity,
                            style: stroke.style,
                            lineStyle: stroke.lineStyle,
                            pressureSensitivity: stroke.pressureSensitivity,
                            isStraightLine: stroke.isStraightLine
                        )
                    )
                }
            }
            return output
        }
    }

    // MARK: - Geometry Helpers

    static func resampledPoints(for stroke: PenStroke, step: CGFloat) -> [CGPoint] {
        resampledPenPoints(for: stroke, step: step).map(\.cgPoint)
    }

    static func resampledPenPoints(for stroke: PenStroke, step: CGFloat) -> [PenPoint] {
        let raw = stroke.points
        guard raw.count >= 2 else { return raw }

        let source: [PenPoint] = stroke.isStraightLine ? [raw[0], raw[raw.count - 1]] : raw
        var result: [PenPoint] = [source[0]]
        let safeStep = Double(max(1.0, step))

        for i in 1..<source.count {
            let a = source[i - 1]
            let b = source[i]
            let segLen = hypot(b.x - a.x, b.y - a.y)
            if segLen <= safeStep {
                result.append(b)
            } else {
                let segments = Int(ceil(segLen / safeStep))
                for s in 1...segments {
                    let t = Double(s) / Double(segments)
                    result.append(
                        PenPoint(
                            x: a.x + (b.x - a.x) * t,
                            y: a.y + (b.y - a.y) * t,
                            pressure: a.pressure + (b.pressure - a.pressure) * t,
                            altitude: a.altitude + (b.altitude - a.altitude) * t,
                            azimuth: a.azimuth + (b.azimuth - a.azimuth) * t,
                            timestamp: a.timestamp + (b.timestamp - a.timestamp) * t
                        )
                    )
                }
            }
        }
        return result
    }

    private static func deduplicatedPoints(_ points: [PenPoint], minDistance: Double) -> [PenPoint] {
        guard let first = points.first else { return [] }
        if points.count == 1 { return points }
        var out: [PenPoint] = [first]
        out.reserveCapacity(points.count)
        for i in 1..<(points.count - 1) {
            let prev = out[out.count - 1]
            let curr = points[i]
            if hypot(curr.x - prev.x, curr.y - prev.y) >= minDistance {
                out.append(curr)
            }
        }
        if let last = points.last {
            if out.count == 1 || hypot(last.x - out[out.count - 1].x, last.y - out[out.count - 1].y) >= 0.05 {
                out.append(last)
            } else {
                out[out.count - 1] = last
            }
        }
        return out
    }

    private static func deduplicatedStroke(_ stroke: PenStroke, minDistance: Double) -> PenStroke {
        var copy = stroke
        copy.points = deduplicatedPoints(stroke.points, minDistance: minDistance)
        return copy
    }

    private static func tangentDirection(at index: Int, in points: [PenPoint]) -> CGPoint {
        let n = points.count
        guard n >= 2 else { return CGPoint(x: 1, y: 0) }
        if index <= 0 {
            return unitVector(from: points[0].cgPoint, to: points[1].cgPoint)
        } else if index >= n - 1 {
            return unitVector(from: points[n - 2].cgPoint, to: points[n - 1].cgPoint)
        } else {
            return unitVector(from: points[index - 1].cgPoint, to: points[index + 1].cgPoint)
        }
    }

    private static func unitVector(from a: CGPoint, to b: CGPoint) -> CGPoint {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let len = hypot(dx, dy)
        guard len > 1e-5 else { return CGPoint(x: 1, y: 0) }
        return CGPoint(x: dx / len, y: dy / len)
    }

    private static func isPointNearEraserPath(
        _ pt: CGPoint,
        eraserPoints: [CGPoint],
        radius: CGFloat
    ) -> Bool {
        if eraserPoints.count == 1, let single = eraserPoints.first {
            return hypot(pt.x - single.x, pt.y - single.y) <= radius
        }
        for ep in eraserPoints {
            if hypot(pt.x - ep.x, pt.y - ep.y) <= radius {
                return true
            }
        }
        for i in 1..<eraserPoints.count {
            if pointToSegmentDistance(pt, from: eraserPoints[i - 1], to: eraserPoints[i]) <= radius {
                return true
            }
        }
        return false
    }

    private static func pointToSegmentDistance(_ p: CGPoint, from a: CGPoint, to b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        guard lenSq > 1e-6 else {
            return hypot(p.x - a.x, p.y - a.y)
        }
        let t = max(0.0, min(1.0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
        let proj = CGPoint(x: a.x + t * dx, y: a.y + t * dy)
        return hypot(p.x - proj.x, p.y - proj.y)
    }

    private static func boundingBox(of pts: [CGPoint]) -> CGRect {
        guard let first = pts.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in pts {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minY = min(minY, p.y)
            maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func cacheKey(for stroke: PenStroke) -> NSString {
        let firstPt = stroke.points.first
        let lastPt = stroke.points.last
        let fx = Int(((firstPt?.x ?? 0) * 10).rounded())
        let fy = Int(((firstPt?.y ?? 0) * 10).rounded())
        let lx = Int(((lastPt?.x ?? 0) * 10).rounded())
        let ly = Int(((lastPt?.y ?? 0) * 10).rounded())
        let w = Int((stroke.width * 100).rounded())
        let op = Int((stroke.opacity * 100).rounded())
        let ps = Int((stroke.pressureSensitivity * 100).rounded())
        return "\(stroke.id.uuidString)-\(stroke.points.count)-\(fx),\(fy)-\(lx),\(ly)-\(stroke.colorHex)-\(w)-\(op)-\(stroke.style.rawValue)-\(stroke.lineStyle.rawValue)-\(ps)-\(stroke.isStraightLine ? 1 : 0)" as NSString
    }
}
