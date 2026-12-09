import Foundation

/// Reads saved page links from disk to build "links from this note" and "backlinks" lists.
enum NoteLinkIndex {
    struct Ref: Identifiable, Equatable, Sendable {
        let id: UUID
        let sourceNoteID: UUID
        let sourcePageID: UUID
        let targetNoteID: UUID
        let targetPageID: UUID?
        let label: String
        let createdAt: Date
    }

    private static let overlaysSuffix = ".overlays.json"

    /// Links that start on a page of this note.
    static func outgoingLinks(noteID: UUID, store: NoteFileStore = .shared) -> [Ref] {
        refs(forNoteID: noteID, store: store)
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// Links in any note that point at this note.
    static func backlinks(toNoteID: UUID, store: NoteFileStore = .shared) -> [Ref] {
        let fm = FileManager.default
        guard let noteDirs = try? fm.contentsOfDirectory(
            at: store.notesRootURL,
            includingPropertiesForKeys: nil
        ) else {
            return []
        }

        var result: [Ref] = []
        for dir in noteDirs {
            guard let sourceNoteID = UUID(uuidString: dir.lastPathComponent) else { continue }
            result.append(contentsOf: refs(forNoteID: sourceNoteID, store: store).filter {
                $0.targetNoteID == toNoteID
            })
        }
        return result.sorted { $0.createdAt > $1.createdAt }
    }

    private static func refs(forNoteID noteID: UUID, store: NoteFileStore) -> [Ref] {
        let fm = FileManager.default
        let pagesDir = store.pagesDirectory(for: noteID)
        guard let files = try? fm.contentsOfDirectory(
            at: pagesDir,
            includingPropertiesForKeys: nil
        ) else {
            return []
        }

        var found: [Ref] = []
        for file in files {
            let name = file.lastPathComponent
            guard name.hasSuffix(overlaysSuffix) else { continue }
            let idString = String(name.dropLast(overlaysSuffix.count))
            guard let pageID = UUID(uuidString: idString) else { continue }

            let payload = store.loadOverlays(noteID: noteID, pageID: pageID)
            for link in payload.links {
                found.append(
                    Ref(
                        id: link.id,
                        sourceNoteID: noteID,
                        sourcePageID: pageID,
                        targetNoteID: link.targetNoteID,
                        targetPageID: link.targetPageID,
                        label: link.label,
                        createdAt: link.createdAt
                    )
                )
            }
        }
        return found
    }
}
