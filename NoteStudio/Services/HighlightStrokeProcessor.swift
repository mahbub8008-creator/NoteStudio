import CoreGraphics
import Foundation

enum HighlightStrokeProcessor {
    // MARK: - Straightening & Snapping

    static func snapEndpoint(
        _ end: CGPoint,
        from start: CGPoint,
        angleThresholdDegrees: CGFloat = 8.0
    ) -> CGPoint {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let dist = hypot(dx, dy)
        guard dist > 1.0 else { return end }

        let angleRad = atan2(dy, dx)
        let angleDeg = angleRad * 180.0 / .pi

        // Horizontal: near 0 deg or +-180 deg
        if abs(angleDeg) <= angleThresholdDegrees || abs(abs(angleDeg) - 180.0) <= angleThresholdDegrees {
            return CGPoint(x: end.x, y: start.y)
        }
        // Vertical: near +-90 deg
        if abs(abs(angleDeg) - 90.0) <= angleThresholdDegrees {
            return CGPoint(x: start.x, y: end.y)
        }
        return end
    }

    static func straightenedPoints(from start: CGPoint, to end: CGPoint) -> [HighlightPoint] {
        let snapped = snapEndpoint(end, from: start)
        return [HighlightPoint(start), HighlightPoint(snapped)]
    }

    static func shouldStraightenOnHold(points: [CGPoint]) -> Bool {
        guard points.count >= 2, let first = points.first, let last = points.last else {
            return false
        }
        let chord = hypot(last.x - first.x, last.y - first.y)
        guard chord >= 24.0 else { return false }

        let polyLen = polylineLength(points)
        guard polyLen <= chord * 1.35 else { return false }

        let maxPerp = maxPerpendicularDistance(points: points, from: first, to: last)
        return (maxPerp / chord) <= 0.18
    }

    // MARK: - Freehand Smoothing & CGPath Generation

    static func smoothFreehandPoints(_ points: [CGPoint], passes: Int = 2) -> [HighlightPoint] {
        guard points.count >= 3 else {
            return points.map(HighlightPoint.init)
        }
        var current = points
        let clampedPasses = max(0, passes)
        for _ in 0..<clampedPasses {
            var next = current
            for i in 1..<(current.count - 1) {
                let prev = current[i - 1]
                let curr = current[i]
                let after = current[i + 1]
                next[i] = CGPoint(
                    x: prev.x * 0.22 + curr.x * 0.56 + after.x * 0.22,
                    y: prev.y * 0.22 + curr.y * 0.56 + after.y * 0.22
                )
            }
            current = next
        }
        return current.map(HighlightPoint.init)
    }

    static func makeSmoothCGPath(for stroke: HighlightStroke) -> CGPath {
        makeSmoothCGPath(for: stroke.points.map(\.cgPoint), isStraightLine: stroke.isStraightLine)
    }

    static func makeSmoothCGPath(for pts: [CGPoint], isStraightLine: Bool = false) -> CGPath {
        let path = CGMutablePath()
        guard let first = pts.first else { return path }

        if pts.count == 1 {
            path.move(to: first)
            path.addLine(to: CGPoint(x: first.x + 0.25, y: first.y + 0.25))
            return path
        }

        if pts.count == 2 || isStraightLine {
            path.move(to: first)
            path.addLine(to: pts.last ?? first)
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

    // MARK: - Eraser Hit-Testing & Partial Split

    static func hitTest(
        stroke: HighlightStroke,
        near eraserPoints: [CGPoint],
        eraserRadius: CGFloat
    ) -> Bool {
        guard !eraserPoints.isEmpty, !stroke.points.isEmpty else { return false }

        let threshold = eraserRadius + CGFloat(stroke.width) * 0.5
        let eraserBounds = boundingBox(of: eraserPoints).insetBy(dx: -threshold, dy: -threshold)
        guard stroke.boundingBox.intersects(eraserBounds) else { return false }

        let strokePts = resampledPoints(for: stroke, step: 6.0)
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
        _ strokes: [HighlightStroke],
        along eraserPoints: [CGPoint],
        style: EraserStyle,
        eraserRadius: CGFloat
    ) -> [HighlightStroke] {
        guard !eraserPoints.isEmpty else { return strokes }

        switch style {
        case .vector:
            return strokes.filter { !hitTest(stroke: $0, near: eraserPoints, eraserRadius: eraserRadius) }

        case .bitmap:
            var output: [HighlightStroke] = []
            for stroke in strokes {
                guard hitTest(stroke: stroke, near: eraserPoints, eraserRadius: eraserRadius) else {
                    output.append(stroke)
                    continue
                }

                let dense = resampledPoints(for: stroke, step: 4.0)
                let cutRadius = eraserRadius + CGFloat(stroke.width) * 0.45

                var activeRun: [HighlightPoint] = []
                for pt in dense {
                    let isErased = isPointNearEraserPath(pt, eraserPoints: eraserPoints, radius: cutRadius)
                    if isErased {
                        if activeRun.count >= 2 {
                            output.append(
                                HighlightStroke(
                                    id: UUID(),
                                    points: activeRun,
                                    colorHex: stroke.colorHex,
                                    width: stroke.width,
                                    opacity: stroke.opacity,
                                    tipStyle: stroke.tipStyle,
                                    isStraightLine: stroke.isStraightLine
                                )
                            )
                        }
                        activeRun.removeAll(keepingCapacity: true)
                    } else {
                        activeRun.append(HighlightPoint(pt))
                    }
                }

                if activeRun.count >= 2 {
                    output.append(
                        HighlightStroke(
                            id: UUID(),
                            points: activeRun,
                            colorHex: stroke.colorHex,
                            width: stroke.width,
                            opacity: stroke.opacity,
                            tipStyle: stroke.tipStyle,
                            isStraightLine: stroke.isStraightLine
                        )
                    )
                }
            }
            return output
        }
    }

    // MARK: - Geometry Helpers

    static func resampledPoints(for stroke: HighlightStroke, step: CGFloat) -> [CGPoint] {
        let raw = stroke.points.map(\.cgPoint)
        guard raw.count >= 2 else { return raw }

        let source: [CGPoint] = stroke.isStraightLine ? [raw[0], raw[raw.count - 1]] : raw
        var result: [CGPoint] = [source[0]]
        let safeStep = max(1.0, step)

        for i in 1..<source.count {
            let a = source[i - 1]
            let b = source[i]
            let segLen = hypot(b.x - a.x, b.y - a.y)
            if segLen <= safeStep {
                result.append(b)
            } else {
                let segments = Int(ceil(segLen / safeStep))
                for s in 1...segments {
                    let t = CGFloat(s) / CGFloat(segments)
                    result.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
                }
            }
        }
        return result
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

    private static func polylineLength(_ pts: [CGPoint]) -> CGFloat {
        guard pts.count >= 2 else { return 0 }
        var total: CGFloat = 0
        for i in 1..<pts.count {
            total += hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y)
        }
        return total
    }

    private static func maxPerpendicularDistance(points: [CGPoint], from a: CGPoint, to b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let len = hypot(dx, dy)
        guard len > 0.001 else { return 0 }
        var maxDist: CGFloat = 0
        for p in points {
            let d = abs(dy * p.x - dx * p.y + b.x * a.y - b.y * a.x) / len
            maxDist = max(maxDist, d)
        }
        return maxDist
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
}
