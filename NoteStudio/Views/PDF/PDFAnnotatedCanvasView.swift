import Observation
import PDFKit
import PencilKit
import SwiftUI
import UIKit

struct PDFAnnotatedCanvasView: UIViewRepresentable {
    let note: NoteDocument
    let session: EditorSessionController
    let bridge: PaneBridge
    @Environment(AppSettings.self) private var settings

    let toolMode: EditorToolMode
    let tapeColorHex: String
    let tapePattern: TapePattern
    var stickyNoteColorHex: String = StickyNoteOverlay.defaultColorHex
    var stickyNoteLined: Bool = true
    var stickyNoteIconSize: Double = StickyNoteOverlay.defaultCollapsedIconSize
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
        pdfView.backgroundColor = StudioTheme.uiCanvas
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
        pdfView.addGestureRecognizer(doubleTap)
        context.coordinator.doubleTapGesture = doubleTap

        PalmRejectionGestureRecognizer.installIfNeeded(on: pdfView)
        context.coordinator.observePDFViewBoundsIfNeeded(pdfView)
        context.coordinator.attachScrollLockIfNeeded(to: pdfView)
        context.coordinator.bindSearchBridge()

        loadDocumentAsync(into: pdfView, coordinator: context.coordinator)

        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.handlePageChanged(_:)),
            name: .PDFViewPageChanged,
            object: pdfView
        )
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.handleScaleChanged(_:)),
            name: .PDFViewScaleChanged,
            object: pdfView
        )
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.handleAnnotationHit(_:)),
            name: .PDFViewAnnotationHit,
            object: pdfView
        )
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
        return pdfView
    }

    func updateUIView(_ pdfView: PDFView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.lastReloadToken != documentReloadToken {
            context.coordinator.saveCurrentViewportState()
            context.coordinator.lastReloadToken = documentReloadToken
            let activeQuery = context.coordinator.activeSearchQuery.isEmpty
                ? context.coordinator.pendingSearchQuery
                : context.coordinator.activeSearchQuery
            context.coordinator.clearSearch()
            if let activeQuery, !activeQuery.isEmpty {
                context.coordinator.pendingSearchQuery = activeQuery
            }
            for (_, container) in context.coordinator.overlayContainers {
                session.unregisterPageView(container.canvasContainer)
            }
            context.coordinator.overlayContainers.removeAll()
            loadDocumentAsync(into: pdfView, coordinator: context.coordinator)
        }

        if !context.coordinator.isApplyingInitialPage,
           let doc = pdfView.document,
           let targetPage = doc.page(at: currentPageIndex),
           pdfView.currentPage !== targetPage,
           context.coordinator.lastNavigatedPageIndex != currentPageIndex {
            context.coordinator.lastNavigatedPageIndex = currentPageIndex
            pdfView.go(to: targetPage)
            context.coordinator.scheduleViewportStateSave()
        }

        context.coordinator.observePDFViewBoundsIfNeeded(pdfView)
        context.coordinator.attachScrollLockIfNeeded(to: pdfView)
        context.coordinator.refreshVisibleContainersIfNeeded()
    }

    static func dismantleUIView(_ uiView: PDFView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
        coordinator.teardownSearch(in: uiView)
        coordinator.viewportSaveWorkItem?.cancel()
        coordinator.viewportSaveWorkItem = nil
        coordinator.saveCurrentViewportState()
        coordinator.detachScrollLock()
        coordinator.loadGeneration += 1
        coordinator.formSaveWorkItem?.cancel()
        coordinator.flushAllDirtyOverlayDrawings()
        coordinator.savePDFAnnotationsToDiskIfDirty()
        for (_, container) in coordinator.overlayContainers {
            coordinator.parent.session.unregisterPageView(container.canvasContainer)
        }
        coordinator.overlayContainers.removeAll()
    }

    private func loadDocumentAsync(into pdfView: PDFView, coordinator: Coordinator) {
        coordinator.lastReloadToken = documentReloadToken
        coordinator.loadGeneration += 1
        let expectedGen = coordinator.loadGeneration
        let noteID = note.id
        let url = NoteFileStore.shared.sourcePDFURL(for: noteID)

        coordinator.loadingIndicator?.startAnimating()

        DispatchQueue.global(qos: .userInitiated).async {
            let doc = PDFDocument(url: url)
            let box = PDFDocTransferBox(doc)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard coordinator.loadGeneration == expectedGen else { return }
                    coordinator.loadingIndicator?.stopAnimating()
                    guard let loadedDoc = box.document else { return }

                    let savedState = NoteFileStore.shared.loadViewState(for: noteID)
                    let targetIdx = loadedDoc.pageCount > 0
                        ? max(0, min(coordinator.parent.currentPageIndex, loadedDoc.pageCount - 1))
                        : 0

                    coordinator.isApplyingInitialPage = true
                    pdfView.document = loadedDoc

                    if loadedDoc.pageCount > 0 {
                        coordinator.beginInitialViewportRestore(
                            savedState: savedState,
                            targetPageIndex: targetIdx,
                            expectedGen: expectedGen,
                            in: pdfView
                        )
                    } else {
                        coordinator.isApplyingInitialPage = false
                        coordinator.attachScrollLockIfNeeded(to: pdfView)
                    }

                    if let queuedSearch = coordinator.pendingSearchQuery, !queuedSearch.isEmpty {
                        coordinator.executeSearch(for: queuedSearch)
                    }
                }
            }
        }
    }

    static func visualPageSize(for page: PDFPage, displayBox: PDFDisplayBox = .cropBox) -> CGSize {
        var box = page.bounds(for: displayBox)
        if box.width <= 0 || box.height <= 0 {
            box = page.bounds(for: .mediaBox)
        }
        let normalizedRotation = ((page.rotation % 360) + 360) % 360
        if normalizedRotation == 90 || normalizedRotation == 270 {
            return CGSize(width: box.height, height: box.width)
        }
        return box.size
    }

    static func fitWidthScaleFactor(
        for page: PDFPage,
        availableWidth: CGFloat,
        displayBox: PDFDisplayBox = .cropBox,
        horizontalMargins: CGFloat = 0
    ) -> CGFloat? {
        guard availableWidth.isFinite, availableWidth > 0 else { return nil }
        let pageWidth = visualPageSize(for: page, displayBox: displayBox).width
        let totalPageWidth = pageWidth + max(0, horizontalMargins)
        guard pageWidth.isFinite, pageWidth > 0, totalPageWidth > 0 else { return nil }
        let scale = availableWidth / totalPageWidth
        guard scale.isFinite, scale > 0 else { return nil }
        return min(max(scale, 0.05), 20.0)
    }

    static func clampedPoint(_ point: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(point.x, rect.minX), rect.maxX),
            y: min(max(point.y, rect.minY), rect.maxY)
        )
    }

    static func clampedContentOffset(
        _ desired: CGPoint,
        contentSize: CGSize,
        boundsSize: CGSize,
        adjustedContentInset: UIEdgeInsets
    ) -> CGPoint {
        let minX = -adjustedContentInset.left
        let maxX = max(minX, contentSize.width - boundsSize.width + adjustedContentInset.right)
        let minY = -adjustedContentInset.top
        let maxY = max(minY, contentSize.height - boundsSize.height + adjustedContentInset.bottom)
        return CGPoint(
            x: min(max(desired.x, minX), maxX),
            y: min(max(desired.y, minY), maxY)
        )
    }

    static func effectivePageFitScaleFactor(
        targetPageWidth: CGFloat,
        maxDocumentPageWidth: CGFloat,
        sizeToFitScaleFactor: CGFloat,
        fallbackScaleFactor: CGFloat? = nil
    ) -> (scale: CGFloat, usesNativeAutoScales: Bool)? {
        if sizeToFitScaleFactor.isFinite, sizeToFitScaleFactor > 0,
           targetPageWidth.isFinite, targetPageWidth > 0,
           maxDocumentPageWidth.isFinite, maxDocumentPageWidth > 0 {
            if abs(maxDocumentPageWidth - targetPageWidth) <= 1.0 {
                return (sizeToFitScaleFactor, true)
            }
            let scaled = min(max(sizeToFitScaleFactor * (maxDocumentPageWidth / targetPageWidth), 0.05), 20.0)
            return (scaled, false)
        }
        if let fallback = fallbackScaleFactor, fallback.isFinite, fallback > 0 {
            return (min(max(fallback, 0.05), 20.0), false)
        }
        return nil
    }

    static func lockedHorizontalContentOffsetX(
        currentOffsetX: CGFloat,
        pageRectInPDFView: CGRect,
        visibleBounds: CGRect,
        contentSize: CGSize,
        boundsSize: CGSize,
        adjustedContentInset: UIEdgeInsets,
        tolerance: CGFloat = 2.0
    ) -> CGFloat? {
        guard visibleBounds.width > 0,
              boundsSize.width > 0,
              currentOffsetX.isFinite,
              pageRectInPDFView.width.isFinite,
              pageRectInPDFView.midX.isFinite else {
            return nil
        }
        guard pageRectInPDFView.width <= visibleBounds.width + tolerance else {
            return nil
        }
        let desiredX = currentOffsetX + (pageRectInPDFView.midX - visibleBounds.midX)
        let minX = -adjustedContentInset.left
        let maxX = max(minX, contentSize.width - boundsSize.width + adjustedContentInset.right)
        return min(max(desiredX, minX), maxX)
    }

    static func clampedZoomScale(_ scale: CGFloat) -> CGFloat {
        min(max(scale, 0.05), 20.0)
    }

    static func shouldPersistAutoScale(
        autoScales: Bool,
        scaleFactor: CGFloat,
        sizeToFitScaleFactor: CGFloat,
        tolerance: CGFloat = 0.01
    ) -> Bool {
        guard autoScales,
              scaleFactor.isFinite, scaleFactor > 0,
              sizeToFitScaleFactor.isFinite, sizeToFitScaleFactor > 0 else {
            return false
        }
        return abs(scaleFactor - sizeToFitScaleFactor) <= tolerance
    }

    static func viewportContentOffset(
        currentOffset: CGPoint,
        anchorInView: CGPoint,
        visibleBounds: CGRect,
        contentSize: CGSize,
        boundsSize: CGSize,
        adjustedContentInset: UIEdgeInsets
    ) -> CGPoint? {
        guard currentOffset.x.isFinite, currentOffset.y.isFinite,
              anchorInView.x.isFinite, anchorInView.y.isFinite,
              visibleBounds.width > 0, visibleBounds.height > 0,
              boundsSize.width > 0, boundsSize.height > 0 else {
            return nil
        }
        let desired = CGPoint(
            x: currentOffset.x + (anchorInView.x - visibleBounds.midX),
            y: currentOffset.y + (anchorInView.y - visibleBounds.midY)
        )
        return clampedContentOffset(
            desired,
            contentSize: contentSize,
            boundsSize: boundsSize,
            adjustedContentInset: adjustedContentInset
        )
    }

    static func enclosingScrollView(in pdfView: PDFView) -> UIScrollView? {
        var current = pdfView.documentView?.superview
        while let view = current, view !== pdfView {
            if let scrollView = view as? UIScrollView {
                return scrollView
            }
            current = view.superview
        }
        return pdfView.subviews.first { ($0 is UIScrollView) && !($0 is PKCanvasView) } as? UIScrollView
    }

    // NOTE: Coordinator intentionally omits @MainActor class annotation for Objective-C protocol witness compatibility.
    final class Coordinator: NSObject, PDFPageOverlayViewProvider, UIGestureRecognizerDelegate, PDFDocumentDelegate {
        var parent: PDFAnnotatedCanvasView
        weak var pdfView: PDFView?
        weak var loadingIndicator: UIActivityIndicatorView?
        weak var doubleTapGesture: UITapGestureRecognizer?
        weak var observedScrollView: UIScrollView?
        var contentOffsetObservation: NSKeyValueObservation?
        var boundsObservation: NSKeyValueObservation?
        var pdfViewBoundsObservation: NSKeyValueObservation?
        var isLockingHorizontalOffset = false
        var isApplyingInitialPage = false
        var hasAppliedInitialViewport = false
        var pendingInitialViewState: NoteViewState?
        var pendingInitialPageIndex: Int = 0
        var pendingRestoreGeneration: Int = 0
        var lastReloadToken: Int = -1
        var lastNavigatedPageIndex: Int = 0
        var loadGeneration: Int = 0
        var hasDirtyPDFFormAnnotations = false
        var formSaveWorkItem: DispatchWorkItem?
        var viewportSaveWorkItem: DispatchWorkItem?
        var overlayContainers: [UUID: PDFPageOverlayContainer] = [:]

        var searchDebounceWorkItem: DispatchWorkItem?
        var activeSearchQuery: String = ""
        var pendingSearchQuery: String?
        var matchedSelections: [PDFSelection] = []
        var matchedItems: [PDFSearchMatch] = []
        var activeMatchIndex: Int?
        var isCancellingFind = false
        var isSearchCapped = false

        private var lastConfiguredToolMode: EditorToolMode?
        private var lastConfiguredTapeColor: String?
        private var lastConfiguredTapePattern: TapePattern?
        private var lastConfiguredStickyColor: String?
        private var lastConfiguredStickyLined: Bool?
        private var lastConfiguredStickyIconSize: Double?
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
                    configureContainer(existing, pageID: pageID, pdfPage: page)
                    return existing
                }

                let container = PDFPageOverlayContainer(pageID: pageID, pageSize: page.bounds(for: .mediaBox).size)
                configureContainer(container, pageID: pageID, pdfPage: page)
                overlayContainers[pageID] = container
                return container
            }
        }

        func pdfView(_ pdfView: PDFView, willEndDisplayingOverlayView overlayView: UIView, for page: PDFPage) {
            MainActor.assumeIsolated {
                if let container = overlayView as? PDFPageOverlayContainer {
                    if container.canvasContainer.hasUnsavedDrawingChanges {
                        try? NoteFileStore.shared.saveInkStrokes(
                            container.canvasContainer.inkStrokes,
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
                    parent.session.unregisterPageView(container.canvasContainer)
                    overlayContainers.removeValue(forKey: container.pageID)
                }
            }
        }

        @MainActor
        private func configureContainer(_ container: PDFPageOverlayContainer, pageID: UUID, pdfPage: PDFPage? = nil) {
            let noteID = parent.note.id
            let settings = parent.settings
            let session = parent.session

            if let pdfPage {
                container.pdfPage = pdfPage
            }
            container.toolMode = parent.toolMode
            container.canvasContainer.showTemplateBackground = false
            container.canvasContainer.snapshotPDFPageProvider = { [weak container, weak pdfView = self.pdfView] in
                guard let page = container?.pdfPage else { return nil }
                return (page, pdfView?.displayBox ?? .cropBox)
            }
            container.canvasContainer.snapshotOverlaysProvider = { [weak self] in
                guard let self else { return nil }
                let payload = self.parent.overlaysByPage[pageID] ?? NoteFileStore.shared.loadOverlays(noteID: noteID, pageID: pageID)
                return (noteID, payload)
            }
            container.canvasContainer.applySessionConfig(session: session, settings: settings, isDarkPaper: false)
            if let currentScale = pdfView?.scaleFactor, currentScale.isFinite, currentScale > 0 {
                container.canvasContainer.setRenderZoomScale(currentScale)
            }

            if container.needsInitialLoad {
                container.needsInitialLoad = false
                container.canvasContainer.applyInkStrokes(NoteFileStore.shared.loadInkStrokes(noteID: noteID, pageID: pageID))
                container.canvasContainer.applyHighlights(NoteFileStore.shared.loadHighlights(noteID: noteID, pageID: pageID))
                container.canvasContainer.onInkStrokesChanged = { strokes in
                    try? NoteFileStore.shared.saveInkStrokes(strokes, noteID: noteID, pageID: pageID)
                }
                container.canvasContainer.onHighlightsChanged = { strokes in
                    try? NoteFileStore.shared.saveHighlights(strokes, noteID: noteID, pageID: pageID)
                }
                container.canvasContainer.onPageBecameActive = { [weak self, weak container] in
                    guard let canvasContainer = container?.canvasContainer else { return }
                    session.registerPageView(canvasContainer, pencilOnly: settings.pencilOnlyDrawing, makeActive: true)
                    self?.parent.onPaneFocused?()
                }
                container.canvasContainer.onDidEndUsingTool = {
                    session.handleDidEndUsingTool(autoDeselectEraser: settings.autoDeselectEraser)
                }
                container.canvasContainer.onPencilDoubleTap = {
                    session.toggleEraserFromPencilDoubleTap()
                }
                DispatchQueue.main.async {
                    session.registerPageView(
                        container.canvasContainer,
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
                stickyNoteColorHex: parent.stickyNoteColorHex,
                stickyNoteLined: parent.stickyNoteLined,
                stickyNoteIconSize: parent.stickyNoteIconSize,
                session: session,
                settings: settings,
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
                lastConfiguredStickyColor != parent.stickyNoteColorHex ||
                lastConfiguredStickyLined != parent.stickyNoteLined ||
                lastConfiguredStickyIconSize != parent.stickyNoteIconSize ||
                lastConfiguredOverlays != parent.overlaysByPage

            guard needsRefresh else { return }

            lastConfiguredToolMode = parent.toolMode
            lastConfiguredTapeColor = parent.tapeColorHex
            lastConfiguredTapePattern = parent.tapePattern
            lastConfiguredStickyColor = parent.stickyNoteColorHex
            lastConfiguredStickyLined = parent.stickyNoteLined
            lastConfiguredStickyIconSize = parent.stickyNoteIconSize
            lastConfiguredOverlays = parent.overlaysByPage

            for (pageID, container) in overlayContainers {
                configureContainer(container, pageID: pageID)
            }
        }

        @MainActor
        func flushAllDirtyOverlayDrawings() {
            for (_, container) in overlayContainers {
                if container.canvasContainer.hasUnsavedDrawingChanges {
                    try? NoteFileStore.shared.saveInkStrokes(
                        container.canvasContainer.inkStrokes,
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

        @MainActor
        func observePDFViewBoundsIfNeeded(_ pdfView: PDFView) {
            guard pdfViewBoundsObservation == nil else { return }
            pdfViewBoundsObservation = pdfView.observe(\.bounds, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    guard let self, let pdfView = self.pdfView else { return }
                    if self.isApplyingInitialPage, !self.hasAppliedInitialViewport {
                        self.attemptDeferredInitialViewportRestore(in: pdfView)
                    } else {
                        self.enforceHorizontalLockIfNeeded()
                    }
                }
            }
        }

        @MainActor
        func beginInitialViewportRestore(
            savedState: NoteViewState?,
            targetPageIndex: Int,
            expectedGen: Int,
            in pdfView: PDFView
        ) {
            pendingInitialViewState = savedState
            pendingInitialPageIndex = targetPageIndex
            pendingRestoreGeneration = expectedGen
            hasAppliedInitialViewport = false
            isApplyingInitialPage = true

            if applyInitialViewportStateIfReady(in: pdfView) {
                hasAppliedInitialViewport = true
                scheduleInitialRestoreSettlement(expectedGen: expectedGen, in: pdfView)
            } else {
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, let pdfView = self.pdfView,
                              self.loadGeneration == expectedGen,
                              self.isApplyingInitialPage,
                              !self.hasAppliedInitialViewport else { return }
                        self.attemptDeferredInitialViewportRestore(in: pdfView)
                    }
                }
            }
        }

        @MainActor
        private func attemptDeferredInitialViewportRestore(in pdfView: PDFView) {
            guard isApplyingInitialPage,
                  !hasAppliedInitialViewport,
                  loadGeneration == pendingRestoreGeneration else { return }
            if applyInitialViewportStateIfReady(in: pdfView) {
                hasAppliedInitialViewport = true
                scheduleInitialRestoreSettlement(expectedGen: pendingRestoreGeneration, in: pdfView)
            }
        }

        @MainActor
        private func scheduleInitialRestoreSettlement(expectedGen: Int, in pdfView: PDFView) {
            let hasSavedViewport = (pendingInitialPageIndex > 0)
                || (pendingInitialViewState?.zoomScale != nil)
                || (pendingInitialViewState?.viewportAnchorX != nil && pendingInitialViewState?.viewportAnchorY != nil)

            if !hasSavedViewport {
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, let pdfView = self.pdfView, self.loadGeneration == expectedGen else { return }
                        self.isApplyingInitialPage = false
                        self.pendingInitialViewState = nil
                        self.attachScrollLockIfNeeded(to: pdfView)
                        self.enforceHorizontalLockIfNeeded()
                    }
                }
                return
            }

            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, let pdfView = self.pdfView,
                          self.loadGeneration == expectedGen,
                          self.isApplyingInitialPage else { return }
                    if self.isUserInteracting(with: pdfView) {
                        self.cancelInitialViewportRestore()
                        return
                    }
                    _ = self.applyInitialViewportStateIfReady(in: pdfView)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) { [weak self] in
                        MainActor.assumeIsolated {
                            guard let self, let pdfView = self.pdfView,
                                  self.loadGeneration == expectedGen,
                                  self.isApplyingInitialPage else { return }
                            if !self.isUserInteracting(with: pdfView) {
                                _ = self.applyInitialViewportStateIfReady(in: pdfView)
                            }
                            let finalPageIdx = self.pendingInitialPageIndex
                            self.lastNavigatedPageIndex = finalPageIdx
                            self.isApplyingInitialPage = false
                            self.pendingInitialViewState = nil
                            if self.parent.currentPageIndex != finalPageIdx {
                                self.parent.currentPageIndex = finalPageIdx
                            }
                            self.attachScrollLockIfNeeded(to: pdfView)
                            self.enforceHorizontalLockIfNeeded()
                        }
                    }
                }
            }
        }

        @MainActor
        @discardableResult
        func applyInitialViewportStateIfReady(in pdfView: PDFView) -> Bool {
            guard let doc = pdfView.document, doc.pageCount > 0 else { return false }
            let visibleBounds = pdfView.bounds.inset(by: pdfView.safeAreaInsets)
            let centerRect = (visibleBounds.width > 1 && visibleBounds.height > 1) ? visibleBounds : pdfView.bounds
            guard centerRect.width > 1, centerRect.height > 1 else { return false }

            let targetIdx = max(0, min(pendingInitialPageIndex, doc.pageCount - 1))
            guard let targetPage = doc.page(at: targetIdx) else { return false }

            lastNavigatedPageIndex = targetIdx
            pdfView.layoutIfNeeded()
            pdfView.layoutDocumentView()

            let saved = pendingInitialViewState
            if let savedZoom = saved?.zoomScale, savedZoom.isFinite, savedZoom > 0 {
                if saved?.usesAutoScale == true {
                    pdfView.autoScales = true
                } else {
                    let clampedScale = PDFAnnotatedCanvasView.clampedZoomScale(CGFloat(savedZoom))
                    let fitScale = pdfView.scaleFactorForSizeToFit
                    let requiredMin = (fitScale.isFinite && fitScale > 0)
                        ? min(clampedScale, fitScale)
                        : clampedScale
                    pdfView.autoScales = false
                    if pdfView.minScaleFactor > requiredMin {
                        pdfView.minScaleFactor = requiredMin
                    }
                    if pdfView.maxScaleFactor < clampedScale {
                        pdfView.maxScaleFactor = clampedScale
                    }
                    pdfView.scaleFactor = clampedScale
                }
                pdfView.layoutIfNeeded()
                pdfView.layoutDocumentView()
            }

            if pdfView.currentPage !== targetPage {
                pdfView.go(to: targetPage)
            }

            if let savedZoom = saved?.zoomScale, savedZoom.isFinite, savedZoom > 0, saved?.usesAutoScale != true {
                let clampedScale = PDFAnnotatedCanvasView.clampedZoomScale(CGFloat(savedZoom))
                if pdfView.autoScales {
                    pdfView.autoScales = false
                }
                if abs(pdfView.scaleFactor - clampedScale) > 0.001 {
                    pdfView.scaleFactor = clampedScale
                    pdfView.layoutIfNeeded()
                }
            }

            let anchorMatchesTargetPage: Bool = {
                guard let savedID = saved?.lastPageID else { return true }
                let pages = parent.note.pages
                return pages.indices.contains(targetIdx) && pages[targetIdx].id == savedID
            }()

            if anchorMatchesTargetPage,
               let anchorX = saved?.viewportAnchorX,
               let anchorY = saved?.viewportAnchorY,
               anchorX.isFinite,
               anchorY.isFinite,
               let scrollView = PDFAnnotatedCanvasView.enclosingScrollView(in: pdfView) {
                scrollView.layoutIfNeeded()
                let anchorInView = pdfView.convert(CGPoint(x: anchorX, y: anchorY), from: targetPage)
                if let targetOffset = PDFAnnotatedCanvasView.viewportContentOffset(
                    currentOffset: scrollView.contentOffset,
                    anchorInView: anchorInView,
                    visibleBounds: centerRect,
                    contentSize: scrollView.contentSize,
                    boundsSize: scrollView.bounds.size,
                    adjustedContentInset: scrollView.adjustedContentInset
                ),
                   abs(scrollView.contentOffset.x - targetOffset.x) > 0.5
                    || abs(scrollView.contentOffset.y - targetOffset.y) > 0.5 {
                    isLockingHorizontalOffset = true
                    scrollView.setContentOffset(targetOffset, animated: false)
                    isLockingHorizontalOffset = false
                }
            }

            attachScrollLockIfNeeded(to: pdfView)
            enforceHorizontalLockIfNeeded()
            return true
        }

        @MainActor
        private func cancelInitialViewportRestore() {
            isApplyingInitialPage = false
            pendingInitialViewState = nil
        }

        @MainActor
        private func isUserInteracting(with pdfView: PDFView) -> Bool {
            guard let scrollView = observedScrollView ?? PDFAnnotatedCanvasView.enclosingScrollView(in: pdfView) else {
                return false
            }
            return scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating || scrollView.isZooming
        }

        @MainActor
        func scheduleViewportStateSave(delay: TimeInterval = 0.2) {
            guard !isApplyingInitialPage else { return }
            viewportSaveWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    self?.saveCurrentViewportState()
                }
            }
            viewportSaveWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }

        @MainActor
        func saveCurrentViewportState() {
            viewportSaveWorkItem?.cancel()
            viewportSaveWorkItem = nil
            guard !isApplyingInitialPage,
                  let pdfView,
                  let doc = pdfView.document,
                  doc.pageCount > 0,
                  pdfView.bounds.width > 1,
                  pdfView.bounds.height > 1 else {
                return
            }

            let visibleBounds = pdfView.bounds.inset(by: pdfView.safeAreaInsets)
            let centerRect = (visibleBounds.width > 1 && visibleBounds.height > 1) ? visibleBounds : pdfView.bounds
            let viewCenter = CGPoint(x: centerRect.midX, y: centerRect.midY)

            guard let anchorPage = pdfView.page(for: viewCenter, nearest: true) ?? pdfView.currentPage else {
                return
            }
            let idx = doc.index(for: anchorPage)
            guard idx != NSNotFound else { return }

            let pageID = parent.note.pages.indices.contains(idx) ? parent.note.pages[idx].id : nil
            let scale = pdfView.scaleFactor
            guard scale.isFinite, scale > 0 else { return }

            let usesAutoScale = PDFAnnotatedCanvasView.shouldPersistAutoScale(
                autoScales: pdfView.autoScales,
                scaleFactor: scale,
                sizeToFitScaleFactor: pdfView.scaleFactorForSizeToFit
            )

            let anchorOnPage = pdfView.convert(viewCenter, to: anchorPage)
            let anchorX = anchorOnPage.x.isFinite ? Double(anchorOnPage.x) : nil
            let anchorY = anchorOnPage.y.isFinite ? Double(anchorOnPage.y) : nil

            let state = NoteViewState(
                lastPageIndex: idx,
                lastPageID: pageID,
                zoomScale: Double(scale),
                usesAutoScale: usesAutoScale,
                viewportAnchorX: anchorX,
                viewportAnchorY: anchorY
            )
            NoteFileStore.shared.saveViewState(state, for: parent.note.id)
            for (_, container) in overlayContainers {
                container.canvasContainer.setRenderZoomScale(scale)
            }
        }

        @objc func handleAppWillBackground(_ notification: Notification) {
            MainActor.assumeIsolated {
                saveCurrentViewportState()
                flushAllDirtyOverlayDrawings()
                savePDFAnnotationsToDiskIfDirty()
            }
        }

        @MainActor
        func attachScrollLockIfNeeded(to pdfView: PDFView) {
            PalmRejectionGestureRecognizer.installIfNeeded(on: pdfView)
            guard let scrollView = PDFAnnotatedCanvasView.enclosingScrollView(in: pdfView) else { return }
            scrollView.alwaysBounceHorizontal = false
            scrollView.isDirectionalLockEnabled = true

            if observedScrollView !== scrollView {
                contentOffsetObservation?.invalidate()
                boundsObservation?.invalidate()
                observedScrollView = scrollView
                contentOffsetObservation = scrollView.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        if self.isApplyingInitialPage {
                            if let pdfView = self.pdfView, self.isUserInteracting(with: pdfView) {
                                self.cancelInitialViewportRestore()
                            } else {
                                return
                            }
                        }
                        self.enforceHorizontalLockIfNeeded()
                        if !self.isLockingHorizontalOffset {
                            self.scheduleViewportStateSave()
                        }
                    }
                }
                boundsObservation = scrollView.observe(\.bounds, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated {
                        self?.enforceHorizontalLockIfNeeded()
                    }
                }
            }
        }

        @MainActor
        func detachScrollLock() {
            contentOffsetObservation?.invalidate()
            contentOffsetObservation = nil
            boundsObservation?.invalidate()
            boundsObservation = nil
            pdfViewBoundsObservation?.invalidate()
            pdfViewBoundsObservation = nil
            observedScrollView = nil
        }

        @MainActor
        func enforceHorizontalLockIfNeeded() {
            guard !isLockingHorizontalOffset else { return }
            guard let pdfView,
                  let scrollView = observedScrollView ?? PDFAnnotatedCanvasView.enclosingScrollView(in: pdfView) else {
                return
            }
            if scrollView.alwaysBounceHorizontal {
                scrollView.alwaysBounceHorizontal = false
            }
            guard let currentPage = pdfView.currentPage else { return }

            let displayBox = pdfView.displayBox
            var pageBounds = currentPage.bounds(for: displayBox)
            if pageBounds.width <= 0 || pageBounds.height <= 0 {
                pageBounds = currentPage.bounds(for: .mediaBox)
            }
            let pageRectInView = pdfView.convert(pageBounds, from: currentPage)
            let visibleBounds = pdfView.bounds.inset(by: pdfView.safeAreaInsets)

            if let lockedX = PDFAnnotatedCanvasView.lockedHorizontalContentOffsetX(
                currentOffsetX: scrollView.contentOffset.x,
                pageRectInPDFView: pageRectInView,
                visibleBounds: visibleBounds,
                contentSize: scrollView.contentSize,
                boundsSize: scrollView.bounds.size,
                adjustedContentInset: scrollView.adjustedContentInset
            ) {
                if scrollView.showsHorizontalScrollIndicator {
                    scrollView.showsHorizontalScrollIndicator = false
                }
                if !scrollView.isZooming && abs(scrollView.contentOffset.x - lockedX) > 0.25 {
                    isLockingHorizontalOffset = true
                    scrollView.contentOffset = CGPoint(x: lockedX, y: scrollView.contentOffset.y)
                    isLockingHorizontalOffset = false
                }
            } else if !scrollView.showsHorizontalScrollIndicator {
                scrollView.showsHorizontalScrollIndicator = true
            }
        }

        @objc func handleScaleChanged(_ notification: Notification) {
            MainActor.assumeIsolated {
                guard let pdfView else { return }
                if isApplyingInitialPage {
                    if isUserInteracting(with: pdfView) {
                        cancelInitialViewportRestore()
                    } else {
                        return
                    }
                }
                attachScrollLockIfNeeded(to: pdfView)
                enforceHorizontalLockIfNeeded()
                scheduleViewportStateSave()
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        self?.enforceHorizontalLockIfNeeded()
                    }
                }
            }
        }

        @objc func handlePageChanged(_ notification: Notification) {
            MainActor.assumeIsolated {
                guard !isApplyingInitialPage else { return }
                guard let pdfView,
                      let doc = pdfView.document,
                      let current = pdfView.currentPage else { return }
                let idx = doc.index(for: current)
                if idx != NSNotFound && idx != parent.currentPageIndex {
                    lastNavigatedPageIndex = idx
                    parent.currentPageIndex = idx
                }
                attachScrollLockIfNeeded(to: pdfView)
                enforceHorizontalLockIfNeeded()
                scheduleViewportStateSave()
            }
        }

        @objc func handleDoubleTapFitToWindow(_ recognizer: UITapGestureRecognizer) {
            MainActor.assumeIsolated {
                guard recognizer.state == .ended,
                      let pdfView,
                      let doc = pdfView.document else { return }

                let tapPoint = recognizer.location(in: pdfView)
                guard let targetPage = pdfView.page(for: tapPoint, nearest: true) ?? pdfView.currentPage else {
                    return
                }

                let displayBox = pdfView.displayBox
                var pageBounds = targetPage.bounds(for: displayBox)
                if pageBounds.width <= 0 || pageBounds.height <= 0 {
                    pageBounds = targetPage.bounds(for: .mediaBox)
                }

                let visibleBounds = pdfView.bounds.inset(by: pdfView.safeAreaInsets)
                let horizontalMargins: CGFloat = pdfView.displaysPageBreaks
                    ? (pdfView.pageBreakMargins.left + pdfView.pageBreakMargins.right)
                    : 0

                let targetWidth = PDFAnnotatedCanvasView.visualPageSize(for: targetPage, displayBox: displayBox).width
                var maxDocPageWidth = targetWidth
                for idx in 0..<doc.pageCount {
                    if let page = doc.page(at: idx) {
                        let w = PDFAnnotatedCanvasView.visualPageSize(for: page, displayBox: displayBox).width
                        if w.isFinite && w > maxDocPageWidth {
                            maxDocPageWidth = w
                        }
                    }
                }

                let fallbackFit = PDFAnnotatedCanvasView.fitWidthScaleFactor(
                    for: targetPage,
                    availableWidth: visibleBounds.width,
                    displayBox: displayBox,
                    horizontalMargins: horizontalMargins
                )
                guard let resolvedFit = PDFAnnotatedCanvasView.effectivePageFitScaleFactor(
                    targetPageWidth: targetWidth,
                    maxDocumentPageWidth: maxDocPageWidth,
                    sizeToFitScaleFactor: pdfView.scaleFactorForSizeToFit,
                    fallbackScaleFactor: fallbackFit
                ) else {
                    return
                }

                let fitScale = resolvedFit.scale
                let shouldRestoreAutoScales = resolvedFit.usesNativeAutoScales
                guard fitScale.isFinite && fitScale > 0 else { return }

                let wholeDocFit = pdfView.scaleFactorForSizeToFit
                let requiredMin = (wholeDocFit.isFinite && wholeDocFit > 0)
                    ? min(fitScale, wholeDocFit)
                    : fitScale
                if pdfView.minScaleFactor > requiredMin {
                    pdfView.minScaleFactor = requiredMin
                }
                if pdfView.maxScaleFactor < fitScale {
                    pdfView.maxScaleFactor = fitScale
                }

                let tapOnPage = pdfView.convert(tapPoint, to: targetPage)
                let anchorOnPage = PDFAnnotatedCanvasView.clampedPoint(tapOnPage, in: pageBounds)
                let scrollView = PDFAnnotatedCanvasView.enclosingScrollView(in: pdfView)
                if let scrollView {
                    scrollView.setContentOffset(scrollView.contentOffset, animated: false)
                }

                pdfView.autoScales = false
                cancelInitialViewportRestore()
                UIView.animate(
                    withDuration: 0.24,
                    delay: 0,
                    options: [.curveEaseInOut, .allowUserInteraction],
                    animations: {
                        pdfView.scaleFactor = fitScale
                        pdfView.layoutIfNeeded()

                        if let scrollView {
                            scrollView.layoutIfNeeded()
                            let pageRectInView = pdfView.convert(pageBounds, from: targetPage)
                            let anchorInView = pdfView.convert(anchorOnPage, from: targetPage)
                            if pageRectInView.midX.isFinite, anchorInView.y.isFinite {
                                let desiredOffset = CGPoint(
                                    x: scrollView.contentOffset.x + (pageRectInView.midX - visibleBounds.midX),
                                    y: scrollView.contentOffset.y + (anchorInView.y - tapPoint.y)
                                )
                                scrollView.contentOffset = PDFAnnotatedCanvasView.clampedContentOffset(
                                    desiredOffset,
                                    contentSize: scrollView.contentSize,
                                    boundsSize: scrollView.bounds.size,
                                    adjustedContentInset: scrollView.adjustedContentInset
                                )
                            }
                        } else {
                            pdfView.go(to: pageBounds, on: targetPage)
                        }
                    },
                    completion: { [weak self] _ in
                        MainActor.assumeIsolated {
                            if shouldRestoreAutoScales {
                                pdfView.autoScales = true
                            }
                            self?.attachScrollLockIfNeeded(to: pdfView)
                            self?.enforceHorizontalLockIfNeeded()
                            self?.saveCurrentViewportState()
                        }
                    }
                )
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if gestureRecognizer === doubleTapGesture {
                guard touch.type == .direct else { return false }
                if touch.view is UIControl || touch.view is UITextView || touch.view is UITextField {
                    return false
                }
                for container in overlayContainers.values where container.window != nil {
                    if container.containsStickyNote(at: touch.location(in: container)) {
                        return false
                    }
                }
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            if gestureRecognizer === doubleTapGesture,
               let otherTap = otherGestureRecognizer as? UITapGestureRecognizer,
               otherTap.numberOfTapsRequired == 2 {
                return true
            }
            return false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            if gestureRecognizer === doubleTapGesture || otherGestureRecognizer === doubleTapGesture {
                let other = (gestureRecognizer === doubleTapGesture) ? otherGestureRecognizer : gestureRecognizer
                if other is PalmRejectionGestureRecognizer {
                    return false
                }
                if let otherTap = other as? UITapGestureRecognizer, otherTap.numberOfTapsRequired == 2 {
                    return false
                }
                return true
            }
            return false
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

        // MARK: - PDF Text Search

        @MainActor
        func bindSearchBridge() {
            let bridge = parent.bridge
            bridge.pdfSearchOwner = self
            bridge.pdfSearchQuery = ""
            bridge.pdfSearchMatches = []
            bridge.activePDFSearchIndex = nil
            bridge.isSearchingPDF = false
            bridge.pdfSearchResultCapped = false
            bridge.runPDFSearchAction = { [weak self] query in
                self?.scheduleSearch(query: query)
            }
            bridge.stepPDFSearchAction = { [weak self] delta in
                self?.stepSearchMatch(by: delta)
            }
            bridge.selectPDFSearchMatchAction = { [weak self] index in
                self?.selectSearchMatch(at: index)
            }
            bridge.clearPDFSearchAction = { [weak self] in
                self?.clearSearch()
            }
        }

        @MainActor
        func teardownSearch(in pdfView: PDFView) {
            searchDebounceWorkItem?.cancel()
            searchDebounceWorkItem = nil
            pendingSearchQuery = nil
            activeSearchQuery = ""
            if let doc = pdfView.document {
                isCancellingFind = true
                doc.cancelFindString()
                isCancellingFind = false
                if doc.delegate === self {
                    doc.delegate = nil
                }
            }
            matchedSelections.removeAll()
            matchedItems.removeAll()
            activeMatchIndex = nil
            isSearchCapped = false
            pdfView.highlightedSelections = nil

            let bridge = parent.bridge
            if bridge.pdfSearchOwner === self {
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

        @MainActor
        func scheduleSearch(query: String) {
            searchDebounceWorkItem?.cancel()
            searchDebounceWorkItem = nil

            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                clearSearch()
                return
            }

            if trimmed == activeSearchQuery && parent.bridge.isSearchingPDF {
                return
            }

            parent.bridge.isSearchingPDF = true
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    self?.executeSearch(for: trimmed)
                }
            }
            searchDebounceWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
        }

        @MainActor
        func executeSearch(for query: String) {
            guard let pdfView else { return }
            guard let doc = pdfView.document else {
                pendingSearchQuery = query
                parent.bridge.isSearchingPDF = true
                return
            }

            pendingSearchQuery = nil
            isCancellingFind = true
            doc.cancelFindString()
            isCancellingFind = false

            activeSearchQuery = query
            matchedSelections.removeAll(keepingCapacity: true)
            matchedItems.removeAll(keepingCapacity: true)
            activeMatchIndex = nil
            isSearchCapped = false
            pdfView.highlightedSelections = nil
            parent.bridge.pdfSearchMatches = []
            parent.bridge.activePDFSearchIndex = nil
            parent.bridge.pdfSearchResultCapped = false
            parent.bridge.isSearchingPDF = true

            doc.delegate = self
            doc.beginFindString(query, withOptions: [.caseInsensitive, .diacriticInsensitive])
        }

        @MainActor
        func clearSearch() {
            searchDebounceWorkItem?.cancel()
            searchDebounceWorkItem = nil
            pendingSearchQuery = nil
            activeSearchQuery = ""
            if let doc = pdfView?.document {
                isCancellingFind = true
                doc.cancelFindString()
                isCancellingFind = false
            }
            matchedSelections.removeAll()
            matchedItems.removeAll()
            activeMatchIndex = nil
            isSearchCapped = false
            pdfView?.highlightedSelections = nil

            let bridge = parent.bridge
            if bridge.pdfSearchOwner === self {
                bridge.pdfSearchMatches = []
                bridge.activePDFSearchIndex = nil
                bridge.isSearchingPDF = false
                bridge.pdfSearchResultCapped = false
            }
        }

        @MainActor
        func stepSearchMatch(by delta: Int) {
            guard let next = PDFSearchEngine.steppedMatchIndex(
                current: activeMatchIndex,
                delta: delta,
                count: matchedSelections.count
            ) else { return }
            selectSearchMatch(at: next)
        }

        @MainActor
        func selectSearchMatch(at index: Int) {
            guard let pdfView,
                  matchedSelections.indices.contains(index),
                  matchedItems.indices.contains(index) else { return }

            if let prev = activeMatchIndex, matchedSelections.indices.contains(prev) {
                matchedSelections[prev].color = PDFSearchEngine.passiveHighlightColor
            }
            activeMatchIndex = index
            let selection = matchedSelections[index]
            selection.color = PDFSearchEngine.activeHighlightColor
            pdfView.highlightedSelections = matchedSelections
            parent.bridge.activePDFSearchIndex = index

            cancelInitialViewportRestore()

            let targetPageIndex = matchedItems[index].pageIndex
            lastNavigatedPageIndex = targetPageIndex
            if parent.currentPageIndex != targetPageIndex {
                parent.currentPageIndex = targetPageIndex
            }

            pdfView.go(to: selection)
            centerSelectionInViewportIfPossible(selection, in: pdfView)
            enforceHorizontalLockIfNeeded()
            scheduleViewportStateSave()
        }

        @MainActor
        private func centerSelectionInViewportIfPossible(_ selection: PDFSelection, in pdfView: PDFView) {
            guard let page = selection.pages.first else { return }
            let boundsOnPage = selection.bounds(for: page)
            guard !boundsOnPage.isNull, !boundsOnPage.isEmpty,
                  boundsOnPage.midX.isFinite, boundsOnPage.midY.isFinite,
                  let scrollView = observedScrollView ?? PDFAnnotatedCanvasView.enclosingScrollView(in: pdfView) else {
                return
            }
            pdfView.layoutIfNeeded()
            scrollView.layoutIfNeeded()
            let visibleBounds = pdfView.bounds.inset(by: pdfView.safeAreaInsets)
            let centerRect = (visibleBounds.width > 1 && visibleBounds.height > 1) ? visibleBounds : pdfView.bounds
            let anchorInView = pdfView.convert(CGPoint(x: boundsOnPage.midX, y: boundsOnPage.midY), from: page)
            if let targetOffset = PDFAnnotatedCanvasView.viewportContentOffset(
                currentOffset: scrollView.contentOffset,
                anchorInView: anchorInView,
                visibleBounds: centerRect,
                contentSize: scrollView.contentSize,
                boundsSize: scrollView.bounds.size,
                adjustedContentInset: scrollView.adjustedContentInset
            ) {
                isLockingHorizontalOffset = true
                scrollView.setContentOffset(targetOffset, animated: false)
                isLockingHorizontalOffset = false
            }
        }

        @MainActor
        private func finishSearch(in pdfView: PDFView) {
            guard parent.bridge.isSearchingPDF else { return }
            parent.bridge.isSearchingPDF = false
            parent.bridge.pdfSearchResultCapped = isSearchCapped
            parent.bridge.pdfSearchMatches = matchedItems

            guard !matchedSelections.isEmpty else {
                activeMatchIndex = nil
                parent.bridge.activePDFSearchIndex = nil
                pdfView.highlightedSelections = nil
                return
            }

            let initialIndex = PDFSearchEngine.initialMatchIndex(
                pageIndices: matchedItems.map(\.pageIndex),
                currentPageIndex: parent.currentPageIndex
            ) ?? 0
            selectSearchMatch(at: initialIndex)
        }

        @MainActor
        private func handleMatchedSelection(_ selection: PDFSelection) {
            guard parent.bridge.isSearchingPDF,
                  !isCancellingFind,
                  !activeSearchQuery.isEmpty,
                  let pdfView,
                  let doc = pdfView.document,
                  let page = selection.pages.first,
                  page.document === doc else { return }

            if matchedSelections.count >= PDFSearchEngine.maxMatches {
                isSearchCapped = true
                isCancellingFind = true
                doc.cancelFindString()
                isCancellingFind = false
                finishSearch(in: pdfView)
                return
            }

            let pageIndex = doc.index(for: page)
            guard pageIndex != NSNotFound else { return }

            selection.color = PDFSearchEngine.passiveHighlightColor
            let matchID = matchedSelections.count
            let rawLabel = page.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let pageLabel = rawLabel.isEmpty ? "\(pageIndex + 1)" : rawLabel
            let snippet = PDFSearchEngine.snippet(for: selection)

            matchedSelections.append(selection)
            matchedItems.append(
                PDFSearchMatch(
                    id: matchID,
                    pageIndex: pageIndex,
                    pageLabel: pageLabel,
                    snippet: snippet
                )
            )
        }

        @MainActor
        private func handleDidEndDocumentFind(_ document: PDFDocument?) {
            guard !isCancellingFind,
                  let pdfView,
                  document === pdfView.document else { return }
            finishSearch(in: pdfView)
        }

        func didMatchString(_ instance: PDFSelection) {
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    handleMatchedSelection(instance)
                }
            } else {
                let box = PDFSelectionTransferBox(instance)
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        self?.handleMatchedSelection(box.selection)
                    }
                }
            }
        }

        func documentDidEndDocumentFind(_ notification: Notification) {
            let docBox = PDFDocTransferBox(notification.object as? PDFDocument)
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    handleDidEndDocumentFind(docBox.document)
                }
            } else {
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        self?.handleDidEndDocumentFind(docBox.document)
                    }
                }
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

private final class PDFSelectionTransferBox: @unchecked Sendable {
    let selection: PDFSelection
    init(_ selection: PDFSelection) {
        self.selection = selection
    }
}

@Observable
@MainActor
private final class PDFOverlayHostState {
    var noteID: UUID
    let pageID: UUID
    let pageSize: CGSize
    var payload: PageOverlaysPayload
    var toolMode: EditorToolMode
    var tapeColorHex: String
    var tapePattern: TapePattern
    var stickyNoteColorHex: String
    var stickyNoteLined: Bool
    var stickyNoteIconSize: Double
    var session: EditorSessionController?
    var settings: AppSettings
    @ObservationIgnored var onPayloadChange: ((PageOverlaysPayload) -> Void)?

    init(
        noteID: UUID,
        pageID: UUID,
        pageSize: CGSize,
        payload: PageOverlaysPayload,
        toolMode: EditorToolMode,
        tapeColorHex: String,
        tapePattern: TapePattern,
        stickyNoteColorHex: String,
        stickyNoteLined: Bool,
        stickyNoteIconSize: Double,
        session: EditorSessionController?,
        settings: AppSettings,
        onPayloadChange: ((PageOverlaysPayload) -> Void)?
    ) {
        self.noteID = noteID
        self.pageID = pageID
        self.pageSize = pageSize
        self.payload = payload
        self.toolMode = toolMode
        self.tapeColorHex = tapeColorHex
        self.tapePattern = tapePattern
        self.stickyNoteColorHex = stickyNoteColorHex
        self.stickyNoteLined = stickyNoteLined
        self.stickyNoteIconSize = stickyNoteIconSize
        self.session = session
        self.settings = settings
        self.onPayloadChange = onPayloadChange
    }
}

private struct PDFOverlayHostView: View {
    let state: PDFOverlayHostState

    var body: some View {
        let _ = state.payload
        OverlayCanvasLayer(
            noteID: state.noteID,
            pageID: state.pageID,
            pageSize: state.pageSize,
            payload: Binding(
                get: { state.payload },
                set: { newValue in
                    state.payload = newValue
                    state.onPayloadChange?(newValue)
                }
            ),
            toolMode: state.toolMode,
            tapeColorHex: state.tapeColorHex,
            tapePattern: state.tapePattern,
            stickyNoteColorHex: state.stickyNoteColorHex,
            stickyNoteLined: state.stickyNoteLined,
            stickyNoteIconSize: state.stickyNoteIconSize,
            session: state.session,
            settings: state.settings,
            onChanged: { }
        )
    }
}

final class PDFPageOverlayContainer: UIView {
    let pageID: UUID
    let pageSize: CGSize
    weak var pdfPage: PDFPage?
    let canvasContainer: SinglePageCanvasUIView
    var needsInitialLoad = true
    var toolMode: EditorToolMode = .draw {
        didSet { updateInteractionRouting() }
    }

    private var overlayFrames: [CGRect] = []
    private var stickyNoteHitRects: [CGRect] = []
    private var overlayState: PDFOverlayHostState?
    private var hostingController: UIHostingController<PDFOverlayHostView>?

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
        stickyNoteColorHex: String = StickyNoteOverlay.defaultColorHex,
        stickyNoteLined: Bool = true,
        stickyNoteIconSize: Double = StickyNoteOverlay.defaultCollapsedIconSize,
        session: EditorSessionController? = nil,
        settings: AppSettings = .shared,
        onPayloadChange: @escaping (PageOverlaysPayload) -> Void
    ) {
        self.toolMode = toolMode
        self.canvasContainer.noteID = noteID
        self.overlayFrames = collectFrames(from: payload)
        self.stickyNoteHitRects = collectStickyNoteHitRects(from: payload)

        // Lazily instantiate SwiftUI OverlayCanvasLayer only when overlays exist or non-draw mode needs it.
        if payload.isEmpty && toolMode == .draw && hostingController == nil {
            updateInteractionRouting()
            return
        }

        let handleChange: (PageOverlaysPayload) -> Void = { [weak self] updated in
            if let self {
                self.overlayFrames = self.collectFrames(from: updated)
                self.stickyNoteHitRects = self.collectStickyNoteHitRects(from: updated)
                self.updateInteractionRouting()
            }
            onPayloadChange(updated)
        }

        if let state = overlayState {
            if state.noteID != noteID { state.noteID = noteID }
            if state.payload != payload { state.payload = payload }
            if state.toolMode != toolMode { state.toolMode = toolMode }
            if state.tapeColorHex != tapeColorHex { state.tapeColorHex = tapeColorHex }
            if state.tapePattern != tapePattern { state.tapePattern = tapePattern }
            if state.stickyNoteColorHex != stickyNoteColorHex { state.stickyNoteColorHex = stickyNoteColorHex }
            if state.stickyNoteLined != stickyNoteLined { state.stickyNoteLined = stickyNoteLined }
            if state.stickyNoteIconSize != stickyNoteIconSize { state.stickyNoteIconSize = stickyNoteIconSize }
            if state.session !== session { state.session = session }
            if state.settings !== settings { state.settings = settings }
            state.onPayloadChange = handleChange
        } else {
            let state = PDFOverlayHostState(
                noteID: noteID,
                pageID: pageID,
                pageSize: pageSize,
                payload: payload,
                toolMode: toolMode,
                tapeColorHex: tapeColorHex,
                tapePattern: tapePattern,
                stickyNoteColorHex: stickyNoteColorHex,
                stickyNoteLined: stickyNoteLined,
                stickyNoteIconSize: stickyNoteIconSize,
                session: session,
                settings: settings,
                onPayloadChange: handleChange
            )
            let host = UIHostingController(rootView: PDFOverlayHostView(state: state))
            host.view.backgroundColor = .clear
            host.view.frame = bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(host.view)
            self.overlayState = state
            self.hostingController = host
        }
        updateInteractionRouting()
    }

    func containsStickyNote(at point: CGPoint) -> Bool {
        stickyNoteHitRects.contains { $0.contains(point) }
    }

    private func updateInteractionRouting() {
        canvasContainer.isUserInteractionEnabled = (toolMode == .draw)
        hostingController?.view.isUserInteractionEnabled = (toolMode != .draw) || !stickyNoteHitRects.isEmpty
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        switch toolMode {
        case .draw:
            if containsStickyNote(at: point), let hostView = hostingController?.view {
                return hostView.hitTest(convert(point, to: hostView), with: event)
            }
            return canvasContainer.hitTest(convert(point, to: canvasContainer), with: event)
        case .text, .stickyNote, .tape:
            return hostingController?.view.hitTest(convert(point, to: hostingController?.view ?? self), with: event)
        case .formAndSelect:
            let hitOverlay = overlayFrames.contains { $0.insetBy(dx: -14, dy: -14).contains(point) }
            if hitOverlay, let hostView = hostingController?.view {
                return hostView.hitTest(convert(point, to: hostView), with: event)
            }
            return nil
        }
    }

    private func collectStickyNoteHitRects(from payload: PageOverlaysPayload) -> [CGRect] {
        payload.stickyNotes.map { sticky in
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

    private func collectFrames(from payload: PageOverlaysPayload) -> [CGRect] {
        var rects: [CGRect] = []
        rects.append(contentsOf: payload.images.map { $0.frame.cgRect })
        rects.append(contentsOf: payload.stickers.map { $0.frame.cgRect })
        rects.append(contentsOf: payload.stickyNotes.map { $0.displayRect })
        rects.append(contentsOf: payload.textBoxes.map { $0.frame.cgRect })
        rects.append(contentsOf: payload.tapeStrips.map { $0.frame.cgRect })
        rects.append(contentsOf: payload.links.map { $0.displayRect(in: payload) })
        return rects
    }
}
