import CoreGraphics
import Foundation
import Observation
import PDFKit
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
    static let defaultSize = CGSize(width: 260, height: 220)
    static let minExpandedSize = CGSize(width: 170, height: 130)
    static let defaultCollapsedIconSize: Double = 28
    static let collapsedIconSizeRange: ClosedRange<Double> = 16...96
    static let collapsedSize = CGSize(width: defaultCollapsedIconSize, height: defaultCollapsedIconSize)

    var id: UUID
    var frame: CodableRect
    var title: String
    var body: String
    var colorHex: String
    var isLined: Bool
    var isCollapsed: Bool
    var collapsedIconSize: Double
    var inkStrokes: [PenStroke]
    var highlightStrokes: [HighlightStroke]
    var images: [ImageOverlay]

    init(
        id: UUID = UUID(),
        frame: CodableRect,
        title: String = "Note",
        body: String = "",
        colorHex: String = StickyNoteOverlay.defaultColorHex,
        isLined: Bool = true,
        isCollapsed: Bool = false,
        collapsedIconSize: Double = StickyNoteOverlay.defaultCollapsedIconSize,
        inkStrokes: [PenStroke] = [],
        highlightStrokes: [HighlightStroke] = [],
        images: [ImageOverlay] = []
    ) {
        self.id = id
        self.frame = frame
        self.title = title
        self.body = body
        self.colorHex = colorHex
        self.isLined = isLined
        self.isCollapsed = isCollapsed
        self.collapsedIconSize = Self.clampedCollapsedIconSize(collapsedIconSize)
        self.inkStrokes = inkStrokes
        self.highlightStrokes = highlightStrokes
        self.images = images
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case frame
        case title
        case body
        case colorHex
        case isLined
        case isCollapsed
        case collapsedIconSize
        case inkStrokes
        case highlightStrokes
        case images
    }

    /// Decodes older saved sticky notes that have no collapse, icon size, ink, or image keys.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            frame: try container.decode(CodableRect.self, forKey: .frame),
            title: try container.decodeIfPresent(String.self, forKey: .title) ?? "Note",
            body: try container.decodeIfPresent(String.self, forKey: .body) ?? "",
            colorHex: try container.decodeIfPresent(String.self, forKey: .colorHex) ?? StickyNoteOverlay.defaultColorHex,
            isLined: try container.decodeIfPresent(Bool.self, forKey: .isLined) ?? true,
            isCollapsed: try container.decodeIfPresent(Bool.self, forKey: .isCollapsed) ?? false,
            collapsedIconSize: try container.decodeIfPresent(Double.self, forKey: .collapsedIconSize) ?? StickyNoteOverlay.defaultCollapsedIconSize,
            inkStrokes: try container.decodeIfPresent([PenStroke].self, forKey: .inkStrokes) ?? [],
            highlightStrokes: try container.decodeIfPresent([HighlightStroke].self, forKey: .highlightStrokes) ?? [],
            images: try container.decodeIfPresent([ImageOverlay].self, forKey: .images) ?? []
        )
    }

    static func clampedCollapsedIconSize(_ value: Double) -> Double {
        guard value.isFinite else { return defaultCollapsedIconSize }
        return min(max(value, collapsedIconSizeRange.lowerBound), collapsedIconSizeRange.upperBound)
    }

    var resolvedCollapsedIconSize: CGFloat {
        CGFloat(Self.clampedCollapsedIconSize(collapsedIconSize))
    }

    var displaySize: CGSize {
        if isCollapsed {
            let side = resolvedCollapsedIconSize
            return CGSize(width: side, height: side)
        }
        return CGSize(width: frame.width, height: frame.height)
    }

    var displayRect: CGRect {
        CGRect(origin: CGPoint(x: frame.x, y: frame.y), size: displaySize)
    }

    var hasAnyContent: Bool {
        !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !inkStrokes.isEmpty
            || !highlightStrokes.isEmpty
            || !images.isEmpty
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

    mutating func resizeCollapsedIcon(to newSize: Double, within pageSize: CGSize) {
        let maxPageSide = Double(min(pageSize.width, pageSize.height))
        let effectiveMax = max(Self.collapsedIconSizeRange.lowerBound, min(Self.collapsedIconSizeRange.upperBound, maxPageSide))
        let clamped = min(effectiveMax, max(Self.collapsedIconSizeRange.lowerBound, newSize.isFinite ? newSize : Self.defaultCollapsedIconSize))
        collapsedIconSize = clamped
        if isCollapsed {
            let clampedOrigin = Self.clampedOrigin(
                CGPoint(x: frame.x, y: frame.y),
                size: displaySize,
                in: pageSize
            )
            frame.x = Double(clampedOrigin.x)
            frame.y = Double(clampedOrigin.y)
        }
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

    /// Computes a clean initial aspect-fit rect for an inserted image inside the sticky note body.
    func fittedImageRect(for imageSize: CGSize, headerHeight: CGFloat = 34) -> CodableRect {
        let bodyW = max(80, CGFloat(frame.width) - 16)
        let bodyH = max(60, CGFloat(frame.height) - headerHeight - 16)
        let aspect: CGFloat = (imageSize.width > 0 && imageSize.height > 0)
            ? (imageSize.width / imageSize.height)
            : 1.25
        var targetW = bodyW
        var targetH = targetW / aspect
        if targetH > bodyH {
            targetH = bodyH
            targetW = targetH * aspect
        }
        targetW = max(44, min(bodyW, targetW))
        targetH = max(36, min(bodyH, targetH))
        let stagger = CGFloat((images.count % 4) * 10)
        let x = min(max(8, (CGFloat(frame.width) - targetW) * 0.5 + stagger), max(8, CGFloat(frame.width) - targetW - 8))
        let y = min(max(8, (CGFloat(frame.height) - headerHeight - targetH) * 0.5 + stagger), max(8, CGFloat(frame.height) - headerHeight - targetH - 8))
        return CodableRect(x: Double(x), y: Double(y), width: Double(targetW), height: Double(targetH))
    }
}

enum StickyMediaSource: String, Equatable {
    case photoLibrary
    case documentScanner
    case fileImport
}

struct StickyMediaRequest: Identifiable, Equatable {
    let id: UUID
    let source: StickyMediaSource
    let noteID: UUID
    let pageID: UUID
    let stickyID: UUID

    init(
        id: UUID = UUID(),
        source: StickyMediaSource,
        noteID: UUID,
        pageID: UUID,
        stickyID: UUID
    ) {
        self.id = id
        self.source = source
        self.noteID = noteID
        self.pageID = pageID
        self.stickyID = stickyID
    }
}

enum StickyAttachmentPayload {
    case image(Data, String)
    case text(String)
}

@Observable
final class StickyMediaController {
    static let shared = StickyMediaController()

    var pending: StickyMediaRequest?

    private init() {}

    func request(source: StickyMediaSource, noteID: UUID, pageID: UUID, stickyID: UUID) {
        pending = StickyMediaRequest(source: source, noteID: noteID, pageID: pageID, stickyID: stickyID)
    }

    func clearPending() {
        pending = nil
    }

    /// Reads whatever image, PDF page, URL, or text is currently on the clipboard.
    static func readClipboardAttachment() -> StickyAttachmentPayload? {
        let pb = UIPasteboard.general
        if let image = pb.image {
            if let png = image.pngData() {
                return .image(png, "png")
            }
            if let jpg = image.jpegData(compressionQuality: 0.9) {
                return .image(jpg, "jpg")
            }
        }
        if let pngData = pb.data(forPasteboardType: "public.png"), UIImage(data: pngData) != nil {
            return .image(pngData, "png")
        }
        if let jpgData = pb.data(forPasteboardType: "public.jpeg"), UIImage(data: jpgData) != nil {
            return .image(jpgData, "jpg")
        }
        if let pdfData = pb.data(forPasteboardType: "com.adobe.pdf"),
           let rendered = renderFirstPDFPageImage(from: pdfData),
           let png = rendered.pngData() {
            return .image(png, "png")
        }
        if let str = pb.string?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty {
            return .text(str)
        }
        if let url = pb.url {
            return .text(url.absoluteString)
        }
        return nil
    }

    /// Extracts an image, rendered PDF first page, or text from an imported/dropped file URL.
    static func readAttachment(from url: URL) -> StickyAttachmentPayload? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            return nil
        }
        return readAttachment(
            data: data,
            fileExtension: url.pathExtension,
            fileName: url.lastPathComponent
        )
    }

    static func readAttachment(data: Data, fileExtension: String, fileName: String) -> StickyAttachmentPayload? {
        guard !data.isEmpty else { return nil }
        let ext = fileExtension.lowercased()

        if let img = UIImage(data: data) {
            if ext == "jpg" || ext == "jpeg" {
                return .image(data, "jpg")
            }
            if let png = img.pngData() {
                return .image(png, "png")
            }
            return .image(data, "png")
        }

        if ext == "pdf",
           let rendered = renderFirstPDFPageImage(from: data),
           let png = rendered.pngData() {
            return .image(png, "png")
        }

        if ext == "rtf",
           let attr = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) {
            let clean = attr.string.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { return .text(clean) }
        }
        if ext == "html" || ext == "htm",
           let attr = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.html], documentAttributes: nil) {
            let clean = attr.string.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { return .text(clean) }
        }
        if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty {
            return .text(String(text.prefix(8000)))
        }
        return .text(fileName)
    }

    static func renderFirstPDFPageImage(from pdfData: Data, maxDimension: CGFloat = 1200) -> UIImage? {
        guard let doc = PDFDocument(data: pdfData), let page = doc.page(at: 0) else { return nil }
        let box = page.bounds(for: .cropBox)
        let bounds = (box.width > 0 && box.height > 0) ? box : page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let scale = min(2.0, maxDimension / max(bounds.width, bounds.height))
        let outSize = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        return UIGraphicsImageRenderer(size: outSize, format: format).image { ctx in
            let cg = ctx.cgContext
            UIColor.white.setFill()
            cg.fill(CGRect(origin: .zero, size: outSize))
            cg.saveGState()
            cg.scaleBy(x: scale, y: scale)
            cg.translateBy(x: 0, y: bounds.height)
            cg.scaleBy(x: 1, y: -1)
            page.draw(with: .cropBox, to: cg)
            cg.restoreGState()
        }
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
