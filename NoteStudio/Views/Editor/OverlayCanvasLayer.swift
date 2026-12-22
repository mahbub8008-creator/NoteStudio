import SwiftUI
import UIKit
import UniformTypeIdentifiers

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
    var stickyNoteIconSize: Double = StickyNoteOverlay.defaultCollapsedIconSize
    var session: EditorSessionController? = nil
    var settings: AppSettings = .shared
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
                            isCollapsed: false,
                            collapsedIconSize: stickyNoteIconSize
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

            // 5. Sticky Notes (always freely movable, collapsible to resizable icon, accepts ink/images/text/anything)
            ForEach($payload.stickyNotes) { $sticky in
                StickyNoteOverlayView(
                    noteID: noteID,
                    pageID: pageID,
                    sticky: $sticky,
                    pageSize: pageSize,
                    isSelected: selectedOverlayID == sticky.id,
                    session: session,
                    settings: settings,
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

private enum StickyInputMode {
    case handwrite
    case edit
}

private struct StickyNoteOverlayView: View {
    let noteID: UUID
    let pageID: UUID
    @Binding var sticky: StickyNoteOverlay
    let pageSize: CGSize
    let isSelected: Bool
    let session: EditorSessionController?
    let settings: AppSettings
    let onSelect: () -> Void
    let onCommit: () -> Void
    let onDelete: () -> Void

    @State private var liveDragOffset: CGSize = .zero
    @State private var isDragging: Bool = false
    @State private var liveSizeDelta: CGSize = .zero
    @State private var isResizing: Bool = false
    @State private var liveIconSizeDelta: CGFloat = 0
    @State private var isResizingIcon: Bool = false
    @State private var pinchBaseIconSize: Double? = nil
    @State private var inputMode: StickyInputMode = .handwrite
    @State private var selectedImageID: UUID? = nil
    @State private var isDropTargeted: Bool = false
    @FocusState private var isTitleFocused: Bool
    @FocusState private var isBodyFocused: Bool

    private let headerHeight: CGFloat = 34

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

    private var currentCollapsedSide: CGFloat {
        let maxSide = max(
            StickyNoteOverlay.collapsedIconSizeRange.lowerBound,
            min(StickyNoteOverlay.collapsedIconSizeRange.upperBound, Double(min(pageSize.width, pageSize.height)))
        )
        let raw = sticky.collapsedIconSize + Double(liveIconSizeDelta)
        return CGFloat(min(maxSide, max(StickyNoteOverlay.collapsedIconSizeRange.lowerBound, raw)))
    }

    private var currentSize: CGSize {
        if sticky.isCollapsed {
            let side = currentCollapsedSide
            return CGSize(width: side, height: side)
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
                collapsedIcon(side: size.width)
            } else {
                expandedCard(size: size)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .scaleEffect(isDragging ? (sticky.isCollapsed ? 1.08 : 1.015) : 1.0)
        .shadow(
            color: Color.black.opacity(isDragging ? 0.26 : 0.16),
            radius: isDragging ? 11 : 5,
            x: 0,
            y: isDragging ? 5 : 2.5
        )
        .position(x: origin.x + size.width * 0.5, y: origin.y + size.height * 0.5)
        .animation(.spring(response: 0.22, dampingFraction: 0.82), value: isDragging)
        .onDrop(of: [.image, .fileURL, .pdf, .plainText], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
    }

    // MARK: - Collapsed Icon-Only View (Freely Movable + Resizable)

    private func collapsedIcon(side: CGFloat) -> some View {
        let cornerRadius = max(4, side * 0.22)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let iconPointSize = max(9, side * 0.48)
        let foldSize = max(4, side * 0.24)
        let showHighlight = isSelected || isDragging || isResizingIcon || isDropTargeted

        return ZStack(alignment: .bottomTrailing) {
            ZStack {
                shape.fill(Color(hex: sticky.colorHex))
                StickyDogEarShape(foldSize: foldSize)
                    .fill(headerBandTint)
                    .clipShape(shape)
                Image(systemName: "note.text")
                    .font(.system(size: iconPointSize, weight: .semibold))
                    .foregroundStyle(primaryInk.opacity(0.84))
            }
            .frame(width: side, height: side)
            .overlay(
                shape.strokeBorder(
                    showHighlight ? StudioTheme.accent : primaryInk.opacity(0.24),
                    lineWidth: showHighlight ? 1.75 : 1
                )
            )
            .contentShape(Rectangle())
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
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { scale in
                        if pinchBaseIconSize == nil {
                            pinchBaseIconSize = sticky.collapsedIconSize
                            isResizingIcon = true
                            onSelect()
                        }
                        let base = pinchBaseIconSize ?? sticky.collapsedIconSize
                        liveIconSizeDelta = CGFloat(base * Double(scale) - sticky.collapsedIconSize)
                    }
                    .onEnded { scale in
                        let base = pinchBaseIconSize ?? sticky.collapsedIconSize
                        var updated = sticky
                        updated.resizeCollapsedIcon(to: base * Double(scale), within: pageSize)
                        pinchBaseIconSize = nil
                        liveIconSizeDelta = 0
                        isResizingIcon = false
                        sticky = updated
                        onCommit()
                    }
            )

            // Corner resize handle when collapsed icon is selected
            if isSelected || isResizingIcon {
                ZStack {
                    Color.clear
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                    Circle()
                        .fill(StudioTheme.accent)
                        .frame(width: 12, height: 12)
                        .overlay(Circle().stroke(Color.white, lineWidth: 1.75))
                        .shadow(color: .black.opacity(0.22), radius: 2, x: 0, y: 1)
                }
                .offset(x: 9, y: 9)
                .highPriorityGesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .named("overlayPageCanvas"))
                        .onChanged { value in
                            if !isResizingIcon {
                                isResizingIcon = true
                                onSelect()
                            }
                            liveIconSizeDelta = (value.translation.width + value.translation.height) * 0.5
                        }
                        .onEnded { value in
                            let delta = (value.translation.width + value.translation.height) * 0.5
                            var updated = sticky
                            updated.resizeCollapsedIcon(to: sticky.collapsedIconSize + Double(delta), within: pageSize)
                            liveIconSizeDelta = 0
                            isResizingIcon = false
                            sticky = updated
                            onCommit()
                        }
                )
                .accessibilityLabel("Resize Sticky Note Icon")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sticky note icon: \(sticky.collapsedDisplayTitle)")
        .accessibilityHint("Tap to open, drag to move, or pinch to resize icon")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Expand") {
            toggleCollapse()
        }
    }

    // MARK: - Expanded Rich Multimedia Sticky Note Card

    private func expandedCard(size: CGSize) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let bodySize = CGSize(width: size.width, height: max(40, size.height - headerHeight - 0.75))
        let showHighlight = isSelected || isDragging || isResizing || isDropTargeted

        return ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                // Adhesive header strip (freely draggable)
                HStack(spacing: 3) {
                    Image(systemName: "circle.grid.2x3.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(primaryInk.opacity(0.45))
                        .frame(width: 20, height: headerHeight)
                        .contentShape(Rectangle())
                        .highPriorityGesture(expandedMoveGesture)

                    Group {
                        if isTitleFocused {
                            TextField("Title", text: $sticky.title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(primaryInk)
                                .focused($isTitleFocused)
                                .submitLabel(.done)
                                .onSubmit { isTitleFocused = false }
                                .onChange(of: sticky.title) { _, _ in onCommit() }
                        } else {
                            Text(sticky.title.isEmpty ? "Sticky Note" : sticky.title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(sticky.title.isEmpty ? primaryInk.opacity(0.45) : primaryInk)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: headerHeight)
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

                    // Toggle Handwrite vs Type/Arrange inside sticky note
                    Button {
                        onSelect()
                        selectedImageID = nil
                        if inputMode == .handwrite {
                            inputMode = .edit
                        } else {
                            isBodyFocused = false
                            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                            inputMode = .handwrite
                        }
                    } label: {
                        Image(systemName: inputMode == .handwrite ? "pencil.tip" : "keyboard")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(inputMode == .handwrite ? StudioTheme.accent : primaryInk.opacity(0.80))
                            .frame(width: 24, height: 24)
                            .background(
                                inputMode == .handwrite ? StudioTheme.accent.opacity(0.16) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(inputMode == .handwrite ? "Handwriting Mode (tap for Text)" : "Text & Media Mode (tap for Handwriting)")

                    // Add Anything menu (Paste / Photos / Scan / File)
                    Menu {
                        Button {
                            pasteClipboardIntoSticky()
                        } label: {
                            Label("Paste from Clipboard", systemImage: "doc.on.clipboard")
                        }

                        Button {
                            StickyMediaController.shared.request(
                                source: .photoLibrary,
                                noteID: noteID,
                                pageID: pageID,
                                stickyID: sticky.id
                            )
                        } label: {
                            Label("Photo Library", systemImage: "photo.on.rectangle")
                        }

                        Button {
                            StickyMediaController.shared.request(
                                source: .documentScanner,
                                noteID: noteID,
                                pageID: pageID,
                                stickyID: sticky.id
                            )
                        } label: {
                            Label("Scan with Camera", systemImage: "doc.viewfinder")
                        }

                        Button {
                            StickyMediaController.shared.request(
                                source: .fileImport,
                                noteID: noteID,
                                pageID: pageID,
                                stickyID: sticky.id
                            )
                        } label: {
                            Label("Import Image, PDF, or File", systemImage: "folder")
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(primaryInk.opacity(0.80))
                            .frame(width: 22, height: 24)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Insert into Sticky Note")

                    // Style & Options menu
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

                        Menu("Icon Size (\(Int(sticky.collapsedIconSize.rounded())) pt)") {
                            ForEach([("Small (20 pt)", 20.0), ("Medium (28 pt)", 28.0), ("Large (40 pt)", 40.0), ("Extra Large (56 pt)", 56.0)], id: \.0) { preset in
                                Button {
                                    var updated = sticky
                                    updated.resizeCollapsedIcon(to: preset.1, within: pageSize)
                                    sticky = updated
                                    onCommit()
                                } label: {
                                    Label(
                                        preset.0,
                                        systemImage: abs(sticky.collapsedIconSize - preset.1) < 2.0 ? "checkmark" : "square"
                                    )
                                }
                            }
                            Divider()
                            Button {
                                var updated = sticky
                                updated.resizeCollapsedIcon(to: sticky.collapsedIconSize - 4, within: pageSize)
                                sticky = updated
                                onCommit()
                            } label: {
                                Label("Smaller", systemImage: "minus.magnifyingglass")
                            }
                            Button {
                                var updated = sticky
                                updated.resizeCollapsedIcon(to: sticky.collapsedIconSize + 4, within: pageSize)
                                sticky = updated
                                onCommit()
                            } label: {
                                Label("Larger", systemImage: "plus.magnifyingglass")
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

                        if !sticky.inkStrokes.isEmpty || !sticky.highlightStrokes.isEmpty {
                            Button {
                                var updated = sticky
                                if !updated.inkStrokes.isEmpty {
                                    updated.inkStrokes.removeLast()
                                } else if !updated.highlightStrokes.isEmpty {
                                    updated.highlightStrokes.removeLast()
                                }
                                sticky = updated
                                onCommit()
                            } label: {
                                Label("Undo Last Stroke", systemImage: "arrow.uturn.backward")
                            }

                            Button(role: .destructive) {
                                var updated = sticky
                                updated.inkStrokes.removeAll()
                                updated.highlightStrokes.removeAll()
                                sticky = updated
                                onCommit()
                            } label: {
                                Label("Clear Handwriting", systemImage: "eraser")
                            }
                        }

                        Button {
                            toggleCollapse()
                        } label: {
                            Label("Collapse to Icon", systemImage: "chevron.up")
                        }

                        Divider()

                        Button(role: .destructive, action: onDelete) {
                            Label("Delete Sticky Note", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(primaryInk.opacity(0.72))
                            .frame(width: 22, height: 24)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Sticky Note Options")

                    Button(action: toggleCollapse) {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(primaryInk.opacity(0.80))
                            .frame(width: 22, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Collapse Sticky Note to Icon")
                }
                .padding(.leading, 4)
                .padding(.trailing, 5)
                .frame(height: headerHeight)
                .background(
                    headerBandTint
                        .contentShape(Rectangle())
                        .highPriorityGesture(expandedMoveGesture)
                )

                Rectangle()
                    .fill(primaryInk.opacity(0.12))
                    .frame(height: 0.75)

                // Multimedia Body Canvas: Ruled Lines -> Images -> Text -> Handwriting/Highlights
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

                    // Embedded movable/resizable images inside sticky note
                    ForEach($sticky.images) { $img in
                        StickyEmbeddedImageView(
                            noteID: noteID,
                            imageItem: $img,
                            containerSize: bodySize,
                            isSelected: selectedImageID == img.id && inputMode == .edit,
                            isInteractive: inputMode == .edit,
                            onSelect: {
                                onSelect()
                                selectedImageID = img.id
                            },
                            onCommit: onCommit,
                            onDelete: {
                                var updated = sticky
                                updated.images.removeAll { $0.id == img.id }
                                if selectedImageID == img.id {
                                    selectedImageID = nil
                                }
                                sticky = updated
                                onCommit()
                            }
                        )
                    }

                    // Placeholder hint when completely empty
                    if !sticky.hasAnyContent {
                        Text(inputMode == .handwrite ? "Write with Pencil, or tap + to add image/paste..." : "Type here, or tap + to add image/paste...")
                            .font(.system(size: 12.5))
                            .foregroundStyle(secondaryInk.opacity(0.42))
                            .padding(.horizontal, 11)
                            .padding(.top, 9)
                            .allowsHitTesting(false)
                    }

                    // Typed text layer (editable in .edit mode, visible beneath ink in .handwrite mode)
                    if inputMode == .edit || !sticky.body.isEmpty {
                        TextEditor(text: $sticky.body)
                            .font(.system(size: 13))
                            .foregroundStyle(secondaryInk)
                            .scrollContentBackground(.hidden)
                            .focused($isBodyFocused)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .allowsHitTesting(inputMode == .edit)
                            .onChange(of: sticky.body) { _, _ in onCommit() }
                            .onChange(of: isBodyFocused) { _, focused in
                                if focused {
                                    onSelect()
                                    selectedImageID = nil
                                }
                            }
                    }

                    // Handwriting & Highlight vector ink layer
                    StickyInkCanvasRepresentable(
                        inkStrokes: $sticky.inkStrokes,
                        highlightStrokes: $sticky.highlightStrokes,
                        isDrawingActive: inputMode == .handwrite,
                        isDarkPaper: !isLightPaper,
                        toolConfig: StickyInkToolConfig(session: session, settings: settings),
                        onActivate: onSelect,
                        onCommit: onCommit
                    )
                    .frame(width: bodySize.width, height: bodySize.height)
                    .allowsHitTesting(inputMode == .handwrite)
                }
                .frame(width: bodySize.width, height: bodySize.height, alignment: .topLeading)
                .coordinateSpace(name: "stickyBodyCanvas")
                .clipped()
            }
            .background(Color(hex: sticky.colorHex))
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(
                    showHighlight ? StudioTheme.accent : primaryInk.opacity(0.18),
                    lineWidth: showHighlight ? 1.75 : 1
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
        selectedImageID = nil
        liveDragOffset = .zero
        liveSizeDelta = .zero
        liveIconSizeDelta = 0
        isDragging = false
        isResizing = false
        isResizingIcon = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        var updated = sticky
        updated.toggleCollapsed(within: pageSize)
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            sticky = updated
            onSelect()
        }
        onCommit()
    }

    private func pasteClipboardIntoSticky() {
        guard let attachment = StickyMediaController.readClipboardAttachment() else { return }
        applyAttachment(attachment)
    }

    private func applyAttachment(_ attachment: StickyAttachmentPayload) {
        var updated = sticky
        switch attachment {
        case .image(let data, let ext):
            guard let fileName = try? NoteFileStore.shared.saveImageData(data, noteID: noteID, preferredExtension: ext) else {
                return
            }
            let imgSize = UIImage(data: data)?.size ?? CGSize(width: 200, height: 150)
            let rect = updated.fittedImageRect(for: imgSize, headerHeight: headerHeight)
            let newItem = ImageOverlay(frame: rect, mediaFileName: fileName)
            updated.images.append(newItem)
            selectedImageID = newItem.id
        case .text(let text):
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return }
            if updated.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                updated.body = clean
            } else {
                updated.body += "\n" + clean
            }
            inputMode = .edit
        }
        if updated.isCollapsed {
            updated.toggleCollapsed(within: pageSize)
        }
        sticky = updated
        onSelect()
        onCommit()
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers {
            if provider.canLoadObject(ofClass: UIImage.self) {
                accepted = true
                _ = provider.loadObject(ofClass: UIImage.self) { object, _ in
                    guard let image = object as? UIImage,
                          let data = image.pngData() ?? image.jpegData(compressionQuality: 0.9) else { return }
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            applyAttachment(.image(data, "png"))
                        }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) {
                accepted = true
                _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.pdf.identifier) { data, _ in
                    guard let data else { return }
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            if let attachment = StickyMediaController.readAttachment(data: data, fileExtension: "pdf", fileName: "Dropped.pdf") {
                                applyAttachment(attachment)
                            }
                        }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                _ = provider.loadFileRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { url, _ in
                    guard let url, let data = try? Data(contentsOf: url) else { return }
                    let ext = url.pathExtension
                    let name = url.lastPathComponent
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            if let attachment = StickyMediaController.readAttachment(data: data, fileExtension: ext, fileName: name) {
                                applyAttachment(attachment)
                            }
                        }
                    }
                }
            } else if provider.canLoadObject(ofClass: NSString.self) {
                accepted = true
                _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                    guard let str = object as? String else { return }
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            applyAttachment(.text(str))
                        }
                    }
                }
            }
        }
        return accepted
    }
}

private struct StickyEmbeddedImageView: View {
    let noteID: UUID
    @Binding var imageItem: ImageOverlay
    let containerSize: CGSize
    let isSelected: Bool
    let isInteractive: Bool
    let onSelect: () -> Void
    let onCommit: () -> Void
    let onDelete: () -> Void

    @State private var dragOffset: CGSize = .zero
    @State private var resizeDelta: CGSize = .zero

    private var liveWidth: CGFloat {
        max(36, min(max(36, containerSize.width - 8), CGFloat(imageItem.frame.width) + resizeDelta.width))
    }

    private var liveHeight: CGFloat {
        max(28, min(max(28, containerSize.height - 8), CGFloat(imageItem.frame.height) + resizeDelta.height))
    }

    private var liveX: CGFloat {
        let maxX = max(0, containerSize.width - liveWidth)
        return min(max(0, CGFloat(imageItem.frame.x) + dragOffset.width), maxX)
    }

    private var liveY: CGFloat {
        let maxY = max(0, containerSize.height - liveHeight)
        return min(max(0, CGFloat(imageItem.frame.y) + dragOffset.height), maxY)
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let uiImage = NoteFileStore.shared.loadImage(noteID: noteID, fileName: imageItem.mediaFileName) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.black.opacity(0.08))
                        .overlay(Image(systemName: "photo").foregroundStyle(.secondary))
                }
            }
            .frame(width: liveWidth, height: liveHeight)
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(isSelected ? StudioTheme.accent : Color.clear, lineWidth: 1.5)
            )
            .contentShape(Rectangle())
            .onTapGesture {
                guard isInteractive else { return }
                onSelect()
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .named("stickyBodyCanvas"))
                    .onChanged { value in
                        guard isInteractive else { return }
                        if dragOffset == .zero { onSelect() }
                        dragOffset = value.translation
                    }
                    .onEnded { value in
                        guard isInteractive else { return }
                        let maxX = max(0, containerSize.width - liveWidth)
                        let maxY = max(0, containerSize.height - liveHeight)
                        var updated = imageItem
                        updated.frame.x = Double(min(max(0, CGFloat(imageItem.frame.x) + value.translation.width), maxX))
                        updated.frame.y = Double(min(max(0, CGFloat(imageItem.frame.y) + value.translation.height), maxY))
                        dragOffset = .zero
                        imageItem = updated
                        onCommit()
                    }
            )

            if isSelected && isInteractive {
                VStack {
                    HStack {
                        Spacer()
                        Button(action: onDelete) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white, Color.red)
                        }
                        .buttonStyle(.plain)
                        .offset(x: 6, y: -6)
                    }
                    Spacer()
                }

                Circle()
                    .fill(StudioTheme.accent)
                    .frame(width: 13, height: 13)
                    .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                    .offset(x: 5, y: 5)
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named("stickyBodyCanvas"))
                            .onChanged { value in
                                resizeDelta = value.translation
                            }
                            .onEnded { value in
                                var updated = imageItem
                                updated.frame.width = Double(max(36, min(max(36, containerSize.width - 8), CGFloat(imageItem.frame.width) + value.translation.width)))
                                updated.frame.height = Double(max(28, min(max(28, containerSize.height - 8), CGFloat(imageItem.frame.height) + value.translation.height)))
                                resizeDelta = .zero
                                imageItem = updated
                                onCommit()
                            }
                    )
            }
        }
        .frame(width: liveWidth, height: liveHeight)
        .position(x: liveX + liveWidth * 0.5, y: liveY + liveHeight * 0.5)
        .allowsHitTesting(isInteractive)
    }
}

// MARK: - Sticky Note Custom Vector Pen, Highlighter & Eraser Canvas

private struct StickyInkToolConfig: Equatable {
    var activeTool: CustomCanvasTool = .pen
    var penStyle: CustomPenStyle = .pen
    var penColorHex: String = "#111827"
    var penWidth: CGFloat = CGFloat(AppSettings.defaultPenWidthPt)
    var penPressureSensitivity: Double = 0.65
    var penStraightLineMode: Bool = false
    var inkLineStyle: InkLineStyle = .solid
    var stabilizationStrength: Double = 0.25
    var highlighterColorHex: String = "#FFE600"
    var highlighterWidth: CGFloat = 16.0
    var highlighterOpacity: CGFloat = 0.42
    var highlighterTipStyle: HighlightTipStyle = .rounded
    var highlighterStraightLineMode: Bool = false
    var eraserStyle: EraserStyle = .vector
    var eraserTarget: EraserTarget = .all
    var eraserWidth: CGFloat = 18.0
    var pencilOnlyDrawing: Bool = true

    init(session: EditorSessionController?, settings: AppSettings) {
        self.pencilOnlyDrawing = settings.pencilOnlyDrawing
        self.inkLineStyle = settings.inkLineStyle
        self.stabilizationStrength = settings.stabilizationStrength
        if let session {
            if session.toolMode == .draw {
                switch session.activeCanvasTool {
                case .pen, .highlighter, .eraser:
                    self.activeTool = session.activeCanvasTool
                case .lasso, .laser:
                    self.activeTool = .pen
                }
            } else {
                self.activeTool = .pen
            }
            self.penStyle = session.penStyle
            self.penColorHex = session.penColorHex
            self.penWidth = session.penWidth
            self.penPressureSensitivity = session.penPressureSensitivity
            self.penStraightLineMode = session.penStraightLineMode
            self.highlighterColorHex = session.highlighterColorHex
            self.highlighterWidth = session.highlighterWidth
            self.highlighterOpacity = session.highlighterOpacity
            self.highlighterTipStyle = session.highlighterTipStyle
            self.highlighterStraightLineMode = session.highlighterStraightLineMode
            self.eraserStyle = session.eraserStyle
            self.eraserTarget = session.eraserTarget
            self.eraserWidth = session.eraserWidth
        }
    }
}

private struct StickyInkCanvasRepresentable: UIViewRepresentable {
    @Binding var inkStrokes: [PenStroke]
    @Binding var highlightStrokes: [HighlightStroke]
    let isDrawingActive: Bool
    let isDarkPaper: Bool
    let toolConfig: StickyInkToolConfig
    let onActivate: () -> Void
    let onCommit: () -> Void

    func makeUIView(context: Context) -> StickyInkCanvasUIView {
        let view = StickyInkCanvasUIView()
        view.onInkCommitted = { strokes in
            inkStrokes = strokes
            onCommit()
        }
        view.onHighlightsCommitted = { strokes in
            highlightStrokes = strokes
            onCommit()
        }
        view.onActivate = onActivate
        sync(view)
        return view
    }

    func updateUIView(_ uiView: StickyInkCanvasUIView, context: Context) {
        uiView.onInkCommitted = { strokes in
            inkStrokes = strokes
            onCommit()
        }
        uiView.onHighlightsCommitted = { strokes in
            highlightStrokes = strokes
            onCommit()
        }
        uiView.onActivate = onActivate
        sync(uiView)
    }

    private func sync(_ view: StickyInkCanvasUIView) {
        view.syncStrokes(ink: inkStrokes, highlights: highlightStrokes, isDarkPaper: isDarkPaper)
        view.configureTool(config: toolConfig, isDrawingActive: isDrawingActive)
    }
}

private final class StickyInkCanvasUIView: UIView {
    private let penCanvasView = CustomPenCanvasView()
    private let highlightState = HighlighterRenderState()
    private var highlighterHost: UIHostingController<HighlighterRenderView>?
    private var drawGesture: StickyInkTouchGesture?

    private var activeTool: CustomCanvasTool = .pen
    private var penStyle: CustomPenStyle = .pen
    private var penColorHex: String = "#111827"
    private var penWidth: CGFloat = CGFloat(AppSettings.defaultPenWidthPt)
    private var penPressureSensitivity: Double = 0.65
    private var penStraightLineMode: Bool = false
    private var inkLineStyle: InkLineStyle = .solid
    private var stabilizationStrength: Double = 0.25

    private var highlighterColorHex: String = "#FFE600"
    private var highlighterWidth: CGFloat = 16.0
    private var highlighterOpacity: CGFloat = 0.42
    private var highlighterTipStyle: HighlightTipStyle = .rounded
    private var highlighterStraightLineMode: Bool = false

    private var eraserStyle: EraserStyle = .vector
    private var eraserTarget: EraserTarget = .all
    private var eraserWidth: CGFloat = 18.0
    private var pencilOnlyDrawing: Bool = true
    private var isActivelyDrawing: Bool = false

    private var preEraseInk: [PenStroke] = []
    private var preEraseHighlights: [HighlightStroke] = []
    private var eraserTrail: [CGPoint] = []
    private var highlightStartPoint: CGPoint = .zero
    private var highlightRawPoints: [CGPoint] = []

    var onInkCommitted: (([PenStroke]) -> Void)?
    var onHighlightsCommitted: (([HighlightStroke]) -> Void)?
    var onActivate: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = true

        let host = UIHostingController(rootView: HighlighterRenderView(state: highlightState))
        host.view.backgroundColor = .clear
        host.view.isOpaque = false
        host.view.isUserInteractionEnabled = false
        host.view.translatesAutoresizingMaskIntoConstraints = false
        self.highlighterHost = host

        penCanvasView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(host.view)
        addSubview(penCanvasView)

        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: topAnchor),
            host.view.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: bottomAnchor),

            penCanvasView.topAnchor.constraint(equalTo: topAnchor),
            penCanvasView.leadingAnchor.constraint(equalTo: leadingAnchor),
            penCanvasView.trailingAnchor.constraint(equalTo: trailingAnchor),
            penCanvasView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        let gesture = StickyInkTouchGesture(target: self, action: #selector(handleInkGesture(_:)))
        gesture.cancelsTouchesInView = true
        gesture.delaysTouchesBegan = false
        gesture.delaysTouchesEnded = false
        gesture.shouldAcceptTouch = { [weak self] touch in
            guard let self else { return false }
            if touch.type == .pencil { return true }
            if self.pencilOnlyDrawing { return false }
            guard touch.type == .direct else { return true }
            let loc = touch.location(in: self)
            return PalmTouchClassifier.evaluateDirectTouch(
                sensitivity: AppSettings.shared.palmRejectionSensitivity,
                location: loc,
                startLocation: loc,
                majorRadius: touch.majorRadius,
                isStylusWriting: StylusActivityTracker.shared.isStylusWriting()
            ) != .reject
        }
        addGestureRecognizer(gesture)
        self.drawGesture = gesture
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func syncStrokes(ink: [PenStroke], highlights: [HighlightStroke], isDarkPaper: Bool) {
        highlightState.isDarkPaper = isDarkPaper
        guard !isActivelyDrawing else { return }
        if penCanvasView.strokes != ink {
            penCanvasView.setStrokes(ink)
        }
        if highlightState.strokes != highlights {
            highlightState.strokes = highlights
            highlightState.activeStroke = nil
        }
    }

    func configureTool(config: StickyInkToolConfig, isDrawingActive: Bool) {
        pencilOnlyDrawing = config.pencilOnlyDrawing
        inkLineStyle = config.inkLineStyle
        stabilizationStrength = config.stabilizationStrength
        activeTool = config.activeTool
        penStyle = config.penStyle
        penColorHex = config.penColorHex
        penWidth = config.penWidth
        penPressureSensitivity = config.penPressureSensitivity
        penStraightLineMode = config.penStraightLineMode
        highlighterColorHex = config.highlighterColorHex
        highlighterWidth = config.highlighterWidth
        highlighterOpacity = config.highlighterOpacity
        highlighterTipStyle = config.highlighterTipStyle
        highlighterStraightLineMode = config.highlighterStraightLineMode
        eraserStyle = config.eraserStyle
        eraserTarget = config.eraserTarget
        eraserWidth = config.eraserWidth

        isUserInteractionEnabled = isDrawingActive
        drawGesture?.isEnabled = isDrawingActive
    }

    private func makePenStroke(points: [PenPoint], isStraightLine: Bool) -> PenStroke {
        PenStroke(
            points: points,
            colorHex: penColorHex,
            width: Double(penWidth),
            opacity: 1.0,
            style: penStyle,
            lineStyle: inkLineStyle,
            pressureSensitivity: penPressureSensitivity,
            isStraightLine: isStraightLine
        )
    }

    @objc private func handleInkGesture(_ recognizer: StickyInkTouchGesture) {
        switch activeTool {
        case .highlighter:
            handleHighlighter(recognizer)
        case .eraser:
            handleEraser(recognizer)
        case .pen, .lasso, .laser:
            handlePen(recognizer)
        }
    }

    private func handlePen(_ recognizer: StickyInkTouchGesture) {
        switch recognizer.state {
        case .began:
            isActivelyDrawing = true
            onActivate?()
            let initial = recognizer.sampleCurrentTouch(in: self)
            recognizer.beginStroke(with: initial)
            penCanvasView.setActiveStroke(makePenStroke(points: [initial], isStraightLine: penStraightLineMode))

        case .changed:
            let coalesced = recognizer.sampleCoalescedTouches(in: self)
            let current = coalesced.last ?? recognizer.sampleCurrentTouch(in: self)
            if penStraightLineMode {
                let linePts = PenStrokeProcessor.straightenedPoints(from: recognizer.startSample, to: current, snapAxis: true)
                penCanvasView.setActiveStroke(makePenStroke(points: linePts, isStraightLine: true))
                return
            }
            for raw in coalesced {
                let filtered: PenPoint
                if let prev = recognizer.samples.last {
                    filtered = PenStrokeProcessor.streamlinedPoint(raw: raw, previous: prev, strength: stabilizationStrength)
                } else {
                    filtered = raw
                }
                recognizer.appendFilteredSample(filtered)
            }
            penCanvasView.setActiveStroke(makePenStroke(points: recognizer.samples, isStraightLine: false))

        case .ended:
            isActivelyDrawing = false
            let endSample = recognizer.sampleCurrentTouch(in: self)
            let finalStroke: PenStroke
            if penStraightLineMode {
                let linePts = PenStrokeProcessor.straightenedPoints(from: recognizer.startSample, to: endSample, snapAxis: true)
                finalStroke = makePenStroke(points: linePts, isStraightLine: true)
            } else {
                var raw = recognizer.samples
                if let last = raw.last, hypot(endSample.x - last.x, endSample.y - last.y) >= 0.25 {
                    raw.append(endSample)
                }
                let smoothed = PenStrokeProcessor.smoothFreehandPoints(raw, strength: stabilizationStrength)
                finalStroke = makePenStroke(points: smoothed, isStraightLine: false)
            }
            guard !finalStroke.points.isEmpty else {
                penCanvasView.setActiveStroke(nil)
                return
            }
            penCanvasView.appendCommittedStroke(finalStroke)
            onInkCommitted?(penCanvasView.strokes)

        case .cancelled, .failed:
            isActivelyDrawing = false
            penCanvasView.setActiveStroke(nil)

        default:
            break
        }
    }

    private func handleHighlighter(_ recognizer: StickyInkTouchGesture) {
        let pt = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            isActivelyDrawing = true
            onActivate?()
            highlightStartPoint = pt
            highlightRawPoints = [pt]
            highlightState.activeStroke = HighlightStroke(
                points: [HighlightPoint(pt)],
                colorHex: highlighterColorHex,
                width: Double(highlighterWidth),
                opacity: Double(highlighterOpacity),
                tipStyle: highlighterTipStyle,
                isStraightLine: highlighterStraightLineMode
            )

        case .changed:
            if let last = highlightRawPoints.last, hypot(pt.x - last.x, pt.y - last.y) >= 2.0 {
                highlightRawPoints.append(pt)
            }
            let pts: [HighlightPoint] = highlighterStraightLineMode
                ? HighlightStrokeProcessor.straightenedPoints(from: highlightStartPoint, to: pt)
                : highlightRawPoints.map(HighlightPoint.init)
            highlightState.activeStroke = HighlightStroke(
                points: pts,
                colorHex: highlighterColorHex,
                width: Double(highlighterWidth),
                opacity: Double(highlighterOpacity),
                tipStyle: highlighterTipStyle,
                isStraightLine: highlighterStraightLineMode
            )

        case .ended:
            isActivelyDrawing = false
            let finalPts: [HighlightPoint] = highlighterStraightLineMode
                ? HighlightStrokeProcessor.straightenedPoints(from: highlightStartPoint, to: pt)
                : HighlightStrokeProcessor.smoothFreehandPoints(highlightRawPoints, passes: 2)
            highlightState.activeStroke = nil
            guard !finalPts.isEmpty else { return }
            let stroke = HighlightStroke(
                points: finalPts,
                colorHex: highlighterColorHex,
                width: Double(highlighterWidth),
                opacity: Double(highlighterOpacity),
                tipStyle: highlighterTipStyle,
                isStraightLine: highlighterStraightLineMode
            )
            highlightState.strokes.append(stroke)
            onHighlightsCommitted?(highlightState.strokes)

        case .cancelled, .failed:
            isActivelyDrawing = false
            highlightState.activeStroke = nil

        default:
            break
        }
    }

    private func handleEraser(_ recognizer: StickyInkTouchGesture) {
        let radius = max(3.5, eraserWidth * 0.5)
        let eraseInk = (eraserTarget != .highlighterOnly)
        let eraseHL = (eraserTarget != .inkOnly)

        switch recognizer.state {
        case .began:
            isActivelyDrawing = true
            onActivate?()
            preEraseInk = penCanvasView.strokes
            preEraseHighlights = highlightState.strokes
            eraserTrail = [recognizer.location(in: self)]
            applyEraserPreview(radius: radius, eraseInk: eraseInk, eraseHL: eraseHL)

        case .changed:
            let pt = recognizer.location(in: self)
            if let last = eraserTrail.last, hypot(pt.x - last.x, pt.y - last.y) >= 2.5 {
                eraserTrail.append(pt)
                applyEraserPreview(radius: radius, eraseInk: eraseInk, eraseHL: eraseHL)
            }

        case .ended:
            isActivelyDrawing = false
            let finalInk = eraseInk
                ? PenStrokeProcessor.eraseStrokes(preEraseInk, along: eraserTrail, style: eraserStyle, eraserRadius: radius)
                : preEraseInk
            let finalHL = eraseHL
                ? HighlightStrokeProcessor.eraseStrokes(preEraseHighlights, along: eraserTrail, style: eraserStyle, eraserRadius: radius)
                : preEraseHighlights
            if finalInk != preEraseInk {
                penCanvasView.setStrokes(finalInk)
                onInkCommitted?(finalInk)
            }
            if finalHL != preEraseHighlights {
                highlightState.strokes = finalHL
                onHighlightsCommitted?(finalHL)
            }

        case .cancelled, .failed:
            isActivelyDrawing = false
            penCanvasView.setStrokes(preEraseInk)
            highlightState.strokes = preEraseHighlights

        default:
            break
        }
    }

    private func applyEraserPreview(radius: CGFloat, eraseInk: Bool, eraseHL: Bool) {
        if eraseInk {
            let preview = PenStrokeProcessor.eraseStrokes(preEraseInk, along: eraserTrail, style: eraserStyle, eraserRadius: radius)
            if preview != penCanvasView.strokes {
                penCanvasView.setStrokes(preview)
            }
        }
        if eraseHL {
            let preview = HighlightStrokeProcessor.eraseStrokes(preEraseHighlights, along: eraserTrail, style: eraserStyle, eraserRadius: radius)
            if preview != highlightState.strokes {
                highlightState.strokes = preview
            }
        }
    }
}

private final class StickyInkTouchGesture: UIGestureRecognizer {
    var shouldAcceptTouch: ((UITouch) -> Bool)?
    private(set) var startSample = PenPoint(x: 0, y: 0)
    private(set) var samples: [PenPoint] = []

    private var trackedTouch: UITouch?
    private var latestCoalesced: [UITouch] = []
    private var startTimestamp: TimeInterval = 0

    func beginStroke(with initial: PenPoint) {
        startSample = initial
        samples = [initial]
    }

    func appendFilteredSample(_ point: PenPoint) {
        if let last = samples.last {
            if hypot(point.x - last.x, point.y - last.y) >= 0.35 {
                samples.append(point)
            }
        } else {
            samples.append(point)
        }
    }

    func sampleCurrentTouch(in targetView: UIView) -> PenPoint {
        guard let touch = trackedTouch else { return samples.last ?? startSample }
        return makeSample(from: touch, in: targetView)
    }

    func sampleCoalescedTouches(in targetView: UIView) -> [PenPoint] {
        latestCoalesced.map { makeSample(from: $0, in: targetView) }
    }

    private func makeSample(from touch: UITouch, in targetView: UIView) -> PenPoint {
        let loc = touch.preciseLocation(in: targetView)
        let isPencil = (touch.type == .pencil)
        let pressure = PenStrokeProcessor.normalizedPressure(
            force: touch.force,
            maximumPossibleForce: touch.maximumPossibleForce,
            isPencil: isPencil
        )
        let altitude = isPencil ? Double(touch.altitudeAngle) : (.pi / 2.0)
        let azimuth = isPencil ? Double(touch.azimuthAngle(in: targetView)) : 0.0
        let relTime = max(0.0, touch.timestamp - startTimestamp)
        return PenPoint(loc, pressure: pressure, altitude: altitude, azimuth: azimuth, timestamp: relTime)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if trackedTouch != nil {
            if let tracked = trackedTouch, tracked.type != .pencil {
                trackedTouch = nil
                state = .cancelled
            }
            return
        }
        if let pencil = touches.first(where: { $0.type == .pencil }), shouldAcceptTouch?(pencil) ?? true {
            StylusActivityTracker.shared.beginStylusTouch(source: self)
            trackedTouch = pencil
            startTimestamp = pencil.timestamp
            latestCoalesced = event.coalescedTouches(for: pencil) ?? [pencil]
            state = .began
            return
        }
        guard let direct = touches.first(where: { shouldAcceptTouch?($0) ?? true }) else {
            state = .failed
            return
        }
        if (event.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled }.count ?? 1) > 1 {
            state = .failed
            return
        }
        trackedTouch = direct
        startTimestamp = direct.timestamp
        latestCoalesced = event.coalescedTouches(for: direct) ?? [direct]
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let tracked = trackedTouch, touches.contains(tracked) else { return }
        if tracked.type == .pencil {
            StylusActivityTracker.shared.recordStylusActivity(source: self)
        }
        latestCoalesced = event.coalescedTouches(for: tracked) ?? [tracked]
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        if let tracked = trackedTouch, touches.contains(tracked) {
            latestCoalesced = event.coalescedTouches(for: tracked) ?? [tracked]
            if tracked.type == .pencil {
                StylusActivityTracker.shared.endStylusTouch(source: self)
            }
            state = .ended
            trackedTouch = nil
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        if let tracked = trackedTouch, touches.contains(tracked) {
            latestCoalesced = []
            if tracked.type == .pencil {
                StylusActivityTracker.shared.endStylusTouch(source: self)
            }
            trackedTouch = nil
            state = .cancelled
        }
    }

    override func reset() {
        super.reset()
        trackedTouch = nil
        latestCoalesced.removeAll(keepingCapacity: true)
        samples.removeAll(keepingCapacity: true)
        StylusActivityTracker.shared.endStylusTouch(source: self)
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
