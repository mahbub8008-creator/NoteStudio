import CoreGraphics
import Foundation
import Observation

/// A saved link from an area on a page to a page in any note.
struct PageLinkAnchor: Codable, Identifiable, Equatable {
    var id: UUID
    var pageID: UUID
    var targetNoteID: UUID
    var targetPageID: UUID?
    var rect: CodableRect
    var overlayID: UUID?
    var label: String
    var createdAt: Date

    init(
        id: UUID = UUID(),
        pageID: UUID,
        targetNoteID: UUID,
        targetPageID: UUID?,
        rect: CodableRect,
        overlayID: UUID? = nil,
        label: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.pageID = pageID
        self.targetNoteID = targetNoteID
        self.targetPageID = targetPageID
        self.rect = rect
        self.overlayID = overlayID
        self.label = label
        self.createdAt = createdAt
    }

    /// Anchor area in page coordinates. A text box anchor follows its text box.
    func displayRect(in payload: PageOverlaysPayload) -> CGRect {
        if let overlayID,
           let box = payload.textBoxes.first(where: { $0.id == overlayID }) {
            return box.frame.cgRect
        }
        return rect.cgRect
    }
}

/// A link the user asked for, waiting for a target note and page.
struct LinkRequest: Identifiable, Equatable {
    let id: UUID
    let noteID: UUID
    let pageID: UUID
    let rect: CodableRect
    let overlayID: UUID?

    init(
        id: UUID = UUID(),
        noteID: UUID,
        pageID: UUID,
        rect: CodableRect,
        overlayID: UUID? = nil
    ) {
        self.id = id
        self.noteID = noteID
        self.pageID = pageID
        self.rect = rect
        self.overlayID = overlayID
    }
}

/// A request to show a linked page.
struct LinkNavigation: Equatable {
    let noteID: UUID
    let pageID: UUID?
}

struct LinkPageSummary: Identifiable, Equatable {
    let id: UUID
    let number: Int
}

struct LinkNoteSummary: Identifiable, Equatable {
    let id: UUID
    let title: String
    let kind: NoteKind
    let pages: [LinkPageSummary]
}

/// Shared link state. Page views ask for a link target, and the workspace shows the picker.
@Observable
final class LinkController {
    static let shared = LinkController()

    var pending: LinkRequest?
    var navigation: LinkNavigation?
    private(set) var notes: [LinkNoteSummary] = []

    private init() {}

    func requestLink(noteID: UUID, pageID: UUID, rect: CodableRect, overlayID: UUID? = nil) {
        pending = LinkRequest(noteID: noteID, pageID: pageID, rect: rect, overlayID: overlayID)
    }

    func clearPending() {
        pending = nil
    }

    func navigate(noteID: UUID, pageID: UUID?) {
        navigation = LinkNavigation(noteID: noteID, pageID: pageID)
    }

    func clearNavigation() {
        navigation = nil
    }

    func updateNotes(_ summaries: [LinkNoteSummary]) {
        notes = summaries
    }

    func summary(for noteID: UUID) -> LinkNoteSummary? {
        notes.first { $0.id == noteID }
    }
}
