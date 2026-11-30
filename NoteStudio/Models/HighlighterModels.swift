import CoreGraphics
import Foundation

struct HighlightPoint: Codable, Equatable, Hashable, Sendable {
    var x: Double
    var y: Double

    init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    init(_ point: CGPoint) {
        self.x = Double(point.x)
        self.y = Double(point.y)
    }

    var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }
}

enum HighlightTipStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case rounded
    case flat

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .rounded: return "Rounded"
        case .flat: return "Flat"
        }
    }

    var iconName: String {
        switch self {
        case .rounded: return "capsule.fill"
        case .flat: return "rectangle.fill"
        }
    }
}

struct HighlightStroke: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var points: [HighlightPoint]
    var colorHex: String
    var width: Double
    var opacity: Double
    var tipStyle: HighlightTipStyle
    var isStraightLine: Bool

    init(
        id: UUID = UUID(),
        points: [HighlightPoint],
        colorHex: String,
        width: Double,
        opacity: Double,
        tipStyle: HighlightTipStyle = .rounded,
        isStraightLine: Bool = false
    ) {
        self.id = id
        self.points = points
        self.colorHex = colorHex
        self.width = width
        self.opacity = opacity
        self.tipStyle = tipStyle
        self.isStraightLine = isStraightLine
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
        let pad = width * 0.5
        return CGRect(
            x: minX - pad,
            y: minY - pad,
            width: (maxX - minX) + pad * 2.0,
            height: (maxY - minY) + pad * 2.0
        )
    }
}

enum LassoMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case freeform
    case box

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .freeform: return "Freeform"
        case .box: return "Box"
        }
    }

    var iconName: String {
        switch self {
        case .freeform: return "lasso"
        case .box: return "rectangle.dashed"
        }
    }
}

enum EraserTarget: String, Codable, CaseIterable, Identifiable, Sendable {
    case all
    case inkOnly
    case highlighterOnly

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .all: return "All"
        case .inkOnly: return "Ink Only"
        case .highlighterOnly: return "Highlighter"
        }
    }
}

enum LaserPointerStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case trail
    case hold
    case dot

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .trail: return "Tail"
        case .hold: return "Hold"
        case .dot: return "Dot"
        }
    }

    var iconName: String {
        switch self {
        case .trail: return "scribble.variable"
        case .hold: return "scribble"
        case .dot: return "smallcircle.filled.circle"
        }
    }
}

enum ToolbarDockPosition: String, Codable, CaseIterable, Identifiable, Sendable {
    case top
    case bottom
    case left
    case right
    case floating

    var id: String { rawValue }

    var isVertical: Bool {
        self == .left || self == .right
    }

    var displayName: String {
        switch self {
        case .top: return "Top"
        case .bottom: return "Bottom"
        case .left: return "Left"
        case .right: return "Right"
        case .floating: return "Floating"
        }
    }

    var iconName: String {
        switch self {
        case .top: return "dock.arrow.up.rectangle"
        case .bottom: return "dock.arrow.down.rectangle"
        case .left: return "sidebar.left"
        case .right: return "sidebar.right"
        case .floating: return "macwindow.on.rectangle"
        }
    }
}

enum ThumbRejectionSensitivity: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    case low
    case medium
    case high

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off: return "Off"
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        }
    }
}
