import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum NoteSortOrder: String, CaseIterable, Identifiable {
    case updatedNewest = "Last Modified"
    case createdNewest = "Date Created"
    case titleAZ = "Title A–Z"

    var id: String { rawValue }
}

struct ShareURLItem: Identifiable {
    let id = UUID()
    let url: URL
}

struct LibrarySplitView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettings.self) private var settings

    @Query(sort: \NoteDocument.updatedAt, order: .reverse) private var allNotes: [NoteDocument]
    @Query(sort: \SubjectFolder.sortOrder) private var subjects: [SubjectFolder]
    @Query(sort: \NoteTag.name) private var tags: [NoteTag]

    @State private var selectedFilter: LibraryFilter = .allNotes
    @State private var searchText = ""
    @State private var sortOrder: NoteSortOrder = .updatedNewest
    @State private var workspace = WorkspaceState(sessionStore: .shared)
    @State private var hasAttemptedSessionRestore = false
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    @State private var showNewNoteSheet = false
    @State private var showSettingsSheet = false
    @State private var showDocumentImporter = false
    @State private var showPackageImporter = false
    @State private var showScannerSheet = false
    @State private var shareItem: ShareURLItem?
    @State private var alertMessage: String?
    @State private var isImporting = false

    @StateObject private var officeImporter = OfficeImportService()

    private var columns: [GridItem] {
        let size = settings.notesThumbnailSize
        return [
            GridItem(
                .adaptive(minimum: size.noteColumnMinimum, maximum: size.noteColumnMaximum),
                spacing: size.noteGridSpacing
            )
        ]
    }

    private var currentSubject: SubjectFolder? {
        if case .subject(let id) = selectedFilter {
            return subjects.first { $0.id == id }
        }
        return nil
    }

    private var navigationTitle: String {
        switch selectedFilter {
        case .allNotes: return "All Notes"
        case .recents: return "Recents"
        case .favorites: return "Favorites"
        case .unfiled: return "Unfiled Notes"
        case .trash: return "Trash"
        case .subject(let id): return subjects.first { $0.id == id }?.name ?? "Subject"
        case .tag(let id): return tags.first { $0.id == id }.map { "#\($0.name)" } ?? "Tag"
        }
    }

    private var filteredNotes: [NoteDocument] {
        var list: [NoteDocument]
        switch selectedFilter {
        case .allNotes:
            list = allNotes.filter { !$0.isTrashed }
        case .recents:
            list = Array(allNotes.filter { !$0.isTrashed }.sorted { $0.lastOpenedAt > $1.lastOpenedAt }.prefix(15))
        case .favorites:
            list = allNotes.filter { !$0.isTrashed && $0.isFavorite }
        case .unfiled:
            list = allNotes.filter { !$0.isTrashed && $0.subject == nil }
        case .trash:
            list = allNotes.filter { $0.isTrashed }
        case .subject(let id):
            list = allNotes.filter { !$0.isTrashed && $0.subject?.id == id }
        case .tag(let id):
            list = allNotes.filter { !$0.isTrashed && $0.tags.contains { $0.id == id } }
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !query.isEmpty {
            list = list.filter { note in
                note.title.lowercased().contains(query)
                    || note.cachedPlainText.lowercased().contains(query)
                    || note.tags.contains { $0.name.lowercased().contains(query) }
            }
        }

        switch sortOrder {
        case .updatedNewest:
            return list.sorted { $0.updatedAt > $1.updatedAt }
        case .createdNewest:
            return list.sorted { $0.createdAt > $1.createdAt }
        case .titleAZ:
            return list.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
    }

    var body: some View {
        @Bindable var bindableSettings = settings

        NavigationSplitView(columnVisibility: $columnVisibility) {
            SubjectSidebarView(
                selection: $selectedFilter,
                onOpenSettings: { showSettingsSheet = true }
            )
        } detail: {
            Group {
                if filteredNotes.isEmpty {
                    ContentUnavailableView {
                        Label(
                            selectedFilter == .trash ? "Trash is Empty" : "No Notes Yet",
                            systemImage: selectedFilter == .trash ? "trash" : "note.text"
                        )
                    } description: {
                        Text(selectedFilter == .trash
                             ? "Deleted notes appear here until permanently removed."
                             : "Tap + to create a notebook, whiteboard, or import a PDF or Office document.")
                    } actions: {
                        if selectedFilter != .trash {
                            Button("Create New Note") {
                                createBlankNote()
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(StudioTheme.canvas)
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: settings.notesThumbnailSize.noteGridSpacing) {
                            ForEach(filteredNotes) { note in
                                NoteCardView(
                                    note: note,
                                    thumbnail: NoteFileStore.shared.loadThumbnail(noteID: note.id),
                                    subjects: subjects,
                                    thumbnailSize: settings.notesThumbnailSize,
                                    onOpen: { openNote(note) },
                                    onOpenInNewTab: { openNote(note) },
                                    onOpenSideBySide: { openNote(note, inSideBySide: true) },
                                    onToggleFavorite: {
                                        note.isFavorite.toggle()
                                        try? modelContext.save()
                                    },
                                    onAssignSubject: { targetSubject in
                                        note.subject = targetSubject
                                        note.updatedAt = Date()
                                        try? modelContext.save()
                                    },
                                    onDuplicate: { duplicateNote(note) },
                                    onExportPDF: { exportFlattenedPDF(note) },
                                    onExportPackage: { exportPackage(note) },
                                    onTrashOrRestore: { toggleTrash(note) },
                                    onDeletePermanently: note.isTrashed ? { deletePermanently(note) } : nil
                                )
                            }
                        }
                        .padding(settings.notesThumbnailSize == .small ? 14 : 20)
                        .animation(.easeInOut(duration: 0.2), value: settings.notesThumbnailSize)
                    }
                    .background(StudioTheme.canvas)
                }
            }
            .navigationTitle(navigationTitle)
            .toolbarBackground(StudioTheme.surfaceBase, for: .navigationBar)
            .searchable(text: $searchText, prompt: "Search titles, tags, or PDF text")
            .overlay {
                if isImporting || workspace.isImportingExternalFile {
                    ZStack {
                        Color.black.opacity(0.32).ignoresSafeArea()
                        ProgressView(workspace.isImportingExternalFile ? workspace.externalImportTitle : "Importing Document...")
                            .foregroundStyle(StudioTheme.textPrimary)
                            .padding(24)
                            .studioFloatingSurface(cornerRadius: 16)
                    }
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !workspace.openNoteIDs.isEmpty {
                        Button {
                            workspace.isPresented = true
                        } label: {
                            Label("Open Tabs (\(workspace.openNoteIDs.count))", systemImage: "rectangle.stack")
                        }
                    }

                    Menu {
                        Picker("Thumbnail Size", selection: $bindableSettings.notesThumbnailSize) {
                            ForEach(ThumbnailSize.allCases) { size in
                                Label(size.displayName, systemImage: size.iconName).tag(size)
                            }
                        }
                    } label: {
                        Label("Thumbnail Size", systemImage: settings.notesThumbnailSize.iconName)
                    }

                    Menu {
                        Picker("Sort By", selection: $sortOrder) {
                            ForEach(NoteSortOrder.allCases) { order in
                                Text(order.rawValue).tag(order)
                            }
                        }
                    } label: {
                        Label("Sort", systemImage: "arrow.up.arrow.down")
                    }

                    Menu {
                        Menu {
                            Picker("Page Size", selection: $bindableSettings.defaultPaperSize) {
                                ForEach(PaperSize.allCases) { size in
                                    Text(size.displayName).tag(size)
                                }
                            }
                            Divider()
                            ForEach(PaperTemplate.quickNoteTemplates) { template in
                                Button {
                                    createQuickNote(template: template)
                                } label: {
                                    Label("\(template.quickNoteTitle) Note", systemImage: template.iconName)
                                }
                            }
                        } label: {
                            Label("Quick Note (\(settings.defaultPaperSize.displayName))", systemImage: "note.text.badge.plus")
                        }
                        Button {
                            createWhiteboardNote()
                        } label: {
                            Label("Infinite Whiteboard", systemImage: "rectangle.3.group")
                        }
                        Button {
                            showNewNoteSheet = true
                        } label: {
                            Label("Custom Template Note...", systemImage: "slider.horizontal.3")
                        }
                        Divider()
                        Button {
                            showDocumentImporter = true
                        } label: {
                            Label("Import PDF / Office Doc", systemImage: "doc.badge.plus")
                        }
                        Button {
                            showScannerSheet = true
                        } label: {
                            Label("Scan Document (Camera)", systemImage: "doc.viewfinder")
                        }
                        Button {
                            showPackageImporter = true
                        } label: {
                            Label("Import .notestudio Package", systemImage: "shippingbox")
                        }
                    } label: {
                        Label("New", systemImage: "plus")
                    }
                }
            }
        }
        .fullScreenCover(isPresented: $workspace.isPresented) {
            MultiDocumentWorkspaceView(workspace: workspace) {
                workspace.isPresented = false
            }
            .statusBarHidden(settings.hideStatusBar)
        }
        .sheet(isPresented: $showNewNoteSheet) {
            CustomNewNoteSheet(defaultTemplate: settings.defaultTemplate, defaultTheme: settings.defaultTheme, defaultPaperSize: settings.defaultPaperSize, subject: currentSubject) { created in
                openNote(created)
            }
        }
        .sheet(isPresented: $showSettingsSheet) {
            SettingsView()
        }
        .sheet(isPresented: $showScannerSheet) {
            DocumentScannerSheet { images in
                guard !images.isEmpty else { return }
                do {
                    let note = try PDFService.importScannedImages(
                        images,
                        title: "Scan \(Date().formatted(date: .abbreviated, time: .shortened))",
                        subject: currentSubject,
                        context: modelContext
                    )
                    openNote(note)
                } catch {
                    alertMessage = error.localizedDescription
                }
            }
        }
        .fileImporter(
            isPresented: $showDocumentImporter,
            allowedContentTypes: OfficeImportService.supportedContentTypes,
            allowsMultipleSelection: true
        ) { result in
            handleDocumentImport(result)
        }
        .fileImporter(
            isPresented: $showPackageImporter,
            allowedContentTypes: [UTType(filenameExtension: "notestudio") ?? .zip, .zip],
            allowsMultipleSelection: false
        ) { result in
            handlePackageImport(result)
        }
        .sheet(item: $shareItem) { item in
            ActivityShareSheet(items: [item.url])
        }
        .alert("NoteStudio", isPresented: Binding(get: { alertMessage != nil }, set: { if !$0 { alertMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
        .onOpenURL { url in
            handleIncomingURL(url)
        }
        .onAppear {
            restoreLastWorkspaceSessionIfNeeded()
        }
        .onChange(of: allNotes.count) { _, _ in
            restoreLastWorkspaceSessionIfNeeded()
        }
    }

    // MARK: - Actions

    private func restoreLastWorkspaceSessionIfNeeded() {
        guard !hasAttemptedSessionRestore else { return }
        if workspace.isImportingExternalFile || !workspace.openNoteIDs.isEmpty {
            hasAttemptedSessionRestore = true
            return
        }
        let active = allNotes.filter { !$0.isTrashed }
        guard !active.isEmpty else { return }
        hasAttemptedSessionRestore = true

        let validIDs = Set(active.map(\.id))
        let mostRecentID = active.max(by: { $0.lastOpenedAt < $1.lastOpenedAt })?.id
        DispatchQueue.main.async {
            guard !workspace.isImportingExternalFile, workspace.openNoteIDs.isEmpty else { return }
            workspace.restoreLastSession(validNoteIDs: validIDs, fallbackMostRecentNoteID: mostRecentID)
        }
    }

    private func openNote(_ note: NoteDocument, inSideBySide: Bool = false) {
        guard !note.isTrashed else { return }
        note.lastOpenedAt = Date()
        try? modelContext.save()
        workspace.openNote(note.id, inSecondaryPane: inSideBySide)
    }

    private func createBlankNote() {
        createQuickNote(template: settings.defaultTemplate)
    }

    private func createQuickNote(template: PaperTemplate) {
        let note = NoteDocument(
            title: "\(template.quickNoteTitle) Note \(Date().formatted(date: .abbreviated, time: .shortened))",
            kind: .blank,
            template: template,
            theme: settings.defaultTheme,
            paperSize: settings.defaultPaperSize,
            subject: currentSubject
        )
        modelContext.insert(note)
        try? modelContext.save()
        try? NoteFileStore.shared.ensureNoteDirectories(for: note.id)
        PDFService.refreshThumbnail(for: note)
        openNote(note)
    }

    private func createWhiteboardNote() {
        let note = NoteDocument(
            title: "Whiteboard \(Date().formatted(date: .abbreviated, time: .shortened))",
            kind: .whiteboard,
            template: .dotted,
            theme: settings.defaultTheme,
            paperSize: settings.defaultPaperSize,
            subject: currentSubject
        )
        modelContext.insert(note)
        try? modelContext.save()
        try? NoteFileStore.shared.ensureNoteDirectories(for: note.id)
        PDFService.refreshThumbnail(for: note)
        openNote(note)
    }

    private func duplicateNote(_ note: NoteDocument) {
        let copy = NoteDocument(
            title: "\(note.title) Copy",
            kind: note.kind,
            template: note.template,
            theme: note.theme,
            paperSize: note.paperSize,
            pages: note.pages,
            isFavorite: note.isFavorite,
            cachedPlainText: note.cachedPlainText,
            subject: note.subject
        )
        copy.tags = note.tags
        modelContext.insert(copy)
        do {
            try NoteFileStore.shared.duplicateNoteBundle(from: note.id, to: copy.id)
            try modelContext.save()
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    private func toggleTrash(_ note: NoteDocument) {
        note.isTrashed.toggle()
        note.trashedAt = note.isTrashed ? Date() : nil
        if note.isTrashed, workspace.openNoteIDs.contains(note.id) {
            workspace.closeTab(note.id)
        }
        try? modelContext.save()
    }

    private func deletePermanently(_ note: NoteDocument) {
        if workspace.openNoteIDs.contains(note.id) {
            workspace.closeTab(note.id)
        }
        NoteFileStore.shared.deleteNoteBundle(noteID: note.id)
        modelContext.delete(note)
        try? modelContext.save()
    }

    private func exportFlattenedPDF(_ note: NoteDocument) {
        do {
            let data = try PDFService.exportFlattenedPDF(note: note)
            let safeName = note.title.replacingOccurrences(of: "/", with: "-")
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName).pdf")
            try data.write(to: url, options: .atomic)
            shareItem = ShareURLItem(url: url)
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    private func exportPackage(_ note: NoteDocument) {
        do {
            let url = try NoteFileStore.shared.exportNotePackage(note)
            shareItem = ShareURLItem(url: url)
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    private func handleDocumentImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            alertMessage = error.localizedDescription
        case .success(let urls):
            guard !urls.isEmpty else { return }
            isImporting = true
            Task { @MainActor in
                defer { isImporting = false }
                var importedIDs: [UUID] = []
                for url in urls {
                    do {
                        let note = try await officeImporter.importDocument(
                            from: url,
                            subject: currentSubject,
                            context: modelContext
                        )
                        note.lastOpenedAt = Date()
                        importedIDs.append(note.id)
                    } catch {
                        alertMessage = error.localizedDescription
                    }
                }
                try? modelContext.save()
                if !importedIDs.isEmpty {
                    workspace.openMultipleNotes(importedIDs)
                }
            }
        }
    }

    private func handlePackageImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            alertMessage = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let imported = try NoteFileStore.shared.importNotePackage(from: url, into: currentSubject, context: modelContext)
                PDFService.refreshThumbnail(for: imported)
                openNote(imported)
            } catch {
                alertMessage = error.localizedDescription
            }
        }
    }

    private func handleIncomingURL(_ url: URL) {
        workspace.externalImportTitle = "Opening \(url.lastPathComponent)..."
        workspace.isImportingExternalFile = true
        Task { @MainActor in
            defer { workspace.isImportingExternalFile = false }
            do {
                let note = try await IncomingFileRouter.importIncomingFile(
                    at: url,
                    subject: currentSubject,
                    officeImporter: officeImporter,
                    context: modelContext
                )
                workspace.openNote(note.id, inSecondaryPane: false)
            } catch {
                alertMessage = error.localizedDescription
            }
        }
    }
}

private struct CustomNewNoteSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var title = ""
    @State private var kind: NoteKind = .blank
    @State private var template: PaperTemplate
    @State private var theme: PaperTheme
    @State private var paperSize: PaperSize
    let subject: SubjectFolder?
    let onCreate: (NoteDocument) -> Void

    init(
        defaultTemplate: PaperTemplate,
        defaultTheme: PaperTheme,
        defaultPaperSize: PaperSize,
        subject: SubjectFolder?,
        onCreate: @escaping (NoteDocument) -> Void
    ) {
        _template = State(initialValue: defaultTemplate)
        _theme = State(initialValue: defaultTheme)
        _paperSize = State(initialValue: defaultPaperSize)
        self.subject = subject
        self.onCreate = onCreate
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title)
                Picker("Type", selection: $kind) {
                    Text("Notebook").tag(NoteKind.blank)
                    Text("Infinite Whiteboard").tag(NoteKind.whiteboard)
                }
                Picker("Paper Template", selection: $template) {
                    ForEach(PaperTemplate.allCases) { t in
                        Text(t.displayName).tag(t)
                    }
                }
                Picker("Page Size", selection: $paperSize) {
                    ForEach(PaperSize.allCases) { size in
                        Text(size.displayName).tag(size)
                    }
                }
                Picker("Paper Theme", selection: $theme) {
                    ForEach(PaperTheme.allCases) { th in
                        Text(th.displayName).tag(th)
                    }
                }
            }
            .navigationTitle("New Custom Note")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        let note = NoteDocument(
                            title: clean.isEmpty ? "Untitled Note" : clean,
                            kind: kind,
                            template: template,
                            theme: theme,
                            paperSize: paperSize,
                            subject: subject
                        )
                        modelContext.insert(note)
                        try? modelContext.save()
                        try? NoteFileStore.shared.ensureNoteDirectories(for: note.id)
                        PDFService.refreshThumbnail(for: note)
                        dismiss()
                        onCreate(note)
                    }
                }
            }
        }
    }
}

struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
