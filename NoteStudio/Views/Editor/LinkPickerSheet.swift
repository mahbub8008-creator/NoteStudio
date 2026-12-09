import SwiftUI

/// Two-step picker: choose a note, then a page. Used when the user links a selection.
struct LinkPickerSheet: View {
    let notes: [LinkNoteSummary]
    let sourceNoteID: UUID
    let sourcePageID: UUID
    let onPick: (UUID, UUID) -> Void
    let onCancel: () -> Void

    @State private var chosenNoteID: UUID?

    private var sourceNote: LinkNoteSummary? {
        notes.first { $0.id == sourceNoteID }
    }

    private var chosenNote: LinkNoteSummary? {
        guard let chosenNoteID else { return nil }
        return notes.first { $0.id == chosenNoteID }
    }

    var body: some View {
        NavigationStack {
            List {
                if let chosenNote {
                    pageSection(for: chosenNote)
                } else {
                    noteSections
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(chosenNote?.title ?? "Link To")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onCancel() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if chosenNote != nil {
                        Button("Notes") { chosenNoteID = nil }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private var noteSections: some View {
        if let sourceNote, !sourceNote.pages.isEmpty {
            Section {
                ForEach(sourceNote.pages) { page in
                    Button {
                        onPick(sourceNoteID, page.id)
                    } label: {
                        pageRow(number: page.number, isCurrent: page.id == sourcePageID)
                    }
                }
            } header: {
                Text("Pages in This Note")
            }
        }

        Section {
            if notes.isEmpty {
                Text("No notes to link.")
                    .foregroundStyle(StudioTheme.textSecondary)
            } else {
                ForEach(notes) { note in
                    Button {
                        if note.pages.count == 1, let onlyPage = note.pages.first {
                            onPick(note.id, onlyPage.id)
                        } else {
                            chosenNoteID = note.id
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: note.kind.iconName)
                                .foregroundStyle(StudioTheme.accent)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(note.title)
                                    .foregroundStyle(StudioTheme.textPrimary)
                                    .lineLimit(1)
                                Text(note.id == sourceNoteID ? "This note" : "\(note.pages.count) page\(note.pages.count == 1 ? "" : "s")")
                                    .font(.caption)
                                    .foregroundStyle(StudioTheme.textSecondary)
                            }
                            Spacer()
                            if note.pages.count > 1 {
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(StudioTheme.textSecondary)
                            }
                        }
                    }
                }
            }
        } header: {
            Text("Other Notes")
        }
    }

    @ViewBuilder
    private func pageSection(for note: LinkNoteSummary) -> some View {
        Section {
            ForEach(note.pages) { page in
                Button {
                    onPick(note.id, page.id)
                } label: {
                    pageRow(number: page.number, isCurrent: note.id == sourceNoteID && page.id == sourcePageID)
                }
            }
        } header: {
            Text("Choose a Page")
        }
    }

    private func pageRow(number: Int, isCurrent: Bool) -> some View {
        HStack {
            Text("Page \(number)")
                .foregroundStyle(StudioTheme.textPrimary)
            Spacer()
            if isCurrent {
                Text("Current")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.textSecondary)
            }
        }
    }
}
