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

        let spinner = UIActivityIndicatorView(style: .large)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.hidesWhenStopped = true
        pdfView.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: pdfView.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: pdfView.centerYAnchor)
        ])

        context.coordinator.pdfView = pdfView
        context.coordinator.loadingIndicator = spinner
        loadDocumentAsync(into: pdfView, coordinator: context.coordinator)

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
            for (_, container) in context.coordinator.overlayContainers {
                session.unregisterCanvas(container.canvasContainer.canvasView, singlePageView: container.canvasContainer)
            }
            context.coordinator.overlayContainers.removeAll()
            loadDocumentAsync(into: pdfView, coordinator: context.coordinator)
        }

        if let doc = pdfView.document,
           let targetPage = doc.page(at: currentPageIndex),
           pdfView.currentPage !== targetPage,
           context.coordinator.lastNavigatedPageIndex != currentPageIndex {
            context.coordinator.lastNavigatedPageIndex = currentPageIndex
            pdfView.go(to: targetPage)
        }

        context.coordinator.refreshVisibleContainersIfNeeded()
    }

    static func dismantleUIView(_ uiView: PDFView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
        coordinator.loadGeneration += 1
        coordinator.formSaveWorkItem?.cancel()
        coordinator.flushAllDirtyOverlayDrawings()
        coordinator.savePDFAnnotationsToDiskIfDirty()
        for (_, container) in coordinator.overlayContainers {
            coordinator.parent.session.unregisterCanvas(
                container.canvasContainer.canvasView,
                singlePageView: container.canvasContainer
            )
        }
        coordinator.overlayContainers.removeAll()
    }

    private func loadDocumentAsync(into pdfView: PDFView, coordinator: Coordinator) {
        coordinator.lastReloadToken = documentReloadToken
        coordinator.loadGeneration += 1
        let expectedGen = coordinator.loadGeneration
        let url = NoteFileStore.shared.sourcePDFURL(for: note.id)
        let targetPageIndex = currentPageIndex

        coordinator.loadingIndicator?.startAnimating()

        DispatchQueue.global(qos: .userInitiated).async {
            let doc = PDFDocument(url: url)
            let box = PDFDocTransferBox(doc)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard coordinator.loadGeneration == expectedGen else { return }
                    coordinator.loadingIndicator?.stopAnimating()
                    guard let loadedDoc = box.document else { return }
                    pdfView.document = loadedDoc
                    if loadedDoc.pageCount > 0 {
                        let clampedIdx = max(0, min(targetPageIndex, loadedDoc.pageCount - 1))
                        if let page = loadedDoc.page(at: clampedIdx) {
                            coordinator.lastNavigatedPageIndex = clampedIdx
                            pdfView.go(to: page)
                        }
                    }
                }
            }
        }
    }

    // NOTE: Coordinator intentionally omits @MainActor class annotation for Objective-C protocol witness compatibility.
    final class Coordinator: NSObject, PDFPageOverlayViewProvider {
        var parent: PDFAnnotatedCanvasView
        weak var pdfView: PDFView?
        weak var loadingIndicator: UIActivityIndicatorView?
        var lastReloadToken: Int = -1
        var lastNavigatedPageIndex: Int = 0
        var loadGeneration: Int = 0
        var hasDirtyPDFFormAnnotations = false
        var formSaveWorkItem: DispatchWorkItem?
        var overlayContainers: [UUID: PDFPageOverlayContainer] = [:]

        private var lastConfiguredToolMode: EditorToolMode?
        private var lastConfiguredTapeColor: String?
        private var lastConfiguredTapePattern: TapePattern?
        private var lastConfiguredOverlays: [UUID: PageOverlaysPayload] = [:]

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
                    if container.canvasContainer.hasUnsavedDrawingChanges {
                        try? NoteFileStore.shared.saveDrawing(
                            container.canvasContainer.canvasView.drawing,
                            noteID: parent.note.id,
                            pageID: container.pageID
                        )
                    }
                    if container.canvasContainer.hasUnsavedHighlightChanges {
                        try? NoteFileStore.shared.saveHighlights(
                            container.canvasContainer.highlightStrokes,
                            noteID: parent.note.id,
                            pageID: container.pageID
                        )
                    }
                    container.canvasContainer.markSaved()
                    parent.session.unregisterCanvas(
                        container.canvasContainer.canvasView,
                        singlePageView: container.canvasContainer
                    )
                    overlayContainers.removeValue(forKey: container.pageID)
                }
            }
        }

        @MainActor
        private func configureContainer(_ container: PDFPageOverlayContainer, pageID: UUID) {
            let noteID = parent.note.id
            let settings = parent.settings
            let session = parent.session

            container.toolMode = parent.toolMode
            container.canvasContainer.showTemplateBackground = false
            container.canvasContainer.applySessionConfig(session: session, settings: settings, isDarkPaper: false)

            if container.needsInitialLoad {
                container.needsInitialLoad = false
                container.canvasContainer.applyDrawing(NoteFileStore.shared.loadDrawing(noteID: noteID, pageID: pageID))
                container.canvasContainer.applyHighlights(NoteFileStore.shared.loadHighlights(noteID: noteID, pageID: pageID))
                container.canvasContainer.onDrawingChanged = { drawing in
                    try? NoteFileStore.shared.saveDrawing(drawing, noteID: noteID, pageID: pageID)
                }
                container.canvasContainer.onHighlightsChanged = { strokes in
                    try? NoteFileStore.shared.saveHighlights(strokes, noteID: noteID, pageID: pageID)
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
        func refreshVisibleContainersIfNeeded() {
            let needsRefresh =
                lastConfiguredToolMode != parent.toolMode ||
                lastConfiguredTapeColor != parent.tapeColorHex ||
                lastConfiguredTapePattern != parent.tapePattern ||
                lastConfiguredOverlays != parent.overlaysByPage

            guard needsRefresh else { return }

            lastConfiguredToolMode = parent.toolMode
            lastConfiguredTapeColor = parent.tapeColorHex
            lastConfiguredTapePattern = parent.tapePattern
            lastConfiguredOverlays = parent.overlaysByPage

            for (pageID, container) in overlayContainers {
                configureContainer(container, pageID: pageID)
            }
        }

        @MainActor
        func flushAllDirtyOverlayDrawings() {
            for (_, container) in overlayContainers {
                if container.canvasContainer.hasUnsavedDrawingChanges {
                    try? NoteFileStore.shared.saveDrawing(
                        container.canvasContainer.canvasView.drawing,
                        noteID: parent.note.id,
                        pageID: container.pageID
                    )
                }
                if container.canvasContainer.hasUnsavedHighlightChanges {
                    try? NoteFileStore.shared.saveHighlights(
                        container.canvasContainer.highlightStrokes,
                        noteID: parent.note.id,
                        pageID: container.pageID
                    )
                }
                container.canvasContainer.markSaved()
            }
        }

        @MainActor
        func savePDFAnnotationsToDiskIfDirty() {
            guard hasDirtyPDFFormAnnotations, let doc = pdfView?.document else { return }
            hasDirtyPDFFormAnnotations = false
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
                hasDirtyPDFFormAnnotations = true
                formSaveWorkItem?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        self?.savePDFAnnotationsToDiskIfDirty()
                    }
                }
                formSaveWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
            }
        }
    }
}

private final class PDFDocTransferBox: @unchecked Sendable {
    let document: PDFDocument?
    init(_ document: PDFDocument?) {
        self.document = document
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
    private var lastPayload: PageOverlaysPayload?
    private var lastToolMode: EditorToolMode?
    private var lastTapeColorHex: String?
    private var lastTapePattern: TapePattern?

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

        // Lazily instantiate SwiftUI OverlayCanvasLayer only when overlays exist or non-draw mode needs it.
        if payload.isEmpty && toolMode == .draw && hostingController == nil {
            lastPayload = payload
            lastToolMode = toolMode
            lastTapeColorHex = tapeColorHex
            lastTapePattern = tapePattern
            updateInteractionRouting()
            return
        }

        if hostingController != nil,
           lastPayload == payload,
           lastToolMode == toolMode,
           lastTapeColorHex == tapeColorHex,
           lastTapePattern == tapePattern {
            updateInteractionRouting()
            return
        }

        lastPayload = payload
        lastToolMode = toolMode
        lastTapeColorHex = tapeColorHex
        lastTapePattern = tapePattern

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
