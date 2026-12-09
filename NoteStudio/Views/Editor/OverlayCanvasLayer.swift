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
            } else if toolMode == .formAndSelect {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedOverlayID = nil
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
            }

            // 3. Sticky Notes
            ForEach($payload.stickyNotes) { $sticky in
                DraggableOverlayFrame(
                    frame: $sticky.frame,
                    isSelected: selectedOverlayID == sticky.id,
                    isInteractive: toolMode != .draw,
                    minSize: CGSize(width: 140, height: 110),
                    onSelect: { selectedOverlayID = sticky.id },
                    onCommit: onChanged,
                    onDelete: {
                        payload.stickyNotes.removeAll { $0.id == sticky.id }
                        onChanged()
                    },
                    extraActionIcon: "paintpalette",
                    onExtraAction: {
                        let palette = ["#FFF3A8", "#FFD6E0", "#C7F9CC", "#CDE8FF", "#E9D5FF"]
                        let nextIdx = ((palette.firstIndex(of: sticky.colorHex) ?? 0) + 1) % palette.count
                        sticky.colorHex = palette[nextIdx]
                        onChanged()
                    }
                ) {
                    StickyNoteContentView(sticky: $sticky, isEditable: toolMode != .draw, onCommit: onChanged)
                }
            }

            // 4. Text Boxes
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
            }

            // 5. Study Tape Strips (1.8)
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
            }
        }
        .frame(width: pageSize.width, height: pageSize.height, alignment: .topLeading)
        .allowsHitTesting(toolMode != .draw)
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

    @State private var dragBase: CodableRect?
    @State private var resizeBase: CodableRect?

    var body: some View {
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
                    DragGesture(minimumDistance: 3)
                        .onChanged { value in
                            guard isInteractive else { return }
                            if dragBase == nil {
                                dragBase = frame
                                onSelect()
                            }
                            guard let base = dragBase else { return }
                            frame.x = max(0, base.x + Double(value.translation.width))
                            frame.y = max(0, base.y + Double(value.translation.height))
                        }
                        .onEnded { _ in
                            dragBase = nil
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
                        DragGesture(minimumDistance: 1)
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
        .position(x: frame.x + frame.width / 2, y: frame.y + frame.height / 2)
    }
}

private struct StickyNoteContentView: View {
    @Binding var sticky: StickyNoteOverlay
    let isEditable: Bool
    let onCommit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("Title", text: $sticky.title)
                .font(.caption.bold())
                .foregroundStyle(Color(hex: "#1F2937"))
                .disabled(!isEditable)
                .onChange(of: sticky.title) { _, _ in onCommit() }

            Divider().opacity(0.3)

            TextEditor(text: $sticky.body)
                .font(.caption)
                .foregroundStyle(Color(hex: "#374151"))
                .scrollContentBackground(.hidden)
                .disabled(!isEditable)
                .onChange(of: sticky.body) { _, _ in onCommit() }
        }
        .padding(8)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(hex: sticky.colorHex))
                if sticky.isLined {
                    GeometryReader { geo in
                        Path { path in
                            var y: CGFloat = 34
                            while y < geo.size.height - 8 {
                                path.move(to: CGPoint(x: 8, y: y))
                                path.addLine(to: CGPoint(x: geo.size.width - 8, y: y))
                                y += 18
                            }
                        }
                        .stroke(Color.black.opacity(0.08), lineWidth: 0.75)
                    }
                }
            }
        )
        .shadow(color: .black.opacity(0.14), radius: 4, x: 0, y: 2)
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
