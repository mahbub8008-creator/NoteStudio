import PencilKit
import SwiftUI
import UIKit

/// Infinite zoomable whiteboard canvas (1.9) that expands dynamically as strokes approach any boundary.
struct WhiteboardCanvasView: View {
    let note: NoteDocument
    let session: EditorSessionController
    @Environment(AppSettings.self) private var settings

    let toolMode: EditorToolMode
    let tapeColorHex: String
    let tapePattern: TapePattern
    let stickyNoteColorHex: String
    let stickyNoteLined: Bool
    let stickyNoteIconSize: Double
    @Binding var overlaysByPage: [UUID: PageOverlaysPayload]
    let onPersistPageOverlays: (UUID) -> Void
    var onPaneFocused: (() -> Void)? = nil

    @State private var canvasSize: CGSize
    @State private var currentZoom: CGFloat

    init(
        note: NoteDocument,
        session: EditorSessionController,
        toolMode: EditorToolMode,
        tapeColorHex: String,
        tapePattern: TapePattern,
        stickyNoteColorHex: String = StickyNoteOverlay.defaultColorHex,
        stickyNoteLined: Bool = true,
        stickyNoteIconSize: Double = StickyNoteOverlay.defaultCollapsedIconSize,
        overlaysByPage: Binding<[UUID: PageOverlaysPayload]>,
        onPersistPageOverlays: @escaping (UUID) -> Void,
        onPaneFocused: (() -> Void)? = nil
    ) {
        self.note = note
        self.session = session
        self.toolMode = toolMode
        self.tapeColorHex = tapeColorHex
        self.tapePattern = tapePattern
        self.stickyNoteColorHex = stickyNoteColorHex
        self.stickyNoteLined = stickyNoteLined
        self.stickyNoteIconSize = stickyNoteIconSize
        self._overlaysByPage = overlaysByPage
        self.onPersistPageOverlays = onPersistPageOverlays
        self.onPaneFocused = onPaneFocused

        let pid = note.pages.first?.id ?? note.id
        let loaded = NoteFileStore.shared.loadOverlays(noteID: note.id, pageID: pid)
        if let sz = loaded.whiteboardSize {
            self._canvasSize = State(initialValue: CGSize(width: max(2400, sz.width), height: max(2400, sz.height)))
        } else {
            self._canvasSize = State(initialValue: CGSize(width: 2400, height: 2400))
        }

        let savedView = NoteFileStore.shared.loadViewState(for: note.id)
        if let savedZoom = savedView?.zoomScale, savedZoom.isFinite, savedZoom > 0 {
            self._currentZoom = State(initialValue: min(max(CGFloat(savedZoom), 0.25), 4.0))
        } else {
            self._currentZoom = State(initialValue: 1.0)
        }
    }

    private var pageID: UUID {
        note.pages.first?.id ?? note.id
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            WhiteboardScrollRepresentable(
                noteID: note.id,
                pageID: pageID,
                template: note.template,
                theme: note.theme,
                toolMode: toolMode,
                tapeColorHex: tapeColorHex,
                tapePattern: tapePattern,
                stickyNoteColorHex: stickyNoteColorHex,
                stickyNoteLined: stickyNoteLined,
                stickyNoteIconSize: stickyNoteIconSize,
                settings: settings,
                session: session,
                canvasSize: $canvasSize,
                currentZoom: $currentZoom,
                payload: Binding(
                    get: { overlaysByPage[pageID] ?? NoteFileStore.shared.loadOverlays(noteID: note.id, pageID: pageID) },
                    set: { overlaysByPage[pageID] = $0 }
                ),
                onPersistOverlays: { onPersistPageOverlays(pageID) },
                onPaneFocused: onPaneFocused
            )

            HStack(spacing: 10) {
                Text("\(Int(currentZoom * 100))%")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(StudioTheme.textPrimary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .studioFloatingCapsule(shadowRadius: 6)

                Button("Reset 100%") {
                    currentZoom = 1.0
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(StudioTheme.textPrimary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .studioFloatingCapsule(shadowRadius: 6)
            }
            .padding(16)
        }
        .onAppear {
            let loaded = NoteFileStore.shared.loadOverlays(noteID: note.id, pageID: pageID)
            if let sz = loaded.whiteboardSize {
                canvasSize = CGSize(width: max(2400, sz.width), height: max(2400, sz.height))
            }
        }
    }
}

private struct WhiteboardScrollRepresentable: UIViewRepresentable {
    let noteID: UUID
    let pageID: UUID
    let template: PaperTemplate
    let theme: PaperTheme
    let toolMode: EditorToolMode
    let tapeColorHex: String
    let tapePattern: TapePattern
    let stickyNoteColorHex: String
    let stickyNoteLined: Bool
    let stickyNoteIconSize: Double
    let settings: AppSettings
    let session: EditorSessionController
    @Binding var canvasSize: CGSize
    @Binding var currentZoom: CGFloat
    @Binding var payload: PageOverlaysPayload
    let onPersistOverlays: () -> Void
    let onPaneFocused: (() -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.delegate = context.coordinator
        scroll.minimumZoomScale = 0.25
        scroll.maximumZoomScale = 4.0
        scroll.bouncesZoom = true
        scroll.backgroundColor = theme.backgroundColor

        let container = WhiteboardContainerView(frame: CGRect(origin: .zero, size: canvasSize))
        let pageView = SinglePageCanvasUIView(pageID: pageID)
        pageView.noteID = noteID
        pageView.frame = container.bounds
        pageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        pageView.applyTemplate(template, theme: theme)
        pageView.applyInkStrokes(NoteFileStore.shared.loadInkStrokes(noteID: noteID, pageID: pageID))
        pageView.applyHighlights(NoteFileStore.shared.loadHighlights(noteID: noteID, pageID: pageID))

        let overlayHost = UIHostingController(rootView: makeOverlayView())
        overlayHost.view.backgroundColor = .clear
        overlayHost.view.frame = container.bounds
        overlayHost.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlayHost.view.isUserInteractionEnabled = (toolMode != .draw) || !payload.stickyNotes.isEmpty

        container.pageView = pageView
        container.overlayView = overlayHost.view
        container.updateRouting(toolMode: toolMode, payload: payload)
        container.addSubview(pageView)
        container.addSubview(overlayHost.view)
        scroll.addSubview(container)
        scroll.contentSize = canvasSize

        context.coordinator.scrollView = scroll
        context.coordinator.containerView = container
        context.coordinator.pageView = pageView
        context.coordinator.overlayHost = overlayHost

        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDoubleTapFitToWindow(_:))
        )
        doubleTap.numberOfTapsRequired = 2
        doubleTap.numberOfTouchesRequired = 1
        doubleTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        doubleTap.cancelsTouchesInView = false
        doubleTap.delaysTouchesBegan = false
        doubleTap.delaysTouchesEnded = false
        doubleTap.delegate = context.coordinator
        scroll.addGestureRecognizer(doubleTap)
        context.coordinator.doubleTapGesture = doubleTap
        PalmRejectionGestureRecognizer.installIfNeeded(on: scroll)

        pageView.onInkStrokesChanged = { strokes in
            try? NoteFileStore.shared.saveInkStrokes(strokes, noteID: noteID, pageID: pageID)
        }
        pageView.onHighlightsChanged = { strokes in
            try? NoteFileStore.shared.saveHighlights(strokes, noteID: noteID, pageID: pageID)
        }
        pageView.onStrokeApproachedEdge = { [weak coordinator = context.coordinator] bounds in
            coordinator?.expandCanvasIfNeeded(strokeBounds: bounds)
        }
        pageView.onPageBecameActive = { [weak pageView] in
            guard let pageView else { return }
            session.registerPageView(pageView, pencilOnly: settings.pencilOnlyDrawing, makeActive: true)
            onPaneFocused?()
        }
        pageView.onDidEndUsingTool = {
            session.handleDidEndUsingTool(autoDeselectEraser: settings.autoDeselectEraser)
        }
        pageView.onPencilDoubleTap = {
            session.toggleEraserFromPencilDoubleTap()
        }
        pageView.snapshotOverlaysProvider = { [weak coordinator = context.coordinator] in
            guard let parent = coordinator?.parent else { return nil }
            return (parent.noteID, parent.payload)
        }

        updatePageViewConfig(pageView)

        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.handleAppWillBackground(_:)),
            name: UIApplication.willResignActiveNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.handleAppWillBackground(_:)),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.handleAppWillBackground(_:)),
            name: UIApplication.willTerminateNotification,
            object: nil
        )

        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                session.registerPageView(pageView, pencilOnly: settings.pencilOnlyDrawing, makeActive: false)
                context.coordinator.restoreInitialViewportIfNeeded(in: scroll)
            }
        }

        return scroll
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        context.coordinator.parent = self
        scrollView.backgroundColor = theme.backgroundColor

        if let container = context.coordinator.containerView {
            if container.bounds.size != canvasSize {
                container.frame = CGRect(origin: .zero, size: canvasSize)
                scrollView.contentSize = canvasSize
            }
            container.updateRouting(toolMode: toolMode, payload: payload)
        }
        if let pageView = context.coordinator.pageView {
            pageView.applyTemplate(template, theme: theme)
            updatePageViewConfig(pageView)
        }
        if let host = context.coordinator.overlayHost {
            host.rootView = makeOverlayView()
            host.view.isUserInteractionEnabled = (toolMode != .draw) || !payload.stickyNotes.isEmpty
        }
        if !context.coordinator.hasRestoredInitialViewport {
            context.coordinator.restoreInitialViewportIfNeeded(in: scrollView)
        } else if abs(scrollView.zoomScale - currentZoom) > 0.01, currentZoom == 1.0 {
            scrollView.setZoomScale(1.0, animated: true)
        }
    }

    static func dismantleUIView(_ uiView: UIScrollView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
        coordinator.saveCurrentViewportState()
        if let pageView = coordinator.pageView {
            coordinator.parent.session.unregisterPageView(pageView)
        }
    }

    private func updatePageViewConfig(_ pageView: SinglePageCanvasUIView) {
        pageView.applySessionConfig(session: session, settings: settings, isDarkPaper: theme.isDark)
        pageView.isUserInteractionEnabled = (toolMode == .draw)
    }

    private func makeOverlayView() -> OverlayCanvasLayer {
        OverlayCanvasLayer(
            noteID: noteID,
            pageID: pageID,
            pageSize: canvasSize,
            payload: $payload,
            toolMode: toolMode,
            tapeColorHex: tapeColorHex,
            tapePattern: tapePattern,
            stickyNoteColorHex: stickyNoteColorHex,
            stickyNoteLined: stickyNoteLined,
            stickyNoteIconSize: stickyNoteIconSize,
            session: session,
            settings: settings,
            onChanged: onPersistOverlays
        )
    }

    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        var parent: WhiteboardScrollRepresentable
        weak var scrollView: UIScrollView?
        weak var containerView: WhiteboardContainerView?
        weak var pageView: SinglePageCanvasUIView?
        weak var doubleTapGesture: UITapGestureRecognizer?
        var overlayHost: UIHostingController<OverlayCanvasLayer>?
        var hasRestoredInitialViewport = false

        init(parent: WhiteboardScrollRepresentable) {
            self.parent = parent
        }

        @MainActor
        func restoreInitialViewportIfNeeded(in scroll: UIScrollView) {
            guard !hasRestoredInitialViewport,
                  scroll.bounds.width > 1,
                  scroll.bounds.height > 1 else {
                return
            }
            hasRestoredInitialViewport = true

            if let saved = NoteFileStore.shared.loadViewState(for: parent.noteID) {
                if let savedZoom = saved.zoomScale, savedZoom.isFinite, savedZoom > 0 {
                    let clampedZoom = min(max(CGFloat(savedZoom), scroll.minimumZoomScale), scroll.maximumZoomScale)
                    scroll.setZoomScale(clampedZoom, animated: false)
                    parent.currentZoom = clampedZoom
                    pageView?.setRenderZoomScale(clampedZoom)
                }
                if let anchorX = saved.viewportAnchorX,
                   let anchorY = saved.viewportAnchorY,
                   anchorX.isFinite,
                   anchorY.isFinite {
                    let scale = scroll.zoomScale
                    let desired = CGPoint(
                        x: CGFloat(anchorX) * scale - scroll.bounds.width * 0.5,
                        y: CGFloat(anchorY) * scale - scroll.bounds.height * 0.5
                    )
                    let clamped = PDFAnnotatedCanvasView.clampedContentOffset(
                        desired,
                        contentSize: scroll.contentSize,
                        boundsSize: scroll.bounds.size,
                        adjustedContentInset: scroll.adjustedContentInset
                    )
                    scroll.setContentOffset(clamped, animated: false)
                    return
                }
            }

            let offsetX = max(0, (scroll.contentSize.width - scroll.bounds.width) / 2)
            let offsetY = max(0, (scroll.contentSize.height - scroll.bounds.height) / 3)
            scroll.setContentOffset(CGPoint(x: offsetX, y: offsetY), animated: false)
        }

        @MainActor
        func saveCurrentViewportState() {
            guard hasRestoredInitialViewport,
                  let scroll = scrollView,
                  scroll.bounds.width > 1,
                  scroll.bounds.height > 1,
                  scroll.zoomScale.isFinite,
                  scroll.zoomScale > 0 else {
                return
            }
            let centerX = (scroll.contentOffset.x + scroll.bounds.width * 0.5) / scroll.zoomScale
            let centerY = (scroll.contentOffset.y + scroll.bounds.height * 0.5) / scroll.zoomScale
            guard centerX.isFinite, centerY.isFinite else { return }

            let state = NoteViewState(
                lastPageIndex: 0,
                lastPageID: parent.pageID,
                zoomScale: Double(scroll.zoomScale),
                usesAutoScale: false,
                viewportAnchorX: Double(centerX),
                viewportAnchorY: Double(centerY)
            )
            NoteFileStore.shared.saveViewState(state, for: parent.noteID)
        }

        @objc func handleAppWillBackground(_ notification: Notification) {
            MainActor.assumeIsolated {
                saveCurrentViewportState()
            }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            containerView
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            parent.currentZoom = scrollView.zoomScale
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            MainActor.assumeIsolated {
                parent.currentZoom = scrollView.zoomScale
                pageView?.setRenderZoomScale(scrollView.zoomScale)
                saveCurrentViewportState()
            }
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate {
                MainActor.assumeIsolated {
                    saveCurrentViewportState()
                }
            }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            MainActor.assumeIsolated {
                saveCurrentViewportState()
            }
        }

        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
            MainActor.assumeIsolated {
                saveCurrentViewportState()
            }
        }

        @objc func handleDoubleTapFitToWindow(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended,
                  let scrollView,
                  scrollView.bounds.width > 0,
                  scrollView.bounds.height > 0 else { return }

            var contentRect = CGRect.null
            if let pageView {
                let drawingBounds = pageView.penCanvasView.contentBounds
                if !drawingBounds.isNull && !drawingBounds.isEmpty {
                    contentRect = contentRect.union(drawingBounds)
                }
                for stroke in pageView.highlightStrokes {
                    let b = stroke.boundingBox
                    if !b.isNull && !b.isEmpty {
                        contentRect = contentRect.union(b)
                    }
                }
            }

            let payload = parent.payload
            let overlayFrames =
                payload.textBoxes.map { $0.frame.cgRect } +
                payload.stickyNotes.map { $0.displayRect } +
                payload.images.map { $0.frame.cgRect } +
                payload.stickers.map { $0.frame.cgRect } +
                payload.tapeStrips.map { $0.frame.cgRect }
            for frame in overlayFrames where !frame.isNull && !frame.isEmpty {
                contentRect = contentRect.union(frame)
            }

            if !contentRect.isNull && !contentRect.isEmpty {
                let canvasBounds = CGRect(origin: .zero, size: parent.canvasSize)
                let padded = contentRect.insetBy(dx: -48, dy: -48).intersection(canvasBounds)
                scrollView.zoom(to: padded.isEmpty ? contentRect : padded, animated: true)
            } else {
                let fitW = scrollView.bounds.width / max(1, parent.canvasSize.width)
                let fitH = scrollView.bounds.height / max(1, parent.canvasSize.height)
                let fitScale = max(scrollView.minimumZoomScale, min(1.0, min(fitW, fitH)))
                scrollView.setZoomScale(fitScale, animated: true)
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if gestureRecognizer === doubleTapGesture {
                guard touch.type == .direct else { return false }
                if touch.view is UIControl || touch.view is UITextView || touch.view is UITextField {
                    return false
                }
                if let container = containerView, container.containsStickyNote(at: touch.location(in: container)) {
                    return false
                }
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            if gestureRecognizer === doubleTapGesture || otherGestureRecognizer === doubleTapGesture {
                if gestureRecognizer is PalmRejectionGestureRecognizer || otherGestureRecognizer is PalmRejectionGestureRecognizer {
                    return false
                }
                return true
            }
            return false
        }

        func expandCanvasIfNeeded(strokeBounds: CGRect) {
            guard !strokeBounds.isEmpty else { return }
            var nextSize = parent.canvasSize
            let edgeMargin: CGFloat = 240
            let step: CGFloat = 1000
            var expanded = false

            if strokeBounds.maxX > nextSize.width - edgeMargin {
                nextSize.width += step
                expanded = true
            }
            if strokeBounds.maxY > nextSize.height - edgeMargin {
                nextSize.height += step
                expanded = true
            }
            guard expanded else { return }

            parent.canvasSize = nextSize
            var updated = parent.payload
            updated.setWhiteboardSize(nextSize)
            parent.payload = updated
            parent.onPersistOverlays()
        }
    }
}

private final class WhiteboardContainerView: UIView {
    weak var pageView: SinglePageCanvasUIView?
    weak var overlayView: UIView?
    private var toolMode: EditorToolMode = .draw
    private var stickyNoteHitRects: [CGRect] = []

    func updateRouting(toolMode: EditorToolMode, payload: PageOverlaysPayload) {
        self.toolMode = toolMode
        self.stickyNoteHitRects = payload.stickyNotes.map { sticky in
            if sticky.isCollapsed {
                let rect = sticky.displayRect
                return CGRect(
                    x: rect.minX - 10,
                    y: rect.minY - 10,
                    width: rect.width + 32,
                    height: rect.height + 32
                )
            }
            return sticky.displayRect.insetBy(dx: -10, dy: -10)
        }
    }

    func containsStickyNote(at point: CGPoint) -> Bool {
        stickyNoteHitRects.contains { $0.contains(point) }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if toolMode == .draw {
            if containsStickyNote(at: point), let overlayView {
                return overlayView.hitTest(convert(point, to: overlayView), with: event)
            }
            if let pageView {
                return pageView.hitTest(convert(point, to: pageView), with: event)
            }
            return nil
        }
        if let overlayView {
            return overlayView.hitTest(convert(point, to: overlayView), with: event)
        }
        return super.hitTest(point, with: event)
    }
}
