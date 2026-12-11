import PDFKit
import SwiftData
import SwiftUI

struct PageManagerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettings.self) private var settings

    let note: NoteDocument
    @Binding var currentPageIndex: Int
    var initialTab: PageNavigatorTab = .pages
    let onPagesMutated: () -> Void
    var onBookmarksChanged: () -> Void = {}

    @State private var selectedTab: PageNavigatorTab
    @State private var bookmarks: [PageBookmark] = []
    @State private var outlineNodes: [PDFOutlineNode] = []
    @State private var expandedOutlineIDs: Set<String> = []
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

    private var columns: [GridItem] {
        let size = settings.pagesThumbnailSize
        return [
            GridItem(
                .adaptive(minimum: size.pageColumnMinimum, maximum: size.pageColumnMaximum),
                spacing: size.pageGridSpacing
            )
        ]
    }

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

    private var activeBookmarkID: UUID? {
        PageBookmark.activeBookmarkID(
            in: sortedBookmarks,
            pageIndexByID: pageIndexByID,
            currentPageIndex: currentPageIndex
        )
    }

    private var activeOutlinePath: [PDFOutlineNode] {
        PDFOutlineNode.activePath(in: outlineNodes, for: currentPageIndex)
    }

    private var hasNestedOutline: Bool {
        outlineNodes.contains { !$0.children.isEmpty }
    }

    var body: some View {
        @Bindable var bindableSettings = settings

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
                ToolbarItemGroup(placement: .topBarLeading) {
                    if selectedTab == .pages {
                        Button {
                            insertBlank(after: currentPageIndex)
                        } label: {
                            Label("Insert Page", systemImage: "plus")
                        }

                        Menu {
                            Picker("Thumbnail Size", selection: $bindableSettings.pagesThumbnailSize) {
                                ForEach(ThumbnailSize.allCases) { size in
                                    Label(size.displayName, systemImage: size.iconName).tag(size)
                                }
                            }
                        } label: {
                            Label("Thumbnail Size", systemImage: settings.pagesThumbnailSize.iconName)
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

            let size = settings.pagesThumbnailSize
            let isSmall = (size == .small)
            let isLarge = (size == .large)
            let thumbRadius: CGFloat = isSmall ? 7 : (isLarge ? 12 : 10)
            let cardRadius: CGFloat = isSmall ? 11 : (isLarge ? 16 : 14)
            let cardPadding: CGFloat = isSmall ? 5 : (isLarge ? 10 : 8)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: columns, spacing: size.pageGridSpacing) {
                        ForEach(Array(note.pages.enumerated()), id: \.element.id) { index, pageMeta in
                            let pageBookmark = bookmarks.first { $0.pageID == pageMeta.id }
                            let isCurrent = (currentPageIndex == index)
                            let pageLabelFont: Font = (isSmall ? Font.caption2 : (isLarge ? Font.subheadline : Font.caption))
                                .monospacedDigit()
                                .weight(isCurrent ? .bold : .semibold)

                            VStack(spacing: isSmall ? 5 : 8) {
                                ZStack(alignment: .topTrailing) {
                                    PageThumbnailView(
                                        note: note,
                                        pageIndex: index,
                                        pageMeta: pageMeta,
                                        pdfDocument: sharedPDFDocument,
                                        targetSize: size.pageRenderSize
                                    )
                                    .frame(height: size.pageThumbnailHeight)
                                    .clipShape(RoundedRectangle(cornerRadius: thumbRadius))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: thumbRadius)
                                            .stroke(
                                                isCurrent ? StudioTheme.accent : StudioTheme.border,
                                                lineWidth: isCurrent ? 2.5 : 1
                                            )
                                    )
                                    .overlay(alignment: .topLeading) {
                                        if isCurrent {
                                            Text("Current")
                                                .font(isSmall ? Font.system(size: 9, weight: .bold) : Font.caption2.weight(.bold))
                                                .foregroundStyle(StudioTheme.accentOn)
                                                .padding(.horizontal, isSmall ? 5 : 7)
                                                .padding(.vertical, isSmall ? 2 : 3)
                                                .background(StudioTheme.accent, in: Capsule())
                                                .shadow(color: StudioTheme.shadow, radius: 2, x: 0, y: 1)
                                                .padding(isSmall ? 4 : 7)
                                        }
                                    }
                                    .onTapGesture {
                                        currentPageIndex = index
                                        dismiss()
                                    }

                                    if let pageBookmark {
                                        Image(systemName: "bookmark.fill")
                                            .font(isSmall ? .callout : .title3)
                                            .foregroundStyle(Color(hex: pageBookmark.colorHex))
                                            .shadow(color: .black.opacity(0.22), radius: 2, x: 0, y: 1)
                                            .padding(isSmall ? 5 : 8)
                                    }
                                }

                                HStack(spacing: isSmall ? 4 : 6) {
                                    Text("Page \(index + 1)")
                                        .font(pageLabelFont)
                                        .foregroundStyle(isCurrent ? StudioTheme.accent : StudioTheme.textPrimary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.75)
                                    Spacer(minLength: 2)
                                    Button {
                                        toggleBookmark(for: pageMeta.id, pageIndex: index)
                                    } label: {
                                        Image(systemName: pageBookmark != nil ? "bookmark.fill" : "bookmark")
                                            .font(isSmall ? .caption : .subheadline)
                                            .foregroundStyle(pageBookmark.map { Color(hex: $0.colorHex) } ?? StudioTheme.textSecondary)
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
                                            .font(isSmall ? .callout : .title3)
                                    }
                                }
                            }
                            .padding(cardPadding)
                            .studioCard(cornerRadius: cardRadius, isSelected: isCurrent)
                            .id(pageMeta.id)
                        }
                    }
                    .padding(isSmall ? 12 : 16)
                    .animation(.easeInOut(duration: 0.2), value: settings.pagesThumbnailSize)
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
                .onChange(of: settings.pagesThumbnailSize) { _, _ in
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
            let currentActiveID = activeBookmarkID
            let activeBookmark = currentActiveID.flatMap { id in sortedBookmarks.first { $0.id == id } }

            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    if let activeBookmark, let activePageIdx = pageIndexByID[activeBookmark.pageID] {
                        activeItemBanner(
                            title: activeBookmark.title,
                            pageIndex: activePageIdx,
                            icon: "bookmark.fill",
                            tint: Color(hex: activeBookmark.colorHex)
                        ) {
                            scrollToActiveBookmark(using: proxy, animated: true)
                        }
                        .padding(.top, 10)
                    }

                    List {
                        ForEach(sortedBookmarks) { bookmark in
                            if let pageIdx = pageIndexByID[bookmark.pageID], note.pages.indices.contains(pageIdx) {
                                let pageMeta = note.pages[pageIdx]
                                let isActive = (bookmark.id == currentActiveID)
                                let isExactPage = (pageIdx == currentPageIndex)
                                Button {
                                    currentPageIndex = pageIdx
                                    dismiss()
                                } label: {
                                    HStack(spacing: 12) {
                                        PageThumbnailView(
                                            note: note,
                                            pageIndex: pageIdx,
                                            pageMeta: pageMeta,
                                            pdfDocument: sharedPDFDocument,
                                            targetSize: CGSize(width: 120, height: 155)
                                        )
                                        .frame(width: 44, height: 56)
                                        .clipShape(RoundedRectangle(cornerRadius: 5))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 5)
                                                .stroke(
                                                    isActive ? StudioTheme.accent : Color.primary.opacity(0.15),
                                                    lineWidth: isActive ? 2 : 0.8
                                                )
                                        )

                                        Image(systemName: "bookmark.fill")
                                            .foregroundStyle(Color(hex: bookmark.colorHex))

                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(bookmark.title)
                                                .font(.subheadline.weight(isActive ? .bold : .semibold))
                                                .foregroundStyle(isActive ? StudioTheme.accent : StudioTheme.textPrimary)
                                                .lineLimit(2)
                                            HStack(spacing: 6) {
                                                Text("Page \(pageIdx + 1)")
                                                    .font(.caption.monospacedDigit())
                                                    .foregroundStyle(isActive ? StudioTheme.accent : StudioTheme.textSecondary)
                                                if isActive {
                                                    Text(isExactPage ? "Current" : "Active")
                                                        .font(.caption2.weight(.bold))
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 1.5)
                                                        .background(StudioTheme.accent, in: Capsule())
                                                        .foregroundStyle(StudioTheme.accentOn)
                                                }
                                            }
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption)
                                            .foregroundStyle(isActive ? StudioTheme.accent : StudioTheme.textSecondary.opacity(0.5))
                                    }
                                    .padding(.vertical, 2)
                                }
                                .listRowBackground(isActive ? StudioTheme.accentSoft : StudioTheme.surfaceElevated)
                                .id(bookmark.id)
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
                .onAppear {
                    scrollToActiveBookmark(using: proxy, animated: false)
                }
                .onChange(of: selectedTab) { _, newTab in
                    if newTab == .bookmarks {
                        scrollToActiveBookmark(using: proxy, animated: false)
                    }
                }
                .onChange(of: currentPageIndex) { _, _ in
                    if selectedTab == .bookmarks {
                        scrollToActiveBookmark(using: proxy, animated: false)
                    }
                }
                .onChange(of: bookmarks) { _, _ in
                    if selectedTab == .bookmarks {
                        scrollToActiveBookmark(using: proxy, animated: false)
                    }
                }
            }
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
            let activePath = activeOutlinePath
            let activeNode = activePath.last
            let activeID = activeNode?.id
            let activeAncestors = Set(activePath.dropLast().map(\.id))
            let trimmedQuery = outlineSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

            ScrollViewReader { proxy in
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

                    if let activeNode {
                        activeItemBanner(
                            title: activeNode.title,
                            pageIndex: activeNode.pageIndex,
                            icon: "list.bullet.indent",
                            tint: StudioTheme.accent
                        ) {
                            if !outlineSearchQuery.isEmpty {
                                outlineSearchQuery = ""
                            }
                            focusActiveOutline(using: proxy, animated: true)
                        }
                    }

                    if trimmedQuery.isEmpty {
                        let visible = PDFOutlineNode.visibleNodes(in: outlineNodes, expandedIDs: expandedOutlineIDs)
                        List {
                            ForEach(visible) { node in
                                let isActive = (node.id == activeID)
                                outlineRow(
                                    for: node,
                                    indentSearch: false,
                                    isActive: isActive,
                                    isActiveAncestor: activeAncestors.contains(node.id)
                                )
                                .listRowBackground(isActive ? StudioTheme.accentSoft : StudioTheme.surfaceElevated)
                                .id(node.id)
                            }
                        }
                        .listStyle(.insetGrouped)
                        .scrollContentBackground(.hidden)
                        .background(StudioTheme.canvas)
                    } else {
                        let matches = PDFOutlineNode.flattened(outlineNodes, matching: trimmedQuery)
                        if matches.isEmpty {
                            ContentUnavailableView.search(text: trimmedQuery)
                        } else {
                            List {
                                ForEach(matches) { node in
                                    let isActive = (node.id == activeID)
                                    outlineRow(
                                        for: node,
                                        indentSearch: true,
                                        isActive: isActive,
                                        isActiveAncestor: false
                                    )
                                    .listRowBackground(isActive ? StudioTheme.accentSoft : StudioTheme.surfaceElevated)
                                    .id(node.id)
                                }
                            }
                            .listStyle(.insetGrouped)
                            .scrollContentBackground(.hidden)
                            .background(StudioTheme.canvas)
                        }
                    }
                }
                .onAppear {
                    focusActiveOutline(using: proxy, animated: false)
                }
                .onChange(of: selectedTab) { _, newTab in
                    if newTab == .outline {
                        focusActiveOutline(using: proxy, animated: false)
                    }
                }
                .onChange(of: currentPageIndex) { _, _ in
                    if selectedTab == .outline {
                        focusActiveOutline(using: proxy, animated: false)
                    }
                }
                .onChange(of: outlineNodes) { _, _ in
                    if selectedTab == .outline {
                        focusActiveOutline(using: proxy, animated: false)
                    }
                }
                .onChange(of: outlineSearchQuery) { oldQuery, newQuery in
                    if !oldQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       newQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        focusActiveOutline(using: proxy, animated: false)
                    }
                }
            }
        }
    }

    private func activeItemBanner(
        title: String,
        pageIndex: Int?,
        icon: String,
        tint: Color,
        onTap: @escaping () -> Void
    ) -> some View {
        Button(action: onTap) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                Text("Active:")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StudioTheme.textSecondary)
                Text(title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(StudioTheme.accent)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let pageIndex {
                    Text("p. \(pageIndex + 1)")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(StudioTheme.accentOn)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(StudioTheme.accent, in: Capsule())
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(StudioTheme.accentSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(StudioTheme.accentBorder, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private func outlineRow(
        for node: PDFOutlineNode,
        indentSearch: Bool,
        isActive: Bool,
        isActiveAncestor: Bool
    ) -> some View {
        let isExactPage = (node.pageIndex == currentPageIndex)
        let isExpanded = expandedOutlineIDs.contains(node.id)
        let isCollapsedActiveAncestor = isActiveAncestor && !isExpanded
        let targetPageID: UUID? = node.pageIndex.flatMap { note.pages.indices.contains($0) ? note.pages[$0].id : nil }
        let isBookmarked = targetPageID.map { pid in bookmarks.contains { $0.pageID == pid } } ?? false
        let titleFont: Font = isActive
            ? Font.subheadline.weight(.bold)
            : (node.level == 0 ? Font.subheadline.weight(.semibold) : Font.subheadline)
        let titleColor: Color = (isActive || isCollapsedActiveAncestor) ? StudioTheme.accent : StudioTheme.textPrimary

        HStack(spacing: 8) {
            if !indentSearch && node.level > 0 {
                Color.clear
                    .frame(width: CGFloat(min(node.level, 5)) * 14, height: 1)
            }

            if !indentSearch {
                if !node.children.isEmpty {
                    Button {
                        toggleOutlineExpansion(node.id)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isActive || isActiveAncestor ? StudioTheme.accent : StudioTheme.textSecondary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .frame(width: 22, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isExpanded ? "Collapse \(node.title)" : "Expand \(node.title)")
                } else if hasNestedOutline {
                    Color.clear
                        .frame(width: 22, height: 1)
                }
            }

            Button {
                if let idx = node.pageIndex, note.pages.indices.contains(idx) {
                    currentPageIndex = idx
                    dismiss()
                } else if !indentSearch, !node.children.isEmpty {
                    toggleOutlineExpansion(node.id)
                }
            } label: {
                HStack(spacing: 6) {
                    Text(node.title)
                        .font(titleFont)
                        .foregroundStyle(titleColor)
                        .lineLimit(2)
                        .padding(.leading, indentSearch ? CGFloat(min(node.level, 4)) * 12 : 0)

                    Spacer(minLength: 4)

                    if isActive {
                        Text(isExactPage ? "Current" : "Active")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(StudioTheme.accentOn)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(StudioTheme.accent, in: Capsule())
                    }

                    if let idx = node.pageIndex {
                        Text("p. \(idx + 1)")
                            .font(.caption.monospacedDigit())
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                isActive ? StudioTheme.surfaceElevated : StudioTheme.surfaceWell,
                                in: Capsule()
                            )
                            .foregroundStyle(isActive ? StudioTheme.accent : StudioTheme.textSecondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(node.pageIndex == nil && (indentSearch || node.children.isEmpty))

            if let pid = targetPageID {
                Button {
                    saveOutlineBookmark(pageID: pid, title: node.title)
                } label: {
                    Image(systemName: isBookmarked ? "bookmark.fill" : "bookmark")
                        .font(.subheadline)
                        .foregroundStyle(isBookmarked ? Color(hex: "#F59E0B") : StudioTheme.textSecondary)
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
            expandedOutlineIDs = []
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
        expandedOutlineIDs.formUnion(
            PDFOutlineNode.activePath(in: loaded.1, for: currentPageIndex).dropLast().map(\.id)
        )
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

    private func toggleOutlineExpansion(_ id: String) {
        withAnimation(.easeInOut(duration: 0.18)) {
            if expandedOutlineIDs.contains(id) {
                expandedOutlineIDs.remove(id)
            } else {
                expandedOutlineIDs.insert(id)
            }
        }
    }

    private func scrollToID<ID: Hashable & Sendable>(
        _ id: ID,
        using proxy: ScrollViewProxy,
        animated: Bool,
        delay: TimeInterval = 0.08
    ) {
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(id, anchor: .center)
                }
            } else {
                proxy.scrollTo(id, anchor: .center)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            if animated {
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(id, anchor: .center)
                }
            } else {
                proxy.scrollTo(id, anchor: .center)
            }
        }
    }

    private func scrollToCurrentPage(using proxy: ScrollViewProxy) {
        guard note.pages.indices.contains(currentPageIndex) else { return }
        scrollToID(note.pages[currentPageIndex].id, using: proxy, animated: false)
    }

    private func scrollToActiveBookmark(using proxy: ScrollViewProxy, animated: Bool) {
        guard let targetID = activeBookmarkID else { return }
        scrollToID(targetID, using: proxy, animated: animated)
    }

    private func focusActiveOutline(using proxy: ScrollViewProxy, animated: Bool) {
        let path = activeOutlinePath
        guard let targetID = path.last?.id else { return }
        let ancestors = path.dropLast().map(\.id)
        if !ancestors.isEmpty {
            expandedOutlineIDs.formUnion(ancestors)
        }
        scrollToID(targetID, using: proxy, animated: animated, delay: 0.1)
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
    var targetSize: CGSize = CGSize(width: 240, height: 310)

    @State private var renderedPDFImage: UIImage?

    var body: some View {
        ZStack {
            if note.kind == .pdf {
                if let img = PDFThumbnailCache.shared.cachedThumbnail(
                    noteID: note.id,
                    pageID: pageMeta.id,
                    pageIndex: pageIndex,
                    rotation: pageMeta.rotation,
                    size: targetSize
                ) ?? renderedPDFImage {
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
                let inkStrokes = NoteFileStore.shared.loadInkStrokes(noteID: note.id, pageID: pageMeta.id)
                if !inkStrokes.isEmpty {
                    let inkImg = PenStrokeProcessor.renderImage(
                        strokes: inkStrokes,
                        in: CGRect(origin: .zero, size: note.paperSize.size),
                        scale: targetSize.width > 300 ? 1.0 : 0.5
                    )
                    Image(uiImage: inkImg)
                        .resizable()
                        .scaledToFit()
                }
            }
        }
        .background(Color.white)
        .task(id: "\(pageMeta.id.uuidString)-\(pageIndex)-\(pageMeta.rotation)-\(pdfDocument != nil)-\(Int(targetSize.width))x\(Int(targetSize.height))") {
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
