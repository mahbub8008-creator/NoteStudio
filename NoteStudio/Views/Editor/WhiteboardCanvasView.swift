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
    @Binding var overlaysByPage: [UUID: PageOverlaysPayload]
    let onPersistPageOverlays: (UUID) -> Void
    var onPaneFocused: (() -> Void)? = nil

    @State private var canvasSize = CGSize(width: 2400, height: 2400)
    @State private var currentZoom: CGFloat = 1.0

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

        let container = UIView(frame: CGRect(origin: .zero, size: canvasSize))
        let pageView = SinglePageCanvasUIView(pageID: pageID)
        pageView.frame = container.bounds
        pageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        pageView.applyTemplate(template, theme: theme)
        pageView.applyDrawing(NoteFileStore.shared.loadDrawing(noteID: noteID, pageID: pageID))
        pageView.applyHighlights(NoteFileStore.shared.loadHighlights(noteID: noteID, pageID: pageID))

        let overlayHost = UIHostingController(rootView: makeOverlayView())
        overlayHost.view.backgroundColor = .clear
        overlayHost.view.frame = container.bounds
        overlayHost.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]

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
        ThumbRejectionGestureRecognizer.installIfNeeded(on: scroll)

        pageView.onDrawingChanged = { [weak coordinator = context.coordinator] drawing in
            try? NoteFileStore.shared.saveDrawing(drawing, noteID: noteID, pageID: pageID)
            coordinator?.expandCanvasIfNeeded(strokeBounds: drawing.bounds)
        }
        pageView.onHighlightsChanged = { strokes in
            try? NoteFileStore.shared.saveHighlights(strokes, noteID: noteID, pageID: pageID)
        }
        pageView.onCanvasBecameActive = { canvas in
            session.registerCanvas(canvas, singlePageView: pageView, pencilOnly: settings.pencilOnlyDrawing, makeActive: true)
            onPaneFocused?()
        }
        pageView.onDidEndUsingTool = {
            session.handleDidEndUsingTool(autoDeselectEraser: settings.autoDeselectEraser)
        }
        pageView.onPencilDoubleTap = {
            session.toggleEraserFromPencilDoubleTap()
        }

        updatePageViewConfig(pageView)
        DispatchQueue.main.async {
            session.registerCanvas(pageView.canvasView, singlePageView: pageView, pencilOnly: settings.pencilOnlyDrawing, makeActive: false)
            // Center initial viewport
            let offsetX = max(0, (canvasSize.width - scroll.bounds.width) / 2)
            let offsetY = max(0, (canvasSize.height - scroll.bounds.height) / 3)
            scroll.setContentOffset(CGPoint(x: offsetX, y: offsetY), animated: false)
        }

        return scroll
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        context.coordinator.parent = self
        scrollView.backgroundColor = theme.backgroundColor

        if let container = context.coordinator.containerView, container.bounds.size != canvasSize {
            container.frame = CGRect(origin: .zero, size: canvasSize)
            scrollView.contentSize = canvasSize
        }
        if let pageView = context.coordinator.pageView {
            pageView.applyTemplate(template, theme: theme)
            updatePageViewConfig(pageView)
        }
        if let host = context.coordinator.overlayHost {
            host.rootView = makeOverlayView()
            host.view.isUserInteractionEnabled = (toolMode != .draw)
        }
        if abs(scrollView.zoomScale - currentZoom) > 0.01, currentZoom == 1.0 {
            scrollView.setZoomScale(1.0, animated: true)
        }
    }

    private func updatePageViewConfig(_ pageView: SinglePageCanvasUIView) {
        pageView.applySessionConfig(session: session, settings: settings, isDarkPaper: theme.isDark)
        pageView.isUserInteractionEnabled = (toolMode == .draw)
    }

    private func makeOverlayView() -> OverlayCanvasLayer {
        OverlayCanvasLayer(
            noteID: noteID,
            pageSize: canvasSize,
            payload: $payload,
            toolMode: toolMode,
            tapeColorHex: tapeColorHex,
            tapePattern: tapePattern,
            onChanged: onPersistOverlays
        )
    }

    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        var parent: WhiteboardScrollRepresentable
        weak var scrollView: UIScrollView?
        weak var containerView: UIView?
        weak var pageView: SinglePageCanvasUIView?
        weak var doubleTapGesture: UITapGestureRecognizer?
        var overlayHost: UIHostingController<OverlayCanvasLayer>?

        init(parent: WhiteboardScrollRepresentable) {
            self.parent = parent
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            containerView
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            parent.currentZoom = scrollView.zoomScale
        }

        @objc func handleDoubleTapFitToWindow(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended,
                  let scrollView,
                  scrollView.bounds.width > 0,
                  scrollView.bounds.height > 0 else { return }

            var contentRect = CGRect.null
            if let pageView {
                let drawingBounds = pageView.canvasView.drawing.bounds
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
                payload.stickyNotes.map { $0.frame.cgRect } +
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
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            if gestureRecognizer === doubleTapGesture || otherGestureRecognizer === doubleTapGesture {
                if gestureRecognizer is ThumbRejectionGestureRecognizer || otherGestureRecognizer is ThumbRejectionGestureRecognizer {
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
