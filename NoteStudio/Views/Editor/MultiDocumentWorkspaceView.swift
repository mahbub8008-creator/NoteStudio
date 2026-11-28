import Observation
import PhotosUI
import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum WorkspacePane: String, CaseIterable {
    case primary
    case secondary
}

@Observable
final class WorkspaceState {
    var openNoteIDs: [UUID] = []
    var primaryNoteID: UUID?
    var secondaryNoteID: UUID?
    var focusedPane: WorkspacePane = .primary
    var splitRatio: CGFloat = 0.5
    var isPresented: Bool = false
    var isImportingExternalFile: Bool = false
    var externalImportTitle: String = "Importing Document..."

    private let sessionStore: NoteFileStore?

    init(sessionStore: NoteFileStore? = nil) {
        self.sessionStore = sessionStore
    }

    var activeNoteID: UUID? {
        if focusedPane == .secondary, let secondaryNoteID {
            return secondaryNoteID
        }
        return primaryNoteID
    }

    var isSplitActive: Bool {
        secondaryNoteID != nil
    }

    func openNote(_ id: UUID, inSecondaryPane: Bool = false) {
        if !openNoteIDs.contains(id) {
            openNoteIDs.append(id)
        }
        if inSecondaryPane {
            if primaryNoteID == nil {
                primaryNoteID = id
                focusedPane = .primary
            } else if primaryNoteID == id && openNoteIDs.count > 1 {
                secondaryNoteID = id
                primaryNoteID = openNoteIDs.first { $0 != id }
                focusedPane = .secondary
            } else {
                secondaryNoteID = id
                focusedPane = .secondary
            }
        } else {
            if secondaryNoteID == id {
                focusedPane = .secondary
            } else {
                primaryNoteID = id
                focusedPane = .primary
            }
        }
        isPresented = true
        persistSession()
    }

    func openMultipleNotes(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        for id in ids where !openNoteIDs.contains(id) {
            openNoteIDs.append(id)
        }
        primaryNoteID = ids[0]
        if ids.count >= 2 {
            secondaryNoteID = ids[1]
            focusedPane = .primary
        } else if secondaryNoteID == primaryNoteID {
            secondaryNoteID = nil
            focusedPane = .primary
        }
        isPresented = true
        persistSession()
    }

    func selectTab(_ id: UUID) {
        if !openNoteIDs.contains(id) {
            openNoteIDs.append(id)
        }
        if primaryNoteID == id {
            focusedPane = .primary
        } else if secondaryNoteID == id {
            focusedPane = .secondary
        } else if focusedPane == .secondary && secondaryNoteID != nil {
            secondaryNoteID = id
        } else {
            primaryNoteID = id
            focusedPane = .primary
        }
        persistSession()
    }

    func openInSplit(_ id: UUID) {
        openNote(id, inSecondaryPane: true)
    }

    func closeSplit() {
        secondaryNoteID = nil
        focusedPane = .primary
        persistSession()
    }

    func swapPanes() {
        guard let p = primaryNoteID, let s = secondaryNoteID else { return }
        primaryNoteID = s
        secondaryNoteID = p
        focusedPane = (focusedPane == .primary) ? .secondary : .primary
        persistSession()
    }

    func closeTab(_ id: UUID) {
        openNoteIDs.removeAll { $0 == id }
        if secondaryNoteID == id {
            secondaryNoteID = openNoteIDs.first { $0 != primaryNoteID }
            if secondaryNoteID == nil {
                focusedPane = .primary
            }
        }
        if primaryNoteID == id {
            primaryNoteID = openNoteIDs.first { $0 != secondaryNoteID } ?? openNoteIDs.first
            if primaryNoteID == secondaryNoteID {
                secondaryNoteID = nil
            }
            focusedPane = .primary
        }
        if openNoteIDs.isEmpty {
            primaryNoteID = nil
            secondaryNoteID = nil
            isPresented = false
        }
        persistSession()
    }

    func persistSession(to store: NoteFileStore? = nil) {
        guard let targetStore = store ?? sessionStore else { return }
        let state = WorkspaceSessionState(
            openNoteIDs: openNoteIDs,
            primaryNoteID: primaryNoteID,
            secondaryNoteID: secondaryNoteID,
            focusedPaneRaw: focusedPane.rawValue,
            splitRatio: Double(splitRatio)
        )
        targetStore.saveWorkspaceSession(state)
    }

    @discardableResult
    func restoreLastSession(
        validNoteIDs: Set<UUID>,
        fallbackMostRecentNoteID: UUID? = nil,
        from store: NoteFileStore? = nil
    ) -> Bool {
        let targetStore = store ?? sessionStore ?? .shared
        if let saved = targetStore.loadWorkspaceSession() {
            var seen = Set<UUID>()
            var validOpen: [UUID] = []
            for id in saved.openNoteIDs where validNoteIDs.contains(id) {
                if seen.insert(id).inserted {
                    validOpen.append(id)
                }
            }
            guard !validOpen.isEmpty else {
                openNoteIDs = []
                primaryNoteID = nil
                secondaryNoteID = nil
                isPresented = false
                return false
            }

            openNoteIDs = validOpen
            if let savedPrimary = saved.primaryNoteID, validOpen.contains(savedPrimary) {
                primaryNoteID = savedPrimary
            } else {
                primaryNoteID = validOpen.first
            }

            if let savedSecondary = saved.secondaryNoteID,
               validOpen.contains(savedSecondary),
               savedSecondary != primaryNoteID {
                secondaryNoteID = savedSecondary
            } else {
                secondaryNoteID = nil
            }

            let savedPane = WorkspacePane(rawValue: saved.focusedPaneRaw) ?? .primary
            focusedPane = (savedPane == .secondary && secondaryNoteID != nil) ? .secondary : .primary
            splitRatio = CGFloat(min(0.72, max(0.28, saved.splitRatio)))
            isPresented = true
            persistSession(to: targetStore)
            return true
        }

        if let fallbackID = fallbackMostRecentNoteID, validNoteIDs.contains(fallbackID) {
            openNote(fallbackID, inSecondaryPane: false)
            return true
        }
        return false
    }
}

@Observable
final class PaneBridge {
    var currentPageIndex: Int = 0
    var pageCount: Int = 1
    var documentReloadToken: Int = 0
    var overlaysByPage: [UUID: PageOverlaysPayload] = [:]
    var zoomScale: CGFloat = 1.0
    var bookmarks: [PageBookmark] = []

    var insertTextBoxAction: (() -> Void)?
    var insertStickyNoteAction: (() -> Void)?
    var insertImageAction: ((Data, Bool) -> Void)?
    var insertSymbolStickerAction: ((String, String) -> Void)?
    var insertCustomStickerAction: ((Data) -> Void)?
    var addPageAction: (() -> Void)?
    var exportPDFAction: ((Bool) -> Void)?
    var exportPackageAction: (() -> Void)?
    var refreshBookmarksAction: (() -> Void)?
}

struct MultiDocumentWorkspaceView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettings.self) private var settings

    let workspace: WorkspaceState
    let onDismissToLibrary: () -> Void

    @Query(sort: \NoteDocument.updatedAt, order: .reverse) private var allNotes: [NoteDocument]
    @Query(sort: \SubjectFolder.sortOrder) private var subjects: [SubjectFolder]
    @Query(sort: \NoteDivider.sortOrder) private var dividers: [NoteDivider]

    @State private var session = EditorSessionController()
    @State private var primaryBridge = PaneBridge()
    @State private var secondaryBridge = PaneBridge()

    @State private var showTemplatePopover = false
    @State private var showPageManager = false
    @State private var pageManagerInitialTab: PageNavigatorTab = .pages
    @State private var showAddBookmarkAlert = false
    @State private var newBookmarkTitle = ""
    @State private var showNewSubjectAlert = false
    @State private var newSubjectName = ""
    @State private var showStickerPicker = false
    @State private var showSignaturePad = false
    @State private var showScannerSheet = false
    @State private var showPhotoPicker = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showNotePickerSheet = false
    @State private var pickingForSecondaryPane = false
    @State private var showMultiImporter = false
    @State private var isImporting = false
    @State private var shareItem: ShareURLItem?
    @State private var alertMessage: String?
    @State private var splitDragStartRatio: CGFloat?

    @StateObject private var officeImporter = OfficeImportService()

    private var activeNotes: [NoteDocument] {
        allNotes.filter { !$0.isTrashed }
    }

    private var primaryNote: NoteDocument? {
        guard let id = workspace.primaryNoteID else { return nil }
        return activeNotes.first { $0.id == id }
    }

    private var secondaryNote: NoteDocument? {
        guard let id = workspace.secondaryNoteID else { return nil }
        return activeNotes.first { $0.id == id }
    }

    private var focusedNote: NoteDocument? {
        if workspace.focusedPane == .secondary, let secondaryNote {
            return secondaryNote
        }
        return primaryNote
    }

    private var focusedBridge: PaneBridge {
        (workspace.focusedPane == .secondary && secondaryNote != nil) ? secondaryBridge : primaryBridge
    }

    var body: some View {
        VStack(spacing: 0) {
            tabBarView
            topActionBar
            Divider()
            ZStack {
                workspaceContent
                FloatingToolbarContainer(session: session) { snapped in
                    if !snapped {
                        alertMessage = "Draw a highlight stroke or a line, circle, triangle, or rectangle first, then tap Snap Shape (or hold Apple Pencil briefly at the end of a stroke)."
                    }
                }
            }
            .coordinateSpace(name: "floatingWorkspace")
        }
        .background(Color(.systemGroupedBackground))
        .overlay {
            if isImporting || workspace.isImportingExternalFile {
                ZStack {
                    Color.black.opacity(0.25).ignoresSafeArea()
                    ProgressView(workspace.isImportingExternalFile ? workspace.externalImportTitle : "Importing PDFs...")
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotoItem, matching: .images)
        .onChange(of: selectedPhotoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    await MainActor.run {
                        focusedBridge.insertImageAction?(data, false)
                        selectedPhotoItem = nil
                    }
                }
            }
        }
        .sheet(isPresented: $showPageManager) {
            if let note = focusedNote {
                let bridge = focusedBridge
                PageManagerSheet(
                    note: note,
                    currentPageIndex: Binding(
                        get: { bridge.currentPageIndex },
                        set: { bridge.currentPageIndex = $0 }
                    ),
                    initialTab: pageManagerInitialTab,
                    onPagesMutated: {
                        bridge.documentReloadToken += 1
                        bridge.pageCount = note.pages.count
                        bridge.refreshBookmarksAction?()
                    },
                    onBookmarksChanged: {
                        bridge.refreshBookmarksAction?()
                    }
                )
            }
        }
        .alert("Add Bookmark", isPresented: $showAddBookmarkAlert) {
            TextField("Bookmark Title", text: $newBookmarkTitle)
            Button("Save") {
                saveNamedBookmarkForCurrentPage()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Save a bookmark for Page \(focusedBridge.currentPageIndex + 1).")
        }
        .sheet(isPresented: $showStickerPicker) {
            StickerPickerSheet { symbol, tintHex in
                focusedBridge.insertSymbolStickerAction?(symbol, tintHex)
            } onSelectCustomImageData: { data in
                focusedBridge.insertCustomStickerAction?(data)
            }
        }
        .sheet(isPresented: $showSignaturePad) {
            SignaturePadSheet { sigData in
                focusedBridge.insertImageAction?(sigData, true)
            }
        }
        .sheet(isPresented: $showScannerSheet) {
            DocumentScannerSheet { images in
                for img in images {
                    if let data = img.jpegData(compressionQuality: 0.85) {
                        focusedBridge.insertImageAction?(data, false)
                    }
                }
            }
        }
        .sheet(isPresented: $showNotePickerSheet) {
            WorkspaceDocumentPickerSheet(
                notes: activeNotes,
                title: pickingForSecondaryPane ? "Open Side-by-Side" : "Open Document in Tab"
            ) { selected in
                workspace.openNote(selected.id, inSecondaryPane: pickingForSecondaryPane)
            }
        }
        .fileImporter(
            isPresented: $showMultiImporter,
            allowedContentTypes: OfficeImportService.supportedContentTypes,
            allowsMultipleSelection: true
        ) { result in
            handleMultiImport(result)
        }
        .sheet(item: $shareItem) { item in
            ActivityShareSheet(items: [item.url])
        }
        .alert("NoteStudio", isPresented: Binding(get: { alertMessage != nil }, set: { if !$0 { alertMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
        .alert("New Subject", isPresented: $showNewSubjectAlert) {
            TextField("Subject Name", text: $newSubjectName)
            Button("Create & Save") {
                createSubjectAndAssignFocusedNote()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Create a subject and save the current note into it.")
        }
        .onAppear {
            sanitizeOpenTabs()
        }
    }

    // MARK: - Tab Bar

    @ViewBuilder
    private var tabBarView: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(workspace.openNoteIDs, id: \.self) { id in
                        if let note = activeNotes.first(where: { $0.id == id }) {
                            tabChip(for: note)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
        }
        .background(Color(.secondarySystemBackground))
        .overlay(alignment: .bottom) { Divider() }
    }

    @ViewBuilder
    private func tabChip(for note: NoteDocument) -> some View {
        let isPrimary = workspace.primaryNoteID == note.id
        let isSecondary = workspace.secondaryNoteID == note.id
        let isFocused = workspace.activeNoteID == note.id

        HStack(spacing: 6) {
            Image(systemName: note.kind.iconName)
                .font(.caption)
                .foregroundStyle(isFocused ? Color.accentColor : .secondary)

            if workspace.isSplitActive && (isPrimary || isSecondary) {
                Text(isPrimary ? "L" : "R")
                    .font(.caption2.bold())
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(isFocused ? Color.accentColor : Color.secondary.opacity(0.35), in: Capsule())
                    .foregroundStyle(.white)
            }

            Text(note.title)
                .font(.caption.weight(isFocused ? .semibold : .regular))
                .lineLimit(1)
                .frame(maxWidth: 160)

            Button {
                PDFService.refreshThumbnailAsync(for: note)
                try? modelContext.save()
                workspace.closeTab(note.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(3)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 9)
                .fill(isFocused ? Color(.systemBackground) : Color(.tertiarySystemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .stroke(isFocused ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.08), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            workspace.selectTab(note.id)
        }
        .contextMenu {
            Button {
                workspace.openNote(note.id, inSecondaryPane: false)
            } label: {
                Label("Open in Left Pane", systemImage: "rectangle.lefthalf.filled")
            }
            Button {
                workspace.openInSplit(note.id)
            } label: {
                Label("Open in Right Split", systemImage: "rectangle.righthalf.filled")
            }
            Divider()
            Button(role: .destructive) {
                workspace.closeTab(note.id)
            } label: {
                Label("Close Tab", systemImage: "xmark")
            }
        }
    }

    // MARK: - Top Action Bar

    @ViewBuilder
    private var topActionBar: some View {
        HStack(spacing: 12) {
            Button {
                for id in workspace.openNoteIDs {
                    if let n = activeNotes.first(where: { $0.id == id }) {
                        PDFService.refreshThumbnailAsync(for: n)
                    }
                }
                try? modelContext.save()
                onDismissToLibrary()
            } label: {
                Label("Library", systemImage: "chevron.left")
                    .font(.subheadline.weight(.semibold))
            }

            if let note = focusedNote {
                TextField(
                    "Note Title",
                    text: Binding(
                        get: { note.title },
                        set: {
                            note.title = $0
                            note.updatedAt = Date()
                        }
                    )
                )
                .font(.headline)
                .textFieldStyle(.plain)
                .frame(minWidth: 120, maxWidth: 240)

                subjectPickerMenu(for: note)
            }

            Spacer()

            insertMenu

            if let note = focusedNote, note.kind != .pdf {
                Button {
                    showTemplatePopover = true
                } label: {
                    Image(systemName: "doc.plaintext")
                }
                .popover(isPresented: $showTemplatePopover) {
                    templatePopover(for: note)
                }
            }

            if let note = focusedNote, note.kind != .whiteboard {
                let activePageID: UUID? = note.pages.indices.contains(focusedBridge.currentPageIndex)
                    ? note.pages[focusedBridge.currentPageIndex].id
                    : nil
                let activeBookmark = activePageID.flatMap { pid in
                    focusedBridge.bookmarks.first { $0.pageID == pid }
                }

                Button {
                    toggleBookmarkForCurrentPage()
                } label: {
                    Image(systemName: activeBookmark != nil ? "bookmark.fill" : "bookmark")
                        .foregroundStyle(activeBookmark.map { Color(hex: $0.colorHex) } ?? .primary)
                }
                .accessibilityLabel(activeBookmark != nil ? "Remove Bookmark" : "Bookmark Page")
                .contextMenu {
                    Button {
                        newBookmarkTitle = activeBookmark?.title ?? "Page \(focusedBridge.currentPageIndex + 1)"
                        showAddBookmarkAlert = true
                    } label: {
                        Label(
                            activeBookmark != nil ? "Rename Bookmark..." : "Add Named Bookmark...",
                            systemImage: "bookmark.badge.plus"
                        )
                    }
                    Button {
                        pageManagerInitialTab = .bookmarks
                        showPageManager = true
                    } label: {
                        Label("Show All Bookmarks", systemImage: "bookmark")
                    }
                    if note.kind == .pdf {
                        Button {
                            pageManagerInitialTab = .outline
                            showPageManager = true
                        } label: {
                            Label("Show PDF Outline", systemImage: "list.bullet.indent")
                        }
                    }
                }

                if note.kind == .pdf {
                    Button {
                        pageManagerInitialTab = .outline
                        showPageManager = true
                    } label: {
                        Image(systemName: "list.bullet.indent")
                    }
                    .accessibilityLabel("PDF Outline")
                }

                Button {
                    pageManagerInitialTab = .pages
                    showPageManager = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "square.grid.2x2")
                        Text("\(focusedBridge.currentPageIndex + 1)/\(note.pages.count)")
                            .font(.caption.monospacedDigit())
                    }
                }
                .accessibilityLabel("Pages and Navigator")
            }

            if workspace.isSplitActive {
                Button {
                    workspace.swapPanes()
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                }
            }

            exportMenu
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(.systemBackground))
    }

    @ViewBuilder
    private func subjectPickerMenu(for note: NoteDocument) -> some View {
        let ungrouped = subjects.filter { $0.divider == nil }
        Menu {
            if !ungrouped.isEmpty {
                ForEach(ungrouped) { subject in
                    Button {
                        assignSubject(subject, to: note)
                    } label: {
                        Label(
                            subject.name,
                            systemImage: note.subject?.id == subject.id ? "checkmark" : subject.iconName
                        )
                    }
                }
            }

            ForEach(dividers) { divider in
                let grouped = divider.subjects.sorted { $0.sortOrder < $1.sortOrder }
                if !grouped.isEmpty {
                    Section(divider.name) {
                        ForEach(grouped) { subject in
                            Button {
                                assignSubject(subject, to: note)
                            } label: {
                                Label(
                                    subject.name,
                                    systemImage: note.subject?.id == subject.id ? "checkmark" : subject.iconName
                                )
                            }
                        }
                    }
                }
            }

            Divider()

            Button {
                assignSubject(nil, to: note)
            } label: {
                Label("Unfiled (No Subject)", systemImage: note.subject == nil ? "checkmark" : "doc")
            }

            Button {
                newSubjectName = ""
                showNewSubjectAlert = true
            } label: {
                Label("New Subject...", systemImage: "folder.badge.plus")
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: note.subject?.iconName ?? "folder.badge.plus")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(note.subject.map { Color(hex: $0.colorHex) } ?? .secondary)
                Text(note.subject?.name ?? "Save to Subject")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                note.subject.map { Color(hex: $0.colorHex).opacity(0.13) } ?? Color(.secondarySystemBackground),
                in: Capsule()
            )
            .overlay(
                Capsule().stroke(
                    note.subject.map { Color(hex: $0.colorHex).opacity(0.35) } ?? Color.primary.opacity(0.10),
                    lineWidth: 0.8
                )
            )
        }
        .accessibilityLabel("Save note to subject")
    }

    private var insertMenu: some View {
        Menu {
            Button {
                focusedBridge.insertTextBoxAction?()
            } label: {
                Label("Text Box / Checklist", systemImage: "textbox")
            }
            Button {
                focusedBridge.insertStickyNoteAction?()
            } label: {
                Label("Sticky Note", systemImage: "note.text")
            }
            Button {
                showPhotoPicker = true
            } label: {
                Label("Photo from Library", systemImage: "photo")
            }
            Button {
                showScannerSheet = true
            } label: {
                Label("Scan Document", systemImage: "doc.viewfinder")
            }
            Button {
                showStickerPicker = true
            } label: {
                Label("Sticker", systemImage: "face.smiling")
            }
            Button {
                showSignaturePad = true
            } label: {
                Label("Signature", systemImage: "signature")
            }
        } label: {
            Label("Insert", systemImage: "plus.circle")
        }
    }

    private var exportMenu: some View {
        Menu {
            Button {
                focusedBridge.exportPDFAction?(false)
            } label: {
                Label("Export Flattened PDF", systemImage: "doc.richtext")
            }
            Button {
                focusedBridge.exportPDFAction?(true)
            } label: {
                Label("Export PDF (Reveal All Tape)", systemImage: "eye")
            }
            Button {
                focusedBridge.exportPackageAction?()
            } label: {
                Label("Export .notestudio Package", systemImage: "shippingbox")
            }
        } label: {
            Image(systemName: "square.and.arrow.up")
        }
    }

    private func templatePopover(for note: NoteDocument) -> some View {
        Form {
            Section("Paper Template") {
                Picker(
                    "Template",
                    selection: Binding(
                        get: { note.template },
                        set: {
                            note.template = $0
                            note.updatedAt = Date()
                            try? modelContext.save()
                        }
                    )
                ) {
                    ForEach(PaperTemplate.allCases) { t in
                        Label(t.displayName, systemImage: t.iconName).tag(t)
                    }
                }
                .pickerStyle(.inline)
            }

            Section("Paper Theme") {
                Picker(
                    "Theme",
                    selection: Binding(
                        get: { note.theme },
                        set: {
                            note.theme = $0
                            note.updatedAt = Date()
                            try? modelContext.save()
                        }
                    )
                ) {
                    ForEach(PaperTheme.allCases) { th in
                        Text(th.displayName).tag(th)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
        .frame(width: 320, height: 450)
    }

    // MARK: - Main Workspace Content (Single or Side-by-Side Split)

    @ViewBuilder
    private var workspaceContent: some View {
        if let primary = primaryNote, let secondary = secondaryNote {
            GeometryReader { geo in
                let totalW = max(320, geo.size.width)
                let dividerW: CGFloat = 10
                let leftW = max(180, (totalW - dividerW) * workspace.splitRatio)
                let rightW = max(180, totalW - dividerW - leftW)

                HStack(spacing: 0) {
                    splitPaneContainer(
                        note: primary,
                        pane: .primary,
                        bridge: primaryBridge,
                        isFocused: workspace.focusedPane == .primary
                    )
                    .frame(width: leftW)

                    splitDividerHandle(totalWidth: totalW)

                    splitPaneContainer(
                        note: secondary,
                        pane: .secondary,
                        bridge: secondaryBridge,
                        isFocused: workspace.focusedPane == .secondary
                    )
                    .frame(width: rightW)
                }
            }
        } else if let primary = primaryNote {
            DocumentPaneView(
                note: primary,
                session: session,
                bridge: primaryBridge,
                onFocused: { workspace.focusedPane = .primary },
                onShareURL: { shareItem = ShareURLItem(url: $0) },
                onError: { alertMessage = $0 }
            )
            .id("primary-\(primary.id.uuidString)")
        } else {
            ContentUnavailableView(
                "No Open Document",
                systemImage: "doc.richtext",
                description: Text("Open a PDF or note from the tab bar, or return to the library.")
            )
        }
    }

    @ViewBuilder
    private func splitPaneContainer(
        note: NoteDocument,
        pane: WorkspacePane,
        bridge: PaneBridge,
        isFocused: Bool
    ) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Circle()
                    .fill(isFocused ? Color.accentColor : Color.secondary.opacity(0.3))
                    .frame(width: 8, height: 8)
                Image(systemName: note.kind.iconName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(note.title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text("(\(bridge.currentPageIndex + 1)/\(note.pages.count))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()

                Menu {
                    ForEach(activeNotes) { candidate in
                        Button {
                            workspace.openNote(candidate.id, inSecondaryPane: pane == .secondary)
                        } label: {
                            Label(candidate.title, systemImage: candidate.kind.iconName)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.caption)
                }

                if pane == .secondary {
                    Button {
                        workspace.closeSplit()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(isFocused ? Color.accentColor.opacity(0.08) : Color(.secondarySystemBackground))
            .contentShape(Rectangle())
            .onTapGesture {
                workspace.focusedPane = pane
            }

            DocumentPaneView(
                note: note,
                session: session,
                bridge: bridge,
                onFocused: { workspace.focusedPane = pane },
                onShareURL: { shareItem = ShareURLItem(url: $0) },
                onError: { alertMessage = $0 }
            )
            .id("\(pane.rawValue)-\(note.id.uuidString)")
        }
        .overlay(
            Rectangle()
                .stroke(isFocused ? Color.accentColor.opacity(0.35) : Color.clear, lineWidth: 2)
        )
    }

    private func splitDividerHandle(totalWidth: CGFloat) -> some View {
        ZStack {
            Rectangle()
                .fill(Color(.separator))
                .frame(width: 1)
            Capsule()
                .fill(Color.secondary.opacity(0.45))
                .frame(width: 4, height: 42)
        }
        .frame(width: 10)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { value in
                    if splitDragStartRatio == nil {
                        splitDragStartRatio = workspace.splitRatio
                    }
                    let base = splitDragStartRatio ?? workspace.splitRatio
                    let delta = value.translation.width / max(320, totalWidth)
                    workspace.splitRatio = min(0.72, max(0.28, base + delta))
                }
                .onEnded { _ in
                    splitDragStartRatio = nil
                    workspace.persistSession()
                }
        )
    }

    // MARK: - Helpers

    private func toggleSplitView() {
        if workspace.isSplitActive {
            workspace.closeSplit()
        } else if let otherID = workspace.openNoteIDs.first(where: { $0 != workspace.primaryNoteID }) {
            workspace.openInSplit(otherID)
        } else {
            pickingForSecondaryPane = true
            showNotePickerSheet = true
        }
    }

    private func sanitizeOpenTabs() {
        let validIDs = Set(activeNotes.map(\.id))
        let countBefore = workspace.openNoteIDs.count
        let primaryBefore = workspace.primaryNoteID
        let secondaryBefore = workspace.secondaryNoteID
        workspace.openNoteIDs.removeAll { !validIDs.contains($0) }
        if let p = workspace.primaryNoteID, !validIDs.contains(p) {
            workspace.primaryNoteID = workspace.openNoteIDs.first
        }
        if let s = workspace.secondaryNoteID, !validIDs.contains(s) {
            workspace.secondaryNoteID = nil
        }
        if workspace.openNoteIDs.count != countBefore
            || workspace.primaryNoteID != primaryBefore
            || workspace.secondaryNoteID != secondaryBefore {
            workspace.persistSession()
        }
    }

    private func createAndOpenNote(kind: NoteKind) {
        let note = NoteDocument(
            title: kind == .whiteboard
                ? "Whiteboard \(Date().formatted(date: .abbreviated, time: .shortened))"
                : "Note \(Date().formatted(date: .abbreviated, time: .shortened))",
            kind: kind,
            template: kind == .whiteboard ? .dotted : settings.defaultTemplate,
            theme: settings.defaultTheme
        )
        modelContext.insert(note)
        try? modelContext.save()
        try? NoteFileStore.shared.ensureNoteDirectories(for: note.id)
        PDFService.refreshThumbnail(for: note)
        workspace.openNote(note.id, inSecondaryPane: false)
    }

    private func assignSubject(_ subject: SubjectFolder?, to note: NoteDocument) {
        note.subject = subject
        note.updatedAt = Date()
        try? modelContext.save()
    }

    private func createSubjectAndAssignFocusedNote() {
        let clean = newSubjectName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let palette = ["#3B6EF6", "#10B981", "#F59E0B", "#EF4444", "#8B5CF6", "#EC4899", "#06B6D4"]
        let created = SubjectFolder(
            name: clean,
            colorHex: palette[subjects.count % palette.count],
            iconName: "folder.fill",
            sortOrder: subjects.count
        )
        modelContext.insert(created)
        if let note = focusedNote {
            note.subject = created
            note.updatedAt = Date()
        }
        try? modelContext.save()
    }

    private func toggleBookmarkForCurrentPage() {
        guard let note = focusedNote,
              note.pages.indices.contains(focusedBridge.currentPageIndex) else { return }
        let pageID = note.pages[focusedBridge.currentPageIndex].id
        do {
            let updated = try NoteFileStore.shared.toggleBookmark(
                noteID: note.id,
                pageID: pageID,
                defaultTitle: "Page \(focusedBridge.currentPageIndex + 1)"
            )
            focusedBridge.bookmarks = updated
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    private func saveNamedBookmarkForCurrentPage() {
        guard let note = focusedNote,
              note.pages.indices.contains(focusedBridge.currentPageIndex) else { return }
        let pageID = note.pages[focusedBridge.currentPageIndex].id
        let cleanTitle = newBookmarkTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = cleanTitle.isEmpty ? "Page \(focusedBridge.currentPageIndex + 1)" : cleanTitle
        var bookmark = focusedBridge.bookmarks.first { $0.pageID == pageID }
            ?? PageBookmark(pageID: pageID, title: title)
        bookmark.title = title
        do {
            focusedBridge.bookmarks = try NoteFileStore.shared.upsertBookmark(bookmark, noteID: note.id)
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    private func handleMultiImport(_ result: Result<[URL], Error>) {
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
                        let doc = try await officeImporter.importDocument(from: url, subject: nil, context: modelContext)
                        importedIDs.append(doc.id)
                    } catch {
                        alertMessage = error.localizedDescription
                    }
                }
                if !importedIDs.isEmpty {
                    workspace.openMultipleNotes(importedIDs)
                }
            }
        }
    }
}

// MARK: - Single Pane Document Renderer

struct DocumentPaneView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettings.self) private var settings

    let note: NoteDocument
    let session: EditorSessionController
    let bridge: PaneBridge
    let onFocused: () -> Void
    let onShareURL: (URL) -> Void
    let onError: (String) -> Void

    @State private var currentPageIndex: Int
    @State private var zoomScale: CGFloat = 1.0
    @State private var overlaysByPage: [UUID: PageOverlaysPayload] = [:]
    @State private var documentReloadToken: Int = 0

    init(
        note: NoteDocument,
        session: EditorSessionController,
        bridge: PaneBridge,
        onFocused: @escaping () -> Void,
        onShareURL: @escaping (URL) -> Void,
        onError: @escaping (String) -> Void
    ) {
        self.note = note
        self.session = session
        self.bridge = bridge
        self.onFocused = onFocused
        self.onShareURL = onShareURL
        self.onError = onError
        self._currentPageIndex = State(initialValue: NoteFileStore.shared.loadLastPageIndex(for: note))
    }

    private var activePageID: UUID {
        if note.pages.indices.contains(currentPageIndex) {
            return note.pages[currentPageIndex].id
        }
        return note.pages.first?.id ?? note.id
    }

    var body: some View {
        VStack(spacing: 0) {
            if session.toolMode != .draw {
                modeHelperBanner
            }

            Group {
                switch note.kind {
                case .blank:
                    BlankNotePagesView(
                        note: note,
                        session: session,
                        toolMode: session.toolMode,
                        tapeColorHex: session.tapeColorHex,
                        tapePattern: session.tapePattern,
                        overlaysByPage: $overlaysByPage,
                        currentPageIndex: $currentPageIndex,
                        zoomScale: $zoomScale,
                        onPersistPageOverlays: persistOverlays(for:),
                        onAddPage: addPageAtEnd,
                        onPaneFocused: onFocused
                    )
                case .whiteboard:
                    WhiteboardCanvasView(
                        note: note,
                        session: session,
                        toolMode: session.toolMode,
                        tapeColorHex: session.tapeColorHex,
                        tapePattern: session.tapePattern,
                        overlaysByPage: $overlaysByPage,
                        onPersistPageOverlays: persistOverlays(for:),
                        onPaneFocused: onFocused
                    )
                case .pdf:
                    PDFAnnotatedCanvasView(
                        note: note,
                        session: session,
                        toolMode: session.toolMode,
                        tapeColorHex: session.tapeColorHex,
                        tapePattern: session.tapePattern,
                        overlaysByPage: $overlaysByPage,
                        currentPageIndex: $currentPageIndex,
                        documentReloadToken: documentReloadToken,
                        onPersistPageOverlays: persistOverlays(for:),
                        onPaneFocused: onFocused
                    )
                }
            }
        }
        .onAppear {
            wireBridge()
        }
        .onChange(of: currentPageIndex) { _, newValue in
            bridge.currentPageIndex = newValue
            persistLastOpenedPage(newValue)
        }
        .onChange(of: bridge.currentPageIndex) { _, newValue in
            if currentPageIndex != newValue {
                currentPageIndex = newValue
            }
        }
        .onChange(of: bridge.documentReloadToken) { _, newValue in
            if documentReloadToken != newValue {
                documentReloadToken = newValue
            }
        }
        .onDisappear {
            persistLastOpenedPage(currentPageIndex)
        }
    }

    private func persistLastOpenedPage(_ pageIndex: Int) {
        let pages = note.pages
        guard !pages.isEmpty else { return }
        let clamped = max(0, min(pageIndex, pages.count - 1))
        NoteFileStore.shared.saveLastPageIndex(clamped, pageID: pages[clamped].id, for: note.id)
    }

    private var modeHelperBanner: some View {
        HStack(spacing: 8) {
            switch session.toolMode {
            case .text:
                Label("Tap page to place text box", systemImage: "textbox")
            case .tape:
                Label("Drag to cover with study tape • Tap tape to reveal", systemImage: "rectangle.fill")
            case .formAndSelect:
                Label("Form / Study Mode: fill PDF fields or tap study tape", systemImage: "hand.point.up.left")
            case .draw:
                EmptyView()
            }
            Spacer()
            Button("Draw") {
                session.selectCanvasTool(session.previousNonEraserTool)
            }
            .font(.caption.bold())
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Color(.tertiarySystemBackground))
    }

    private func wireBridge() {
        bridge.currentPageIndex = currentPageIndex
        bridge.pageCount = note.pages.count
        bridge.bookmarks = NoteFileStore.shared.loadBookmarks(for: note.id)
        bridge.insertTextBoxAction = { insertTextBoxCentered() }
        bridge.insertStickyNoteAction = { insertStickyNote() }
        bridge.insertImageAction = { data, isSig in insertImage(data: data, isSignature: isSig) }
        bridge.insertSymbolStickerAction = { sym, hex in insertSymbolSticker(symbol: sym, tintHex: hex) }
        bridge.insertCustomStickerAction = { data in insertCustomSticker(data: data) }
        bridge.addPageAction = { addPageAtEnd() }
        bridge.exportPDFAction = { reveal in exportFlattenedPDF(revealTape: reveal) }
        bridge.exportPackageAction = { exportNotePackage() }
        bridge.refreshBookmarksAction = { [weak bridge] in
            bridge?.bookmarks = NoteFileStore.shared.loadBookmarks(for: note.id)
        }
    }

    private func loadPayloadForActivePage() -> PageOverlaysPayload {
        if let cached = overlaysByPage[activePageID] {
            return cached
        }
        return NoteFileStore.shared.loadOverlays(noteID: note.id, pageID: activePageID)
    }

    private func persistOverlays(for pageID: UUID) {
        guard let payload = overlaysByPage[pageID] else { return }
        try? NoteFileStore.shared.saveOverlays(payload, noteID: note.id, pageID: pageID)
        note.updatedAt = Date()
    }

    private func insertTextBoxCentered() {
        var payload = loadPayloadForActivePage()
        payload.textBoxes.append(
            TextBoxOverlay(
                frame: CodableRect(x: 120, y: 160, width: 260, height: 110),
                text: "Type here...",
                colorHex: note.theme.preferredTextHex
            )
        )
        overlaysByPage[activePageID] = payload
        persistOverlays(for: activePageID)
        session.selectMode(.text)
    }

    private func insertStickyNote() {
        var payload = loadPayloadForActivePage()
        payload.stickyNotes.append(
            StickyNoteOverlay(
                frame: CodableRect(x: 160, y: 180, width: 200, height: 170),
                title: "Sticky Note",
                body: ""
            )
        )
        overlaysByPage[activePageID] = payload
        persistOverlays(for: activePageID)
        session.selectMode(.formAndSelect)
    }

    private func insertImage(data: Data, isSignature: Bool) {
        guard let fileName = try? NoteFileStore.shared.saveImageData(data, noteID: note.id, preferredExtension: isSignature ? "png" : "jpg") else {
            return
        }
        var payload = loadPayloadForActivePage()
        let rect = isSignature
            ? CodableRect(x: 140, y: 260, width: 200, height: 84)
            : CodableRect(x: 100, y: 140, width: 260, height: 200)
        payload.images.append(ImageOverlay(frame: rect, mediaFileName: fileName, isSignature: isSignature))
        overlaysByPage[activePageID] = payload
        persistOverlays(for: activePageID)
        session.selectMode(.formAndSelect)
    }

    private func insertSymbolSticker(symbol: String, tintHex: String) {
        var payload = loadPayloadForActivePage()
        payload.stickers.append(
            StickerOverlay(
                frame: CodableRect(x: 180, y: 200, width: 72, height: 72),
                symbolOrEmoji: symbol,
                tintHex: tintHex
            )
        )
        overlaysByPage[activePageID] = payload
        persistOverlays(for: activePageID)
        session.selectMode(.formAndSelect)
    }

    private func insertCustomSticker(data: Data) {
        guard let fileName = try? NoteFileStore.shared.saveImageData(data, noteID: note.id, preferredExtension: "png") else {
            return
        }
        var payload = loadPayloadForActivePage()
        payload.stickers.append(
            StickerOverlay(
                frame: CodableRect(x: 180, y: 200, width: 96, height: 96),
                customStickerFileName: fileName
            )
        )
        overlaysByPage[activePageID] = payload
        persistOverlays(for: activePageID)
        session.selectMode(.formAndSelect)
    }

    private func addPageAtEnd() {
        do {
            _ = try PDFService.insertBlankPage(into: note, afterIndex: note.pages.count - 1)
            try modelContext.save()
            currentPageIndex = note.pages.count - 1
            bridge.pageCount = note.pages.count
        } catch {
            onError(error.localizedDescription)
        }
    }

    private func exportFlattenedPDF(revealTape: Bool) {
        do {
            let data = try PDFService.exportFlattenedPDF(note: note, revealAllTape: revealTape)
            let safeName = note.title.replacingOccurrences(of: "/", with: "-")
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName).pdf")
            try data.write(to: url, options: .atomic)
            onShareURL(url)
        } catch {
            onError(error.localizedDescription)
        }
    }

    private func exportNotePackage() {
        do {
            let url = try NoteFileStore.shared.exportNotePackage(note)
            onShareURL(url)
        } catch {
            onError(error.localizedDescription)
        }
    }
}

private struct WorkspaceDocumentPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let notes: [NoteDocument]
    let title: String
    let onSelect: (NoteDocument) -> Void

    @State private var query = ""

    private var filtered: [NoteDocument] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return notes }
        return notes.filter { $0.title.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            List(filtered) { note in
                Button {
                    onSelect(note)
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: note.kind.iconName)
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(note.title).foregroundStyle(.primary)
                            Text("\(note.kind.displayName) • \(note.pages.count) page(s)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }
            }
            .searchable(text: $query, prompt: "Search PDFs & notes")
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}
