import PencilKit
import UIKit
import XCTest
@testable import NoteStudio

final class ShapeAndInkProcessorTests: XCTestCase {
    private func makeStroke(from points: [CGPoint]) -> PKStroke {
        let ink = PKInk(.pen, color: .black)
        let pkPoints = points.enumerated().map { idx, pt in
            PKStrokePoint(
                location: pt,
                timeOffset: TimeInterval(idx) * 0.01,
                size: CGSize(width: 4, height: 4),
                opacity: 1.0,
                force: 1.0,
                azimuth: 0,
                altitude: .pi / 2
            )
        }
        let path = PKStrokePath(controlPoints: pkPoints, creationDate: Date())
        return PKStroke(ink: ink, path: path)
    }

    func testRecognizeStraightLine() {
        let pts = (0...20).map { i -> CGPoint in
            let t = CGFloat(i) / 20.0
            let jitter = (i % 2 == 0 ? 1.2 : -1.2)
            return CGPoint(x: 40 + t * 200, y: 100 + t * 60 + jitter)
        }
        let stroke = makeStroke(from: pts)
        let recognized = ShapeAndInkProcessor.recognizeShapeIfApplicable(stroke)
        XCTAssertNotNil(recognized)
    }

    func testRecognizeCircle() {
        let center = CGPoint(x: 200, y: 200)
        let radius: CGFloat = 65
        let pts = (0...40).map { i -> CGPoint in
            let angle = (CGFloat(i) / 40.0) * .pi * 2.0
            return CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
        }
        let stroke = makeStroke(from: pts)
        let recognized = ShapeAndInkProcessor.recognizeShapeIfApplicable(stroke)
        XCTAssertNotNil(recognized)
        if let recognized {
            XCTAssertGreaterThan(recognized.path.count, 20)
        }
    }

    func testRecognizeRectangle() {
        var pts: [CGPoint] = []
        let corners = [
            CGPoint(x: 50, y: 50),
            CGPoint(x: 250, y: 50),
            CGPoint(x: 250, y: 180),
            CGPoint(x: 50, y: 180),
            CGPoint(x: 50, y: 50)
        ]
        for idx in 0..<(corners.count - 1) {
            let a = corners[idx]
            let b = corners[idx + 1]
            for s in 0..<8 {
                let t = CGFloat(s) / 8.0
                pts.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        pts.append(corners[0])
        let stroke = makeStroke(from: pts)
        let recognized = ShapeAndInkProcessor.recognizeShapeIfApplicable(stroke)
        XCTAssertNotNil(recognized)
    }

    func testRecognizeRectangleMidEdge() {
        var pts: [CGPoint] = []
        let corners = [
            CGPoint(x: 50, y: 50),
            CGPoint(x: 250, y: 50),
            CGPoint(x: 250, y: 180),
            CGPoint(x: 50, y: 180),
            CGPoint(x: 50, y: 50)
        ]
        for idx in 0..<(corners.count - 1) {
            let a = corners[idx]
            let b = corners[idx + 1]
            for s in 0..<8 {
                let t = CGFloat(s) / 8.0
                pts.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        var shifted = Array(pts.dropFirst(4)) + Array(pts.prefix(4))
        shifted.append(shifted[0])
        let stroke = makeStroke(from: shifted)
        let recognized = ShapeAndInkProcessor.recognizeShapeIfApplicable(stroke)
        XCTAssertNotNil(recognized)
    }

    func testRecognizeTriangle() {
        var pts: [CGPoint] = []
        let corners = [
            CGPoint(x: 100, y: 50),
            CGPoint(x: 220, y: 210),
            CGPoint(x: 30, y: 210),
            CGPoint(x: 100, y: 50)
        ]
        for idx in 0..<(corners.count - 1) {
            let a = corners[idx]
            let b = corners[idx + 1]
            for s in 0..<10 {
                let t = CGFloat(s) / 10.0
                pts.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        pts.append(corners[0])
        let stroke = makeStroke(from: pts)
        let recognized = ShapeAndInkProcessor.recognizeShapeIfApplicable(stroke)
        XCTAssertNotNil(recognized)
    }

    func testStabilizationPreservesEndpoints() {
        let pts = [
            CGPoint(x: 10, y: 20),
            CGPoint(x: 30, y: 45),
            CGPoint(x: 50, y: 18),
            CGPoint(x: 70, y: 42),
            CGPoint(x: 90, y: 20)
        ]
        let stroke = makeStroke(from: pts)
        let stabilized = ShapeAndInkProcessor.stabilizeStroke(stroke, strength: 0.6)
        XCTAssertEqual(stabilized.path.count, stroke.path.count)
        XCTAssertEqual(stabilized.path[0].location.x, 10, accuracy: 0.01)
        XCTAssertEqual(stabilized.path[0].location.y, 20, accuracy: 0.01)
        XCTAssertEqual(stabilized.path[4].location.x, 90, accuracy: 0.01)
    }

    func testDashedAndDottedStrokeConversion() {
        let pts = (0...20).map { i in CGPoint(x: CGFloat(i) * 10, y: 100) }
        let stroke = makeStroke(from: pts)

        let dashed = ShapeAndInkProcessor.convertToStyledStrokes(stroke, style: .dashed)
        XCTAssertGreaterThan(dashed.count, 3)

        let dotted = ShapeAndInkProcessor.convertToStyledStrokes(stroke, style: .dotted)
        XCTAssertGreaterThan(dotted.count, 6)
    }

    func testHighlighterHorizontalAndVerticalSnap() {
        let start = CGPoint(x: 100, y: 200)
        let nearlyHorizontal = CGPoint(x: 260, y: 208) // ~2.86 deg
        let snappedH = HighlightStrokeProcessor.snapEndpoint(nearlyHorizontal, from: start)
        XCTAssertEqual(snappedH.y, start.y, accuracy: 0.01)
        XCTAssertEqual(snappedH.x, 260, accuracy: 0.01)

        let nearlyVertical = CGPoint(x: 105, y: 380) // ~1.59 deg from vertical
        let snappedV = HighlightStrokeProcessor.snapEndpoint(nearlyVertical, from: start)
        XCTAssertEqual(snappedV.x, start.x, accuracy: 0.01)
        XCTAssertEqual(snappedV.y, 380, accuracy: 0.01)

        let diagonal = CGPoint(x: 220, y: 320) // 45 deg
        let unsnapped = HighlightStrokeProcessor.snapEndpoint(diagonal, from: start)
        XCTAssertEqual(unsnapped.x, 220, accuracy: 0.01)
        XCTAssertEqual(unsnapped.y, 320, accuracy: 0.01)
    }

    func testHighlighterShouldStraightenOnHoldAndEraseSplit() {
        let points = (0...10).map { i in
            CGPoint(x: 40 + CGFloat(i) * 20, y: 100 + (i % 2 == 0 ? 2 : -2))
        }
        XCTAssertTrue(HighlightStrokeProcessor.shouldStraightenOnHold(points: points))

        let stroke = HighlightStroke(
            points: points.map(HighlightPoint.init),
            colorHex: "#FFE600",
            width: 20,
            opacity: 0.42,
            tipStyle: .flat,
            isStraightLine: false
        )

        // Whole-stroke vector erase removes entire stroke
        let vectorErased = HighlightStrokeProcessor.eraseStrokes(
            [stroke],
            along: [CGPoint(x: 140, y: 100)],
            style: .vector,
            eraserRadius: 12
        )
        XCTAssertTrue(vectorErased.isEmpty)

        // Pixel bitmap erase splits straight highlight in the middle into 2 segments
        let pixelErased = HighlightStrokeProcessor.eraseStrokes(
            [stroke],
            along: [CGPoint(x: 140, y: 100)],
            style: .bitmap,
            eraserRadius: 12
        )
        XCTAssertEqual(pixelErased.count, 2)
        XCTAssertEqual(pixelErased[0].tipStyle, .flat)

        // Larger eraser radius reaches an adjacent highlight stroke; smaller radius preserves it
        let offsetEraserPt = [CGPoint(x: 140, y: 128)]
        let smallRadiusKept = HighlightStrokeProcessor.eraseStrokes(
            [stroke],
            along: offsetEraserPt,
            style: .vector,
            eraserRadius: 6
        )
        XCTAssertEqual(smallRadiusKept.count, 1)

        let largeRadiusRemoved = HighlightStrokeProcessor.eraseStrokes(
            [stroke],
            along: offsetEraserPt,
            style: .vector,
            eraserRadius: 24
        )
        XCTAssertTrue(largeRadiusRemoved.isEmpty)
    }

    func testCustomPenStyleDynamicsAndRibbonGeometry() {
        // Hardware force normalization maps average force (~1.2) near mid-range and finger to 0.5
        XCTAssertEqual(PenStrokeProcessor.normalizedPressure(force: 0, maximumPossibleForce: 0, isPencil: false), 0.5, accuracy: 0.001)
        let lightP = PenStrokeProcessor.normalizedPressure(force: 0.25, maximumPossibleForce: 6.67, isPencil: true)
        let avgP = PenStrokeProcessor.normalizedPressure(force: 1.25, maximumPossibleForce: 6.67, isPencil: true)
        let heavyP = PenStrokeProcessor.normalizedPressure(force: 3.0, maximumPossibleForce: 6.67, isPencil: true)
        XCTAssertLessThan(lightP, avgP)
        XCTAssertLessThan(avgP, heavyP)
        XCTAssertEqual(heavyP, 1.0, accuracy: 0.001)

        let points = (0...12).map { i -> PenPoint in
            let t = Double(i) / 12.0
            return PenPoint(
                x: 20.0 + t * 180.0,
                y: 60.0 + sin(t * .pi) * 30.0,
                pressure: 0.2 + 0.75 * sin(t * .pi),
                altitude: .pi / 2.0,
                azimuth: 0,
                timestamp: t * 0.24
            )
        }

        // Monoline keeps constant radius across entire stroke
        let monoline = PenStroke(points: points, colorHex: "#111827", width: 6.0, style: .monoline)
        let monoRadii = PenStrokeProcessor.pointRadii(for: monoline)
        XCTAssertEqual(monoRadii.count, points.count)
        for r in monoRadii {
            XCTAssertEqual(r, 3.0, accuracy: 0.001)
        }
        let monoGeom = PenStrokeProcessor.makeRenderGeometry(for: monoline)
        XCTAssertFalse(monoGeom.isFilledRibbon)
        XCTAssertFalse(monoGeom.cgPath.isEmpty)

        // Ballpoint swells with pressure in the middle and tapers cleanly at open tips
        let ballpoint = PenStroke(points: points, colorHex: "#2563EB", width: 6.0, style: .pen, pressureSensitivity: 0.85)
        let bpRadii = PenStrokeProcessor.pointRadii(for: ballpoint)
        XCTAssertGreaterThan(bpRadii[6], bpRadii[0])
        XCTAssertGreaterThan(bpRadii[6], bpRadii[12])
        let bpGeom = PenStrokeProcessor.makeRenderGeometry(for: ballpoint)
        XCTAssertTrue(bpGeom.isFilledRibbon)
        XCTAssertFalse(bpGeom.cgPath.isEmpty)

        // Fountain pen modulates width by calligraphic nib direction as well as pressure
        let downPoints = [
            PenPoint(x: 50, y: 50, pressure: 0.6, timestamp: 0),
            PenPoint(x: 90, y: 120, pressure: 0.6, timestamp: 0.08),
            PenPoint(x: 130, y: 190, pressure: 0.6, timestamp: 0.16)
        ]
        let crossPoints = [
            PenPoint(x: 50, y: 120, pressure: 0.6, timestamp: 0),
            PenPoint(x: 95, y: 86, pressure: 0.6, timestamp: 0.08),
            PenPoint(x: 140, y: 52, pressure: 0.6, timestamp: 0.16)
        ]
        let fountainDown = PenStroke(points: downPoints, colorHex: "#111827", width: 8.0, style: .fountain, pressureSensitivity: 0.9, isStraightLine: true)
        let fountainCross = PenStroke(points: crossPoints, colorHex: "#111827", width: 8.0, style: .fountain, pressureSensitivity: 0.9, isStraightLine: true)
        XCTAssertNotEqual(
            PenStrokeProcessor.pointRadii(for: fountainDown)[1],
            PenStrokeProcessor.pointRadii(for: fountainCross)[1]
        )

        // Graphite pencil widens and softens opacity when tilted vs upright
        let uprightPts = points.map { var p = $0; p.altitude = 1.45; return p }
        let tiltedPts = points.map { var p = $0; p.altitude = 0.32; return p }
        let uprightPencil = PenStroke(points: uprightPts, colorHex: "#111827", width: 4.0, style: .pencil, pressureSensitivity: 0.8)
        let tiltedPencil = PenStroke(points: tiltedPts, colorHex: "#111827", width: 4.0, style: .pencil, pressureSensitivity: 0.8)
        XCTAssertGreaterThan(
            PenStrokeProcessor.pointRadii(for: tiltedPencil)[6],
            PenStrokeProcessor.pointRadii(for: uprightPencil)[6]
        )
        XCTAssertLessThan(
            PenStrokeProcessor.effectiveOpacity(for: tiltedPencil),
            PenStrokeProcessor.effectiveOpacity(for: uprightPencil)
        )

        // Single-tap dot and sharp 180-degree cusp generate valid non-empty ribbon paths
        let singleDot = PenStroke(points: [PenPoint(x: 80, y: 80, pressure: 0.6)], colorHex: "#DC2626", width: 5.0, style: .pen)
        XCTAssertFalse(PenStrokeProcessor.makeRenderGeometry(for: singleDot).cgPath.isEmpty)

        let hairpin = PenStroke(
            points: [
                PenPoint(x: 20, y: 50, timestamp: 0.0),
                PenPoint(x: 100, y: 50, timestamp: 0.05),
                PenPoint(x: 25, y: 52, timestamp: 0.10)
            ],
            colorHex: "#111827",
            width: 6.0,
            style: .pen
        )
        XCTAssertFalse(PenStrokeProcessor.makeRenderGeometry(for: hairpin).cgPath.isEmpty)

        // Dashed and dotted line styles keep the stroke unified and emit dash patterns
        let dashed = PenStroke(points: points, colorHex: "#111827", width: 4.0, style: .pen, lineStyle: .dashed)
        let dotted = PenStroke(points: points, colorHex: "#111827", width: 4.0, style: .pen, lineStyle: .dotted)
        XCTAssertEqual(PenStrokeProcessor.makeRenderGeometry(for: dashed).dashPattern.count, 2)
        XCTAssertEqual(PenStrokeProcessor.makeRenderGeometry(for: dotted).dashPattern.count, 2)
    }

    func testCustomPenStreamlineCornerPreservationAndEraserSplit() {
        let prev = PenPoint(x: 100, y: 100, pressure: 0.5, timestamp: 0.0)
        let slowTremor = PenPoint(x: 102, y: 101, pressure: 0.6, timestamp: 0.05) // 44 pt/s
        let fastFlick = PenPoint(x: 160, y: 100, pressure: 0.6, timestamp: 0.02)  // 3000 pt/s

        let dampedSlow = PenStrokeProcessor.streamlinedPoint(raw: slowTremor, previous: prev, strength: 0.75)
        let trackedFast = PenStrokeProcessor.streamlinedPoint(raw: fastFlick, previous: prev, strength: 0.75)
        let slowRatio = (dampedSlow.x - prev.x) / (slowTremor.x - prev.x)
        let fastRatio = (trackedFast.x - prev.x) / (fastFlick.x - prev.x)
        XCTAssertLessThan(slowRatio, fastRatio)

        // Sharp right-angle corner is preserved by smoothFreehandPoints
        let sharpCorner = [
            PenPoint(x: 20, y: 20, timestamp: 0.0),
            PenPoint(x: 120, y: 20, timestamp: 0.05),
            PenPoint(x: 120, y: 120, timestamp: 0.10)
        ]
        let smoothedCorner = PenStrokeProcessor.smoothFreehandPoints(sharpCorner, strength: 0.8)
        XCTAssertEqual(smoothedCorner[0].x, 20, accuracy: 0.01)
        XCTAssertEqual(smoothedCorner[2].y, 120, accuracy: 0.01)
        XCTAssertGreaterThan(smoothedCorner[1].x, 114.0)
        XCTAssertLessThan(smoothedCorner[1].y, 26.0)

        // Whole-stroke and Pixel-split erasing on PenStroke
        let lineStroke = PenStroke(
            points: (0...10).map { i in
                PenPoint(x: 40 + Double(i) * 20, y: 100, pressure: 0.75, timestamp: Double(i) * 0.02)
            },
            colorHex: "#2563EB",
            width: 6.0,
            style: .fountain
        )

        let wholeErased = PenStrokeProcessor.eraseStrokes(
            [lineStroke],
            along: [CGPoint(x: 140, y: 100)],
            style: .vector,
            eraserRadius: 10
        )
        XCTAssertTrue(wholeErased.isEmpty)

        let pixelSplit = PenStrokeProcessor.eraseStrokes(
            [lineStroke],
            along: [CGPoint(x: 140, y: 100)],
            style: .bitmap,
            eraserRadius: 12
        )
        XCTAssertEqual(pixelSplit.count, 2)
        XCTAssertEqual(pixelSplit[0].style, .fountain)
        XCTAssertEqual(pixelSplit[0].points[0].pressure, 0.75, accuracy: 0.01)
    }

    func testCustomPenShapeRecognition() {
        // Nearly horizontal hand-drawn line snaps straight and axis-aligned
        let linePts = (0...16).map { i -> PenPoint in
            let t = Double(i) / 16.0
            return PenPoint(x: 50 + t * 200, y: 120 + (i.isMultiple(of: 2) ? 1.5 : -1.5), timestamp: t * 0.2)
        }
        let lineStroke = PenStroke(points: linePts, colorHex: "#111827", width: 4.0, style: .pen)
        let recognizedLine = ShapeAndInkProcessor.recognizePenShape(lineStroke)
        XCTAssertNotNil(recognizedLine)
        XCTAssertTrue(recognizedLine?.stroke.isStraightLine ?? false)
        if let endY = recognizedLine?.stroke.points.last?.y, let startY = recognizedLine?.stroke.points.first?.y {
            XCTAssertEqual(endY, startY, accuracy: 0.01)
        }

        // Hand-drawn circle snaps to smooth closed ellipse/circle
        let circlePts = (0...36).map { i -> PenPoint in
            let angle = (Double(i) / 36.0) * .pi * 2.0
            return PenPoint(x: 180 + cos(angle) * 60, y: 180 + sin(angle) * 60, timestamp: Double(i) * 0.01)
        }
        let circleStroke = PenStroke(points: circlePts, colorHex: "#16A34A", width: 3.5, style: .pen)
        let recognizedCircle = ShapeAndInkProcessor.recognizePenShape(circleStroke)
        XCTAssertEqual(recognizedCircle?.kind, .ellipse)
        XCTAssertGreaterThan(recognizedCircle?.stroke.points.count ?? 0, 40)
    }
}
