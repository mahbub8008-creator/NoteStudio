import CoreGraphics
import Foundation
import PencilKit
import UIKit

struct PenPoint: Codable, Equatable, Hashable, Sendable {
    var x: Double
    var y: Double
    /// Normalized stylus pressure in `0.0...1.0` (`0.5` neutral default for non-pressure input).
    var pressure: Double
    /// Stylus altitude angle in radians (`0` = flat against screen, `.pi / 2` = upright).
    var altitude: Double
    /// Stylus azimuth angle in radians in canvas coordinates.
    var azimuth: Double
    /// Relative time offset in seconds from stroke start.
    var timestamp: Double

    enum CodingKeys: String, CodingKey {
        case x
        case y
        case pressure = "p"
        case altitude = "a"
        case azimuth = "z"
        case timestamp = "t"
    }

    init(
        x: Double,
        y: Double,
        pressure: Double = 0.5,
        altitude: Double = .pi / 2.0,
        azimuth: Double = 0.0,
        timestamp: Double = 0.0
    ) {
        self.x = x
        self.y = y
        self.pressure = min(1.0, max(0.0, pressure))
        self.altitude = min(.pi / 2.0, max(0.0, altitude))
        self.azimuth = azimuth
        self.timestamp = max(0.0, timestamp)
    }

    init(
        _ point: CGPoint,
        pressure: Double = 0.5,
        altitude: Double = .pi / 2.0,
        azimuth: Double = 0.0,
        timestamp: Double = 0.0
    ) {
        self.init(
            x: Double(point.x),
            y: Double(point.y),
            pressure: pressure,
            altitude: altitude,
            azimuth: azimuth,
            timestamp: timestamp
        )
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let x = try container.decode(Double.self, forKey: .x)
        let y = try container.decode(Double.self, forKey: .y)
        let pressure = try container.decodeIfPresent(Double.self, forKey: .pressure) ?? 0.5
        let altitude = try container.decodeIfPresent(Double.self, forKey: .altitude) ?? (.pi / 2.0)
        let azimuth = try container.decodeIfPresent(Double.self, forKey: .azimuth) ?? 0.0
        let timestamp = try container.decodeIfPresent(Double.self, forKey: .timestamp) ?? 0.0
        self.init(x: x, y: y, pressure: pressure, altitude: altitude, azimuth: azimuth, timestamp: timestamp)
    }

    var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }

    func applying(_ transform: CGAffineTransform) -> PenPoint {
        let pt = cgPoint.applying(transform)
        return PenPoint(
            pt,
            pressure: pressure,
            altitude: altitude,
            azimuth: azimuth,
            timestamp: timestamp
        )
    }
}

struct PenStroke: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var points: [PenPoint]
    var colorHex: String
    var width: Double
    var opacity: Double
    var style: CustomPenStyle
    var lineStyle: InkLineStyle
    var pressureSensitivity: Double
    var isStraightLine: Bool

    init(
        id: UUID = UUID(),
        points: [PenPoint],
        colorHex: String,
        width: Double,
        opacity: Double = 1.0,
        style: CustomPenStyle = .pen,
        lineStyle: InkLineStyle = .solid,
        pressureSensitivity: Double = 0.65,
        isStraightLine: Bool = false
    ) {
        self.id = id
        self.points = points
        self.colorHex = colorHex
        self.width = max(0.5, width)
        self.opacity = min(1.0, max(0.05, opacity))
        self.style = style
        self.lineStyle = lineStyle
        self.pressureSensitivity = min(1.0, max(0.0, pressureSensitivity))
        self.isStraightLine = isStraightLine
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        let points = try container.decode([PenPoint].self, forKey: .points)
        let colorHex = try container.decode(String.self, forKey: .colorHex)
        let width = try container.decode(Double.self, forKey: .width)
        let opacity = try container.decodeIfPresent(Double.self, forKey: .opacity) ?? 1.0
        let style = try container.decodeIfPresent(CustomPenStyle.self, forKey: .style) ?? .pen
        let lineStyle = try container.decodeIfPresent(InkLineStyle.self, forKey: .lineStyle) ?? .solid
        let pressureSensitivity = try container.decodeIfPresent(Double.self, forKey: .pressureSensitivity) ?? 0.65
        let isStraightLine = try container.decodeIfPresent(Bool.self, forKey: .isStraightLine) ?? false
        self.init(
            id: id,
            points: points,
            colorHex: colorHex,
            width: width,
            opacity: opacity,
            style: style,
            lineStyle: lineStyle,
            pressureSensitivity: pressureSensitivity,
            isStraightLine: isStraightLine
        )
    }

    private var halfWidthPadding: Double {
        let factor: Double
        switch style {
        case .monoline: factor = 0.55
        case .pen: factor = 0.75
        case .fountain: factor = 0.90
        case .pencil: factor = 1.20
        }
        return max(1.5, width * factor + 1.0)
    }

    var boundingBox: CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for p in points {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minY = min(minY, p.y)
            maxY = max(maxY, p.y)
        }
        let pad = halfWidthPadding
        return CGRect(
            x: minX - pad,
            y: minY - pad,
            width: (maxX - minX) + pad * 2.0,
            height: (maxY - minY) + pad * 2.0
        )
    }

    /// Losslessly migrates legacy PencilKit `.pkdrawing` strokes into custom vector `PenStroke`s.
    static func fromLegacyPKDrawing(_ drawing: PKDrawing) -> [PenStroke] {
        guard !drawing.strokes.isEmpty else { return [] }
        return drawing.strokes.compactMap { pkStroke in
            guard !pkStroke.path.isEmpty else { return nil }

            let mappedStyle: CustomPenStyle
            switch pkStroke.ink.inkType {
            case .monoline: mappedStyle = .monoline
            case .fountainPen: mappedStyle = .fountain
            case .pencil: mappedStyle = .pencil
            default: mappedStyle = .pen
            }

            var r: CGFloat = 0
            var g: CGFloat = 0
            var b: CGFloat = 0
            var a: CGFloat = 1
            pkStroke.ink.color.getRed(&r, green: &g, blue: &b, alpha: &a)
            let hex = pkStroke.ink.color.hexString
            let opacity = Double(min(1.0, max(0.08, a)))

            let tx = pkStroke.transform
            let transformScale = max(0.25, Double(hypot(tx.a, tx.c) + hypot(tx.b, tx.d)) * 0.5)

            var widthAccum: Double = 0
            var penPoints: [PenPoint] = []
            penPoints.reserveCapacity(pkStroke.path.count)

            for pt in pkStroke.path {
                let loc = pt.location.applying(tx)
                let ptW = Double(max(pt.size.width, pt.size.height)) * transformScale
                widthAccum += ptW
                let normalizedForce: Double
                if pt.force > 0 {
                    normalizedForce = min(1.0, max(0.08, pow(Double(pt.force) / 2.6, 0.8)))
                } else {
                    normalizedForce = 0.5
                }
                penPoints.append(
                    PenPoint(
                        loc,
                        pressure: normalizedForce,
                        altitude: Double(pt.altitude),
                        azimuth: Double(pt.azimuth),
                        timestamp: pt.timeOffset
                    )
                )
            }

            let avgWidth = max(1.0, min(40.0, widthAccum / Double(max(1, penPoints.count))))
            return PenStroke(
                points: penPoints,
                colorHex: hex,
                width: avgWidth,
                opacity: opacity,
                style: mappedStyle,
                lineStyle: .solid,
                pressureSensitivity: mappedStyle == .monoline ? 0.0 : 0.65,
                isStraightLine: false
            )
        }
    }
}
