import PencilKit
import PhotosUI
import SwiftData
import SwiftUI

struct NoteEditorView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettings.self) private var settings

    let note: NoteDocument
    let onClose: () -> Void

    @State private var session = EditorSessionController()
    @State private var toolMode: EditorToolMode = .draw
    @State private var currentPageIndex: Int = 0
    @State private var zoomScale: CGFloat = 1.0
    @State private var overlaysByPage: [UUID: PageOverlaysPayload] = [:]
    @State private var documentReloadToken: Int = 0

    @State private var tapeColorHex: String = "#F59E0B"
    @State private var tapePattern: TapePattern = .striped

    @State private var showInkSettingsPopover = false
    @State private var showTemplatePopover = false
    @State private var showPageManager = false
    @State private var showStickerPicker = false
    @State private var showSignaturePad = false
    @State private var showScannerSheet = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var shareItem: ShareURLItem?
    @State private var alertMessage: String?

    private var activePageID: UUID {
        if note.pages.indices.contains(currentPageIndex) {
            return note.pages[currentPageIndex].id
        }
        return note.pages.first?.id ?? note.id
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Mode-specific helper banner for Text / Tape / Form modes
                if toolMode != .draw {
                    modeHelperBar
                }

                Group {
                    switch note.kind {
                    case .blank:
                        BlankNotePagesView(
                            note: note,
                            session: session,
                            toolMode: toolMode,
                            tapeColorHex: tapeColorHex,
                            tapePattern: tapePattern,
                            overlaysByPage: $overlaysByPage,
                            currentPageIndex: $currentPageIndex,
                            zoomScale: $zoomScale,
                            onPersistPageOverlays: persistOverlays(for:),
                            onAddPage: addPageAtEnd
                        )

                    case .whiteboard:
                        WhiteboardCanvasView(
                            note: note,
                            session: session,
                            toolMode: toolMode,
                            tapeColorHex: tapeColorHex,
                            tapePattern: tapePattern,
                            overlaysByPage: $overlaysByPage,
                            onPersistPageOverlays: persistOverlays(for:)
                        )

                    case .pdf:
                        PDFAnnotatedCanvasView(
                            note: note,
                            session: session,
                            toolMode: toolMode,
                            tapeColorHex: tapeColorHex,
                            tapePattern: tapePattern,
                            overlaysByPage: $overlaysByPage,
                            currentPageIndex: $currentPageIndex,
                            documentReloadToken: documentReloadToken,
                            onPersistPageOverlays: persistOverlays(for:)
                        )
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 12) {
                        Button {
                            session.setToolPickerVisible(false)
                            try? modelContext.save()
                            onClose()
                        } label: {
                            Label("Library", systemImage: "chevron.left")
                        }

                        TextField(
                            "Note Title",
                            text: Binding(
                                get: { note.title },
                                set: {
                                    note.title = $0
                                    note.updatedAt = Date()
                                }
                            )
                        )
                        .font(.headline)
                        .frame(minWidth: 140, maxWidth: 260)
                    }
                }

                ToolbarItem(placement: .principal) {
                    Picker("Mode", selection: $toolMode) {
                        ForEach(EditorToolMode.allCases) { mode in
                            Label(mode.displayName, systemImage: mode.iconName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 360)
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        session.undo()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }

                    Button {
                        session.redo()
                    } label: {
                        Image(systemName: "arrow.uturn.forward")
                    }

                    Button {
                        showInkSettingsPopover = true
                    } label: {
                        Image(systemName: "scribble.variable")
                    }
                    .popover(isPresented: $showInkSettingsPopover) {
                        inkToolsPopover
                    }

                    Menu {
                        Button {
                            insertTextBoxCentered()
                        } label: {
                            Label("Text Box / Checklist", systemImage: "textbox")
                        }
                        Button {
                            insertStickyNote()
                        } label: {
                            Label("Sticky Note", systemImage: "note.text")
                        }
                        Button {
                            showPhotoPicker = true
                        } label: {
                            Label("Photo from Library", systemImage: "photo")
                        }
                        Button {
                            showScannerSheet = true
                        } label: {
                            Label("Scan Document", systemImage: "doc.viewfinder")
                        }
                        Button {
                            showStickerPicker = true
                        } label: {
                            Label("Sticker", systemImage: "face.smiling")
                        }
                        Button {
                            showSignaturePad = true
                        } label: {
                            Label("Signature", systemImage: "signature")
                        }
                    } label: {
                        Label("Insert", systemImage: "plus.circle")
                    }

                    if note.kind != .pdf {
                        Button {
                            showTemplatePopover = true
                        } label: {
                            Image(systemName: "doc.plaintext")
                        }
                        .popover(isPresented: $showTemplatePopover) {
                            templatePopover
                        }
                    }

                    if note.kind != .whiteboard {
                        Button {
                            showPageManager = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "square.grid.2x2")
                                Text("\(currentPageIndex + 1)/\(note.pages.count)")
                                    .font(.caption.monospacedDigit())
                            }
                        }
                    }

                    Menu {
                        Button {
                            exportFlattenedPDF(revealTape: false)
                        } label: {
                            Label("Export Flattened PDF", systemImage: "doc.richtext")
                        }
                        Button {
                            exportFlattenedPDF(revealTape: true)
                        } label: {
                            Label("Export PDF (Reveal All Tape)", systemImage: "eye")
                        }
                        Button {
                            exportNotePackage()
                        } label: {
                            Label("Export .notestudio Package", systemImage: "shippingbox")
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
            }
            .onChange(of: toolMode) { _, newMode in
                session.setToolPickerVisible(newMode == .draw)
            }
            .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotoItem, matching: .images)
            .onChange(of: selectedPhotoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        await MainActor.run {
                            insertImage(data: data, isSignature: false)
                            selectedPhotoItem = nil
                        }
                    }
                }
            }
            .sheet(isPresented: $showPageManager) {
                PageManagerSheet(note: note, currentPageIndex: $currentPageIndex) {
                    documentReloadToken += 1
                }
            }
            .sheet(isPresented: $showStickerPicker) {
                StickerPickerSheet { symbol, tintHex in
                    insertSymbolSticker(symbol: symbol, tintHex: tintHex)
                } onSelectCustomImageData: { data in
                    insertCustomSticker(data: data)
                }
            }
            .sheet(isPresented: $showSignaturePad) {
                SignaturePadSheet { sigData in
                    insertImage(data: sigData, isSignature: true)
                }
            }
            .sheet(isPresented: $showScannerSheet) {
                DocumentScannerSheet { images in
                    for img in images {
                        if let data = img.jpegData(compressionQuality: 0.85) {
                            insertImage(data: data, isSignature: false)
                        }
                    }
                }
            }
            .sheet(item: $shareItem) { item in
                ActivityShareSheet(items: [item.url])
            }
            .alert("NoteStudio", isPresented: Binding(get: { alertMessage != nil }, set: { if !$0 { alertMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(alertMessage ?? "")
            }
        }
    }

    // MARK: - Subviews

    private var modeHelperBar: some View {
        HStack(spacing: 12) {
            switch toolMode {
            case .text:
                Label("Tap anywhere on the page to place a text box, or tap an existing overlay to edit/move.", systemImage: "textbox")
                    .font(.caption)
            case .tape:
                Label("Drag across content to cover with study tape. Tap tape strips to reveal/hide.", systemImage: "rectangle.fill")
                    .font(.caption)
                Spacer()
                ForEach(["#F59E0B", "#3B82F6", "#10B981", "#EC4899"], id: \.self) { hex in
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 18, height: 18)
                        .overlay {
                            if tapeColorHex == hex {
                                Circle().stroke(Color.primary, lineWidth: 2).padding(-2)
                            }
                        }
                        .onTapGesture { tapeColorHex = hex }
                }
                Picker("Pattern", selection: $tapePattern) {
                    ForEach(TapePattern.allCases) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                .pickerStyle(.menu)
            case .formAndSelect:
                Label("Form & Study Mode: Fill PDF fields, select text, or tap study tape to reveal answers.", systemImage: "hand.point.up.left")
                    .font(.caption)
            case .draw:
                EmptyView()
            }
            Spacer()
            Button("Back to Draw") {
                toolMode = .draw
            }
            .font(.caption.bold())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground))
    }

    private var inkToolsPopover: some View {
        @Bindable var bindableSettings = settings
        @Bindable var bindableSession = session
        return Form {
            Section("Quick Tools") {
                Toggle("Ruler", isOn: $bindableSession.isRulerActive)
                Button {
                    session.applyTool(PKLassoTool())
                } label: {
                    Label("Lasso Selection", systemImage: "lasso")
                }
                Button {
                    session.applyTool(PKEraserTool(.vector))
                } label: {
                    Label("Stroke Eraser", systemImage: "eraser")
                }
                Button {
                    session.applyTool(PKEraserTool(.bitmap))
                } label: {
                    Label("Pixel Eraser", systemImage: "eraser.line.dashed")
                }
                Button {
                    if !session.snapLastStroke() {
                        alertMessage = "Draw a line, circle, triangle, or rectangle first, then tap Snap Last Stroke (or hold Apple Pencil briefly at the end of a stroke)."
                    }
                } label: {
                    Label("Snap Last Stroke to Shape", systemImage: "square.on.circle")
                }
            }

            Section("Smart Ink") {
                Toggle("Apple Pencil Only", isOn: $bindableSettings.pencilOnlyDrawing)
                Toggle("Auto-Shape on Hold", isOn: $bindableSettings.autoShapeEnabled)

                Picker("Line Style", selection: $bindableSettings.inkLineStyle) {
                    ForEach(InkLineStyle.allCases) { style in
                        Label(style.displayName, systemImage: style.iconName).tag(style)
                    }
                }

                VStack(alignment: .leading) {
                    HStack {
                        Text("Stabilization")
                        Spacer()
                        Text("\(Int(settings.stabilizationStrength * 100))%").foregroundStyle(.secondary)
                    }
                    Slider(value: $bindableSettings.stabilizationStrength, in: 0...1, step: 0.05)
                }
            }

            if note.kind == .blank {
                Section("Zoom") {
                    HStack {
                        Button("-") { zoomScale = max(0.5, zoomScale - 0.15) }
                        Spacer()
                        Text("\(Int(zoomScale * 100))%").monospacedDigit()
                        Spacer()
                        Button("+") { zoomScale = min(2.5, zoomScale + 0.15) }
                    }
                }
            }
        }
        .frame(width: 320, height: 480)
    }

    private var templatePopover: some View {
        Form {
            Section("Paper Template") {
                Picker(
                    "Template",
                    selection: Binding(
                        get: { note.template },
                        set: {
                            note.template = $0
                            note.updatedAt = Date()
                            try? modelContext.save()
                        }
                    )
                ) {
                    ForEach(PaperTemplate.allCases) { t in
                        Label(t.displayName, systemImage: t.iconName).tag(t)
                    }
                }
                .pickerStyle(.inline)
            }

            Section("Paper Theme") {
                Picker(
                    "Theme",
                    selection: Binding(
                        get: { note.theme },
                        set: {
                            note.theme = $0
                            note.updatedAt = Date()
                            try? modelContext.save()
                        }
                    )
                ) {
                    ForEach(PaperTheme.allCases) { th in
                        Text(th.displayName).tag(th)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
        .frame(width: 320, height: 460)
    }

    // MARK: - Overlay Mutations

    private func loadPayloadForActivePage() -> PageOverlaysPayload {
        if let cached = overlaysByPage[activePageID] {
            return cached
        }
        return NoteFileStore.shared.loadOverlays(noteID: note.id, pageID: activePageID)
    }

    private func persistOverlays(for pageID: UUID) {
        guard let payload = overlaysByPage[pageID] else { return }
        try? NoteFileStore.shared.saveOverlays(payload, noteID: note.id, pageID: pageID)
        note.updatedAt = Date()
    }

    private func insertTextBoxCentered() {
        var payload = loadPayloadForActivePage()
        let box = TextBoxOverlay(
            frame: CodableRect(x: 120, y: 160, width: 260, height: 110),
            text: "Type here...",
            colorHex: note.theme.preferredTextHex
        )
        payload.textBoxes.append(box)
        overlaysByPage[activePageID] = payload
        persistOverlays(for: activePageID)
        toolMode = .text
    }

    private func insertStickyNote() {
        var payload = loadPayloadForActivePage()
        let sticky = StickyNoteOverlay(
            frame: CodableRect(x: 160, y: 180, width: 200, height: 170),
            title: "Sticky Note",
            body: ""
        )
        payload.stickyNotes.append(sticky)
        overlaysByPage[activePageID] = payload
        persistOverlays(for: activePageID)
        toolMode = .formAndSelect
    }

    private func insertImage(data: Data, isSignature: Bool) {
        guard let fileName = try? NoteFileStore.shared.saveImageData(data, noteID: note.id, preferredExtension: isSignature ? "png" : "jpg") else {
            return
        }
        var payload = loadPayloadForActivePage()
        let rect = isSignature
            ? CodableRect(x: 140, y: 260, width: 200, height: 84)
            : CodableRect(x: 100, y: 140, width: 260, height: 200)
        payload.images.append(ImageOverlay(frame: rect, mediaFileName: fileName, isSignature: isSignature))
        overlaysByPage[activePageID] = payload
        persistOverlays(for: activePageID)
        toolMode = .formAndSelect
    }

    private func insertSymbolSticker(symbol: String, tintHex: String) {
        var payload = loadPayloadForActivePage()
        payload.stickers.append(
            StickerOverlay(
                frame: CodableRect(x: 180, y: 200, width: 72, height: 72),
                symbolOrEmoji: symbol,
                tintHex: tintHex
            )
        )
        overlaysByPage[activePageID] = payload
        persistOverlays(for: activePageID)
        toolMode = .formAndSelect
    }

    private func insertCustomSticker(data: Data) {
        guard let fileName = try? NoteFileStore.shared.saveImageData(data, noteID: note.id, preferredExtension: "png") else {
            return
        }
        var payload = loadPayloadForActivePage()
        payload.stickers.append(
            StickerOverlay(
                frame: CodableRect(x: 180, y: 200, width: 96, height: 96),
                customStickerFileName: fileName
            )
        )
        overlaysByPage[activePageID] = payload
        persistOverlays(for: activePageID)
        toolMode = .formAndSelect
    }

    private func addPageAtEnd() {
        do {
            _ = try PDFService.insertBlankPage(into: note, afterIndex: note.pages.count - 1)
            try modelContext.save()
            currentPageIndex = note.pages.count - 1
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    private func exportFlattenedPDF(revealTape: Bool) {
        do {
            let data = try PDFService.exportFlattenedPDF(note: note, revealAllTape: revealTape)
            let safeName = note.title.replacingOccurrences(of: "/", with: "-")
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName).pdf")
            try data.write(to: url, options: .atomic)
            shareItem = ShareURLItem(url: url)
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    private func exportNotePackage() {
        do {
            let url = try NoteFileStore.shared.exportNotePackage(note)
            shareItem = ShareURLItem(url: url)
        } catch {
            alertMessage = error.localizedDescription
        }
    }
}
