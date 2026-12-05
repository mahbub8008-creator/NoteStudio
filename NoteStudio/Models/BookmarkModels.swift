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

    static func activeBookmarkID(
        in bookmarks: [PageBookmark],
        pageIndexByID: [UUID: Int],
        currentPageIndex: Int
    ) -> UUID? {
        var bestID: UUID?
        var bestPageIndex = -1
        for bookmark in bookmarks {
            guard let idx = pageIndexByID[bookmark.pageID], idx <= currentPageIndex else { continue }
            if idx >= bestPageIndex {
                bestPageIndex = idx
                bestID = bookmark.id
            }
        }
        return bestID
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

    static func activePath(in nodes: [PDFOutlineNode], for currentPageIndex: Int) -> [PDFOutlineNode] {
        var bestPath: [PDFOutlineNode] = []
        var bestPageIndex = -1

        func walk(_ list: [PDFOutlineNode], ancestors: [PDFOutlineNode]) {
            for node in list {
                let path = ancestors + [node]
                if let pageIdx = node.pageIndex, pageIdx <= currentPageIndex, pageIdx >= bestPageIndex {
                    bestPageIndex = pageIdx
                    bestPath = path
                }
                if !node.children.isEmpty {
                    walk(node.children, ancestors: path)
                }
            }
        }

        walk(nodes, ancestors: [])
        return bestPath
    }

    static func visibleNodes(in nodes: [PDFOutlineNode], expandedIDs: Set<String>) -> [PDFOutlineNode] {
        var result: [PDFOutlineNode] = []

        func walk(_ list: [PDFOutlineNode]) {
            for node in list {
                result.append(node)
                if !node.children.isEmpty && expandedIDs.contains(node.id) {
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
