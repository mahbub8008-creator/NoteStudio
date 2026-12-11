import CoreGraphics
import Foundation
import PencilKit
import UIKit

enum BoxLassoSelectionEngine {
    // MARK: - Custom PenStroke Selection & Transforms

    static func selectPenStrokeIndices(in strokes: [PenStroke], marqueeRect: CGRect) -> IndexSet {
        var result = IndexSet()
        guard !marqueeRect.isEmpty else { return result }

        for (index, stroke) in strokes.enumerated() {
            guard stroke.boundingBox.intersects(marqueeRect) else { continue }
            let expanded = marqueeRect.insetBy(dx: -CGFloat(stroke.width) * 0.45, dy: -CGFloat(stroke.width) * 0.45)
            let sampled = PenStrokeProcessor.resampledPoints(for: stroke, step: 5.0)
            if sampled.contains(where: { expanded.contains($0) }) {
                result.insert(index)
            } else if sampled.count >= 2 {
                for i in 1..<sampled.count {
                    let mid = CGPoint(
                        x: (sampled[i - 1].x + sampled[i].x) * 0.5,
                        y: (sampled[i - 1].y + sampled[i].y) * 0.5
                    )
                    if expanded.contains(mid) {
                        result.insert(index)
                        break
                    }
                }
            }
        }
        return result
    }

    static func selectPenStrokeIndices(in strokes: [PenStroke], polygon: [CGPoint]) -> IndexSet {
        var result = IndexSet()
        let polyBounds = polygonBounds(polygon)
        guard polygon.count >= 3, !polyBounds.isEmpty else { return result }

        for (index, stroke) in strokes.enumerated() {
            guard stroke.boundingBox.intersects(polyBounds) else { continue }
            let sampled = PenStrokeProcessor.resampledPoints(for: stroke, step: 5.0)
            if sampled.contains(where: { pointInPolygon($0, polygon: polygon) }) {
                result.insert(index)
            } else if sampled.count >= 2 {
                for i in 1..<sampled.count {
                    let mid = CGPoint(
                        x: (sampled[i - 1].x + sampled[i].x) * 0.5,
                        y: (sampled[i - 1].y + sampled[i].y) * 0.5
                    )
                    if pointInPolygon(mid, polygon: polygon) {
                        result.insert(index)
                        break
                    }
                }
            }
        }
        return result
    }

    static func selectionBounds(
        inkStrokes: [PenStroke],
        inkIndices: IndexSet,
        highlights: [HighlightStroke],
        highlightIndices: IndexSet
    ) -> CGRect? {
        var unionRect: CGRect?

        for idx in inkIndices where inkStrokes.indices.contains(idx) {
            let r = inkStrokes[idx].boundingBox
            unionRect = unionRect.map { $0.union(r) } ?? r
        }

        for idx in highlightIndices where highlights.indices.contains(idx) {
            let r = highlights[idx].boundingBox
            unionRect = unionRect.map { $0.union(r) } ?? r
        }

        return unionRect
    }

    static func translateSelection(
        inkStrokes: [PenStroke],
        inkIndices: IndexSet,
        highlights: [HighlightStroke],
        highlightIndices: IndexSet,
        delta: CGSize
    ) -> ([PenStroke], [HighlightStroke]) {
        let dx = Double(delta.width)
        let dy = Double(delta.height)
        var updatedInk = inkStrokes
        for idx in inkIndices where updatedInk.indices.contains(idx) {
            updatedInk[idx].points = updatedInk[idx].points.map { pt in
                var moved = pt
                moved.x += dx
                moved.y += dy
                return moved
            }
        }

        var updatedHighlights = highlights
        for idx in highlightIndices where updatedHighlights.indices.contains(idx) {
            updatedHighlights[idx].points = updatedHighlights[idx].points.map {
                HighlightPoint(x: $0.x + dx, y: $0.y + dy)
            }
        }

        return (updatedInk, updatedHighlights)
    }

    static func scaleSelection(
        inkStrokes: [PenStroke],
        inkIndices: IndexSet,
        highlights: [HighlightStroke],
        highlightIndices: IndexSet,
        anchor: CGPoint,
        scaleX: CGFloat,
        scaleY: CGFloat
    ) -> ([PenStroke], [HighlightStroke]) {
        let clampedX = min(4.0, max(0.25, scaleX))
        let clampedY = min(4.0, max(0.25, scaleY))

        let toOrigin = CGAffineTransform(translationX: -anchor.x, y: -anchor.y)
        let scale = CGAffineTransform(scaleX: clampedX, y: clampedY)
        let back = CGAffineTransform(translationX: anchor.x, y: anchor.y)
        let matrix = toOrigin.concatenating(scale).concatenating(back)
        let widthFactor = Double((clampedX + clampedY) * 0.5)

        var updatedInk = inkStrokes
        for idx in inkIndices where updatedInk.indices.contains(idx) {
            updatedInk[idx].points = updatedInk[idx].points.map { $0.applying(matrix) }
            updatedInk[idx].width = min(40.0, max(0.5, updatedInk[idx].width * widthFactor))
        }

        var updatedHighlights = highlights
        for idx in highlightIndices where updatedHighlights.indices.contains(idx) {
            updatedHighlights[idx].points = updatedHighlights[idx].points.map { pt in
                HighlightPoint(pt.cgPoint.applying(matrix))
            }
            updatedHighlights[idx].width = min(64.0, max(4.0, updatedHighlights[idx].width * widthFactor))
        }

        return (updatedInk, updatedHighlights)
    }

    static func recolorSelection(
        inkStrokes: [PenStroke],
        inkIndices: IndexSet,
        highlights: [HighlightStroke],
        highlightIndices: IndexSet,
        colorHex: String
    ) -> ([PenStroke], [HighlightStroke]) {
        var updatedInk = inkStrokes
        for idx in inkIndices where updatedInk.indices.contains(idx) {
            updatedInk[idx].colorHex = colorHex
        }

        var updatedHighlights = highlights
        for idx in highlightIndices where updatedHighlights.indices.contains(idx) {
            updatedHighlights[idx].colorHex = colorHex
        }

        return (updatedInk, updatedHighlights)
    }

    static func duplicateSelection(
        inkStrokes: [PenStroke],
        inkIndices: IndexSet,
        highlights: [HighlightStroke],
        highlightIndices: IndexSet,
        offset: CGSize = CGSize(width: 24, height: 24)
    ) -> (inkStrokes: [PenStroke], newInkIndices: IndexSet, highlights: [HighlightStroke], newHighlightIndices: IndexSet) {
        let dx = Double(offset.width)
        let dy = Double(offset.height)

        var updatedInk = inkStrokes
        var newInkIndices = IndexSet()
        for idx in inkIndices.sorted() where inkStrokes.indices.contains(idx) {
            var copy = inkStrokes[idx]
            copy.id = UUID()
            copy.points = copy.points.map { pt in
                var moved = pt
                moved.x += dx
                moved.y += dy
                return moved
            }
            let insertedIndex = updatedInk.count
            updatedInk.append(copy)
            newInkIndices.insert(insertedIndex)
        }

        var updatedHighlights = highlights
        var newHighlightIndices = IndexSet()
        for idx in highlightIndices.sorted() where highlights.indices.contains(idx) {
            var copy = highlights[idx]
            copy.id = UUID()
            copy.points = copy.points.map {
                HighlightPoint(x: $0.x + dx, y: $0.y + dy)
            }
            let insertedIndex = updatedHighlights.count
            updatedHighlights.append(copy)
            newHighlightIndices.insert(insertedIndex)
        }

        return (updatedInk, newInkIndices, updatedHighlights, newHighlightIndices)
    }

    static func deleteSelection(
        inkStrokes: [PenStroke],
        inkIndices: IndexSet,
        highlights: [HighlightStroke],
        highlightIndices: IndexSet
    ) -> ([PenStroke], [HighlightStroke]) {
        let remainingInk = inkStrokes.enumerated().compactMap { idx, stroke in
            inkIndices.contains(idx) ? nil : stroke
        }
        let remainingHighlights = highlights.enumerated().compactMap { idx, stroke in
            highlightIndices.contains(idx) ? nil : stroke
        }
        return (remainingInk, remainingHighlights)
    }

    // MARK: - Legacy PKDrawing Helpers
    static func selectInkStrokeIndices(in drawing: PKDrawing, marqueeRect: CGRect) -> IndexSet {
        var result = IndexSet()
        guard !marqueeRect.isEmpty else { return result }

        for (index, stroke) in drawing.strokes.enumerated() {
            guard stroke.renderBounds.intersects(marqueeRect) else { continue }

            let sampled = stroke.path.interpolatedPoints(by: .distance(6.0))
            var matched = false
            for pt in sampled {
                let transformed = pt.location.applying(stroke.transform)
                if marqueeRect.contains(transformed) {
                    matched = true
                    break
                }
            }
            if !matched {
                for pt in stroke.path {
                    let transformed = pt.location.applying(stroke.transform)
                    if marqueeRect.contains(transformed) {
                        matched = true
                        break
                    }
                }
            }
            if !matched && stroke.path.count <= 2 && marqueeRect.intersects(stroke.renderBounds) {
                matched = true
            }
            if matched {
                result.insert(index)
            }
        }
        return result
    }

    static func selectHighlightIndices(in highlights: [HighlightStroke], marqueeRect: CGRect) -> IndexSet {
        var result = IndexSet()
        guard !marqueeRect.isEmpty else { return result }

        for (index, stroke) in highlights.enumerated() {
            guard stroke.boundingBox.intersects(marqueeRect) else { continue }
            let expanded = marqueeRect.insetBy(dx: -CGFloat(stroke.width) * 0.4, dy: -CGFloat(stroke.width) * 0.4)
            let sampled = HighlightStrokeProcessor.resampledPoints(for: stroke, step: 6.0)
            if sampled.contains(where: { expanded.contains($0) }) {
                result.insert(index)
            } else if sampled.count >= 2 {
                for i in 1..<sampled.count {
                    let mid = CGPoint(
                        x: (sampled[i - 1].x + sampled[i].x) * 0.5,
                        y: (sampled[i - 1].y + sampled[i].y) * 0.5
                    )
                    if expanded.contains(mid) {
                        result.insert(index)
                        break
                    }
                }
            }
        }
        return result
    }

    static func polygonBounds(_ polygon: [CGPoint]) -> CGRect {
        guard let first = polygon.first else { return .zero }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for pt in polygon.dropFirst() {
            minX = min(minX, pt.x)
            maxX = max(maxX, pt.x)
            minY = min(minY, pt.y)
            maxY = max(maxY, pt.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    static func pointInPolygon(_ point: CGPoint, polygon: [CGPoint]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            let pi = polygon[i]
            let pj = polygon[j]
            let intersects = ((pi.y > point.y) != (pj.y > point.y)) &&
                (point.x < (pj.x - pi.x) * (point.y - pi.y) / (pj.y - pi.y) + pi.x)
            if intersects {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    static func selectInkStrokeIndices(in drawing: PKDrawing, polygon: [CGPoint]) -> IndexSet {
        var result = IndexSet()
        let polyBounds = polygonBounds(polygon)
        guard polygon.count >= 3, !polyBounds.isEmpty else { return result }

        for (index, stroke) in drawing.strokes.enumerated() {
            guard stroke.renderBounds.intersects(polyBounds) else { continue }

            let sampled = stroke.path.interpolatedPoints(by: .distance(6.0))
            var matched = false
            for pt in sampled {
                if pointInPolygon(pt.location.applying(stroke.transform), polygon: polygon) {
                    matched = true
                    break
                }
            }
            if !matched {
                for pt in stroke.path {
                    if pointInPolygon(pt.location.applying(stroke.transform), polygon: polygon) {
                        matched = true
                        break
                    }
                }
            }
            if matched {
                result.insert(index)
            }
        }
        return result
    }

    static func selectHighlightIndices(in highlights: [HighlightStroke], polygon: [CGPoint]) -> IndexSet {
        var result = IndexSet()
        let polyBounds = polygonBounds(polygon)
        guard polygon.count >= 3, !polyBounds.isEmpty else { return result }

        for (index, stroke) in highlights.enumerated() {
            guard stroke.boundingBox.intersects(polyBounds) else { continue }
            let sampled = HighlightStrokeProcessor.resampledPoints(for: stroke, step: 6.0)
            if sampled.contains(where: { pointInPolygon($0, polygon: polygon) }) {
                result.insert(index)
            } else if sampled.count >= 2 {
                for i in 1..<sampled.count {
                    let mid = CGPoint(
                        x: (sampled[i - 1].x + sampled[i].x) * 0.5,
                        y: (sampled[i - 1].y + sampled[i].y) * 0.5
                    )
                    if pointInPolygon(mid, polygon: polygon) {
                        result.insert(index)
                        break
                    }
                }
            }
        }
        return result
    }

    static func selectionBounds(
        drawing: PKDrawing,
        inkIndices: IndexSet,
        highlights: [HighlightStroke],
        highlightIndices: IndexSet
    ) -> CGRect? {
        var unionRect: CGRect?

        for idx in inkIndices where drawing.strokes.indices.contains(idx) {
            let r = drawing.strokes[idx].renderBounds
            unionRect = unionRect.map { $0.union(r) } ?? r
        }

        for idx in highlightIndices where highlights.indices.contains(idx) {
            let r = highlights[idx].boundingBox
            unionRect = unionRect.map { $0.union(r) } ?? r
        }

        return unionRect
    }

    static func translateSelection(
        drawing: PKDrawing,
        inkIndices: IndexSet,
        highlights: [HighlightStroke],
        highlightIndices: IndexSet,
        delta: CGSize
    ) -> (PKDrawing, [HighlightStroke]) {
        var strokes = drawing.strokes
        let translation = CGAffineTransform(translationX: delta.width, y: delta.height)
        for idx in inkIndices where strokes.indices.contains(idx) {
            var s = strokes[idx]
            s.transform = s.transform.concatenating(translation)
            strokes[idx] = s
        }

        var updatedHighlights = highlights
        for idx in highlightIndices where updatedHighlights.indices.contains(idx) {
            updatedHighlights[idx].points = updatedHighlights[idx].points.map {
                HighlightPoint(x: $0.x + Double(delta.width), y: $0.y + Double(delta.height))
            }
        }

        return (PKDrawing(strokes: strokes), updatedHighlights)
    }

    static func scaleSelection(
        drawing: PKDrawing,
        inkIndices: IndexSet,
        highlights: [HighlightStroke],
        highlightIndices: IndexSet,
        anchor: CGPoint,
        scaleX: CGFloat,
        scaleY: CGFloat
    ) -> (PKDrawing, [HighlightStroke]) {
        let clampedX = min(4.0, max(0.25, scaleX))
        let clampedY = min(4.0, max(0.25, scaleY))

        let toOrigin = CGAffineTransform(translationX: -anchor.x, y: -anchor.y)
        let scale = CGAffineTransform(scaleX: clampedX, y: clampedY)
        let back = CGAffineTransform(translationX: anchor.x, y: anchor.y)
        let matrix = toOrigin.concatenating(scale).concatenating(back)

        var strokes = drawing.strokes
        for idx in inkIndices where strokes.indices.contains(idx) {
            var s = strokes[idx]
            s.transform = s.transform.concatenating(matrix)
            strokes[idx] = s
        }

        let widthFactor = Double((clampedX + clampedY) * 0.5)
        var updatedHighlights = highlights
        for idx in highlightIndices where updatedHighlights.indices.contains(idx) {
            updatedHighlights[idx].points = updatedHighlights[idx].points.map { pt in
                let cg = pt.cgPoint.applying(matrix)
                return HighlightPoint(cg)
            }
            updatedHighlights[idx].width = min(64.0, max(4.0, updatedHighlights[idx].width * widthFactor))
        }

        return (PKDrawing(strokes: strokes), updatedHighlights)
    }

    static func recolorSelection(
        drawing: PKDrawing,
        inkIndices: IndexSet,
        highlights: [HighlightStroke],
        highlightIndices: IndexSet,
        colorHex: String
    ) -> (PKDrawing, [HighlightStroke]) {
        let uiColor = UIColor(hex: colorHex)
        var strokes = drawing.strokes
        for idx in inkIndices where strokes.indices.contains(idx) {
            var s = strokes[idx]
            s.ink = PKInk(s.ink.inkType, color: uiColor)
            strokes[idx] = s
        }

        var updatedHighlights = highlights
        for idx in highlightIndices where updatedHighlights.indices.contains(idx) {
            updatedHighlights[idx].colorHex = colorHex
        }

        return (PKDrawing(strokes: strokes), updatedHighlights)
    }

    static func duplicateSelection(
        drawing: PKDrawing,
        inkIndices: IndexSet,
        highlights: [HighlightStroke],
        highlightIndices: IndexSet,
        offset: CGSize = CGSize(width: 24, height: 24)
    ) -> (drawing: PKDrawing, newInkIndices: IndexSet, highlights: [HighlightStroke], newHighlightIndices: IndexSet) {
        var strokes = drawing.strokes
        var newInkIndices = IndexSet()
        let translation = CGAffineTransform(translationX: offset.width, y: offset.height)

        for idx in inkIndices.sorted() where strokes.indices.contains(idx) {
            var copy = strokes[idx]
            copy.transform = copy.transform.concatenating(translation)
            let insertedIndex = strokes.count
            strokes.append(copy)
            newInkIndices.insert(insertedIndex)
        }

        var updatedHighlights = highlights
        var newHighlightIndices = IndexSet()
        for idx in highlightIndices.sorted() where highlights.indices.contains(idx) {
            var copy = highlights[idx]
            copy.id = UUID()
            copy.points = copy.points.map {
                HighlightPoint(x: $0.x + Double(offset.width), y: $0.y + Double(offset.height))
            }
            let insertedIndex = updatedHighlights.count
            updatedHighlights.append(copy)
            newHighlightIndices.insert(insertedIndex)
        }

        return (PKDrawing(strokes: strokes), newInkIndices, updatedHighlights, newHighlightIndices)
    }

    static func deleteSelection(
        drawing: PKDrawing,
        inkIndices: IndexSet,
        highlights: [HighlightStroke],
        highlightIndices: IndexSet
    ) -> (PKDrawing, [HighlightStroke]) {
        let remainingStrokes = drawing.strokes.enumerated().compactMap { idx, stroke in
            inkIndices.contains(idx) ? nil : stroke
        }
        let remainingHighlights = highlights.enumerated().compactMap { idx, stroke in
            highlightIndices.contains(idx) ? nil : stroke
        }
        return (PKDrawing(strokes: remainingStrokes), remainingHighlights)
    }
}
