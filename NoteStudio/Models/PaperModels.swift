import Foundation
import UIKit

enum NoteKind: String, Codable, CaseIterable, Identifiable {
    case blank
    case pdf
    case whiteboard

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .blank: return "Notebook"
        case .pdf: return "PDF"
        case .whiteboard: return "Whiteboard"
        }
    }

    var iconName: String {
        switch self {
        case .blank: return "note.text"
        case .pdf: return "doc.richtext"
        case .whiteboard: return "rectangle.3.group"
        }
    }
}

enum PaperTemplate: String, Codable, CaseIterable, Identifiable {
    case blank
    case ruledNarrow
    case ruledWide
    case gridSmall
    case gridMedium
    case dotted
    case cornell
    case planner

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .blank: return "Blank"
        case .ruledNarrow: return "Ruled (Narrow)"
        case .ruledWide: return "Ruled (Wide)"
        case .gridSmall: return "Grid (Small)"
        case .gridMedium: return "Grid (Medium)"
        case .dotted: return "Dotted"
        case .cornell: return "Cornell Notes"
        case .planner: return "Daily Planner"
        }
    }

    var iconName: String {
        switch self {
        case .blank: return "doc"
        case .ruledNarrow, .ruledWide: return "line.3.horizontal"
        case .gridSmall, .gridMedium: return "grid"
        case .dotted: return "circle.grid.3x3"
        case .cornell: return "sidebar.left"
        case .planner: return "calendar.day.timeline.left"
        }
    }

    /// One-tap templates offered in the Quick Note menu.
    static let quickNoteTemplates: [PaperTemplate] = [.ruledNarrow, .gridMedium, .dotted, .blank]

    var quickNoteTitle: String {
        switch self {
        case .blank: return "Blank"
        case .ruledNarrow, .ruledWide: return "Ruled"
        case .gridSmall, .gridMedium: return "Grid"
        case .dotted: return "Dotted"
        case .cornell: return "Cornell"
        case .planner: return "Planner"
        }
    }
}

enum PaperSize: String, Codable, CaseIterable, Identifiable, Sendable {
    case a3
    case a4
    case a5
    case letter

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .a3: return "A3"
        case .a4: return "A4"
        case .a5: return "A5"
        case .letter: return "US Letter"
        }
    }

    /// Page size in points (portrait).
    var size: CGSize {
        switch self {
        case .a3: return CGSize(width: 842, height: 1191)
        case .a4: return CGSize(width: 595, height: 842)
        case .a5: return CGSize(width: 420, height: 595)
        case .letter: return CGSize(width: 612, height: 792)
        }
    }
}

enum PaperTheme: String, Codable, CaseIterable, Identifiable {
    case white
    case cream
    case dark
    case black

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .white: return "White"
        case .cream: return "Cream"
        case .dark: return "Charcoal"
        case .black: return "Pure Black"
        }
    }

    var backgroundColor: UIColor {
        switch self {
        case .white: return UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        case .cream: return UIColor(red: 0.984, green: 0.969, blue: 0.925, alpha: 1.0)
        case .dark: return UIColor(red: 0.137, green: 0.145, blue: 0.165, alpha: 1.0)
        case .black: return UIColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 1.0)
        }
    }

    var lineColor: UIColor {
        switch self {
        case .white: return UIColor(red: 0.80, green: 0.85, blue: 0.92, alpha: 0.85)
        case .cream: return UIColor(red: 0.78, green: 0.74, blue: 0.65, alpha: 0.75)
        case .dark: return UIColor(red: 0.30, green: 0.33, blue: 0.38, alpha: 0.85)
        case .black: return UIColor(red: 0.24, green: 0.26, blue: 0.30, alpha: 0.85)
        }
    }

    var marginColor: UIColor {
        switch self {
        case .white, .cream: return UIColor(red: 0.91, green: 0.45, blue: 0.45, alpha: 0.65)
        case .dark, .black: return UIColor(red: 0.85, green: 0.38, blue: 0.42, alpha: 0.55)
        }
    }

    var preferredTextHex: String {
        switch self {
        case .white, .cream: return "#1C2430"
        case .dark, .black: return "#F1F5F9"
        }
    }

    var isDark: Bool {
        self == .dark || self == .black
    }
}

enum InkLineStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case solid
    case dashed
    case dotted

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .solid: return "Solid"
        case .dashed: return "Dashed"
        case .dotted: return "Dotted"
        }
    }

    var iconName: String {
        switch self {
        case .solid: return "minus"
        case .dashed: return "line.horizontal.3"
        case .dotted: return "ellipsis"
        }
    }
}

enum EditorToolMode: String, CaseIterable, Identifiable {
    case draw
    case text
    case stickyNote
    case tape
    case formAndSelect

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .draw: return "Draw"
        case .text: return "Text"
        case .stickyNote: return "Sticky Note"
        case .tape: return "Tape"
        case .formAndSelect: return "Form / Read"
        }
    }

    var iconName: String {
        switch self {
        case .draw: return "pencil.tip"
        case .text: return "textbox"
        case .stickyNote: return "note.text"
        case .tape: return "rectangle.fill"
        case .formAndSelect: return "hand.point.up.left"
        }
    }
}

struct PageMeta: Codable, Hashable, Identifiable {
    var id: UUID
    var rotation: Int
    var templateOverride: PaperTemplate?

    init(id: UUID = UUID(), rotation: Int = 0, templateOverride: PaperTemplate? = nil) {
        self.id = id
        self.rotation = ((rotation % 360) + 360) % 360
        self.templateOverride = templateOverride
    }
}
