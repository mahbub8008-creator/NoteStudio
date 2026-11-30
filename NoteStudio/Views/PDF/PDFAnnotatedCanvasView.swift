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

        ThumbRejectionGestureRecognizer.installIfNeeded(on: pdfView)
        context.coordinator.attachScrollLockIfNeeded(to: pdfView)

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

        if !context.coordinator.isApplyingInitialPage,
           let doc = pdfView.document,
           let targetPage = doc.page(at: currentPageIndex),
           pdfView.currentPage !== targetPage,
           context.coordinator.lastNavigatedPageIndex != currentPageIndex {
            context.coordinator.lastNavigatedPageIndex = currentPageIndex
            pdfView.go(to: targetPage)
        }

        context.coordinator.attachScrollLockIfNeeded(to: pdfView)
        context.coordinator.refreshVisibleContainersIfNeeded()
    }

    static func dismantleUIView(_ uiView: PDFView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
        coordinator.detachScrollLock()
        if !coordinator.isApplyingInitialPage,
           let doc = uiView.document,
           let current = uiView.currentPage {
            let idx = doc.index(for: current)
            if idx != NSNotFound, coordinator.parent.note.pages.indices.contains(idx) {
                NoteFileStore.shared.saveLastPageIndex(
                    idx,
                    pageID: coordinator.parent.note.pages[idx].id,
                    for: coordinator.parent.note.id
                )
            }
        }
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

        coordinator.loadingIndicator?.startAnimating()

        DispatchQueue.global(qos: .userInitiated).async {
            let doc = PDFDocument(url: url)
            let box = PDFDocTransferBox(doc)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard coordinator.loadGeneration == expectedGen else { return }
                    coordinator.loadingIndicator?.stopAnimating()
                    guard let loadedDoc = box.document else { return }

                    let targetIdx = loadedDoc.pageCount > 0
                        ? max(0, min(coordinator.parent.currentPageIndex, loadedDoc.pageCount - 1))
                        : 0

                    coordinator.isApplyingInitialPage = true
                    pdfView.document = loadedDoc

                    if loadedDoc.pageCount > 0, let page = loadedDoc.page(at: targetIdx) {
                        coordinator.lastNavigatedPageIndex = targetIdx
                        pdfView.layoutIfNeeded()
                        pdfView.layoutDocumentView()
                        pdfView.go(to: page)
                        coordinator.attachScrollLockIfNeeded(to: pdfView)
                        coordinator.enforceHorizontalLockIfNeeded()

                        if targetIdx == 0 {
                            DispatchQueue.main.async {
                                MainActor.assumeIsolated {
                                    if coordinator.loadGeneration == expectedGen {
                                        coordinator.isApplyingInitialPage = false
                                        coordinator.attachScrollLockIfNeeded(to: pdfView)
                                        coordinator.enforceHorizontalLockIfNeeded()
                                    }
                                }
                            }
                        } else {
                            DispatchQueue.main.async {
                                MainActor.assumeIsolated {
                                    guard coordinator.loadGeneration == expectedGen else { return }
                                    pdfView.layoutIfNeeded()
                                    if let p = pdfView.document?.page(at: targetIdx), pdfView.currentPage !== p {
                                        pdfView.go(to: p)
                                    }
                                    coordinator.attachScrollLockIfNeeded(to: pdfView)
                                    coordinator.enforceHorizontalLockIfNeeded()
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) {
                                        MainActor.assumeIsolated {
                                            guard coordinator.loadGeneration == expectedGen else { return }
                                            if let p = pdfView.document?.page(at: targetIdx), pdfView.currentPage !== p {
                                                pdfView.go(to: p)
                                            }
                                            coordinator.lastNavigatedPageIndex = targetIdx
                                            coordinator.isApplyingInitialPage = false
                                            if coordinator.parent.currentPageIndex != targetIdx {
                                                coordinator.parent.currentPageIndex = targetIdx
                                            }
                                            coordinator.attachScrollLockIfNeeded(to: pdfView)
                                            coordinator.enforceHorizontalLockIfNeeded()
                                        }
                                    }
                                }
                            }
                        }
                    } else {
                        coordinator.isApplyingInitialPage = false
                        coordinator.attachScrollLockIfNeeded(to: pdfView)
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
    final class Coordinator: NSObject, PDFPageOverlayViewProvider, UIGestureRecognizerDelegate {
        var parent: PDFAnnotatedCanvasView
        weak var pdfView: PDFView?
        weak var loadingIndicator: UIActivityIndicatorView?
        weak var doubleTapGesture: UITapGestureRecognizer?
        weak var observedScrollView: UIScrollView?
        var contentOffsetObservation: NSKeyValueObservation?
        var boundsObservation: NSKeyValueObservation?
        var isLockingHorizontalOffset = false
        var isApplyingInitialPage = false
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

        @MainActor
        func attachScrollLockIfNeeded(to pdfView: PDFView) {
            ThumbRejectionGestureRecognizer.installIfNeeded(on: pdfView)
            guard let scrollView = PDFAnnotatedCanvasView.enclosingScrollView(in: pdfView) else { return }
            scrollView.alwaysBounceHorizontal = false
            scrollView.isDirectionalLockEnabled = true

            if observedScrollView !== scrollView {
                contentOffsetObservation?.invalidate()
                boundsObservation?.invalidate()
                observedScrollView = scrollView
                contentOffsetObservation = scrollView.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated {
                        self?.enforceHorizontalLockIfNeeded()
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
                attachScrollLockIfNeeded(to: pdfView)
                enforceHorizontalLockIfNeeded()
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
                if other is ThumbRejectionGestureRecognizer {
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
