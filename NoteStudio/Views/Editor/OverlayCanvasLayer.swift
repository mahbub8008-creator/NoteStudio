import SwiftUI
import UIKit

struct OverlayCanvasLayer: View {
    let noteID: UUID
    let pageID: UUID
    let pageSize: CGSize
    @Binding var payload: PageOverlaysPayload
    let toolMode: EditorToolMode
    let tapeColorHex: String
    let tapePattern: TapePattern
    var stickyNoteColorHex: String = StickyNoteOverlay.defaultColorHex
    var stickyNoteLined: Bool = true
    let onChanged: () -> Void

    @State private var selectedOverlayID: UUID?
    @State private var tapeDragStart: CGPoint?
    @State private var tapeDragCurrent: CGPoint?

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Creation planes for .tape and .text modes
            if toolMode == .tape {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 8)
                            .onChanged { value in
                                if tapeDragStart == nil { tapeDragStart = value.startLocation }
                                tapeDragCurrent = value.location
                            }
                            .onEnded { value in
                                let rect = normalizedRect(from: value.startLocation, to: value.location)
                                tapeDragStart = nil
                                tapeDragCurrent = nil
                                guard rect.width >= 24, rect.height >= 14 else { return }
                                let strip = TapeStripOverlay(
                                    frame: CodableRect(rect),
                                    colorHex: tapeColorHex,
                                    pattern: tapePattern,
                                    isRevealed: false
                                )
                                payload.tapeStrips.append(strip)
                                selectedOverlayID = strip.id
                                onChanged()
                            }
                    )
                    .onTapGesture {
                        selectedOverlayID = nil
                    }
            } else if toolMode == .text {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        let w: CGFloat = 240
                        let h: CGFloat = 96
                        let clampedX = min(max(12, location.x - w / 2), max(12, pageSize.width - w - 12))
                        let clampedY = min(max(12, location.y - h / 2), max(12, pageSize.height - h - 12))
                        let box = TextBoxOverlay(
                            frame: CodableRect(x: clampedX, y: clampedY, width: w, height: h),
                            text: "New text"
                        )
                        payload.textBoxes.append(box)
                        selectedOverlayID = box.id
                        onChanged()
                    }
            } else if toolMode == .stickyNote {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        if selectedOverlayID != nil {
                            selectedOverlayID = nil
                            dismissKeyboard()
                            return
                        }
                        let size = StickyNoteOverlay.defaultSize
                        let clamped = StickyNoteOverlay.clampedOrigin(
                            CGPoint(x: location.x - size.width * 0.5, y: location.y - size.height * 0.5),
                            size: size,
                            in: pageSize
                        )
                        let sticky = StickyNoteOverlay(
                            frame: CodableRect(
                                x: Double(clamped.x),
                                y: Double(clamped.y),
                                width: Double(size.width),
                                height: Double(size.height)
                            ),
                            title: "Sticky Note",
                            body: "",
                            colorHex: stickyNoteColorHex,
                            isLined: stickyNoteLined,
                            isCollapsed: false
                        )
                        payload.stickyNotes.append(sticky)
                        selectedOverlayID = sticky.id
                        onChanged()
                    }
            } else if toolMode == .formAndSelect {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedOverlayID = nil
                        dismissKeyboard()
                    }
            }

            // Live tape drawing preview
            if let start = tapeDragStart, let current = tapeDragCurrent {
                let preview = normalizedRect(from: start, to: current)
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(hex: tapeColorHex).opacity(0.65))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(Color.white, style: StrokeStyle(lineWidth: 1.5, dash: [4]))
                    )
                    .frame(width: preview.width, height: preview.height)
                    .position(x: preview.midX, y: preview.midY)
            }

            // 1. Images & Signatures
            ForEach($payload.images) { $img in
                DraggableOverlayFrame(
                    frame: $img.frame,
                    isSelected: selectedOverlayID == img.id,
                    isInteractive: toolMode != .draw,
                    minSize: CGSize(width: 48, height: 32),
                    onSelect: { selectedOverlayID = img.id },
                    onCommit: onChanged,
                    onDelete: {
                        payload.images.removeAll { $0.id == img.id }
                        onChanged()
                    },
                    extraActionIcon: "rotate.right",
                    onExtraAction: {
                        img.rotationDegrees = (img.rotationDegrees + 90).truncatingRemainder(dividingBy: 360)
                        onChanged()
                    }
                ) {
                    if let uiImage = NoteFileStore.shared.loadImage(noteID: noteID, fileName: img.mediaFileName) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFit()
                            .rotationEffect(.degrees(img.rotationDegrees))
                    } else {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.gray.opacity(0.2))
                            .overlay(Image(systemName: "photo"))
                    }
                }
                .allowsHitTesting(toolMode != .draw)
            }

            // 2. Stickers
            ForEach($payload.stickers) { $sticker in
                DraggableOverlayFrame(
                    frame: $sticker.frame,
                    isSelected: selectedOverlayID == sticker.id,
                    isInteractive: toolMode != .draw,
                    minSize: CGSize(width: 36, height: 36),
                    onSelect: { selectedOverlayID = sticker.id },
                    onCommit: onChanged,
                    onDelete: {
                        payload.stickers.removeAll { $0.id == sticker.id }
                        onChanged()
                    }
                ) {
                    if let custom = sticker.customStickerFileName,
                       let img = NoteFileStore.shared.loadImage(noteID: noteID, fileName: custom) {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                    } else if let sym = sticker.symbolOrEmoji {
                        if UIImage(systemName: sym) != nil {
                            Image(systemName: sym)
                                .resizable()
                                .scaledToFit()
                                .foregroundStyle(Color(hex: sticker.tintHex))
                                .padding(4)
                        } else {
                            Text(sym)
                                .font(.system(size: min(sticker.frame.width, sticker.frame.height) * 0.72))
                                .minimumScaleFactor(0.3)
                        }
                    }
                }
                .allowsHitTesting(toolMode != .draw)
            }

            // 3. Text Boxes
            ForEach($payload.textBoxes) { $box in
                DraggableOverlayFrame(
                    frame: $box.frame,
                    isSelected: selectedOverlayID == box.id,
                    isInteractive: toolMode != .draw,
                    minSize: CGSize(width: 120, height: 48),
                    onSelect: { selectedOverlayID = box.id },
                    onCommit: onChanged,
                    onDelete: {
                        payload.links.removeAll { $0.overlayID == box.id }
                        payload.textBoxes.removeAll { $0.id == box.id }
                        onChanged()
                    },
                    onRequestLink: {
                        LinkController.shared.requestLink(
                            noteID: noteID,
                            pageID: pageID,
                            rect: box.frame,
                            overlayID: box.id
                        )
                    }
                ) {
                    TextBoxContentView(
                        box: $box,
                        isSelected: selectedOverlayID == box.id,
                        isInteractive: toolMode != .draw,
                        onCommit: onChanged
                    )
                }
                .allowsHitTesting(toolMode != .draw)
            }

            // 4. Study Tape Strips (1.8)
            ForEach($payload.tapeStrips) { $tape in
                DraggableOverlayFrame(
                    frame: $tape.frame,
                    isSelected: selectedOverlayID == tape.id,
                    isInteractive: toolMode != .draw,
                    minSize: CGSize(width: 28, height: 14),
                    onSelect: { selectedOverlayID = tape.id },
                    onCommit: onChanged,
                    onDelete: {
                        payload.tapeStrips.removeAll { $0.id == tape.id }
                        onChanged()
                    },
                    extraActionIcon: tape.isRevealed ? "eye.slash" : "eye",
                    onExtraAction: {
                        tape.isRevealed.toggle()
                        onChanged()
                    }
                ) {
                    TapeStripVisual(tape: tape)
                        .onTapGesture {
                            if toolMode != .draw {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    tape.isRevealed.toggle()
                                }
                                selectedOverlayID = tape.id
                                onChanged()
                            }
                        }
                }
                .allowsHitTesting(toolMode != .draw)
            }

            // 5. Sticky Notes (always freely movable & collapsible, even in Draw mode)
            ForEach($payload.stickyNotes) { $sticky in
                StickyNoteOverlayView(
                    sticky: $sticky,
                    pageSize: pageSize,
                    isSelected: selectedOverlayID == sticky.id,
                    onSelect: { selectedOverlayID = sticky.id },
                    onCommit: onChanged,
                    onDelete: {
                        if selectedOverlayID == sticky.id {
                            selectedOverlayID = nil
                        }
                        payload.stickyNotes.removeAll { $0.id == sticky.id }
                        onChanged()
                    }
                )
                .zIndex(selectedOverlayID == sticky.id ? 20 : (sticky.isCollapsed ? 10 : 14))
            }

            // 6. Page & Note Links
            ForEach(payload.links) { link in
                let anchorRect = link.displayRect(in: payload)
                let badgeX = min(max(anchorRect.minX + 13, 13), max(13, pageSize.width - 13))
                let badgeY = min(max(anchorRect.minY + 13, 13), max(13, pageSize.height - 13))
                Image(systemName: "link")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color(hex: "#3B6EF6")))
                    .overlay(Circle().stroke(Color.white.opacity(0.9), lineWidth: 1.2))
                    .shadow(color: .black.opacity(0.20), radius: 2, x: 0, y: 1)
                    .contentShape(Circle())
                    .onTapGesture {
                        LinkController.shared.navigate(noteID: link.targetNoteID, pageID: link.targetPageID)
                    }
                    .accessibilityLabel("Open link: \(link.label)")
                    .position(x: badgeX, y: badgeY)
                    .allowsHitTesting(toolMode != .draw)
            }
        }
        .frame(width: pageSize.width, height: pageSize.height, alignment: .topLeading)
        .coordinateSpace(name: "overlayPageCanvas")
        .allowsHitTesting(toolMode != .draw || !payload.stickyNotes.isEmpty)
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func normalizedRect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(b.x - a.x),
            height: abs(b.y - a.y)
        )
    }
}

private struct DraggableOverlayFrame<Content: View>: View {
    @Binding var frame: CodableRect
    let isSelected: Bool
    let isInteractive: Bool
    let minSize: CGSize
    let onSelect: () -> Void
    let onCommit: () -> Void
    let onDelete: () -> Void
    var extraActionIcon: String?
    var onExtraAction: (() -> Void)?
    var onRequestLink: (() -> Void)?
    @ViewBuilder let content: () -> Content

    @State private var dragOffset: CGSize = .zero
    @State private var resizeBase: CodableRect?

    var body: some View {
        let liveX = max(0, frame.x + Double(dragOffset.width))
        let liveY = max(0, frame.y + Double(dragOffset.height))

        ZStack(alignment: .bottomTrailing) {
            content()
                .frame(width: frame.width, height: frame.height)
                .contentShape(Rectangle())
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(isSelected && isInteractive ? Color.accentColor : Color.clear, lineWidth: 1.75)
                )
                .onTapGesture {
                    guard isInteractive else { return }
                    onSelect()
                }
                .gesture(
                    DragGesture(minimumDistance: 3, coordinateSpace: .named("overlayPageCanvas"))
                        .onChanged { value in
                            guard isInteractive else { return }
                            if dragOffset == .zero {
                                onSelect()
                            }
                            dragOffset = value.translation
                        }
                        .onEnded { value in
                            guard isInteractive else { return }
                            frame.x = max(0, frame.x + Double(value.translation.width))
                            frame.y = max(0, frame.y + Double(value.translation.height))
                            dragOffset = .zero
                            onCommit()
                        }
                )

            if isSelected && isInteractive {
                // Top-right action pills
                VStack {
                    HStack(spacing: 6) {
                        Spacer()
                        if let onRequestLink {
                            Button(action: onRequestLink) {
                                Image(systemName: "link")
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
                                    .padding(6)
                                    .background(Color.accentColor, in: Circle())
                            }
                            .accessibilityLabel("Link This Text Box")
                        }
                        if let icon = extraActionIcon, let action = onExtraAction {
                            Button(action: action) {
                                Image(systemName: icon)
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
                                    .padding(6)
                                    .background(Color.accentColor, in: Circle())
                            }
                        }
                        Button(action: onDelete) {
                            Image(systemName: "trash")
                                .font(.caption.bold())
                                .foregroundStyle(.white)
                                .padding(6)
                                .background(Color.red, in: Circle())
                        }
                    }
                    Spacer()
                }
                .offset(x: 10, y: -14)

                // Bottom-right resize knob
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 16, height: 16)
                    .overlay(Circle().stroke(Color.white, lineWidth: 2))
                    .offset(x: 7, y: 7)
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named("overlayPageCanvas"))
                            .onChanged { value in
                                if resizeBase == nil { resizeBase = frame }
                                guard let base = resizeBase else { return }
                                frame.width = max(Double(minSize.width), base.width + Double(value.translation.width))
                                frame.height = max(Double(minSize.height), base.height + Double(value.translation.height))
                            }
                            .onEnded { _ in
                                resizeBase = nil
                                onCommit()
                            }
                    )
            }
        }
        .frame(width: frame.width, height: frame.height)
        .position(x: liveX + frame.width / 2, y: liveY + frame.height / 2)
    }
}

private struct StickyDogEarShape: Shape {
    let foldSize: CGFloat

    func path(in rect: CGRect) -> Path {
        let f = min(foldSize, min(rect.width, rect.height) * 0.45)
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX - f, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - f, y: rect.maxY - f))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - f))
        path.closeSubpath()
        return path
    }
}

private struct StickyNoteOverlayView: View {
    @Binding var sticky: StickyNoteOverlay
    let pageSize: CGSize
    let isSelected: Bool
    let onSelect: () -> Void
    let onCommit: () -> Void
    let onDelete: () -> Void

    @State private var liveDragOffset: CGSize = .zero
    @State private var isDragging: Bool = false
    @State private var liveSizeDelta: CGSize = .zero
    @State private var isResizing: Bool = false
    @FocusState private var isTitleFocused: Bool
    @FocusState private var isBodyFocused: Bool

    private var isLightPaper: Bool {
        UIColor(hex: sticky.colorHex).isLightColor
    }

    private var primaryInk: Color {
        isLightPaper ? Color(hex: "#1E293B") : Color(hex: "#F8FAFC")
    }

    private var secondaryInk: Color {
        isLightPaper ? Color(hex: "#334155") : Color(hex: "#E2E8F0")
    }

    private var headerBandTint: Color {
        isLightPaper ? Color.black.opacity(0.065) : Color.white.opacity(0.10)
    }

    private var ruleLineTint: Color {
        isLightPaper ? Color.black.opacity(0.09) : Color.white.opacity(0.14)
    }

    private var currentSize: CGSize {
        if sticky.isCollapsed {
            return StickyNoteOverlay.collapsedSize
        }
        return StickyNoteOverlay.clampedSize(
            CGSize(
                width: CGFloat(sticky.frame.width) + liveSizeDelta.width,
                height: CGFloat(sticky.frame.height) + liveSizeDelta.height
            ),
            origin: CGPoint(x: sticky.frame.x, y: sticky.frame.y),
            in: pageSize
        )
    }

    private var currentOrigin: CGPoint {
        let raw = CGPoint(
            x: CGFloat(sticky.frame.x) + liveDragOffset.width,
            y: CGFloat(sticky.frame.y) + liveDragOffset.height
        )
        return StickyNoteOverlay.clampedOrigin(raw, size: currentSize, in: pageSize)
    }

    var body: some View {
        let size = currentSize
        let origin = currentOrigin

        Group {
            if sticky.isCollapsed {
                collapsedChip(size: size)
            } else {
                expandedCard(size: size)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .scaleEffect(isDragging ? (sticky.isCollapsed ? 1.04 : 1.015) : 1.0)
        .shadow(
            color: Color.black.opacity(isDragging ? 0.24 : 0.15),
            radius: isDragging ? 12 : 6,
            x: 0,
            y: isDragging ? 6 : 3
        )
        .position(x: origin.x + size.width * 0.5, y: origin.y + size.height * 0.5)
        .animation(.spring(response: 0.22, dampingFraction: 0.82), value: isDragging)
    }

    private func collapsedChip(size: CGSize) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return HStack(spacing: 6) {
            Image(systemName: "note.text")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(primaryInk.opacity(0.8))

            Text(sticky.collapsedDisplayTitle)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(primaryInk)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 2)

            Image(systemName: "chevron.down")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(primaryInk.opacity(0.68))
        }
        .padding(.horizontal, 10)
        .frame(width: size.width, height: size.height)
        .background(
            ZStack {
                shape.fill(Color(hex: sticky.colorHex))
                StickyDogEarShape(foldSize: 8)
                    .fill(headerBandTint)
                    .clipShape(shape)
            }
        )
        .overlay(
            shape.strokeBorder(
                (isSelected || isDragging) ? StudioTheme.accent : primaryInk.opacity(0.20),
                lineWidth: (isSelected || isDragging) ? 1.6 : 1
            )
        )
        .contentShape(shape)
        .highPriorityGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("overlayPageCanvas"))
                .onChanged { value in
                    let dist = hypot(value.translation.width, value.translation.height)
                    if !isDragging && dist >= 5 {
                        isDragging = true
                        onSelect()
                    }
                    if isDragging {
                        liveDragOffset = value.translation
                    }
                }
                .onEnded { value in
                    if isDragging {
                        var updated = sticky
                        updated.move(by: value.translation, within: pageSize)
                        liveDragOffset = .zero
                        isDragging = false
                        sticky = updated
                        onCommit()
                    } else {
                        toggleCollapse()
                    }
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Collapsed sticky note: \(sticky.collapsedDisplayTitle)")
        .accessibilityHint("Tap to expand or drag to move")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Expand") {
            toggleCollapse()
        }
    }

    private func expandedCard(size: CGSize) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                // Adhesive header strip (freely draggable)
                HStack(spacing: 4) {
                    Image(systemName: "circle.grid.2x3.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(primaryInk.opacity(0.45))
                        .frame(width: 22, height: 34)
                        .contentShape(Rectangle())
                        .highPriorityGesture(expandedMoveGesture)

                    Group {
                        if isTitleFocused {
                            TextField("Title", text: $sticky.title)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(primaryInk)
                                .focused($isTitleFocused)
                                .submitLabel(.done)
                                .onSubmit { isTitleFocused = false }
                                .onChange(of: sticky.title) { _, _ in onCommit() }
                        } else {
                            Text(sticky.title.isEmpty ? "Sticky Note" : sticky.title)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(sticky.title.isEmpty ? primaryInk.opacity(0.45) : primaryInk)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: 34)
                                .contentShape(Rectangle())
                                .highPriorityGesture(
                                    DragGesture(minimumDistance: 0, coordinateSpace: .named("overlayPageCanvas"))
                                        .onChanged { value in
                                            let dist = hypot(value.translation.width, value.translation.height)
                                            if !isDragging && dist >= 4 {
                                                isDragging = true
                                                onSelect()
                                            }
                                            if isDragging {
                                                liveDragOffset = value.translation
                                            }
                                        }
                                        .onEnded { value in
                                            if isDragging {
                                                var updated = sticky
                                                updated.move(by: value.translation, within: pageSize)
                                                liveDragOffset = .zero
                                                isDragging = false
                                                sticky = updated
                                                onCommit()
                                            } else {
                                                onSelect()
                                                isTitleFocused = true
                                            }
                                        }
                                )
                        }
                    }

                    Menu {
                        Section("Color") {
                            ForEach(StickyNoteOverlay.paletteOptions, id: \.hex) { option in
                                Button {
                                    var updated = sticky
                                    updated.colorHex = option.hex
                                    sticky = updated
                                    onCommit()
                                } label: {
                                    Label(
                                        option.name,
                                        systemImage: sticky.colorHex.uppercased() == option.hex.uppercased() ? "checkmark" : "circle.fill"
                                    )
                                }
                            }
                        }

                        Button {
                            var updated = sticky
                            updated.isLined.toggle()
                            sticky = updated
                            onCommit()
                        } label: {
                            Label(
                                sticky.isLined ? "Hide Ruled Lines" : "Show Ruled Lines",
                                systemImage: sticky.isLined ? "checkmark" : "line.3.horizontal"
                            )
                        }

                        Button {
                            toggleCollapse()
                        } label: {
                            Label("Collapse Sticky Note", systemImage: "chevron.up")
                        }

                        Divider()

                        Button(role: .destructive, action: onDelete) {
                            Label("Delete Sticky Note", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(primaryInk.opacity(0.72))
                            .frame(width: 24, height: 28)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Sticky Note Options")

                    Button(action: toggleCollapse) {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(primaryInk.opacity(0.78))
                            .frame(width: 24, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Collapse Sticky Note")
                }
                .padding(.leading, 4)
                .padding(.trailing, 6)
                .frame(height: 34)
                .background(
                    headerBandTint
                        .contentShape(Rectangle())
                        .highPriorityGesture(expandedMoveGesture)
                )

                Rectangle()
                    .fill(primaryInk.opacity(0.12))
                    .frame(height: 0.75)

                // Body editor with optional ruled lines
                ZStack(alignment: .topLeading) {
                    if sticky.isLined {
                        Canvas { ctx, canvasSize in
                            var y: CGFloat = 24
                            while y < canvasSize.height - 6 {
                                var line = Path()
                                line.move(to: CGPoint(x: 10, y: y))
                                line.addLine(to: CGPoint(x: canvasSize.width - 10, y: y))
                                ctx.stroke(line, with: .color(ruleLineTint), lineWidth: 0.75)
                                y += 20
                            }
                        }
                        .allowsHitTesting(false)
                    }

                    if sticky.body.isEmpty {
                        Text("Write a note...")
                            .font(.system(size: 13))
                            .foregroundStyle(secondaryInk.opacity(0.45))
                            .padding(.horizontal, 11)
                            .padding(.top, 9)
                            .allowsHitTesting(false)
                    }

                    TextEditor(text: $sticky.body)
                        .font(.system(size: 13))
                        .foregroundStyle(secondaryInk)
                        .scrollContentBackground(.hidden)
                        .focused($isBodyFocused)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .onChange(of: sticky.body) { _, _ in onCommit() }
                        .onChange(of: isBodyFocused) { _, focused in
                            if focused { onSelect() }
                        }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color(hex: sticky.colorHex))
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(
                    (isSelected || isDragging || isResizing) ? StudioTheme.accent : primaryInk.opacity(0.18),
                    lineWidth: (isSelected || isDragging || isResizing) ? 1.75 : 1
                )
                .allowsHitTesting(false)
            )

            // Bottom-right folded corner resize handle
            ZStack(alignment: .bottomTrailing) {
                StickyDogEarShape(foldSize: 15)
                    .fill(isResizing ? StudioTheme.accent.opacity(0.45) : headerBandTint)
                    .clipShape(shape)
                    .allowsHitTesting(false)

                Color.clear
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named("overlayPageCanvas"))
                            .onChanged { value in
                                if !isResizing {
                                    isResizing = true
                                    onSelect()
                                }
                                liveSizeDelta = value.translation
                            }
                            .onEnded { value in
                                var updated = sticky
                                updated.resize(by: value.translation, within: pageSize)
                                liveSizeDelta = .zero
                                isResizing = false
                                sticky = updated
                                onCommit()
                            }
                    )
                    .accessibilityLabel("Resize Sticky Note")
            }
        }
    }

    private var expandedMoveGesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("overlayPageCanvas"))
            .onChanged { value in
                if !isDragging {
                    isDragging = true
                    isTitleFocused = false
                    onSelect()
                }
                liveDragOffset = value.translation
            }
            .onEnded { value in
                var updated = sticky
                updated.move(by: value.translation, within: pageSize)
                liveDragOffset = .zero
                isDragging = false
                sticky = updated
                onCommit()
            }
    }

    private func toggleCollapse() {
        isTitleFocused = false
        isBodyFocused = false
        liveDragOffset = .zero
        liveSizeDelta = .zero
        isDragging = false
        isResizing = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        var updated = sticky
        updated.toggleCollapsed(within: pageSize)
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            sticky = updated
            if !updated.isCollapsed {
                onSelect()
            }
        }
        onCommit()
    }
}

private struct TextBoxContentView: View {
    @Binding var box: TextBoxOverlay
    let isSelected: Bool
    let isInteractive: Bool
    let onCommit: () -> Void

    @State private var newChecklistItem = ""

    private var computedFont: Font {
        let size = CGFloat(box.fontSize)
        switch box.fontName {
        case "Serif":
            return .system(size: size, weight: box.isBold ? .bold : .regular, design: .serif)
        case "Mono":
            return .system(size: size, weight: box.isBold ? .bold : .regular, design: .monospaced)
        default:
            return .system(size: size, weight: box.isBold ? .bold : .regular, design: .default)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if isSelected && isInteractive {
                HStack(spacing: 8) {
                    Menu(box.fontName) {
                        Button("System") { box.fontName = "System"; onCommit() }
                        Button("Serif") { box.fontName = "Serif"; onCommit() }
                        Button("Mono") { box.fontName = "Mono"; onCommit() }
                    }
                    .font(.caption2.bold())

                    Button {
                        box.isBold.toggle()
                        onCommit()
                    } label: {
                        Image(systemName: "bold")
                            .font(.caption2)
                            .foregroundStyle(box.isBold ? Color.accentColor : .secondary)
                    }

                    Button {
                        box.isItalic.toggle()
                        onCommit()
                    } label: {
                        Image(systemName: "italic")
                            .font(.caption2)
                            .foregroundStyle(box.isItalic ? Color.accentColor : .secondary)
                    }

                    Menu {
                        ForEach(TextListStyle.allCases) { style in
                            Button {
                                switchListStyle(to: style)
                            } label: {
                                Label(style.displayName, systemImage: style.iconName)
                            }
                        }
                    } label: {
                        Image(systemName: box.listStyle.iconName)
                            .font(.caption2)
                    }

                    Button("-") {
                        box.fontSize = max(11, box.fontSize - 2)
                        onCommit()
                    }
                    .font(.caption2.bold())

                    Button("+") {
                        box.fontSize = min(40, box.fontSize + 2)
                        onCommit()
                    }
                    .font(.caption2.bold())

                    ColorPicker(
                        "",
                        selection: Binding(
                            get: { Color(hex: box.colorHex) },
                            set: { newColor in
                                box.colorHex = UIColor(newColor).hexString
                                onCommit()
                            }
                        ),
                        supportsOpacity: false
                    )
                    .labelsHidden()
                    .scaleEffect(0.8)
                    .frame(width: 22, height: 22)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .studioFloatingCapsule(shadowRadius: 6)
            }

            if box.listStyle == .checklist {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach($box.checklistItems) { $item in
                            HStack(spacing: 6) {
                                Button {
                                    item.isChecked.toggle()
                                    onCommit()
                                } label: {
                                    Image(systemName: item.isChecked ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(item.isChecked ? Color.accentColor : .secondary)
                                }
                                TextField("Item", text: $item.text)
                                    .font(computedFont)
                                    .strikethrough(item.isChecked)
                                    .foregroundStyle(Color(hex: box.colorHex))
                                    .disabled(!isInteractive)
                                    .onChange(of: item.text) { _, _ in onCommit() }
                            }
                        }
                        if isInteractive {
                            HStack(spacing: 6) {
                                TextField("Add item...", text: $newChecklistItem)
                                    .font(.caption)
                                    .onSubmit { addChecklistItem() }
                                Button("Add") { addChecklistItem() }
                                    .font(.caption2.bold())
                            }
                        }
                    }
                }
            } else {
                TextEditor(text: $box.text)
                    .font(computedFont)
                    .italic(box.isItalic)
                    .foregroundStyle(Color(hex: box.colorHex))
                    .scrollContentBackground(.hidden)
                    .disabled(!isInteractive)
                    .onChange(of: box.text) { _, _ in onCommit() }
            }
        }
        .padding(4)
        .background(Color.clear)
    }

    private func switchListStyle(to style: TextListStyle) {
        if style == .checklist && box.checklistItems.isEmpty {
            let lines = box.text.split(separator: "\n").map { ChecklistEntry(text: String($0)) }
            box.checklistItems = lines.isEmpty ? [ChecklistEntry(text: "Task 1")] : lines
        } else if style == .bullet && box.listStyle == .none {
            box.text = box.text
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.hasPrefix("• ") ? String($0) : "• \($0)" }
                .joined(separator: "\n")
        }
        box.listStyle = style
        onCommit()
    }

    private func addChecklistItem() {
        let clean = newChecklistItem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        box.checklistItems.append(ChecklistEntry(text: clean))
        newChecklistItem = ""
        onCommit()
    }
}

private struct TapeStripVisual: View {
    let tape: TapeStripOverlay

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4)
                .fill(Color(hex: tape.colorHex).opacity(tape.isRevealed ? 0.16 : 0.94))

            if !tape.isRevealed {
                if tape.pattern == .striped {
                    GeometryReader { geo in
                        Path { path in
                            var x: CGFloat = -geo.size.height
                            while x < geo.size.width + geo.size.height {
                                path.move(to: CGPoint(x: x, y: geo.size.height))
                                path.addLine(to: CGPoint(x: x + geo.size.height, y: 0))
                                x += 12
                            }
                        }
                        .stroke(Color.white.opacity(0.32), lineWidth: 3)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                } else if tape.pattern == .dotted {
                    GeometryReader { geo in
                        Canvas { ctx, size in
                            var y: CGFloat = 6
                            while y < size.height {
                                var x: CGFloat = 6
                                while x < size.width {
                                    ctx.fill(
                                        Path(ellipseIn: CGRect(x: x - 2, y: y - 2, width: 4, height: 4)),
                                        with: .color(.white.opacity(0.42))
                                    )
                                    x += 12
                                }
                                y += 12
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                }
            } else {
                RoundedRectangle(cornerRadius: 4)
                    .stroke(Color(hex: tape.colorHex), style: StrokeStyle(lineWidth: 1.5, dash: [4]))
            }
        }
    }
}
