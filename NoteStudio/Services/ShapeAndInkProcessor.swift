import CoreGraphics
import Foundation
import PencilKit

enum ShapeAndInkProcessor {
    // MARK: - Custom Pen Shape Recognition

    enum RecognizedPenShapeKind: Equatable, Sendable {
        case line(start: CGPoint, end: CGPoint)
        case polygon
        case ellipse
    }

    /// Recognizes a straight line, triangle, rectangle/quadrilateral, circle, or ellipse from a custom `PenStroke`.
    static func recognizePenShape(_ stroke: PenStroke) -> (stroke: PenStroke, kind: RecognizedPenShapeKind)? {
        let pts = PenStrokeProcessor.resampledPoints(for: stroke, step: 4.0)
        guard pts.count >= 5, let first = pts.first, let last = pts.last else { return nil }

        let chord = hypot(last.x - first.x, last.y - first.y)
        let perimeter = polylineLength(pts)
        guard perimeter >= 24 else { return nil }

        let avgPressure = stroke.points.isEmpty
            ? 0.5
            : stroke.points.reduce(0.0) { $0 + $1.pressure } / Double(stroke.points.count)
        let avgAltitude = stroke.points.isEmpty
            ? (.pi / 2.0)
            : stroke.points.reduce(0.0) { $0 + $1.altitude } / Double(stroke.points.count)

        // 1) Straight line check (with +-6 deg horizontal/vertical axis snap)
        if chord >= 24 {
            let maxPerp = maxPerpendicularDistance(points: pts, from: first, to: last)
            if maxPerp / chord <= 0.065, perimeter <= chord * 1.20 {
                let startPt = stroke.points.first ?? PenPoint(first, pressure: avgPressure, altitude: avgAltitude)
                let endPt = stroke.points.last ?? PenPoint(last, pressure: avgPressure, altitude: avgAltitude)
                let linePts = PenStrokeProcessor.straightenedPoints(from: startPt, to: endPt, snapAxis: true)
                var snapped = stroke
                snapped.points = linePts
                snapped.isStraightLine = true
                let finalEnd = linePts.last?.cgPoint ?? last
                return (snapped, .line(start: first, end: finalEnd))
            }
        }

        // 2) Closed shape check
        let closureDistance = hypot(last.x - first.x, last.y - first.y)
        let maxDim = boundingBox(of: pts).size
        let closureThreshold = max(24.0, max(maxDim.width, maxDim.height) * 0.35)
        guard perimeter >= 70, closureDistance <= min(closureThreshold, perimeter * 0.25) else {
            return nil
        }

        let epsilon = max(8.0, perimeter * 0.04)
        let vertices = simplifyClosedPolygon(pts, epsilon: epsilon)

        if vertices.count == 3 {
            var snapped = stroke
            snapped.points = closedPenPolygonPoints(vertices: vertices, pressure: avgPressure, altitude: avgAltitude)
            snapped.isStraightLine = false
            return (snapped, .polygon)
        }

        if vertices.count == 4 {
            let rectVertices = snapToRectangleIfClose(vertices) ?? vertices
            var snapped = stroke
            snapped.points = closedPenPolygonPoints(vertices: rectVertices, pressure: avgPressure, altitude: avgAltitude)
            snapped.isStraightLine = false
            return (snapped, .polygon)
        }

        let box = boundingBox(of: pts)
        let rx = box.width / 2.0
        let ry = box.height / 2.0
        if rx >= 10, ry >= 10 {
            let cx = box.midX
            let cy = box.midY
            var errorSum: CGFloat = 0
            for p in pts {
                let nx = (p.x - cx) / rx
                let ny = (p.y - cy) / ry
                errorSum += abs(nx * nx + ny * ny - 1.0)
            }
            let meanError = errorSum / CGFloat(pts.count)
            if meanError <= 0.22 {
                let isCircle = abs(rx - ry) / max(rx, ry) < 0.16
                let finalRx = isCircle ? (rx + ry) * 0.5 : rx
                let finalRy = isCircle ? (rx + ry) * 0.5 : ry
                var snapped = stroke
                snapped.points = ellipsePenPoints(
                    center: CGPoint(x: cx, y: cy),
                    rx: finalRx,
                    ry: finalRy,
                    pressure: avgPressure,
                    altitude: avgAltitude
                )
                snapped.isStraightLine = false
                return (snapped, .ellipse)
            }
        }

        return nil
    }

    private static func closedPenPolygonPoints(
        vertices: [CGPoint],
        pressure: Double,
        altitude: Double
    ) -> [PenPoint] {
        guard vertices.count >= 3 else { return [] }
        var out: [PenPoint] = []
        var t: Double = 0
        for idx in 0..<vertices.count {
            let a = vertices[idx]
            let b = vertices[(idx + 1) % vertices.count]
            let steps = 8
            for s in 0..<steps {
                let u = CGFloat(s) / CGFloat(steps)
                let pt = CGPoint(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u)
                out.append(PenPoint(pt, pressure: pressure, altitude: altitude, timestamp: t))
                t += 0.01
            }
        }
        if let first = vertices.first {
            out.append(PenPoint(first, pressure: pressure, altitude: altitude, timestamp: t))
        }
        return out
    }

    private static func ellipsePenPoints(
        center: CGPoint,
        rx: CGFloat,
        ry: CGFloat,
        pressure: Double,
        altitude: Double
    ) -> [PenPoint] {
        let steps = 64
        return (0...steps).map { i in
            let angle = (CGFloat(i) / CGFloat(steps)) * (.pi * 2.0)
            let pt = CGPoint(x: center.x + cos(angle) * rx, y: center.y + sin(angle) * ry)
            return PenPoint(pt, pressure: pressure, altitude: altitude, timestamp: Double(i) * 0.008)
        }
    }

    // MARK: - Shape Recognition (1.3)

    /// Inspects a hand-drawn stroke and returns a clean geometric replacement if it closely matches
    /// a straight line, circle, ellipse, triangle, or rectangle/quadrilateral. Returns `nil` otherwise.
    static func recognizeShapeIfApplicable(_ stroke: PKStroke) -> PKStroke? {
        let sampled = sampledPoints(from: stroke, stride: 4.0)
        guard sampled.count >= 6 else { return nil }

        let pts = sampled.map(\.location)
        guard let first = pts.first, let last = pts.last else { return nil }

        let chord = hypot(last.x - first.x, last.y - first.y)
        let perimeter = polylineLength(pts)
        guard perimeter >= 24 else { return nil }

        // 1) Straight line check
        if chord >= 28 {
            let maxPerp = maxPerpendicularDistance(points: pts, from: first, to: last)
            if maxPerp / chord <= 0.045, perimeter <= chord * 1.15 {
                let linePoints = interpolateLinearPoints(from: first, to: last, template: sampled)
                return makeStroke(from: stroke, points: linePoints)
            }
        }

        // 2) Closed shape check
        let closureDistance = hypot(last.x - first.x, last.y - first.y)
        let maxDim = boundingBox(of: pts).size
        let closureThreshold = max(24.0, max(maxDim.width, maxDim.height) * 0.35)
        guard perimeter >= 70, closureDistance <= min(closureThreshold, perimeter * 0.25) else {
            return nil
        }

        // 2a) Polygon simplification via Ramer-Douglas-Peucker
        let epsilon = max(8.0, perimeter * 0.04)
        let vertices = simplifyClosedPolygon(pts, epsilon: epsilon)

        if vertices.count == 3 {
            let triPoints = closedPolygonPoints(vertices: vertices, template: sampled)
            return makeStroke(from: stroke, points: triPoints)
        }

        if vertices.count == 4 {
            let rectVertices = snapToRectangleIfClose(vertices) ?? vertices
            let quadPoints = closedPolygonPoints(vertices: rectVertices, template: sampled)
            return makeStroke(from: stroke, points: quadPoints)
        }

        // 2b) Circle / Ellipse check
        let box = boundingBox(of: pts)
        let rx = box.width / 2.0
        let ry = box.height / 2.0
        if rx >= 10, ry >= 10 {
            let cx = box.midX
            let cy = box.midY
            var errorSum: CGFloat = 0
            for p in pts {
                let nx = (p.x - cx) / rx
                let ny = (p.y - cy) / ry
                errorSum += abs(nx * nx + ny * ny - 1.0)
            }
            let meanError = errorSum / CGFloat(pts.count)
            if meanError <= 0.22 {
                let isCircle = abs(rx - ry) / max(rx, ry) < 0.16
                let finalRx = isCircle ? (rx + ry) * 0.5 : rx
                let finalRy = isCircle ? (rx + ry) * 0.5 : ry
                let ellipsePts = ellipseStrokePoints(center: CGPoint(x: cx, y: cy), rx: finalRx, ry: finalRy, template: sampled)
                return makeStroke(from: stroke, points: ellipsePts)
            }
        }

        return nil
    }

    // MARK: - Ink Stabilization (1.5)

    /// Applies endpoint-preserving weighted smoothing to reduce hand tremor while keeping pressure/tilt.
    static func stabilizeStroke(_ stroke: PKStroke, strength: Double) -> PKStroke {
        let clamped = max(0.0, min(1.0, strength))
        guard clamped > 0.02 else { return stroke }

        var pts = Array(stroke.path)
        guard pts.count >= 4 else { return stroke }

        let passes = clamped > 0.65 ? 3 : (clamped > 0.30 ? 2 : 1)
        let alpha = CGFloat(0.18 + 0.32 * clamped)

        for _ in 0..<passes {
            var next = pts
            for i in 1..<(pts.count - 1) {
                let prevLoc = pts[i - 1].location
                let currLoc = pts[i].location
                let nextLoc = pts[i + 1].location
                let avgX = (prevLoc.x + nextLoc.x) * 0.5
                let avgY = (prevLoc.y + nextLoc.y) * 0.5
                let smoothed = CGPoint(
                    x: currLoc.x * (1.0 - alpha) + avgX * alpha,
                    y: currLoc.y * (1.0 - alpha) + avgY * alpha
                )
                let p = pts[i]
                next[i] = PKStrokePoint(
                    location: smoothed,
                    timeOffset: p.timeOffset,
                    size: p.size,
                    opacity: p.opacity,
                    force: p.force,
                    azimuth: p.azimuth,
                    altitude: p.altitude
                )
            }
            pts = next
        }

        return makeStroke(from: stroke, points: pts)
    }

    // MARK: - Dashed & Dotted Line Styles (1.5)

    static func convertToStyledStrokes(_ stroke: PKStroke, style: InkLineStyle) -> [PKStroke] {
        guard style != .solid else { return [stroke] }

        let sampled = sampledPoints(from: stroke, stride: 2.0)
        guard sampled.count >= 2 else { return [stroke] }

        let dashLength: CGFloat = (style == .dashed) ? 14.0 : 2.5
        let gapLength: CGFloat = (style == .dashed) ? 9.0 : 8.5

        var result: [PKStroke] = []
        var currentSegment: [PKStrokePoint] = []
        var accumulated: CGFloat = 0
        var isDrawingDash = true

        currentSegment.append(sampled[0])

        for i in 1..<sampled.count {
            let prev = sampled[i - 1]
            let curr = sampled[i]
            let segLen = hypot(curr.location.x - prev.location.x, curr.location.y - prev.location.y)
            accumulated += segLen

            if isDrawingDash {
                currentSegment.append(curr)
                if accumulated >= dashLength {
                    if currentSegment.count >= 2 {
                        result.append(makeStroke(from: stroke, points: currentSegment))
                    } else if let solo = currentSegment.first {
                        let dotEnd = PKStrokePoint(
                            location: CGPoint(x: solo.location.x + 0.5, y: solo.location.y + 0.5),
                            timeOffset: solo.timeOffset + 0.005,
                            size: solo.size,
                            opacity: solo.opacity,
                            force: solo.force,
                            azimuth: solo.azimuth,
                            altitude: solo.altitude
                        )
                        result.append(makeStroke(from: stroke, points: [solo, dotEnd]))
                    }
                    currentSegment.removeAll()
                    accumulated = 0
                    isDrawingDash = false
                }
            } else {
                if accumulated >= gapLength {
                    accumulated = 0
                    isDrawingDash = true
                    currentSegment = [curr]
                }
            }
        }

        if isDrawingDash && !currentSegment.isEmpty {
            if currentSegment.count == 1, let solo = currentSegment.first {
                let dotEnd = PKStrokePoint(
                    location: CGPoint(x: solo.location.x + 0.5, y: solo.location.y + 0.5),
                    timeOffset: solo.timeOffset + 0.005,
                    size: solo.size,
                    opacity: solo.opacity,
                    force: solo.force,
                    azimuth: solo.azimuth,
                    altitude: solo.altitude
                )
                currentSegment.append(dotEnd)
            }
            result.append(makeStroke(from: stroke, points: currentSegment))
        }

        return result.isEmpty ? [stroke] : result
    }

    // MARK: - Geometry Helpers

    private static func sampledPoints(from stroke: PKStroke, stride: CGFloat) -> [PKStrokePoint] {
        let interpolated = Array(stroke.path.interpolatedPoints(by: .distance(stride)))
        if interpolated.count >= 2 {
            return interpolated
        }
        return Array(stroke.path)
    }

    private static func makeStroke(from template: PKStroke, points: [PKStrokePoint]) -> PKStroke {
        let path = PKStrokePath(controlPoints: points, creationDate: template.path.creationDate)
        return PKStroke(ink: template.ink, path: path)
    }

    private static func averageStylePoint(from template: [PKStrokePoint]) -> PKStrokePoint {
        let count = CGFloat(max(1, template.count))
        let avgW = template.reduce(0) { $0 + $1.size.width } / count
        let avgH = template.reduce(0) { $0 + $1.size.height } / count
        let avgOpacity = template.reduce(0) { $0 + $1.opacity } / count
        let avgForce = template.reduce(0) { $0 + $1.force } / count
        let avgAzimuth = template.reduce(0) { $0 + $1.azimuth } / count
        let avgAltitude = template.reduce(0) { $0 + $1.altitude } / count
        return PKStrokePoint(
            location: .zero,
            timeOffset: 0,
            size: CGSize(width: max(1, avgW), height: max(1, avgH)),
            opacity: max(0.1, avgOpacity),
            force: avgForce,
            azimuth: avgAzimuth,
            altitude: avgAltitude
        )
    }

    private static func interpolateLinearPoints(from start: CGPoint, to end: CGPoint, template: [PKStrokePoint]) -> [PKStrokePoint] {
        let base = averageStylePoint(from: template)
        let steps = 10
        return (0...steps).map { idx in
            let t = CGFloat(idx) / CGFloat(steps)
            return PKStrokePoint(
                location: CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t),
                timeOffset: TimeInterval(t * 0.2),
                size: base.size,
                opacity: base.opacity,
                force: base.force,
                azimuth: base.azimuth,
                altitude: base.altitude
            )
        }
    }

    private static func closedPolygonPoints(vertices: [CGPoint], template: [PKStrokePoint]) -> [PKStrokePoint] {
        guard vertices.count >= 3 else { return template }
        let base = averageStylePoint(from: template)
        var points: [PKStrokePoint] = []
        var tOffset: TimeInterval = 0
        for idx in 0..<vertices.count {
            let a = vertices[idx]
            let b = vertices[(idx + 1) % vertices.count]
            let segSteps = 6
            for s in 0..<segSteps {
                let t = CGFloat(s) / CGFloat(segSteps)
                points.append(
                    PKStrokePoint(
                        location: CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t),
                        timeOffset: tOffset,
                        size: base.size,
                        opacity: base.opacity,
                        force: base.force,
                        azimuth: base.azimuth,
                        altitude: base.altitude
                    )
                )
                tOffset += 0.01
            }
        }
        if let first = vertices.first {
            points.append(
                PKStrokePoint(
                    location: first,
                    timeOffset: tOffset,
                    size: base.size,
                    opacity: base.opacity,
                    force: base.force,
                    azimuth: base.azimuth,
                    altitude: base.altitude
                )
            )
        }
        return points
    }

    private static func ellipseStrokePoints(center: CGPoint, rx: CGFloat, ry: CGFloat, template: [PKStrokePoint]) -> [PKStrokePoint] {
        let base = averageStylePoint(from: template)
        let steps = 48
        return (0...steps).map { i in
            let angle = (CGFloat(i) / CGFloat(steps)) * (.pi * 2.0)
            return PKStrokePoint(
                location: CGPoint(x: center.x + cos(angle) * rx, y: center.y + sin(angle) * ry),
                timeOffset: TimeInterval(i) * 0.01,
                size: base.size,
                opacity: base.opacity,
                force: base.force,
                azimuth: base.azimuth,
                altitude: base.altitude
            )
        }
    }

    private static func snapToRectangleIfClose(_ vertices: [CGPoint]) -> [CGPoint]? {
        guard vertices.count == 4 else { return nil }
        for i in 0..<4 {
            let prev = vertices[(i + 3) % 4]
            let curr = vertices[i]
            let next = vertices[(i + 1) % 4]
            let v1 = CGVector(dx: prev.x - curr.x, dy: prev.y - curr.y)
            let v2 = CGVector(dx: next.x - curr.x, dy: next.y - curr.y)
            let len1 = hypot(v1.dx, v1.dy)
            let len2 = hypot(v2.dx, v2.dy)
            guard len1 > 8, len2 > 8 else { return nil }
            let cosAngle = max(-1, min(1, (v1.dx * v2.dx + v1.dy * v2.dy) / (len1 * len2)))
            let angleDeg = acos(cosAngle) * 180.0 / .pi
            if abs(angleDeg - 90.0) > 25.0 {
                return nil
            }
        }

        // Check if near axis-aligned; if so, snap cleanly to bounding rect
        let e0 = CGVector(dx: vertices[1].x - vertices[0].x, dy: vertices[1].y - vertices[0].y)
        let angle = atan2(e0.dy, e0.dx)
        let mod90 = abs(angle.truncatingRemainder(dividingBy: .pi / 2.0))
        let nearAxis = mod90 < 0.24 || abs(mod90 - (.pi / 2.0)) < 0.24
        if nearAxis {
            let box = boundingBox(of: vertices)
            return [
                CGPoint(x: box.minX, y: box.minY),
                CGPoint(x: box.maxX, y: box.minY),
                CGPoint(x: box.maxX, y: box.maxY),
                CGPoint(x: box.minX, y: box.maxY)
            ]
        }

        // Otherwise build oriented rectangle along dominant first edge
        let theta = angle
        let cosT = cos(-theta)
        let sinT = sin(-theta)
        let rotated = vertices.map { p in
            CGPoint(x: p.x * cosT - p.y * sinT, y: p.x * sinT + p.y * cosT)
        }
        let rBox = boundingBox(of: rotated)
        let rCorners = [
            CGPoint(x: rBox.minX, y: rBox.minY),
            CGPoint(x: rBox.maxX, y: rBox.minY),
            CGPoint(x: rBox.maxX, y: rBox.maxY),
            CGPoint(x: rBox.minX, y: rBox.maxY)
        ]
        let cosPos = cos(theta)
        let sinPos = sin(theta)
        return rCorners.map { p in
            CGPoint(x: p.x * cosPos - p.y * sinPos, y: p.x * sinPos + p.y * cosPos)
        }
    }

    private static func polylineLength(_ pts: [CGPoint]) -> CGFloat {
        guard pts.count >= 2 else { return 0 }
        var total: CGFloat = 0
        for i in 1..<pts.count {
            total += hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y)
        }
        return total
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

    private static func simplifyClosedPolygon(_ pts: [CGPoint], epsilon: CGFloat) -> [CGPoint] {
        guard let first = pts.first else { return [] }
        var closedPts = pts
        closedPts.append(first)
        var vertices = rdpSimplify(closedPts, epsilon: epsilon)
        if vertices.count > 1,
           let vf = vertices.first,
           let vl = vertices.last,
           hypot(vf.x - vl.x, vf.y - vl.y) < max(12.0, epsilon * 1.5) {
            vertices.removeLast()
        }

        // Prune collinear wrap-around vertices (e.g. if stroke started in the middle of a straight edge)
        var changed = true
        while changed && vertices.count > 3 {
            changed = false
            for i in 0..<vertices.count {
                let prev = vertices[(i - 1 + vertices.count) % vertices.count]
                let curr = vertices[i]
                let next = vertices[(i + 1) % vertices.count]
                if pointToSegmentDistance(curr, from: prev, to: next) <= epsilon {
                    vertices.remove(at: i)
                    changed = true
                    break
                }
            }
        }
        return vertices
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

    private static func rdpSimplify(_ points: [CGPoint], epsilon: CGFloat) -> [CGPoint] {
        guard points.count > 2 else { return points }
        let first = points[0]
        let last = points[points.count - 1]
        var maxDist: CGFloat = 0
        var maxIndex = 0

        for i in 1..<(points.count - 1) {
            let dist = pointToSegmentDistance(points[i], from: first, to: last)
            if dist > maxDist {
                maxDist = dist
                maxIndex = i
            }
        }

        if maxDist > epsilon {
            let left = rdpSimplify(Array(points[0...maxIndex]), epsilon: epsilon)
            let right = rdpSimplify(Array(points[maxIndex..<points.count]), epsilon: epsilon)
            return Array(left.dropLast()) + right
        } else {
            return [first, last]
        }
    }
}
