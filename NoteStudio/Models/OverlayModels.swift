import CoreGraphics
import Foundation
import SwiftUI
import UIKit

struct CodableRect: Codable, Equatable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    init(_ rect: CGRect) {
        self.x = Double(rect.origin.x)
        self.y = Double(rect.origin.y)
        self.width = Double(rect.size.width)
        self.height = Double(rect.size.height)
    }

    var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

struct ChecklistEntry: Codable, Identifiable, Equatable {
    var id: UUID
    var text: String
    var isChecked: Bool

    init(id: UUID = UUID(), text: String = "", isChecked: Bool = false) {
        self.id = id
        self.text = text
        self.isChecked = isChecked
    }
}

enum TextListStyle: String, Codable, CaseIterable, Identifiable {
    case none
    case bullet
    case checklist

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "Plain"
        case .bullet: return "Bullets"
        case .checklist: return "Checklist"
        }
    }

    var iconName: String {
        switch self {
        case .none: return "text.alignleft"
        case .bullet: return "list.bullet"
        case .checklist: return "checklist"
        }
    }
}

struct TextBoxOverlay: Codable, Identifiable, Equatable {
    var id: UUID
    var frame: CodableRect
    var text: String
    var fontName: String
    var fontSize: Double
    var colorHex: String
    var isBold: Bool
    var isItalic: Bool
    var listStyle: TextListStyle
    var checklistItems: [ChecklistEntry]

    init(
        id: UUID = UUID(),
        frame: CodableRect,
        text: String = "",
        fontName: String = "System",
        fontSize: Double = 17,
        colorHex: String = "#1C2430",
        isBold: Bool = false,
        isItalic: Bool = false,
        listStyle: TextListStyle = .none,
        checklistItems: [ChecklistEntry] = []
    ) {
        self.id = id
        self.frame = frame
        self.text = text
        self.fontName = fontName
        self.fontSize = fontSize
        self.colorHex = colorHex
        self.isBold = isBold
        self.isItalic = isItalic
        self.listStyle = listStyle
        self.checklistItems = checklistItems
    }
}

struct StickyNoteOverlay: Codable, Identifiable, Equatable {
    static let defaultColorHex = "#FFF3A8"
    static let paletteOptions: [(name: String, hex: String)] = [
        ("Yellow", "#FFF3A8"),
        ("Rose", "#FFD6E0"),
        ("Mint", "#C7F9CC"),
        ("Sky", "#CDE8FF"),
        ("Lavender", "#E9D5FF")
    ]
    static let palette: [String] = paletteOptions.map(\.hex)
    static let defaultSize = CGSize(width: 220, height: 184)
    static let minExpandedSize = CGSize(width: 156, height: 120)
    static let collapsedSize = CGSize(width: 148, height: 34)

    var id: UUID
    var frame: CodableRect
    var title: String
    var body: String
    var colorHex: String
    var isLined: Bool
    var isCollapsed: Bool

    init(
        id: UUID = UUID(),
        frame: CodableRect,
        title: String = "Note",
        body: String = "",
        colorHex: String = StickyNoteOverlay.defaultColorHex,
        isLined: Bool = true,
        isCollapsed: Bool = false
    ) {
        self.id = id
        self.frame = frame
        self.title = title
        self.body = body
        self.colorHex = colorHex
        self.isLined = isLined
        self.isCollapsed = isCollapsed
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case frame
        case title
        case body
        case colorHex
        case isLined
        case isCollapsed
    }

    /// Decodes older saved sticky notes that have no isCollapsed key.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            frame: try container.decode(CodableRect.self, forKey: .frame),
            title: try container.decodeIfPresent(String.self, forKey: .title) ?? "Note",
            body: try container.decodeIfPresent(String.self, forKey: .body) ?? "",
            colorHex: try container.decodeIfPresent(String.self, forKey: .colorHex) ?? StickyNoteOverlay.defaultColorHex,
            isLined: try container.decodeIfPresent(Bool.self, forKey: .isLined) ?? true,
            isCollapsed: try container.decodeIfPresent(Bool.self, forKey: .isCollapsed) ?? false
        )
    }

    var displaySize: CGSize {
        isCollapsed ? Self.collapsedSize : CGSize(width: frame.width, height: frame.height)
    }

    var displayRect: CGRect {
        CGRect(origin: CGPoint(x: frame.x, y: frame.y), size: displaySize)
    }

    var collapsedDisplayTitle: String {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty {
            return trimmedTitle
        }
        let firstLine = body
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        return firstLine ?? "Sticky Note"
    }

    static func clampedOrigin(_ origin: CGPoint, size: CGSize, in pageSize: CGSize) -> CGPoint {
        let maxX = max(0, pageSize.width - size.width)
        let maxY = max(0, pageSize.height - size.height)
        return CGPoint(
            x: min(max(0, origin.x), maxX),
            y: min(max(0, origin.y), maxY)
        )
    }

    static func clampedSize(_ size: CGSize, origin: CGPoint, in pageSize: CGSize) -> CGSize {
        let maxW = max(minExpandedSize.width, pageSize.width - max(0, origin.x))
        let maxH = max(minExpandedSize.height, pageSize.height - max(0, origin.y))
        return CGSize(
            width: min(max(minExpandedSize.width, size.width), maxW),
            height: min(max(minExpandedSize.height, size.height), maxH)
        )
    }

    mutating func move(by translation: CGSize, within pageSize: CGSize) {
        let desired = CGPoint(
            x: frame.x + Double(translation.width),
            y: frame.y + Double(translation.height)
        )
        let clamped = Self.clampedOrigin(desired, size: displaySize, in: pageSize)
        frame.x = Double(clamped.x)
        frame.y = Double(clamped.y)
    }

    mutating func resize(by delta: CGSize, within pageSize: CGSize) {
        let origin = CGPoint(x: frame.x, y: frame.y)
        let desired = CGSize(
            width: frame.width + Double(delta.width),
            height: frame.height + Double(delta.height)
        )
        let clamped = Self.clampedSize(desired, origin: origin, in: pageSize)
        frame.width = Double(clamped.width)
        frame.height = Double(clamped.height)
    }

    mutating func toggleCollapsed(within pageSize: CGSize) {
        isCollapsed.toggle()
        let clamped = Self.clampedOrigin(
            CGPoint(x: frame.x, y: frame.y),
            size: displaySize,
            in: pageSize
        )
        frame.x = Double(clamped.x)
        frame.y = Double(clamped.y)
    }
}

struct ImageOverlay: Codable, Identifiable, Equatable {
    var id: UUID
    var frame: CodableRect
    var mediaFileName: String
    var rotationDegrees: Double
    var isSignature: Bool

    init(
        id: UUID = UUID(),
        frame: CodableRect,
        mediaFileName: String,
        rotationDegrees: Double = 0,
        isSignature: Bool = false
    ) {
        self.id = id
        self.frame = frame
        self.mediaFileName = mediaFileName
        self.rotationDegrees = rotationDegrees
        self.isSignature = isSignature
    }
}

struct StickerOverlay: Codable, Identifiable, Equatable {
    var id: UUID
    var frame: CodableRect
    var symbolOrEmoji: String?
    var customStickerFileName: String?
    var tintHex: String

    init(
        id: UUID = UUID(),
        frame: CodableRect,
        symbolOrEmoji: String? = nil,
        customStickerFileName: String? = nil,
        tintHex: String = "#3B6EF6"
    ) {
        self.id = id
        self.frame = frame
        self.symbolOrEmoji = symbolOrEmoji
        self.customStickerFileName = customStickerFileName
        self.tintHex = tintHex
    }
}

enum TapePattern: String, Codable, CaseIterable, Identifiable {
    case solid
    case striped
    case dotted

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .solid: return "Solid"
        case .striped: return "Striped"
        case .dotted: return "Dotted"
        }
    }
}

struct TapeStripOverlay: Codable, Identifiable, Equatable {
    var id: UUID
    var frame: CodableRect
    var colorHex: String
    var pattern: TapePattern
    var isRevealed: Bool

    init(
        id: UUID = UUID(),
        frame: CodableRect,
        colorHex: String = "#F59E0B",
        pattern: TapePattern = .striped,
        isRevealed: Bool = false
    ) {
        self.id = id
        self.frame = frame
        self.colorHex = colorHex
        self.pattern = pattern
        self.isRevealed = isRevealed
    }
}

struct PageOverlaysPayload: Codable, Equatable {
    var textBoxes: [TextBoxOverlay]
    var stickyNotes: [StickyNoteOverlay]
    var images: [ImageOverlay]
    var stickers: [StickerOverlay]
    var tapeStrips: [TapeStripOverlay]
    var links: [PageLinkAnchor]
    var whiteboardWidth: Double?
    var whiteboardHeight: Double?

    init(
        textBoxes: [TextBoxOverlay] = [],
        stickyNotes: [StickyNoteOverlay] = [],
        images: [ImageOverlay] = [],
        stickers: [StickerOverlay] = [],
        tapeStrips: [TapeStripOverlay] = [],
        links: [PageLinkAnchor] = [],
        whiteboardWidth: Double? = nil,
        whiteboardHeight: Double? = nil
    ) {
        self.textBoxes = textBoxes
        self.stickyNotes = stickyNotes
        self.images = images
        self.stickers = stickers
        self.tapeStrips = tapeStrips
        self.links = links
        self.whiteboardWidth = whiteboardWidth
        self.whiteboardHeight = whiteboardHeight
    }

    var isEmpty: Bool {
        textBoxes.isEmpty && stickyNotes.isEmpty && images.isEmpty && stickers.isEmpty && tapeStrips.isEmpty && links.isEmpty
    }

    var whiteboardSize: CGSize? {
        guard let w = whiteboardWidth, let h = whiteboardHeight else { return nil }
        return CGSize(width: w, height: h)
    }

    mutating func setWhiteboardSize(_ size: CGSize) {
        whiteboardWidth = Double(size.width)
        whiteboardHeight = Double(size.height)
    }
}

extension PageOverlaysPayload {
    enum PayloadCodingKeys: String, CodingKey {
        case textBoxes
        case stickyNotes
        case images
        case stickers
        case tapeStrips
        case links
        case whiteboardWidth
        case whiteboardHeight
    }

    /// Decodes older files that have no links key, so saved overlays are never lost.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: PayloadCodingKeys.self)
        self.init(
            textBoxes: try container.decodeIfPresent([TextBoxOverlay].self, forKey: .textBoxes) ?? [],
            stickyNotes: try container.decodeIfPresent([StickyNoteOverlay].self, forKey: .stickyNotes) ?? [],
            images: try container.decodeIfPresent([ImageOverlay].self, forKey: .images) ?? [],
            stickers: try container.decodeIfPresent([StickerOverlay].self, forKey: .stickers) ?? [],
            tapeStrips: try container.decodeIfPresent([TapeStripOverlay].self, forKey: .tapeStrips) ?? [],
            links: try container.decodeIfPresent([PageLinkAnchor].self, forKey: .links) ?? [],
            whiteboardWidth: try container.decodeIfPresent(Double.self, forKey: .whiteboardWidth),
            whiteboardHeight: try container.decodeIfPresent(Double.self, forKey: .whiteboardHeight)
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: PayloadCodingKeys.self)
        try container.encode(textBoxes, forKey: .textBoxes)
        try container.encode(stickyNotes, forKey: .stickyNotes)
        try container.encode(images, forKey: .images)
        try container.encode(stickers, forKey: .stickers)
        try container.encode(tapeStrips, forKey: .tapeStrips)
        try container.encode(links, forKey: .links)
        try container.encodeIfPresent(whiteboardWidth, forKey: .whiteboardWidth)
        try container.encodeIfPresent(whiteboardHeight, forKey: .whiteboardHeight)
    }
}

extension UIColor {
    convenience init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b, a: UInt64
        switch cleaned.count {
        case 6:
            (r, g, b, a) = (int >> 16, (int >> 8) & 0xFF, int & 0xFF, 255)
        case 8:
            (r, g, b, a) = (int >> 24, (int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b, a) = (59, 110, 246, 255)
        }
        self.init(
            red: CGFloat(r) / 255.0,
            green: CGFloat(g) / 255.0,
            blue: CGFloat(b) / 255.0,
            alpha: CGFloat(a) / 255.0
        )
    }

    var hexString: String {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 1

        if !getRed(&r, green: &g, blue: &b, alpha: &a),
           let srgb = CGColorSpace(name: CGColorSpace.sRGB),
           let converted = cgColor.converted(to: srgb, intent: .defaultIntent, options: nil),
           let components = converted.components {
            if components.count >= 3 {
                r = components[0]
                g = components[1]
                b = components[2]
            } else if components.count >= 1 {
                r = components[0]
                g = components[0]
                b = components[0]
            }
        }

        let clampedR = min(1.0, max(0.0, r))
        let clampedG = min(1.0, max(0.0, g))
        let clampedB = min(1.0, max(0.0, b))
        return String(
            format: "#%02X%02X%02X",
            Int(round(clampedR * 255.0)),
            Int(round(clampedG * 255.0)),
            Int(round(clampedB * 255.0))
        )
    }

    var isLightColor: Bool {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 1
        if !getRed(&r, green: &g, blue: &b, alpha: &a),
           let srgb = CGColorSpace(name: CGColorSpace.sRGB),
           let converted = cgColor.converted(to: srgb, intent: .defaultIntent, options: nil),
           let components = converted.components,
           components.count >= 3 {
            r = components[0]
            g = components[1]
            b = components[2]
        }
        return (0.299 * r + 0.587 * g + 0.114 * b) >= 0.56
    }
}

extension Color {
    init(hex: String) {
        self.init(uiColor: UIColor(hex: hex))
    }
}
