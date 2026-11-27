import PDFKit
import PencilKit
import SwiftUI
import UIKit

struct PDFAnnotatedCanvasView: UIViewRepresentable {
    let note: NoteDocument
    let session: EditorSessionController
    @Environment(AppSettings.self) private var settings

    let toolMode: EditorToolMode
    let tapeColorHex: String
    let tapePattern: TapePattern
    @Binding var overlaysByPage: [UUID: PageOverlaysPayload]
    @Binding var currentPageIndex: Int
    let documentReloadToken: Int
    let onPersistPageOverlays: (UUID) -> Void
    var onPaneFocused: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.autoScales = true
        pdfView.usePageViewController(false)
        pdfView.backgroundColor = UIColor.systemGroupedBackground
        pdfView.pageOverlayViewProvider = context.coordinator
        pdfView.isInMarkupMode = true

        context.coordinator.pdfView = pdfView
        loadDocument(into: pdfView, coordinator: context.coordinator)

        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.handlePageChanged(_:)),
            name: .PDFViewPageChanged,
            object: pdfView
        )
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.handleAnnotationHit(_:)),
            name: .PDFViewAnnotationHit,
            object: pdfView
        )
        return pdfView
    }

    func updateUIView(_ pdfView: PDFView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.lastReloadToken != documentReloadToken {
            context.coordinator.lastReloadToken = documentReloadToken
            context.coordinator.overlayContainers.removeAll()
            loadDocument(into: pdfView, coordinator: context.coordinator)
        }

        if let doc = pdfView.document,
           let targetPage = doc.page(at: currentPageIndex),
           pdfView.currentPage !== targetPage,
           context.coordinator.lastNavigatedPageIndex != currentPageIndex {
            context.coordinator.lastNavigatedPageIndex = currentPageIndex
            pdfView.go(to: targetPage)
        }

        context.coordinator.refreshAllContainers()
    }

    static func dismantleUIView(_ uiView: PDFView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
        coordinator.savePDFAnnotationsToDisk()
    }

    private func loadDocument(into pdfView: PDFView, coordinator: Coordinator) {
        let url = NoteFileStore.shared.sourcePDFURL(for: note.id)
        if let doc = PDFDocument(url: url) {
            pdfView.document = doc
            if doc.pageCount > 0, let page = doc.page(at: min(currentPageIndex, doc.pageCount - 1)) {
                pdfView.go(to: page)
            }
        }
        coordinator.lastReloadToken = documentReloadToken
    }

    // NOTE: Coordinator intentionally omits @MainActor class annotation for Objective-C protocol witness compatibility.
    final class Coordinator: NSObject, PDFPageOverlayViewProvider {
        var parent: PDFAnnotatedCanvasView
        weak var pdfView: PDFView?
        var lastReloadToken: Int = -1
        var lastNavigatedPageIndex: Int = 0
        var overlayContainers: [UUID: PDFPageOverlayContainer] = [:]

        init(parent: PDFAnnotatedCanvasView) {
            self.parent = parent
        }

        func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> UIView? {
            MainActor.assumeIsolated {
                guard let doc = view.document else { return nil }
                let pageIndex = doc.index(for: page)
                let pages = parent.note.pages
                guard pages.indices.contains(pageIndex) else { return nil }
                let pageID = pages[pageIndex].id

                if let existing = overlayContainers[pageID] {
                    configureContainer(existing, pageID: pageID)
                    return existing
                }

                let container = PDFPageOverlayContainer(pageID: pageID, pageSize: page.bounds(for: .mediaBox).size)
                configureContainer(container, pageID: pageID)
                overlayContainers[pageID] = container
                return container
            }
        }

        func pdfView(_ pdfView: PDFView, willEndDisplayingOverlayView overlayView: UIView, for page: PDFPage) {
            MainActor.assumeIsolated {
                if let container = overlayView as? PDFPageOverlayContainer {
                    try? NoteFileStore.shared.saveDrawing(
                        container.canvasContainer.canvasView.drawing,
                        noteID: parent.note.id,
                        pageID: container.pageID
                    )
                }
                savePDFAnnotationsToDisk()
            }
        }

        @MainActor
        private func configureContainer(_ container: PDFPageOverlayContainer, pageID: UUID) {
            let noteID = parent.note.id
            let settings = parent.settings
            let session = parent.session

            container.toolMode = parent.toolMode
            container.canvasContainer.showTemplateBackground = false
            container.canvasContainer.autoShapeEnabled = settings.autoShapeEnabled
            container.canvasContainer.stabilizationStrength = settings.stabilizationStrength
            container.canvasContainer.inkLineStyle = settings.inkLineStyle
            container.canvasContainer.doubleTapTogglesEraser = settings.doubleTapTogglesEraser
            container.canvasContainer.showHoverPreview = settings.showHoverPreview
            container.canvasContainer.canvasView.drawingPolicy = settings.pencilOnlyDrawing ? .pencilOnly : .anyInput
            container.canvasContainer.canvasView.tool = session.currentPKTool
            container.canvasContainer.canvasView.isRulerActive = session.isRulerActive

            if container.needsInitialLoad {
                container.needsInitialLoad = false
                container.canvasContainer.applyDrawing(NoteFileStore.shared.loadDrawing(noteID: noteID, pageID: pageID))
                container.canvasContainer.onDrawingChanged = { drawing in
                    try? NoteFileStore.shared.saveDrawing(drawing, noteID: noteID, pageID: pageID)
                }
                container.canvasContainer.onCanvasBecameActive = { [weak self] canvas in
                    session.registerCanvas(canvas, singlePageView: container.canvasContainer, pencilOnly: settings.pencilOnlyDrawing, makeActive: true)
                    self?.parent.onPaneFocused?()
                }
                container.canvasContainer.onDidEndUsingTool = {
                    session.handleDidEndUsingTool(autoDeselectEraser: settings.autoDeselectEraser)
                }
                container.canvasContainer.onPencilDoubleTap = {
                    session.toggleEraserFromPencilDoubleTap()
                }
                DispatchQueue.main.async {
                    session.registerCanvas(
                        container.canvasContainer.canvasView,
                        singlePageView: container.canvasContainer,
                        pencilOnly: settings.pencilOnlyDrawing,
                        makeActive: false
                    )
                }
            }

            let currentPayload = parent.overlaysByPage[pageID] ?? NoteFileStore.shared.loadOverlays(noteID: noteID, pageID: pageID)
            container.updateOverlayPayload(
                currentPayload,
                noteID: noteID,
                toolMode: parent.toolMode,
                tapeColorHex: parent.tapeColorHex,
                tapePattern: parent.tapePattern,
                onPayloadChange: { [weak self] updated in
                    self?.parent.overlaysByPage[pageID] = updated
                    self?.parent.onPersistPageOverlays(pageID)
                }
            )
        }

        @MainActor
        func refreshAllContainers() {
            for (pageID, container) in overlayContainers {
                configureContainer(container, pageID: pageID)
            }
        }

        @MainActor
        func savePDFAnnotationsToDisk() {
            guard let doc = pdfView?.document else { return }
            let url = NoteFileStore.shared.sourcePDFURL(for: parent.note.id)
            doc.write(to: url)
        }

        @objc func handlePageChanged(_ notification: Notification) {
            MainActor.assumeIsolated {
                guard let pdfView,
                      let doc = pdfView.document,
                      let current = pdfView.currentPage else { return }
                let idx = doc.index(for: current)
                if idx != NSNotFound && idx != parent.currentPageIndex {
                    lastNavigatedPageIndex = idx
                    parent.currentPageIndex = idx
                }
            }
        }

        @objc func handleAnnotationHit(_ notification: Notification) {
            MainActor.assumeIsolated {
                savePDFAnnotationsToDisk()
            }
        }
    }
}

final class PDFPageOverlayContainer: UIView {
    let pageID: UUID
    let pageSize: CGSize
    let canvasContainer: SinglePageCanvasUIView
    var needsInitialLoad = true
    var toolMode: EditorToolMode = .draw {
        didSet { updateInteractionRouting() }
    }

    private var overlayFrames: [CGRect] = []
    private var hostingController: UIHostingController<OverlayCanvasLayer>?

    init(pageID: UUID, pageSize: CGSize) {
        self.pageID = pageID
        self.pageSize = pageSize
        self.canvasContainer = SinglePageCanvasUIView(pageID: pageID)
        super.init(frame: CGRect(origin: .zero, size: pageSize))
        backgroundColor = .clear
        isOpaque = false

        canvasContainer.showTemplateBackground = false
        canvasContainer.frame = bounds
        canvasContainer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(canvasContainer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateOverlayPayload(
        _ payload: PageOverlaysPayload,
        noteID: UUID,
        toolMode: EditorToolMode,
        tapeColorHex: String,
        tapePattern: TapePattern,
        onPayloadChange: @escaping (PageOverlaysPayload) -> Void
    ) {
        self.toolMode = toolMode
        self.overlayFrames = collectFrames(from: payload)

        let binding = Binding<PageOverlaysPayload>(
            get: { payload },
            set: { newValue in onPayloadChange(newValue) }
        )

        let rootView = OverlayCanvasLayer(
            noteID: noteID,
            pageSize: pageSize,
            payload: binding,
            toolMode: toolMode,
            tapeColorHex: tapeColorHex,
            tapePattern: tapePattern,
            onChanged: { }
        )

        if let hostingController {
            hostingController.rootView = rootView
        } else {
            let host = UIHostingController(rootView: rootView)
            host.view.backgroundColor = .clear
            host.view.frame = bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(host.view)
            self.hostingController = host
        }
        updateInteractionRouting()
    }

    private func updateInteractionRouting() {
        canvasContainer.isUserInteractionEnabled = (toolMode == .draw)
        hostingController?.view.isUserInteractionEnabled = (toolMode != .draw)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        switch toolMode {
        case .draw:
            return canvasContainer.hitTest(convert(point, to: canvasContainer), with: event)
        case .text, .tape:
            return hostingController?.view.hitTest(convert(point, to: hostingController?.view ?? self), with: event)
        case .formAndSelect:
            // Only intercept taps targeting our custom overlays; pass empty areas to PDFView for forms & text selection.
            let hitOverlay = overlayFrames.contains { $0.insetBy(dx: -14, dy: -14).contains(point) }
            if hitOverlay, let hostView = hostingController?.view {
                return hostView.hitTest(convert(point, to: hostView), with: event)
            }
            return nil
        }
    }

    private func collectFrames(from payload: PageOverlaysPayload) -> [CGRect] {
        var rects: [CGRect] = []
        rects.append(contentsOf: payload.images.map { $0.frame.cgRect })
        rects.append(contentsOf: payload.stickers.map { $0.frame.cgRect })
        rects.append(contentsOf: payload.stickyNotes.map { $0.frame.cgRect })
        rects.append(contentsOf: payload.textBoxes.map { $0.frame.cgRect })
        rects.append(contentsOf: payload.tapeStrips.map { $0.frame.cgRect })
        return rects
    }
}
