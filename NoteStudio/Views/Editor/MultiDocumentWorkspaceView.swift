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

    var pdfSearchQuery: String = ""
    var pdfSearchMatches: [PDFSearchMatch] = []
    var activePDFSearchIndex: Int? = nil
    var isSearchingPDF: Bool = false
    var pdfSearchResultCapped: Bool = false
    @ObservationIgnored weak var pdfSearchOwner: AnyObject?

    var insertTextBoxAction: (() -> Void)?
    var insertStickyNoteAction: (() -> Void)?
    var pasteStickyNoteAction: (() -> Void)?
    var attachToStickyNoteAction: ((UUID, UUID, StickyAttachmentPayload) -> Void)?
    var insertImageAction: ((Data, Bool) -> Void)?
    var insertSymbolStickerAction: ((String, String) -> Void)?
    var insertCustomStickerAction: ((Data) -> Void)?
    var insertLinkAction: ((PageLinkAnchor) -> Void)?
    var deleteLinkAction: ((UUID, UUID) -> Void)?
    var addPageAction: (() -> Void)?
    var exportPDFAction: ((Bool) -> Void)?
    var exportPackageAction: (() -> Void)?
    var refreshBookmarksAction: (() -> Void)?
    var runPDFSearchAction: ((String) -> Void)?
    var stepPDFSearchAction: ((Int) -> Void)?
    var selectPDFSearchMatchAction: ((Int) -> Void)?
    var clearPDFSearchAction: (() -> Void)?
}

struct MultiDocumentWorkspaceView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(AppSettings.self) private var settings

    let workspace: WorkspaceState
    let onDismissToLibrary: () -> Void

    @Query(sort: \NoteDocument.updatedAt, order: .reverse) private var allNotes: [NoteDocument]

    @State private var session = EditorSessionController()
    @State private var primaryBridge = PaneBridge()
    @State private var secondaryBridge = PaneBridge()

    @State private var showPageManager = false
    @State private var showPDFSearch = false
    @State private var showLinksPanel = false
    @State private var linkController = LinkController.shared
    @State private var linkRequest: LinkRequest?
    @State private var stickyMediaController = StickyMediaController.shared
    @State private var activeStickyMediaRequest: StickyMediaRequest?
    @State private var showStickyPhotoPicker = false
    @State private var selectedStickyPhotoItem: PhotosPickerItem?
    @State private var showStickyScanner = false
    @State private var showStickyFileImporter = false
    @State private var shareItem: ShareURLItem?
    @State private var alertMessage: String?
    @State private var splitDragStartRatio: CGFloat?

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
        let topRowInset: CGFloat = workspace.isSplitActive ? 34 : 6
        VStack(spacing: 0) {
            tabBarView
            ZStack {
                workspaceContent
                    .overlay(alignment: .topLeading) {
                        leftFloatingPanel
                            .padding(.leading, 12)
                            .padding(.top, topRowInset)
                    }
                    .overlay(alignment: .topTrailing) {
                        if focusedNote != nil {
                            rightFloatingPanel
                                .padding(.trailing, 12)
                                .padding(.top, topRowInset)
                        }
                    }

                FloatingToolbarContainer(
                    session: session,
                    topInset: topRowInset,
                    topHorizontalClearance: (focusedNote?.kind == .pdf) ? 284 : 208,
                    onInsertStickyNote: { focusedBridge.insertStickyNoteAction?() },
                    onPasteStickyNote: { focusedBridge.pasteStickyNoteAction?() }
                ) { snapped in
                    if !snapped {
                        alertMessage = "Draw a highlight stroke or a line, circle, triangle, or rectangle first, then tap Snap Shape (or hold Apple Pencil briefly at the end of a stroke)."
                    }
                }
            }
            .overlay(alignment: .topTrailing) {
                if showPDFSearch, let note = focusedNote, note.kind == .pdf {
                    PDFSearchPanel(
                        bridge: focusedBridge,
                        onClose: { closePDFSearch() }
                    )
                    .id("pdf-search-\(note.id.uuidString)-\(workspace.focusedPane.rawValue)")
                    .frame(maxWidth: 340)
                    .padding(.horizontal, 12)
                    .padding(.top, topRowInset + 50)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .coordinateSpace(name: "floatingWorkspace")
            .sheet(item: $linkRequest, onDismiss: finishLinkRequest) { request in
                LinkPickerSheet(
                    notes: linkController.notes,
                    sourceNoteID: request.noteID,
                    sourcePageID: request.pageID,
                    onPick: { targetNoteID, targetPageID in
                        makeLink(request, targetNoteID: targetNoteID, targetPageID: targetPageID)
                    },
                    onCancel: {
                        linkController.clearPending()
                        linkRequest = nil
                    }
                )
            }
        }
        .statusBarHidden(settings.hideStatusBar)
        .background(StudioTheme.canvas)
        .overlay {
            if workspace.isImportingExternalFile {
                ZStack {
                    Color.black.opacity(0.32).ignoresSafeArea()
                    ProgressView(workspace.externalImportTitle)
                        .foregroundStyle(StudioTheme.textPrimary)
                        .padding(24)
                        .studioFloatingSurface(cornerRadius: 16)
                }
            }
        }
        .sheet(item: $shareItem) { item in
            ActivityShareSheet(items: [item.url])
        }
        .photosPicker(
            isPresented: $showStickyPhotoPicker,
            selection: $selectedStickyPhotoItem,
            matching: .images
        )
        .background(
            Color.clear
                .sheet(isPresented: $showStickyScanner, onDismiss: {
                    activeStickyMediaRequest = nil
                }) {
                    DocumentScannerSheet { images in
                        guard let req = activeStickyMediaRequest else { return }
                        for img in images {
                            if let data = img.jpegData(compressionQuality: 0.88) {
                                deliverStickyAttachment(.image(data, "jpg"), for: req)
                            }
                        }
                        activeStickyMediaRequest = nil
                    }
                }
        )
        .fileImporter(
            isPresented: $showStickyFileImporter,
            allowedContentTypes: [.image, .pdf, .plainText, .rtf, .html, .item],
            allowsMultipleSelection: false
        ) { result in
            defer { activeStickyMediaRequest = nil }
            guard let req = activeStickyMediaRequest else { return }
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                if let attachment = StickyMediaController.readAttachment(from: url) {
                    deliverStickyAttachment(attachment, for: req)
                } else {
                    alertMessage = "Could not read content from \(url.lastPathComponent)."
                }
            case .failure(let error):
                alertMessage = error.localizedDescription
            }
        }
        .onChange(of: stickyMediaController.pending) { _, request in
            guard let request else { return }
            stickyMediaController.clearPending()
            activeStickyMediaRequest = request
            switch request.source {
            case .photoLibrary:
                selectedStickyPhotoItem = nil
                showStickyPhotoPicker = true
            case .documentScanner:
                showStickyScanner = true
            case .fileImport:
                showStickyFileImporter = true
            }
        }
        .onChange(of: selectedStickyPhotoItem) { _, item in
            guard let item, let req = activeStickyMediaRequest else { return }
            selectedStickyPhotoItem = nil
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    await MainActor.run {
                        deliverStickyAttachment(.image(data, "jpg"), for: req)
                        activeStickyMediaRequest = nil
                    }
                } else {
                    await MainActor.run {
                        activeStickyMediaRequest = nil
                    }
                }
            }
        }
        .alert("NoteStudio", isPresented: Binding(get: { alertMessage != nil }, set: { if !$0 { alertMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
        .onAppear {
            sanitizeOpenTabs()
            refreshLinkCatalog()
            linkRequest = linkController.pending
        }
        .onChange(of: linkController.pending) { _, request in
            if let request {
                linkRequest = request
            }
        }
        .onChange(of: focusedNote?.id) { _, _ in
            if showPDFSearch && focusedNote?.kind != .pdf {
                closePDFSearch()
            }
        }
        .onChange(of: allNotes.count) { _, _ in
            refreshLinkCatalog()
        }
        .onChange(of: allNotes.map(\.title)) { _, _ in
            refreshLinkCatalog()
        }
        .onChange(of: linkController.navigation) { _, request in
            guard let request else { return }
            linkController.clearNavigation()
            openLinkedPage(noteID: request.noteID, pageID: request.pageID)
        }
    }

    // MARK: - Page & Note Links

    private func finishLinkRequest() {
        linkController.clearPending()
    }

    private func deliverStickyAttachment(_ attachment: StickyAttachmentPayload, for request: StickyMediaRequest) {
        let targetBridge: PaneBridge
        if focusedNote?.id == request.noteID {
            targetBridge = focusedBridge
        } else if secondaryNote?.id == request.noteID {
            targetBridge = secondaryBridge
        } else {
            targetBridge = primaryBridge
        }
        targetBridge.attachToStickyNoteAction?(request.pageID, request.stickyID, attachment)
    }

    private func refreshLinkCatalog() {
        linkController.updateNotes(
            activeNotes.map { note in
                LinkNoteSummary(
                    id: note.id,
                    title: note.title,
                    kind: note.kind,
                    pages: note.pages.enumerated().map { pair in
                        LinkPageSummary(id: pair.element.id, number: pair.offset + 1)
                    }
                )
            }
        )
    }

    private func makeLink(_ request: LinkRequest, targetNoteID: UUID, targetPageID: UUID) {
        let target = linkController.summary(for: targetNoteID)
        let pageNumber = target?.pages.first { $0.id == targetPageID }?.number ?? 1
        let targetTitle = target?.title ?? "Note"
        let anchor = PageLinkAnchor(
            pageID: request.pageID,
            targetNoteID: targetNoteID,
            targetPageID: targetPageID,
            rect: request.rect,
            overlayID: request.overlayID,
            label: "\(targetTitle) · Page \(pageNumber)"
        )

        let targetBridge: PaneBridge
        if focusedNote?.id == request.noteID {
            targetBridge = focusedBridge
        } else if secondaryNote?.id == request.noteID {
            targetBridge = secondaryBridge
        } else {
            targetBridge = primaryBridge
        }
        targetBridge.insertLinkAction?(anchor)
        linkController.clearPending()
        linkRequest = nil
    }

    private func openLinkedPage(noteID: UUID, pageID: UUID?) {
        guard let target = activeNotes.first(where: { $0.id == noteID }) else {
            alertMessage = "The linked note is not in your library. It may have been deleted."
            return
        }

        let pages = target.pages
        var index = 0
        if let pageID, let found = pages.firstIndex(where: { $0.id == pageID }) {
            index = found
        }
        index = max(0, min(index, max(0, pages.count - 1)))
        let resolvedPageID = pages.indices.contains(index) ? pages[index].id : nil

        if workspace.openNoteIDs.contains(target.id) {
            workspace.selectTab(target.id)
            let bridge = focusedBridge
            DispatchQueue.main.async {
                bridge.currentPageIndex = index
            }
        } else {
            NoteFileStore.shared.saveLastPageIndex(index, pageID: resolvedPageID, for: target.id)
            workspace.openNote(target.id)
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
        .background(StudioTheme.surfaceBase, ignoresSafeAreaEdges: .top)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(StudioTheme.border)
                .frame(height: 1)
        }
    }

    @ViewBuilder
    private func tabChip(for note: NoteDocument) -> some View {
        let isPrimary = workspace.primaryNoteID == note.id
        let isSecondary = workspace.secondaryNoteID == note.id
        let isFocused = workspace.activeNoteID == note.id

        HStack(spacing: 6) {
            Image(systemName: note.kind.iconName)
                .font(.caption)
                .foregroundStyle(isFocused ? StudioTheme.accent : StudioTheme.textSecondary)

            if workspace.isSplitActive && (isPrimary || isSecondary) {
                Text(isPrimary ? "L" : "R")
                    .font(.caption2.bold())
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(isFocused ? StudioTheme.accent : StudioTheme.surfaceWell, in: Capsule())
                    .foregroundStyle(isFocused ? StudioTheme.accentOn : StudioTheme.textSecondary)
            }

            Text(note.title)
                .font(.caption.weight(isFocused ? .semibold : .regular))
                .foregroundStyle(isFocused ? StudioTheme.textPrimary : StudioTheme.textSecondary)
                .lineLimit(1)
                .frame(maxWidth: 160)

            Button {
                PDFService.refreshThumbnailAsync(for: note)
                try? modelContext.save()
                workspace.closeTab(note.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(StudioTheme.textSecondary)
                    .padding(3)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isFocused ? StudioTheme.surfaceElevated : StudioTheme.surfaceWell)
        )
        .overlay(alignment: .top) {
            if isFocused {
                Capsule()
                    .fill(StudioTheme.accent)
                    .frame(height: 2)
                    .padding(.horizontal, 8)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(isFocused ? StudioTheme.accentBorder : StudioTheme.border.opacity(0.6), lineWidth: 1)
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

    // MARK: - Floating Corner Panels

    private var leftFloatingPanel: some View {
        floatingPanelChrome {
            Button {
                for id in workspace.openNoteIDs {
                    if let n = activeNotes.first(where: { $0.id == id }) {
                        PDFService.refreshThumbnailAsync(for: n)
                    }
                }
                try? modelContext.save()
                onDismissToLibrary()
            } label: {
                Image(systemName: "house")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(StudioTheme.textPrimary)
                    .frame(width: 32, height: 30)
                    .contentShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Home")
        }
    }

    private var rightFloatingPanel: some View {
        floatingPanelChrome {
            HStack(spacing: 4) {
                if let note = focusedNote, note.kind == .pdf {
                    Button {
                        togglePDFSearch()
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(showPDFSearch ? StudioTheme.accent : StudioTheme.textPrimary)
                            .frame(width: 32, height: 30)
                            .background(showPDFSearch ? StudioTheme.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("f", modifiers: .command)
                    .accessibilityLabel("Search PDF")
                }

                if let note = focusedNote, note.kind != .whiteboard {
                    let bridge = focusedBridge
                    Button {
                        showPageManager = true
                    } label: {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(showPageManager ? StudioTheme.accent : StudioTheme.textPrimary)
                            .frame(width: 32, height: 30)
                            .background(showPageManager ? StudioTheme.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Pages, Bookmarks, and Outline")
                    .popover(isPresented: $showPageManager, arrowEdge: .top) {
                        PageManagerSheet(
                            note: note,
                            currentPageIndex: Binding(
                                get: { bridge.currentPageIndex },
                                set: { bridge.currentPageIndex = $0 }
                            ),
                            initialTab: .pages,
                            onPagesMutated: {
                                bridge.documentReloadToken += 1
                                bridge.pageCount = note.pages.count
                                bridge.refreshBookmarksAction?()
                            },
                            onBookmarksChanged: {
                                bridge.refreshBookmarksAction?()
                            }
                        )
                        .frame(
                            width: horizontalSizeClass == .compact ? nil : 420,
                            height: horizontalSizeClass == .compact ? nil : 580
                        )
                    }
                }

                if let note = focusedNote {
                    Button {
                        showLinksPanel = true
                    } label: {
                        Image(systemName: "link")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(showLinksPanel ? StudioTheme.accent : StudioTheme.textPrimary)
                            .frame(width: 32, height: 30)
                            .background(showLinksPanel ? StudioTheme.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Links and Backlinks")
                    .popover(isPresented: $showLinksPanel, arrowEdge: .top) {
                        NoteLinksSheet(
                            note: note,
                            allNotes: activeNotes,
                            onOpen: { noteID, pageID in
                                showLinksPanel = false
                                openLinkedPage(noteID: noteID, pageID: pageID)
                            },
                            onDelete: { pageID, linkID in
                                focusedBridge.deleteLinkAction?(pageID, linkID)
                            },
                            onClose: { showLinksPanel = false }
                        )
                        .frame(
                            width: horizontalSizeClass == .compact ? nil : 400,
                            height: horizontalSizeClass == .compact ? nil : 520
                        )
                    }
                }

                exportMenu
            }
        }
    }

    private func floatingPanelChrome<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(.horizontal, 7)
            .padding(.vertical, 6)
            .studioFloatingSurface(cornerRadius: 16, shadowRadius: 9)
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
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(StudioTheme.textPrimary)
                .frame(width: 32, height: 30)
                .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .accessibilityLabel("Share")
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
                    .fill(isFocused ? StudioTheme.accent : StudioTheme.textSecondary.opacity(0.35))
                    .frame(width: 8, height: 8)
                Image(systemName: note.kind.iconName)
                    .font(.caption)
                    .foregroundStyle(StudioTheme.textSecondary)
                Text(note.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StudioTheme.textPrimary)
                    .lineLimit(1)
                Text("(\(bridge.currentPageIndex + 1)/\(note.pages.count))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(StudioTheme.textSecondary)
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
                        .foregroundStyle(StudioTheme.textSecondary)
                }

                if pane == .secondary {
                    Button {
                        workspace.closeSplit()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(isFocused ? StudioTheme.accentSoft : StudioTheme.surfaceBase)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(StudioTheme.border)
                    .frame(height: 1)
            }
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
                .stroke(isFocused ? StudioTheme.accent.opacity(0.55) : Color.clear, lineWidth: 2)
        )
    }

    private func splitDividerHandle(totalWidth: CGFloat) -> some View {
        ZStack {
            Rectangle()
                .fill(StudioTheme.border)
                .frame(width: 1)
            Capsule()
                .fill(StudioTheme.textSecondary.opacity(0.45))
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

    private func togglePDFSearch() {
        if showPDFSearch {
            closePDFSearch()
        } else if focusedNote?.kind == .pdf {
            withAnimation(.easeInOut(duration: 0.16)) {
                showPDFSearch = true
            }
        }
    }

    private func closePDFSearch() {
        primaryBridge.pdfSearchQuery = ""
        primaryBridge.clearPDFSearchAction?()
        secondaryBridge.pdfSearchQuery = ""
        secondaryBridge.clearPDFSearchAction?()
        withAnimation(.easeInOut(duration: 0.16)) {
            showPDFSearch = false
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
    @State private var zoomScale: CGFloat
    @State private var needsInitialFitWidth: Bool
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
        let savedState = NoteFileStore.shared.loadViewState(for: note.id)
        if note.kind == .blank, let savedZoom = savedState?.zoomScale, savedZoom.isFinite, savedZoom > 0 {
            self._zoomScale = State(initialValue: min(max(CGFloat(savedZoom), 0.5), 2.5))
            self._needsInitialFitWidth = State(initialValue: false)
        } else {
            self._zoomScale = State(initialValue: 1.0)
            self._needsInitialFitWidth = State(initialValue: note.kind == .blank)
        }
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
                        stickyNoteColorHex: session.stickyNoteColorHex,
                        stickyNoteLined: session.stickyNoteLined,
                        stickyNoteIconSize: session.stickyNoteIconSize,
                        overlaysByPage: $overlaysByPage,
                        currentPageIndex: $currentPageIndex,
                        zoomScale: $zoomScale,
                        onPersistPageOverlays: persistOverlays(for:),
                        onAddPage: addPageAtEnd,
                        onPaneFocused: onFocused,
                        fitWidthOnAppear: needsInitialFitWidth
                    )
                case .whiteboard:
                    WhiteboardCanvasView(
                        note: note,
                        session: session,
                        toolMode: session.toolMode,
                        tapeColorHex: session.tapeColorHex,
                        tapePattern: session.tapePattern,
                        stickyNoteColorHex: session.stickyNoteColorHex,
                        stickyNoteLined: session.stickyNoteLined,
                        stickyNoteIconSize: session.stickyNoteIconSize,
                        overlaysByPage: $overlaysByPage,
                        onPersistPageOverlays: persistOverlays(for:),
                        onPaneFocused: onFocused
                    )
                case .pdf:
                    PDFAnnotatedCanvasView(
                        note: note,
                        session: session,
                        bridge: bridge,
                        toolMode: session.toolMode,
                        tapeColorHex: session.tapeColorHex,
                        tapePattern: session.tapePattern,
                        stickyNoteColorHex: session.stickyNoteColorHex,
                        stickyNoteLined: session.stickyNoteLined,
                        stickyNoteIconSize: session.stickyNoteIconSize,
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
        .onChange(of: zoomScale) { _, newValue in
            bridge.zoomScale = newValue
            if note.kind == .blank {
                let pages = note.pages
                let clamped = pages.isEmpty ? 0 : max(0, min(currentPageIndex, pages.count - 1))
                let pageID = pages.indices.contains(clamped) ? pages[clamped].id : nil
                NoteFileStore.shared.saveZoomScale(Double(newValue), for: note.id, pageIndex: clamped, pageID: pageID)
            }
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
            if note.kind == .blank {
                persistLastOpenedPage(currentPageIndex)
            }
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
            case .stickyNote:
                Label("Tap page to place sticky note • Drag to move • Tap chevron to collapse", systemImage: "note.text")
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
        .foregroundStyle(StudioTheme.textPrimary)
        .padding(.leading, 56)
        .padding(.trailing, note.kind == .pdf ? 164 : 124)
        .padding(.vertical, 5)
        .background(StudioTheme.surfaceBase)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(StudioTheme.border)
                .frame(height: 1)
        }
    }

    private func wireBridge() {
        bridge.currentPageIndex = currentPageIndex
        bridge.pageCount = note.pages.count
        bridge.bookmarks = NoteFileStore.shared.loadBookmarks(for: note.id)
        bridge.insertTextBoxAction = { insertTextBoxCentered() }
        bridge.insertStickyNoteAction = { insertStickyNote() }
        bridge.pasteStickyNoteAction = { pasteAsStickyNote() }
        bridge.attachToStickyNoteAction = { pageID, stickyID, attachment in
            attachToStickyNote(pageID: pageID, stickyID: stickyID, attachment: attachment)
        }
        bridge.insertImageAction = { data, isSig in insertImage(data: data, isSignature: isSig) }
        bridge.insertSymbolStickerAction = { sym, hex in insertSymbolSticker(symbol: sym, tintHex: hex) }
        bridge.insertCustomStickerAction = { data in insertCustomSticker(data: data) }
        bridge.insertLinkAction = { anchor in insertLink(anchor) }
        bridge.deleteLinkAction = { pageID, linkID in deleteLink(pageID: pageID, linkID: linkID) }
        bridge.addPageAction = { addPageAtEnd() }
        bridge.exportPDFAction = { reveal in exportFlattenedPDF(revealTape: reveal) }
        bridge.exportPackageAction = { exportNotePackage() }
        bridge.refreshBookmarksAction = { [weak bridge] in
            bridge?.bookmarks = NoteFileStore.shared.loadBookmarks(for: note.id)
        }
        if note.kind != .pdf {
            bridge.pdfSearchOwner = nil
            bridge.pdfSearchQuery = ""
            bridge.pdfSearchMatches = []
            bridge.activePDFSearchIndex = nil
            bridge.isSearchingPDF = false
            bridge.pdfSearchResultCapped = false
            bridge.runPDFSearchAction = nil
            bridge.stepPDFSearchAction = nil
            bridge.selectPDFSearchMatchAction = nil
            bridge.clearPDFSearchAction = nil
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

    private func activePageSize() -> CGSize {
        if note.kind == .whiteboard {
            return overlaysByPage[activePageID]?.whiteboardSize ?? CGSize(width: 2400, height: 2400)
        }
        let base = note.paperSize.size
        if note.pages.indices.contains(currentPageIndex) {
            let rot = note.pages[currentPageIndex].rotation
            if rot == 90 || rot == 270 {
                return CGSize(width: base.height, height: base.width)
            }
        }
        return base
    }

    private func insertStickyNote() {
        var payload = loadPayloadForActivePage()
        let size = StickyNoteOverlay.defaultSize
        let pageBounds = activePageSize()
        let stagger = CGFloat((payload.stickyNotes.count % 5) * 24)
        let origin = StickyNoteOverlay.clampedOrigin(
            CGPoint(x: 84 + stagger, y: 120 + stagger),
            size: size,
            in: pageBounds
        )
        payload.stickyNotes.append(
            StickyNoteOverlay(
                frame: CodableRect(
                    x: Double(origin.x),
                    y: Double(origin.y),
                    width: Double(size.width),
                    height: Double(size.height)
                ),
                title: "Sticky Note",
                body: "",
                colorHex: session.stickyNoteColorHex,
                isLined: session.stickyNoteLined,
                isCollapsed: false,
                collapsedIconSize: session.stickyNoteIconSize
            )
        )
        overlaysByPage[activePageID] = payload
        persistOverlays(for: activePageID)
    }

    private func pasteAsStickyNote() {
        guard let attachment = StickyMediaController.readClipboardAttachment() else {
            onError("Clipboard is empty. Copy an image, screenshot, or text first.")
            return
        }
        var payload = loadPayloadForActivePage()
        let size = StickyNoteOverlay.defaultSize
        let pageBounds = activePageSize()
        let stagger = CGFloat((payload.stickyNotes.count % 5) * 24)
        let origin = StickyNoteOverlay.clampedOrigin(
            CGPoint(x: 84 + stagger, y: 120 + stagger),
            size: size,
            in: pageBounds
        )
        var sticky = StickyNoteOverlay(
            frame: CodableRect(
                x: Double(origin.x),
                y: Double(origin.y),
                width: Double(size.width),
                height: Double(size.height)
            ),
            title: "Sticky Note",
            body: "",
            colorHex: session.stickyNoteColorHex,
            isLined: session.stickyNoteLined,
            isCollapsed: false,
            collapsedIconSize: session.stickyNoteIconSize
        )
        applyAttachment(attachment, to: &sticky)
        payload.stickyNotes.append(sticky)
        overlaysByPage[activePageID] = payload
        persistOverlays(for: activePageID)
    }

    private func attachToStickyNote(pageID: UUID, stickyID: UUID, attachment: StickyAttachmentPayload) {
        var payload = overlaysByPage[pageID] ?? NoteFileStore.shared.loadOverlays(noteID: note.id, pageID: pageID)
        guard let idx = payload.stickyNotes.firstIndex(where: { $0.id == stickyID }) else { return }
        applyAttachment(attachment, to: &payload.stickyNotes[idx])
        if payload.stickyNotes[idx].isCollapsed {
            payload.stickyNotes[idx].toggleCollapsed(within: activePageSize())
        }
        overlaysByPage[pageID] = payload
        persistOverlays(for: pageID)
    }

    private func applyAttachment(_ attachment: StickyAttachmentPayload, to sticky: inout StickyNoteOverlay) {
        switch attachment {
        case .image(let data, let ext):
            guard let fileName = try? NoteFileStore.shared.saveImageData(data, noteID: note.id, preferredExtension: ext) else {
                return
            }
            let imgSize = UIImage(data: data)?.size ?? CGSize(width: 200, height: 150)
            let rect = sticky.fittedImageRect(for: imgSize)
            sticky.images.append(ImageOverlay(frame: rect, mediaFileName: fileName))
        case .text(let text):
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return }
            if sticky.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                sticky.body = clean
            } else {
                sticky.body += "\n" + clean
            }
        }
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

    private func insertLink(_ anchor: PageLinkAnchor) {
        var payload = overlaysByPage[anchor.pageID]
            ?? NoteFileStore.shared.loadOverlays(noteID: note.id, pageID: anchor.pageID)
        payload.links.append(anchor)
        overlaysByPage[anchor.pageID] = payload
        persistOverlays(for: anchor.pageID)
    }

    private func deleteLink(pageID: UUID, linkID: UUID) {
        var payload = overlaysByPage[pageID]
            ?? NoteFileStore.shared.loadOverlays(noteID: note.id, pageID: pageID)
        payload.links.removeAll { $0.id == linkID }
        overlaysByPage[pageID] = payload
        persistOverlays(for: pageID)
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
