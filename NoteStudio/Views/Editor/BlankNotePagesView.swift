import Observation
import PencilKit
import SwiftUI
import UIKit

private struct BlankPageMidYPreferenceKey: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct BlankNotePagesView: View {
    let note: NoteDocument
    let session: EditorSessionController
    @Environment(AppSettings.self) private var settings

    let toolMode: EditorToolMode
    let tapeColorHex: String
    let tapePattern: TapePattern
    var stickyNoteColorHex: String = StickyNoteOverlay.defaultColorHex
    var stickyNoteLined: Bool = true
    var stickyNoteIconSize: Double = StickyNoteOverlay.defaultCollapsedIconSize
    @Binding var overlaysByPage: [UUID: PageOverlaysPayload]
    @Binding var currentPageIndex: Int
    @Binding var zoomScale: CGFloat
    let onPersistPageOverlays: (UUID) -> Void
    let onAddPage: () -> Void
    var onPaneFocused: (() -> Void)? = nil
    var fitWidthOnAppear: Bool = false

    @State private var suppressAutoScrollForPage: Int? = nil
    @State private var isRestoringInitialScroll = false
    @State private var hasAppliedInitialScroll = false

    var body: some View {
        GeometryReader { viewportGeo in
            let maxBaseWidth = note.pages.map { pageSize(for: $0).width }.max() ?? note.paperSize.size.width
            let allowHorizontalScroll = (maxBaseWidth * zoomScale + 64) > viewportGeo.size.width + 1.0
            ScrollViewReader { proxy in
                ScrollView(allowHorizontalScroll ? [.horizontal, .vertical] : [.vertical]) {
                    VStack(spacing: 28) {
                        ForEach(Array(note.pages.enumerated()), id: \.element.id) { index, pageMeta in
                            let baseSize = pageSize(for: pageMeta)
                            let scaledW = baseSize.width * zoomScale
                            let scaledH = baseSize.height * zoomScale

                            ZStack(alignment: .topLeading) {
                                BlankPageRepresentable(
                                    noteID: note.id,
                                    pageID: pageMeta.id,
                                    template: pageMeta.templateOverride ?? note.template,
                                    theme: note.theme,
                                    toolMode: toolMode,
                                    zoomScale: zoomScale,
                                    cachedOverlays: overlaysByPage[pageMeta.id],
                                    settings: settings,
                                    session: session,
                                    onPaneFocused: onPaneFocused,
                                    onPageActivated: {
                                        suppressAutoScrollForPage = index
                                        currentPageIndex = index
                                    },
                                    onDoubleTapFit: {
                                        fitPageToWindow(viewportWidth: viewportGeo.size.width)
                                    }
                                )
                                .frame(width: baseSize.width, height: baseSize.height)

                                OverlayCanvasLayer(
                                    noteID: note.id,
                                    pageID: pageMeta.id,
                                    pageSize: baseSize,
                                    payload: bindingForPage(pageMeta.id),
                                    toolMode: toolMode,
                                    tapeColorHex: tapeColorHex,
                                    tapePattern: tapePattern,
                                    stickyNoteColorHex: stickyNoteColorHex,
                                    stickyNoteLined: stickyNoteLined,
                                    stickyNoteIconSize: stickyNoteIconSize,
                                    session: session,
                                    settings: settings,
                                    onChanged: { onPersistPageOverlays(pageMeta.id) }
                                )
                            }
                            .frame(width: baseSize.width, height: baseSize.height)
                            .scaleEffect(zoomScale, anchor: .topLeading)
                            .frame(width: scaledW, height: scaledH, alignment: .topLeading)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .shadow(color: .black.opacity(0.14), radius: 8, x: 0, y: 3)
                            .overlay(alignment: .bottomTrailing) {
                                Text("Page \(index + 1)")
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(StudioTheme.textPrimary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .studioFloatingCapsule(shadowRadius: 4)
                                    .padding(10)
                            }
                            .background(
                                GeometryReader { cardGeo in
                                    Color.clear.preference(
                                        key: BlankPageMidYPreferenceKey.self,
                                        value: [index: cardGeo.frame(in: .named("blankPagesScroll")).midY]
                                    )
                                }
                            )
                            .id(pageMeta.id)
                            .onTapGesture {
                                suppressAutoScrollForPage = index
                                currentPageIndex = index
                            }
                        }

                        Button(action: onAddPage) {
                            Label("Add Page", systemImage: "plus.rectangle.on.rectangle")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(StudioTheme.textPrimary)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 12)
                                .studioFloatingCapsule(shadowRadius: 6)
                        }
                        .padding(.bottom, 120)
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 20)
                    .frame(minWidth: viewportGeo.size.width)
                }
                .coordinateSpace(name: "blankPagesScroll")
                .background(
                    StudioTheme.canvas
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            fitPageToWindow(viewportWidth: viewportGeo.size.width)
                        }
                )
                .onPreferenceChange(BlankPageMidYPreferenceKey.self) { positions in
                    guard hasAppliedInitialScroll, !isRestoringInitialScroll, !positions.isEmpty else { return }
                    let viewportCenter = viewportGeo.size.height * 0.5
                    if let closest = positions.min(by: { abs($0.value - viewportCenter) < abs($1.value - viewportCenter) })?.key,
                       closest != currentPageIndex {
                        suppressAutoScrollForPage = closest
                        currentPageIndex = closest
                    }
                }
                .onAppear {
                    guard !hasAppliedInitialScroll else { return }
                    hasAppliedInitialScroll = true
                    if fitWidthOnAppear {
                        fitPageToWindow(viewportWidth: viewportGeo.size.width)
                    }
                    if currentPageIndex > 0, note.pages.indices.contains(currentPageIndex) {
                        let targetID = note.pages[currentPageIndex].id
                        isRestoringInitialScroll = true
                        DispatchQueue.main.async {
                            proxy.scrollTo(targetID, anchor: .top)
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                            proxy.scrollTo(targetID, anchor: .top)
                            isRestoringInitialScroll = false
                        }
                    }
                }
                .onChange(of: currentPageIndex) { _, newIdx in
                    if suppressAutoScrollForPage == newIdx {
                        suppressAutoScrollForPage = nil
                        return
                    }
                    if note.pages.indices.contains(newIdx) {
                        withAnimation {
                            proxy.scrollTo(note.pages[newIdx].id, anchor: .top)
                        }
                    }
                }
            }
        }
    }

    private func fitPageToWindow(viewportWidth: CGFloat) {
        let activePage = note.pages.indices.contains(currentPageIndex) ? note.pages[currentPageIndex] : nil
        let baseWidth = activePage.map { pageSize(for: $0).width } ?? note.paperSize.size.width
        let target = max(0.5, min(2.5, max(200, viewportWidth - 48) / max(1, baseWidth)))
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            zoomScale = target
        }
    }

    private func pageSize(for page: PageMeta) -> CGSize {
        let base = note.paperSize.size
        if page.rotation == 90 || page.rotation == 270 {
            return CGSize(width: base.height, height: base.width)
        }
        return base
    }

    private func bindingForPage(_ pageID: UUID) -> Binding<PageOverlaysPayload> {
        Binding(
            get: { overlaysByPage[pageID] ?? NoteFileStore.shared.loadOverlays(noteID: note.id, pageID: pageID) },
            set: { overlaysByPage[pageID] = $0 }
        )
    }
}

private struct BlankPageRepresentable: UIViewRepresentable {
    let noteID: UUID
    let pageID: UUID
    let template: PaperTemplate
    let theme: PaperTheme
    let toolMode: EditorToolMode
    let zoomScale: CGFloat
    let cachedOverlays: PageOverlaysPayload?
    let settings: AppSettings
    let session: EditorSessionController
    let onPaneFocused: (() -> Void)?
    let onPageActivated: () -> Void
    let onDoubleTapFit: () -> Void

    func makeUIView(context: Context) -> SinglePageCanvasUIView {
        let view = SinglePageCanvasUIView(pageID: pageID)
        view.noteID = noteID
        view.showTemplateBackground = true
        view.applyTemplate(template, theme: theme)
        view.applyInkStrokes(NoteFileStore.shared.loadInkStrokes(noteID: noteID, pageID: pageID))
        view.applyHighlights(NoteFileStore.shared.loadHighlights(noteID: noteID, pageID: pageID))
        view.snapshotOverlaysProvider = { [noteID, pageID, cachedOverlays] in
            (noteID, cachedOverlays ?? NoteFileStore.shared.loadOverlays(noteID: noteID, pageID: pageID))
        }
        view.onInkStrokesChanged = { strokes in
            try? NoteFileStore.shared.saveInkStrokes(strokes, noteID: noteID, pageID: pageID)
        }
        view.onHighlightsChanged = { strokes in
            try? NoteFileStore.shared.saveHighlights(strokes, noteID: noteID, pageID: pageID)
        }
        view.onPageBecameActive = { [weak view] in
            guard let view else { return }
            session.registerPageView(view, pencilOnly: settings.pencilOnlyDrawing, makeActive: true)
            onPageActivated()
            onPaneFocused?()
        }
        view.onDidEndUsingTool = {
            session.handleDidEndUsingTool(autoDeselectEraser: settings.autoDeselectEraser)
        }
        view.onPencilDoubleTap = {
            session.toggleEraserFromPencilDoubleTap()
        }
        view.onDoubleTapFitToWindow = onDoubleTapFit
        configureBehavior(view)
        DispatchQueue.main.async {
            session.registerPageView(view, pencilOnly: settings.pencilOnlyDrawing, makeActive: false)
        }
        return view
    }

    func updateUIView(_ uiView: SinglePageCanvasUIView, context: Context) {
        uiView.applyTemplate(template, theme: theme)
        uiView.snapshotOverlaysProvider = { [noteID, pageID, cachedOverlays] in
            (noteID, cachedOverlays ?? NoteFileStore.shared.loadOverlays(noteID: noteID, pageID: pageID))
        }
        uiView.onDoubleTapFitToWindow = onDoubleTapFit
        uiView.onPageBecameActive = { [weak uiView] in
            guard let uiView else { return }
            session.registerPageView(uiView, pencilOnly: settings.pencilOnlyDrawing, makeActive: true)
            onPageActivated()
            onPaneFocused?()
        }
        configureBehavior(uiView)
    }

    private func configureBehavior(_ view: SinglePageCanvasUIView) {
        view.applySessionConfig(session: session, settings: settings, isDarkPaper: theme.isDark)
        view.setRenderZoomScale(zoomScale)
        view.isUserInteractionEnabled = (toolMode == .draw)
    }
}
