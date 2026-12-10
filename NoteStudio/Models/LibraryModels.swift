import CoreGraphics
import Foundation
import SwiftData

@Model
final class NoteDivider {
    var id: UUID
    var name: String
    var sortOrder: Int
    var isExpanded: Bool

    @Relationship(deleteRule: .nullify, inverse: \SubjectFolder.divider)
    var subjects: [SubjectFolder] = []

    init(
        id: UUID = UUID(),
        name: String,
        sortOrder: Int = 0,
        isExpanded: Bool = true
    ) {
        self.id = id
        self.name = name
        self.sortOrder = sortOrder
        self.isExpanded = isExpanded
    }
}

@Model
final class SubjectFolder {
    var id: UUID
    var name: String
    var colorHex: String
    var iconName: String
    var sortOrder: Int

    var divider: NoteDivider?

    @Relationship(deleteRule: .nullify, inverse: \NoteDocument.subject)
    var notes: [NoteDocument] = []

    init(
        id: UUID = UUID(),
        name: String,
        colorHex: String = "#3B6EF6",
        iconName: String = "folder.fill",
        sortOrder: Int = 0,
        divider: NoteDivider? = nil
    ) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.iconName = iconName
        self.sortOrder = sortOrder
        self.divider = divider
    }
}

@Model
final class NoteTag {
    var id: UUID
    var name: String
    var colorHex: String

    @Relationship(deleteRule: .nullify, inverse: \NoteDocument.tags)
    var notes: [NoteDocument] = []

    init(
        id: UUID = UUID(),
        name: String,
        colorHex: String = "#10B981"
    ) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
    }
}

@Model
final class NoteDocument {
    var id: UUID
    var title: String
    var noteKindRaw: String
    var templateRaw: String
    var themeRaw: String
    var paperSizeRaw: String = PaperSize.letter.rawValue
    var pagesJSON: String
    var isFavorite: Bool
    var isTrashed: Bool
    var trashedAt: Date?
    var createdAt: Date
    var updatedAt: Date
    var lastOpenedAt: Date
    var cachedPlainText: String

    var subject: SubjectFolder?
    var tags: [NoteTag] = []

    @Transient private var cachedPages: [PageMeta]? = nil
    @Transient private var cachedPagesSourceJSON: String? = nil

    init(
        id: UUID = UUID(),
        title: String = "Untitled Note",
        kind: NoteKind = .blank,
        template: PaperTemplate = .ruledNarrow,
        theme: PaperTheme = .white,
        paperSize: PaperSize = .letter,
        pages: [PageMeta] = [PageMeta()],
        isFavorite: Bool = false,
        isTrashed: Bool = false,
        trashedAt: Date? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        lastOpenedAt: Date = Date(),
        cachedPlainText: String = "",
        subject: SubjectFolder? = nil
    ) {
        self.id = id
        self.title = title
        self.noteKindRaw = kind.rawValue
        self.templateRaw = template.rawValue
        self.themeRaw = theme.rawValue
        self.paperSizeRaw = paperSize.rawValue
        self.pagesJSON = NoteDocument.encodePages(pages.isEmpty ? [PageMeta()] : pages)
        self.isFavorite = isFavorite
        self.isTrashed = isTrashed
        self.trashedAt = trashedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastOpenedAt = lastOpenedAt
        self.cachedPlainText = cachedPlainText
        self.subject = subject
    }

    var kind: NoteKind {
        get { NoteKind(rawValue: noteKindRaw) ?? .blank }
        set { noteKindRaw = newValue.rawValue }
    }

    var template: PaperTemplate {
        get { PaperTemplate(rawValue: templateRaw) ?? .ruledNarrow }
        set { templateRaw = newValue.rawValue }
    }

    var theme: PaperTheme {
        get { PaperTheme(rawValue: themeRaw) ?? .white }
        set { themeRaw = newValue.rawValue }
    }

    var paperSize: PaperSize {
        get { PaperSize(rawValue: paperSizeRaw) ?? .letter }
        set { paperSizeRaw = newValue.rawValue }
    }

    var pages: [PageMeta] {
        get {
            if let cachedPages, cachedPagesSourceJSON == pagesJSON {
                return cachedPages
            }
            guard let data = pagesJSON.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([PageMeta].self, from: data),
                  !decoded.isEmpty else {
                let fallback = [PageMeta()]
                cachedPages = fallback
                cachedPagesSourceJSON = pagesJSON
                return fallback
            }
            cachedPages = decoded
            cachedPagesSourceJSON = pagesJSON
            return decoded
        }
        set {
            let normalized = newValue.isEmpty ? [PageMeta()] : newValue
            let encoded = NoteDocument.encodePages(normalized)
            pagesJSON = encoded
            cachedPages = normalized
            cachedPagesSourceJSON = encoded
        }
    }

    var pageIDs: [UUID] {
        pages.map(\.id)
    }

    private static func encodePages(_ pages: [PageMeta]) -> String {
        guard let data = try? JSONEncoder().encode(pages),
              let json = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return json
    }
}
