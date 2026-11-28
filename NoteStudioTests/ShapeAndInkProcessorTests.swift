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
}
