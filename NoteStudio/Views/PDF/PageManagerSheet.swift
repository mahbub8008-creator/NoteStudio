import PDFKit
import SwiftData
import SwiftUI

struct PageManagerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let note: NoteDocument
    @Binding var currentPageIndex: Int
    var initialTab: PageNavigatorTab = .pages
    let onPagesMutated: () -> Void
    var onBookmarksChanged: () -> Void = {}

    @State private var selectedTab: PageNavigatorTab
    @State private var bookmarks: [PageBookmark] = []
    @State private var outlineNodes: [PDFOutlineNode] = []
    @State private var sharedPDFDocument: PDFDocument?
    @State private var isLoadingOutline: Bool = false
    @State private var jumpPageText: String = ""
    @State private var outlineSearchQuery: String = ""
    @State private var editingBookmark: PageBookmark?
    @State private var errorMessage: String?

    init(
        note: NoteDocument,
        currentPageIndex: Binding<Int>,
        initialTab: PageNavigatorTab = .pages,
        onPagesMutated: @escaping () -> Void,
        onBookmarksChanged: @escaping () -> Void = {}
    ) {
        self.note = note
        self._currentPageIndex = currentPageIndex
        self.initialTab = initialTab
        self.onPagesMutated = onPagesMutated
        self.onBookmarksChanged = onBookmarksChanged
        let resolvedInitial = (initialTab == .outline && note.kind != .pdf) ? .pages : initialTab
        self._selectedTab = State(initialValue: resolvedInitial)
    }

    private let columns = [
        GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 16)
    ]

    private var availableTabs: [PageNavigatorTab] {
        note.kind == .pdf ? [.pages, .bookmarks, .outline] : [.pages, .bookmarks]
    }

    private var pageIndexByID: [UUID: Int] {
        Dictionary(uniqueKeysWithValues: note.pages.enumerated().map { ($0.element.id, $0.offset) })
    }

    private var sortedBookmarks: [PageBookmark] {
        bookmarks
            .filter { pageIndexByID[$0.pageID] != nil }
            .sorted { a, b in
                let idxA = pageIndexByID[a.pageID] ?? Int.max
                let idxB = pageIndexByID[b.pageID] ?? Int.max
                if idxA != idxB { return idxA < idxB }
                return a.createdAt < b.createdAt
            }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Navigator", selection: $selectedTab) {
                    ForEach(availableTabs) { tab in
                        Text(tab.displayName).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(StudioTheme.surfaceBase)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(StudioTheme.border)
                        .frame(height: 1)
                }

                Group {
                    switch selectedTab {
                    case .pages:
                        pagesGridView
                    case .bookmarks:
                        bookmarksListView
                    case .outline:
                        outlineListView
                    }
                }
            }
            .background(StudioTheme.canvas)
            .navigationTitle(navigationTitle)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if selectedTab == .pages {
                        Button {
                            insertBlank(after: currentPageIndex)
                        } label: {
                            Label("Insert Page", systemImage: "plus")
                        }
                    } else if selectedTab == .bookmarks {
                        Button {
                            openNewBookmarkEditorForCurrentPage()
                        } label: {
                            Label("Add Bookmark", systemImage: "bookmark.badge.plus")
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $editingBookmark) { item in
                BookmarkEditorSheet(bookmark: item) { saved in
                    do {
                        bookmarks = try NoteFileStore.shared.upsertBookmark(saved, noteID: note.id)
                        onBookmarksChanged()
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            }
            .alert("Page Action", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .task(id: note.id) {
                await loadNavigatorDataAsync()
            }
        }
    }

    private var navigationTitle: String {
        switch selectedTab {
        case .pages: return "Pages (\(min(currentPageIndex + 1, max(1, note.pages.count)))/\(note.pages.count))"
        case .bookmarks: return "Bookmarks (\(sortedBookmarks.count))"
        case .outline: return "PDF Outline"
        }
    }

    // MARK: - Pages Grid

    private var pagesGridView: some View {
        VStack(spacing: 0) {
            if note.pages.count > 10 {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.forward.to.line")
                        .foregroundStyle(.secondary)
                    TextField("Jump to page (1–\(note.pages.count))", text: $jumpPageText)
                        .keyboardType(.numberPad)
                        .textFieldStyle(.plain)
                        .onSubmit {
                            jumpToEnteredPage()
                        }
                    Button("Go") {
                        jumpToEnteredPage()
                    }
                    .font(.subheadline.weight(.semibold))
                    .disabled(Int(jumpPageText.trimmingCharacters(in: .whitespacesAndNewlines)) == nil)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(StudioTheme.border, lineWidth: 1))
                .padding(.horizontal, 16)
                .padding(.top, 10)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(Array(note.pages.enumerated()), id: \.element.id) { index, pageMeta in
                            let pageBookmark = bookmarks.first { $0.pageID == pageMeta.id }
                            let isCurrent = (currentPageIndex == index)
                            VStack(spacing: 8) {
                                ZStack(alignment: .topTrailing) {
                                    PageThumbnailView(
                                        note: note,
                                        pageIndex: index,
                                        pageMeta: pageMeta,
                                        pdfDocument: sharedPDFDocument
                                    )
                                        .frame(height: 195)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10)
                                            .stroke(
                                                isCurrent ? StudioTheme.accent : StudioTheme.border,
                                                lineWidth: isCurrent ? 2.5 : 1
                                            )
                                    )
                                    .overlay(alignment: .topLeading) {
                                        if isCurrent {
                                            Text("Current")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(StudioTheme.accentOn)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 3)
                                                .background(StudioTheme.accent, in: Capsule())
                                                .shadow(color: StudioTheme.shadow, radius: 2, x: 0, y: 1)
                                                .padding(7)
                                        }
                                    }
                                    .onTapGesture {
                                        currentPageIndex = index
                                        dismiss()
                                    }

                                    if let pageBookmark {
                                        Image(systemName: "bookmark.fill")
                                            .font(.title3)
                                            .foregroundStyle(Color(hex: pageBookmark.colorHex))
                                            .shadow(color: .black.opacity(0.22), radius: 2, x: 0, y: 1)
                                            .padding(8)
                                    }
                                }

                                HStack(spacing: 6) {
                                    Text("Page \(index + 1)")
                                        .font(.caption.monospacedDigit().weight(isCurrent ? .bold : .semibold))
                                        .foregroundStyle(isCurrent ? StudioTheme.accent : StudioTheme.textPrimary)
                                    Spacer()
                                    Button {
                                        toggleBookmark(for: pageMeta.id, pageIndex: index)
                                    } label: {
                                        Image(systemName: pageBookmark != nil ? "bookmark.fill" : "bookmark")
                                            .font(.subheadline)
                                            .foregroundStyle(pageBookmark.map { Color(hex: $0.colorHex) } ?? .secondary)
                                    }
                                    .buttonStyle(.plain)

                                    Menu {
                                        Button {
                                            toggleBookmark(for: pageMeta.id, pageIndex: index)
                                        } label: {
                                            Label(
                                                pageBookmark != nil ? "Remove Bookmark" : "Bookmark Page",
                                                systemImage: pageBookmark != nil ? "bookmark.slash" : "bookmark"
                                            )
                                        }
                                        Button {
                                            editingBookmark = pageBookmark ?? PageBookmark(pageID: pageMeta.id, title: "Page \(index + 1)")
                                        } label: {
                                            Label(
                                                pageBookmark != nil ? "Edit Bookmark..." : "Add Named Bookmark...",
                                                systemImage: "pencil"
                                            )
                                        }
                                        Divider()
                                        Button {
                                            insertBlank(after: index)
                                        } label: {
                                            Label("Insert Blank After", systemImage: "plus.rectangle")
                                        }
                                        Button {
                                            duplicate(at: index)
                                        } label: {
                                            Label("Duplicate", systemImage: "plus.square.on.square")
                                        }
                                        Button {
                                            rotate(at: index, clockwise: true)
                                        } label: {
                                            Label("Rotate 90° Right", systemImage: "rotate.right")
                                        }
                                        Button {
                                            rotate(at: index, clockwise: false)
                                        } label: {
                                            Label("Rotate 90° Left", systemImage: "rotate.left")
                                        }
                                        if index > 0 {
                                            Button {
                                                move(from: index, to: index - 1)
                                            } label: {
                                                Label("Move Earlier", systemImage: "arrow.left")
                                            }
                                        }
                                        if index < note.pages.count - 1 {
                                            Button {
                                                move(from: index, to: index + 1)
                                            } label: {
                                                Label("Move Later", systemImage: "arrow.right")
                                            }
                                        }
                                        if note.pages.count > 1 {
                                            Divider()
                                            Button(role: .destructive) {
                                                delete(at: index)
                                            } label: {
                                                Label("Delete Page", systemImage: "trash")
                                            }
                                        }
                                    } label: {
                                        Image(systemName: "ellipsis.circle")
                                            .font(.title3)
                                    }
                                }
                            }
                            .padding(8)
                            .studioCard(cornerRadius: 14, isSelected: isCurrent)
                            .id(pageMeta.id)
                        }
                    }
                    .padding(16)
                }
                .onAppear {
                    scrollToCurrentPage(using: proxy)
                }
                .onChange(of: selectedTab) { _, newTab in
                    if newTab == .pages {
                        scrollToCurrentPage(using: proxy)
                    }
                }
                .onChange(of: currentPageIndex) { _, _ in
                    if selectedTab == .pages {
                        scrollToCurrentPage(using: proxy)
                    }
                }
            }
        }
    }

    // MARK: - Bookmarks List

    @ViewBuilder
    private var bookmarksListView: some View {
        if sortedBookmarks.isEmpty {
            ContentUnavailableView {
                Label("No Bookmarks Yet", systemImage: "bookmark")
            } description: {
                Text("Bookmark important pages or PDF chapters for instant navigation.")
            } actions: {
                Button("Bookmark Page \(currentPageIndex + 1)") {
                    openNewBookmarkEditorForCurrentPage()
                }
                .buttonStyle(.borderedProminent)
            }
        } else {
            List {
                ForEach(sortedBookmarks) { bookmark in
                    if let pageIdx = pageIndexByID[bookmark.pageID], note.pages.indices.contains(pageIdx) {
                        let pageMeta = note.pages[pageIdx]
                        Button {
                            currentPageIndex = pageIdx
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                PageThumbnailView(
                                    note: note,
                                    pageIndex: pageIdx,
                                    pageMeta: pageMeta,
                                    pdfDocument: sharedPDFDocument
                                )
                                    .frame(width: 44, height: 56)
                                    .clipShape(RoundedRectangle(cornerRadius: 5))
                                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.15), lineWidth: 0.8))

                                Image(systemName: "bookmark.fill")
                                    .foregroundStyle(Color(hex: bookmark.colorHex))

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(bookmark.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                    HStack(spacing: 6) {
                                        Text("Page \(pageIdx + 1)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        if pageIdx == currentPageIndex {
                                            Text("Current")
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1.5)
                                                .background(StudioTheme.accentSoft, in: Capsule())
                                                .foregroundStyle(StudioTheme.accent)
                                        }
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 2)
                        }
                        .listRowBackground(StudioTheme.surfaceElevated)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                deleteBookmark(bookmark.id)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            Button {
                                editingBookmark = bookmark
                            } label: {
                                Label("Edit", systemImage: "pencil")
                            }
                            .tint(.blue)
                        }
                        .contextMenu {
                            Button {
                                editingBookmark = bookmark
                            } label: {
                                Label("Rename / Color", systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                deleteBookmark(bookmark.id)
                            } label: {
                                Label("Delete Bookmark", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(StudioTheme.canvas)
        }
    }

    // MARK: - PDF Outline

    @ViewBuilder
    private var outlineListView: some View {
        if isLoadingOutline {
            VStack(spacing: 12) {
                Spacer()
                ProgressView("Loading PDF outline...")
                Spacer()
            }
        } else if outlineNodes.isEmpty {
            ContentUnavailableView {
                Label("No Embedded Outline", systemImage: "list.bullet.indent")
            } description: {
                Text("This PDF does not contain a table of contents. You can add custom page bookmarks instead.")
            } actions: {
                Button("Bookmark Page \(currentPageIndex + 1)") {
                    openNewBookmarkEditorForCurrentPage()
                }
                .buttonStyle(.borderedProminent)
            }
        } else {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search outline...", text: $outlineSearchQuery)
                        .textFieldStyle(.plain)
                    if !outlineSearchQuery.isEmpty {
                        Button {
                            outlineSearchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(StudioTheme.border, lineWidth: 1))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                let trimmedQuery = outlineSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmedQuery.isEmpty {
                    List(outlineNodes, children: \.optionalChildren) { node in
                        outlineRow(for: node, indentSearch: false)
                            .listRowBackground(StudioTheme.surfaceElevated)
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                    .background(StudioTheme.canvas)
                } else {
                    let matches = PDFOutlineNode.flattened(outlineNodes, matching: trimmedQuery)
                    if matches.isEmpty {
                        ContentUnavailableView.search(text: trimmedQuery)
                    } else {
                        List(matches) { node in
                            outlineRow(for: node, indentSearch: true)
                                .listRowBackground(StudioTheme.surfaceElevated)
                        }
                        .listStyle(.insetGrouped)
                        .scrollContentBackground(.hidden)
                        .background(StudioTheme.canvas)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func outlineRow(for node: PDFOutlineNode, indentSearch: Bool) -> some View {
        let isCurrent = (node.pageIndex == currentPageIndex)
        let targetPageID: UUID? = node.pageIndex.flatMap { note.pages.indices.contains($0) ? note.pages[$0].id : nil }
        let isBookmarked = targetPageID.map { pid in bookmarks.contains { $0.pageID == pid } } ?? false

        HStack(spacing: 8) {
            Button {
                if let idx = node.pageIndex, note.pages.indices.contains(idx) {
                    currentPageIndex = idx
                    dismiss()
                }
            } label: {
                HStack(spacing: 8) {
                    Text(node.title)
                        .font(node.level == 0 ? .subheadline.weight(.semibold) : .subheadline)
                        .foregroundStyle(isCurrent ? StudioTheme.accent : StudioTheme.textPrimary)
                        .lineLimit(2)
                        .padding(.leading, indentSearch ? CGFloat(min(node.level, 4)) * 12 : 0)

                    Spacer()

                    if let idx = node.pageIndex {
                        Text("p. \(idx + 1)")
                            .font(.caption.monospacedDigit())
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                isCurrent ? StudioTheme.accentSoft : StudioTheme.surfaceWell,
                                in: Capsule()
                            )
                            .foregroundStyle(isCurrent ? StudioTheme.accent : StudioTheme.textSecondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(node.pageIndex == nil)

            if let pid = targetPageID {
                Button {
                    saveOutlineBookmark(pageID: pid, title: node.title)
                } label: {
                    Image(systemName: isBookmarked ? "bookmark.fill" : "bookmark")
                        .font(.subheadline)
                        .foregroundStyle(isBookmarked ? Color(hex: "#F59E0B") : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Data & Actions

    private func loadNavigatorDataAsync() async {
        bookmarks = NoteFileStore.shared.loadBookmarks(for: note.id)
        guard note.kind == .pdf else {
            sharedPDFDocument = nil
            outlineNodes = []
            return
        }

        isLoadingOutline = true
        let pdfURL = NoteFileStore.shared.sourcePDFURL(for: note.id)
        let loaded = await Task.detached(priority: .userInitiated) { () -> (PDFDocumentBox, [PDFOutlineNode]) in
            let doc = PDFDocument(url: pdfURL)
            let outline = doc.map { PDFService.extractOutline(from: $0) } ?? []
            return (PDFDocumentBox(doc), outline)
        }.value

        sharedPDFDocument = loaded.0.document
        outlineNodes = loaded.1
        isLoadingOutline = false
    }

    private func reloadPDFDocumentAfterMutation() {
        PDFThumbnailCache.shared.clearAll()
        guard note.kind == .pdf else { return }
        let pdfURL = NoteFileStore.shared.sourcePDFURL(for: note.id)
        DispatchQueue.global(qos: .userInitiated).async {
            let box = PDFDocumentBox(PDFDocument(url: pdfURL))
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.sharedPDFDocument = box.document
                }
            }
        }
    }

    private func scrollToCurrentPage(using proxy: ScrollViewProxy) {
        guard note.pages.indices.contains(currentPageIndex) else { return }
        let targetID = note.pages[currentPageIndex].id
        DispatchQueue.main.async {
            proxy.scrollTo(targetID, anchor: .center)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            proxy.scrollTo(targetID, anchor: .center)
        }
    }

    private func jumpToEnteredPage() {
        let trimmed = jumpPageText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let pageNumber = Int(trimmed) else { return }
        let targetIndex = max(0, min(note.pages.count - 1, pageNumber - 1))
        currentPageIndex = targetIndex
        dismiss()
    }

    private func openNewBookmarkEditorForCurrentPage() {
        guard note.pages.indices.contains(currentPageIndex) else { return }
        let pageID = note.pages[currentPageIndex].id
        editingBookmark = bookmarks.first { $0.pageID == pageID }
            ?? PageBookmark(pageID: pageID, title: "Page \(currentPageIndex + 1)")
    }

    private func toggleBookmark(for pageID: UUID, pageIndex: Int) {
        do {
            bookmarks = try NoteFileStore.shared.toggleBookmark(
                noteID: note.id,
                pageID: pageID,
                defaultTitle: "Page \(pageIndex + 1)"
            )
            onBookmarksChanged()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveOutlineBookmark(pageID: UUID, title: String) {
        do {
            let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let bm = PageBookmark(pageID: pageID, title: cleanTitle.isEmpty ? "Bookmarked Section" : cleanTitle)
            bookmarks = try NoteFileStore.shared.upsertBookmark(bm, noteID: note.id)
            onBookmarksChanged()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteBookmark(_ id: UUID) {
        do {
            bookmarks = try NoteFileStore.shared.deleteBookmark(id: id, noteID: note.id)
            onBookmarksChanged()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func insertBlank(after index: Int) {
        do {
            _ = try PDFService.insertBlankPage(into: note, afterIndex: index)
            try modelContext.save()
            currentPageIndex = min(index + 1, note.pages.count - 1)
            reloadPDFDocumentAfterMutation()
            onPagesMutated()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func duplicate(at index: Int) {
        do {
            _ = try PDFService.duplicatePage(in: note, at: index)
            try modelContext.save()
            currentPageIndex = index + 1
            reloadPDFDocumentAfterMutation()
            onPagesMutated()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func rotate(at index: Int, clockwise: Bool) {
        do {
            try PDFService.rotatePage(in: note, at: index, clockwise: clockwise)
            try modelContext.save()
            reloadPDFDocumentAfterMutation()
            onPagesMutated()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func move(from source: Int, to dest: Int) {
        do {
            try PDFService.movePage(in: note, from: source, to: dest)
            try modelContext.save()
            currentPageIndex = dest
            reloadPDFDocumentAfterMutation()
            onPagesMutated()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete(at index: Int) {
        do {
            try PDFService.deletePage(in: note, at: index)
            try modelContext.save()
            currentPageIndex = max(0, min(currentPageIndex, note.pages.count - 1))
            bookmarks = NoteFileStore.shared.loadBookmarks(for: note.id)
            reloadPDFDocumentAfterMutation()
            onBookmarksChanged()
            onPagesMutated()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct BookmarkEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var colorHex: String
    private let baseBookmark: PageBookmark
    private let onSave: (PageBookmark) -> Void

    private let colors = ["#F59E0B", "#EF4444", "#10B981", "#3B82F6", "#8B5CF6"]

    init(bookmark: PageBookmark, onSave: @escaping (PageBookmark) -> Void) {
        self.baseBookmark = bookmark
        self._title = State(initialValue: bookmark.title)
        self._colorHex = State(initialValue: bookmark.colorHex)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Bookmark Title") {
                    TextField("Enter bookmark label", text: $title)
                }

                Section("Ribbon Color") {
                    HStack(spacing: 16) {
                        ForEach(colors, id: \.self) { hex in
                            Button {
                                colorHex = hex
                            } label: {
                                Circle()
                                    .fill(Color(hex: hex))
                                    .frame(width: 28, height: 28)
                                    .overlay {
                                        if colorHex == hex {
                                            Circle()
                                                .stroke(Color.primary, lineWidth: 2.2)
                                                .padding(-3)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("Bookmark")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var updated = baseBookmark
                        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        updated.title = clean.isEmpty ? "Bookmark" : clean
                        updated.colorHex = colorHex
                        onSave(updated)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

private final class PDFDocumentBox: @unchecked Sendable {
    let document: PDFDocument?
    init(_ document: PDFDocument?) {
        self.document = document
    }
}

private struct PageThumbnailView: View {
    let note: NoteDocument
    let pageIndex: Int
    let pageMeta: PageMeta
    let pdfDocument: PDFDocument?

    @State private var renderedPDFImage: UIImage?
    private let targetSize = CGSize(width: 240, height: 310)

    var body: some View {
        ZStack {
            if note.kind == .pdf {
                if let img = renderedPDFImage ?? PDFThumbnailCache.shared.cachedThumbnail(
                    noteID: note.id,
                    pageID: pageMeta.id,
                    pageIndex: pageIndex,
                    rotation: pageMeta.rotation,
                    size: targetSize
                ) {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                } else {
                    ZStack {
                        Color(.systemBackground)
                        ProgressView()
                            .controlSize(.small)
                    }
                }
            } else {
                PaperTemplateBackgroundView(
                    template: pageMeta.templateOverride ?? note.template,
                    theme: note.theme
                )
                let drawing = NoteFileStore.shared.loadDrawing(noteID: note.id, pageID: pageMeta.id)
                if !drawing.strokes.isEmpty {
                    let inkImg = drawing.image(from: CGRect(origin: .zero, size: PDFService.defaultPageSize), scale: 0.5)
                    Image(uiImage: inkImg)
                        .resizable()
                        .scaledToFit()
                }
            }
        }
        .background(Color.white)
        .task(id: "\(pageMeta.id.uuidString)-\(pageIndex)-\(pageMeta.rotation)-\(pdfDocument != nil)") {
            guard note.kind == .pdf, let doc = pdfDocument else { return }
            if let hit = PDFThumbnailCache.shared.cachedThumbnail(
                noteID: note.id,
                pageID: pageMeta.id,
                pageIndex: pageIndex,
                rotation: pageMeta.rotation,
                size: targetSize
            ) {
                renderedPDFImage = hit
                return
            }
            PDFThumbnailCache.shared.renderThumbnail(
                document: doc,
                noteID: note.id,
                pageID: pageMeta.id,
                pageIndex: pageIndex,
                rotation: pageMeta.rotation,
                targetSize: targetSize
            ) { image in
                renderedPDFImage = image
            }
        }
    }
}
