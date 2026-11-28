import SwiftData
import SwiftUI

enum LibraryFilter: Hashable {
    case allNotes
    case recents
    case favorites
    case unfiled
    case trash
    case subject(UUID)
    case tag(UUID)
}

struct SubjectSidebarView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \NoteDivider.sortOrder) private var dividers: [NoteDivider]
    @Query(sort: \SubjectFolder.sortOrder) private var subjects: [SubjectFolder]
    @Query(sort: \NoteTag.name) private var tags: [NoteTag]
    @Query private var allNotes: [NoteDocument]

    @Binding var selection: LibraryFilter
    var onOpenSettings: () -> Void

    @State private var showNewDividerSheet = false
    @State private var showNewSubjectSheet = false
    @State private var newSubjectTargetDivider: NoteDivider?
    @State private var showNewTagAlert = false
    @State private var newTagName = ""

    private var activeNotes: [NoteDocument] {
        allNotes.filter { !$0.isTrashed }
    }

    private var trashedNotes: [NoteDocument] {
        allNotes.filter { $0.isTrashed }
    }

    private var ungroupedSubjects: [SubjectFolder] {
        subjects.filter { $0.divider == nil }
    }

    private var listSelection: Binding<LibraryFilter?> {
        Binding(
            get: { selection },
            set: { newValue in
                if let newValue {
                    selection = newValue
                }
            }
        )
    }

    var body: some View {
        List(selection: listSelection) {
            librarySection
            subjectsSection
            tagsSection
        }
        .scrollContentBackground(.hidden)
        .background(StudioTheme.surfaceBase)
        .navigationTitle("NoteStudio")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    onOpenSettings()
                } label: {
                    Label("Settings & Backup", systemImage: "gearshape")
                }
            }
        }
        .sheet(isPresented: $showNewDividerSheet) {
            NewDividerSheet()
        }
        .sheet(isPresented: $showNewSubjectSheet) {
            NewSubjectSheet(preselectedDivider: newSubjectTargetDivider)
        }
        .alert("New Tag", isPresented: $showNewTagAlert) {
            TextField("Tag name", text: $newTagName)
            Button("Create") {
                let clean = newTagName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty else { return }
                let palette = ["#10B981", "#3B6EF6", "#F59E0B", "#EC4899", "#8B5CF6"]
                let tag = NoteTag(name: clean, colorHex: palette[tags.count % palette.count])
                modelContext.insert(tag)
                try? modelContext.save()
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder
    private var librarySection: some View {
        Section {
            sidebarRow(title: "All Notes", icon: "tray.full", count: activeNotes.count, filter: .allNotes)
            sidebarRow(title: "Recents", icon: "clock", count: min(activeNotes.count, 15), filter: .recents)
            sidebarRow(title: "Favorites", icon: "star.fill", tint: .yellow, count: activeNotes.filter(\.isFavorite).count, filter: .favorites)
            sidebarRow(title: "Unfiled", icon: "doc", count: activeNotes.filter { $0.subject == nil }.count, filter: .unfiled)
            sidebarRow(title: "Trash", icon: "trash", tint: .red, count: trashedNotes.count, filter: .trash)
        } header: {
            Text("Library")
                .font(.caption2.weight(.bold))
                .tracking(0.8)
                .foregroundStyle(StudioTheme.textSecondary)
        }
    }

    @ViewBuilder
    private var subjectsSection: some View {
        Section {
            ForEach(ungroupedSubjects) { subject in
                subjectRow(subject)
            }
            ForEach(dividers) { divider in
                dividerRow(divider)
            }
        } header: {
            HStack {
                Text("Subjects")
                    .font(.caption2.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(StudioTheme.textSecondary)
                Spacer()
                Menu {
                    Button {
                        newSubjectTargetDivider = nil
                        showNewSubjectSheet = true
                    } label: {
                        Label("New Subject", systemImage: "folder.badge.plus")
                    }
                    Button {
                        showNewDividerSheet = true
                    } label: {
                        Label("New Divider", systemImage: "rectangle.stack.badge.plus")
                    }
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
    }

    @ViewBuilder
    private func dividerRow(_ divider: NoteDivider) -> some View {
        let sortedSubjects = divider.subjects.sorted { $0.sortOrder < $1.sortOrder }
        DisclosureGroup(
            isExpanded: Binding(
                get: { divider.isExpanded },
                set: { divider.isExpanded = $0; try? modelContext.save() }
            )
        ) {
            ForEach(sortedSubjects) { subject in
                subjectRow(subject)
            }
        } label: {
            Label(divider.name, systemImage: "rectangle.stack")
                .font(.subheadline.weight(.semibold))
                .contextMenu {
                    Button {
                        newSubjectTargetDivider = divider
                        showNewSubjectSheet = true
                    } label: {
                        Label("Add Subject Here", systemImage: "folder.badge.plus")
                    }
                    Button(role: .destructive) {
                        deleteDivider(divider)
                    } label: {
                        Label("Delete Divider", systemImage: "trash")
                    }
                }
        }
    }

    @ViewBuilder
    private var tagsSection: some View {
        Section {
            ForEach(tags) { tag in
                tagRow(tag)
            }
        } header: {
            HStack {
                Text("Tags")
                    .font(.caption2.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(StudioTheme.textSecondary)
                Spacer()
                Button {
                    newTagName = ""
                    showNewTagAlert = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
    }

    @ViewBuilder
    private func tagRow(_ tag: NoteTag) -> some View {
        let activeCount = tag.notes.filter { !$0.isTrashed }.count
        Label {
            HStack {
                Text("#\(tag.name)")
                Spacer()
                Text("\(activeCount)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(StudioTheme.textSecondary)
            }
        } icon: {
            Image(systemName: "tag.fill")
                .foregroundStyle(Color(hex: tag.colorHex))
        }
        .tag(LibraryFilter.tag(tag.id))
        .contextMenu {
            Button(role: .destructive) {
                modelContext.delete(tag)
                try? modelContext.save()
                if selection == .tag(tag.id) { selection = .allNotes }
            } label: {
                Label("Delete Tag", systemImage: "trash")
            }
        }
    }

    private func sidebarRow(
        title: String,
        icon: String,
        tint: Color = StudioTheme.accent,
        count: Int,
        filter: LibraryFilter
    ) -> some View {
        Label {
            HStack {
                Text(title)
                Spacer()
                Text("\(count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(StudioTheme.textSecondary)
            }
        } icon: {
            Image(systemName: icon)
                .foregroundStyle(tint)
        }
        .tag(filter)
    }

    private func subjectRow(_ subject: SubjectFolder) -> some View {
        let count = subject.notes.filter { !$0.isTrashed }.count
        return Label {
            HStack {
                Text(subject.name)
                Spacer()
                Text("\(count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(StudioTheme.textSecondary)
            }
        } icon: {
            Image(systemName: subject.iconName)
                .foregroundStyle(Color(hex: subject.colorHex))
        }
        .tag(LibraryFilter.subject(subject.id))
        .contextMenu {
            Button(role: .destructive) {
                for note in subject.notes {
                    note.subject = nil
                }
                modelContext.delete(subject)
                try? modelContext.save()
                if selection == .subject(subject.id) { selection = .allNotes }
            } label: {
                Label("Delete Subject", systemImage: "trash")
            }
        }
    }

    private func deleteDivider(_ divider: NoteDivider) {
        for subject in divider.subjects {
            subject.divider = nil
        }
        modelContext.delete(divider)
        try? modelContext.save()
    }
}

private struct NewDividerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var existing: [NoteDivider]
    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Divider Name (e.g., Fall Semester)", text: $name)
            }
            .navigationTitle("New Divider")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty else { return }
                        let div = NoteDivider(name: clean, sortOrder: existing.count)
                        modelContext.insert(div)
                        try? modelContext.save()
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.height(220)])
    }
}

private struct NewSubjectSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \NoteDivider.sortOrder) private var dividers: [NoteDivider]
    @Query private var existingSubjects: [SubjectFolder]

    let preselectedDivider: NoteDivider?

    @State private var name = ""
    @State private var colorHex = "#3B6EF6"
    @State private var iconName = "folder.fill"
    @State private var selectedDividerID: UUID?

    private let colors = ["#3B6EF6", "#10B981", "#F59E0B", "#EF4444", "#8B5CF6", "#EC4899", "#06B6D4"]
    private let icons = ["folder.fill", "book.closed.fill", "graduationcap.fill", "atom", "function", "briefcase.fill", "pencil.and.outline"]

    var body: some View {
        NavigationStack {
            Form {
                TextField("Subject Name", text: $name)

                Picker("Divider", selection: $selectedDividerID) {
                    Text("None").tag(UUID?.none)
                    ForEach(dividers) { d in
                        Text(d.name).tag(UUID?.some(d.id))
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Color").font(.subheadline).foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        ForEach(colors, id: \.self) { hex in
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 28, height: 28)
                                .overlay {
                                    if colorHex == hex {
                                        Circle().stroke(Color.primary, lineWidth: 2.5).padding(-3)
                                    }
                                }
                                .onTapGesture { colorHex = hex }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Icon").font(.subheadline).foregroundStyle(.secondary)
                    HStack(spacing: 14) {
                        ForEach(icons, id: \.self) { icon in
                            Image(systemName: icon)
                                .font(.title3)
                                .foregroundStyle(iconName == icon ? Color(hex: colorHex) : .secondary)
                                .padding(8)
                                .background(iconName == icon ? Color(hex: colorHex).opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                                .onTapGesture { iconName = icon }
                        }
                    }
                }
            }
            .navigationTitle("New Subject")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty else { return }
                        let div = dividers.first { $0.id == selectedDividerID }
                        let subject = SubjectFolder(
                            name: clean,
                            colorHex: colorHex,
                            iconName: iconName,
                            sortOrder: existingSubjects.count,
                            divider: div
                        )
                        modelContext.insert(subject)
                        try? modelContext.save()
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                selectedDividerID = preselectedDivider?.id
            }
        }
    }
}
