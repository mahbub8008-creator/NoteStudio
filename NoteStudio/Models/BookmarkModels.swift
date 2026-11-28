import Foundation

struct PageBookmark: Codable, Identifiable, Equatable, Hashable, Sendable {
    var id: UUID
    var pageID: UUID
    var title: String
    var colorHex: String
    var createdAt: Date

    init(
        id: UUID = UUID(),
        pageID: UUID,
        title: String,
        colorHex: String = "#F59E0B",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.pageID = pageID
        self.title = title
        self.colorHex = colorHex
        self.createdAt = createdAt
    }
}

struct PDFOutlineNode: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let title: String
    let pageIndex: Int?
    let level: Int
    let children: [PDFOutlineNode]

    var optionalChildren: [PDFOutlineNode]? {
        children.isEmpty ? nil : children
    }

    static func flattened(_ nodes: [PDFOutlineNode], matching query: String = "") -> [PDFOutlineNode] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var result: [PDFOutlineNode] = []

        func walk(_ list: [PDFOutlineNode]) {
            for node in list {
                if trimmed.isEmpty || node.title.lowercased().contains(trimmed) {
                    result.append(node)
                }
                if !node.children.isEmpty {
                    walk(node.children)
                }
            }
        }

        walk(nodes)
        return result
    }
}

enum PageNavigatorTab: String, CaseIterable, Identifiable, Sendable {
    case pages
    case bookmarks
    case outline

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .pages: return "Pages"
        case .bookmarks: return "Bookmarks"
        case .outline: return "Outline"
        }
    }

    var iconName: String {
        switch self {
        case .pages: return "square.grid.2x2"
        case .bookmarks: return "bookmark"
        case .outline: return "list.bullet.indent"
        }
    }
}
