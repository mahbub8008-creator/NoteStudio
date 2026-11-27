import Observation
import PencilKit
import SwiftUI
import UIKit

@Observable
final class EditorSessionController {
    let toolPicker = PKToolPicker()
    weak var activeCanvasView: PKCanvasView?
    weak var activeSinglePageView: SinglePageCanvasUIView?
    weak var activePDFView: AnyObject?

    var isRulerActive: Bool = false {
        didSet { activeCanvasView?.isRulerActive = isRulerActive }
    }

    func registerActiveCanvas(_ canvasView: PKCanvasView, singlePageView: SinglePageCanvasUIView? = nil, pencilOnly: Bool) {
        activeCanvasView = canvasView
        if let singlePageView {
            activeSinglePageView = singlePageView
        }
        canvasView.drawingPolicy = pencilOnly ? .pencilOnly : .anyInput
        canvasView.isRulerActive = isRulerActive
        toolPicker.addObserver(canvasView)
        toolPicker.setVisible(true, forFirstResponder: canvasView)
        if !canvasView.isFirstResponder {
            canvasView.becomeFirstResponder()
        }
    }

    func setToolPickerVisible(_ visible: Bool) {
        guard let canvasView = activeCanvasView else { return }
        toolPicker.setVisible(visible, forFirstResponder: canvasView)
        if visible {
            canvasView.becomeFirstResponder()
        } else {
            canvasView.resignFirstResponder()
        }
    }

    func applyTool(_ tool: PKTool) {
        activeCanvasView?.tool = tool
    }

    func undo() {
        activeCanvasView?.undoManager?.undo()
    }

    func redo() {
        activeCanvasView?.undoManager?.redo()
    }

    @discardableResult
    func snapLastStroke() -> Bool {
        activeSinglePageView?.snapLastStroke() ?? false
    }
}

struct BlankNotePagesView: View {
    let note: NoteDocument
    let session: EditorSessionController
    @Environment(AppSettings.self) private var settings

    let toolMode: EditorToolMode
    let tapeColorHex: String
    let tapePattern: TapePattern
    @Binding var overlaysByPage: [UUID: PageOverlaysPayload]
    @Binding var currentPageIndex: Int
    @Binding var zoomScale: CGFloat
    let onPersistPageOverlays: (UUID) -> Void
    let onAddPage: () -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView([.horizontal, .vertical]) {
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
                                settings: settings,
                                session: session
                            )
                            .frame(width: baseSize.width, height: baseSize.height)

                            OverlayCanvasLayer(
                                noteID: note.id,
                                pageSize: baseSize,
                                payload: bindingForPage(pageMeta.id),
                                toolMode: toolMode,
                                tapeColorHex: tapeColorHex,
                                tapePattern: tapePattern,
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
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(.ultraThinMaterial, in: Capsule())
                                .padding(10)
                        }
                        .id(pageMeta.id)
                        .onTapGesture {
                            currentPageIndex = index
                        }
                    }

                    Button(action: onAddPage) {
                        Label("Add Page", systemImage: "plus.rectangle.on.rectangle")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                            .background(.regularMaterial, in: Capsule())
                    }
                    .padding(.bottom, 120)
                }
                .padding(.horizontal, 32)
                .padding(.vertical, 24)
                .frame(minWidth: 760)
            }
            .background(Color(.systemGroupedBackground))
            .onChange(of: currentPageIndex) { _, newIdx in
                if note.pages.indices.contains(newIdx) {
                    withAnimation {
                        proxy.scrollTo(note.pages[newIdx].id, anchor: .top)
                    }
                }
            }
        }
    }

    private func pageSize(for page: PageMeta) -> CGSize {
        if page.rotation == 90 || page.rotation == 270 {
            return CGSize(width: PDFService.defaultPageSize.height, height: PDFService.defaultPageSize.width)
        }
        return PDFService.defaultPageSize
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
    let settings: AppSettings
    let session: EditorSessionController

    func makeUIView(context: Context) -> SinglePageCanvasUIView {
        let view = SinglePageCanvasUIView(pageID: pageID)
        view.showTemplateBackground = true
        view.applyTemplate(template, theme: theme)
        view.applyDrawing(NoteFileStore.shared.loadDrawing(noteID: noteID, pageID: pageID))
        view.onDrawingChanged = { drawing in
            try? NoteFileStore.shared.saveDrawing(drawing, noteID: noteID, pageID: pageID)
        }
        view.onCanvasBecameActive = { canvas in
            session.registerActiveCanvas(canvas, singlePageView: view, pencilOnly: settings.pencilOnlyDrawing)
        }
        configureBehavior(view)
        DispatchQueue.main.async {
            if session.activeCanvasView == nil {
                session.registerActiveCanvas(view.canvasView, singlePageView: view, pencilOnly: settings.pencilOnlyDrawing)
            }
        }
        return view
    }

    func updateUIView(_ uiView: SinglePageCanvasUIView, context: Context) {
        uiView.applyTemplate(template, theme: theme)
        configureBehavior(uiView)
    }

    private func configureBehavior(_ view: SinglePageCanvasUIView) {
        view.autoShapeEnabled = settings.autoShapeEnabled
        view.stabilizationStrength = settings.stabilizationStrength
        view.inkLineStyle = settings.inkLineStyle
        view.doubleTapTogglesEraser = settings.doubleTapTogglesEraser
        view.showHoverPreview = settings.showHoverPreview
        view.canvasView.drawingPolicy = settings.pencilOnlyDrawing ? .pencilOnly : .anyInput
        view.isUserInteractionEnabled = (toolMode == .draw)
    }
}
