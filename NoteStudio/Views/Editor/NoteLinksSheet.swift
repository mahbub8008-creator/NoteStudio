import SwiftUI

/// Shows the links that start on this note and the links other notes make to it.
struct NoteLinksSheet: View {
    let note: NoteDocument
    let allNotes: [NoteDocument]
    let onOpen: (UUID, UUID?) -> Void
    /// Deletes a link. Receives the page that holds the link and the link ID.
    let onDelete: (UUID, UUID) -> Void
    let onClose: () -> Void

    @State private var outgoing: [NoteLinkIndex.Ref] = []
    @State private var backlinks: [NoteLinkIndex.Ref] = []
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if isLoading {
                        ProgressView()
                    } else if outgoing.isEmpty {
                        Text("No links from this note yet.")
                            .foregroundStyle(StudioTheme.textSecondary)
                    } else {
                        ForEach(outgoing) { ref in
                            outgoingRow(ref)
                        }
                    }
                } header: {
                    Text("Links From This Note")
                }

                Section {
                    if isLoading {
                        ProgressView()
                    } else if backlinks.isEmpty {
                        Text("No notes link here yet.")
                            .foregroundStyle(StudioTheme.textSecondary)
                    } else {
                        ForEach(backlinks) { ref in
                            backlinkRow(ref)
                        }
                    }
                } header: {
                    Text("Backlinks")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Links")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { onClose() }
                }
            }
            .task(id: note.id) {
                await loadLinks()
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private func outgoingRow(_ ref: NoteLinkIndex.Ref) -> some View {
        HStack(spacing: 10) {
            Button {
                onOpen(ref.targetNoteID, ref.targetPageID)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.turn.down.right")
                        .foregroundStyle(StudioTheme.accent)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(targetTitle(ref))
                            .foregroundStyle(StudioTheme.textPrimary)
                            .lineLimit(1)
                        Text("From page \(sourcePageNumber(ref))")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.textSecondary)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(role: .destructive) {
                deleteLink(ref)
            } label: {
                Image(systemName: "trash")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
        }
    }

    @ViewBuilder
    private func backlinkRow(_ ref: NoteLinkIndex.Ref) -> some View {
        Button {
            onOpen(ref.sourceNoteID, ref.sourcePageID)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "arrow.turn.up.left")
                    .foregroundStyle(StudioTheme.accent)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(noteTitle(ref.sourceNoteID))
                        .foregroundStyle(StudioTheme.textPrimary)
                        .lineLimit(1)
                    Text("Page \(sourcePageNumber(ref)) links to page \(targetPageNumber(ref))")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.textSecondary)
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Helpers

    private func noteTitle(_ noteID: UUID) -> String {
        allNotes.first { $0.id == noteID }?.title ?? "Deleted note"
    }

    private func targetTitle(_ ref: NoteLinkIndex.Ref) -> String {
        let title = noteTitle(ref.targetNoteID)
        if let number = targetPageNumber(ref) {
            return "\(title) · Page \(number)"
        }
        return title
    }

    private func pageNumber(noteID: UUID, pageID: UUID?) -> Int? {
        guard let pageID,
              let target = allNotes.first(where: { $0.id == noteID }),
              let index = target.pages.firstIndex(where: { $0.id == pageID }) else {
            return nil
        }
        return index + 1
    }

    private func sourcePageNumber(_ ref: NoteLinkIndex.Ref) -> Int {
        pageNumber(noteID: ref.sourceNoteID, pageID: ref.sourcePageID) ?? 1
    }

    private func targetPageNumber(_ ref: NoteLinkIndex.Ref) -> Int? {
        pageNumber(noteID: ref.targetNoteID, pageID: ref.targetPageID)
    }

    private func deleteLink(_ ref: NoteLinkIndex.Ref) {
        onDelete(ref.sourcePageID, ref.id)
        outgoing.removeAll { $0.id == ref.id }
    }

    private func loadLinks() async {
        let noteID = note.id
        let result = await Task.detached(priority: .userInitiated) { () -> ([NoteLinkIndex.Ref], [NoteLinkIndex.Ref]) in
            let out = NoteLinkIndex.outgoingLinks(noteID: noteID)
            let back = NoteLinkIndex.backlinks(toNoteID: noteID)
            return (out, back)
        }.value
        outgoing = result.0
        backlinks = result.1
        isLoading = false
    }
}
