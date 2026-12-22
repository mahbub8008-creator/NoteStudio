import PencilKit
import SwiftUI
import UIKit

struct CustomPencilToolbar: View {
    let session: EditorSessionController
    @Environment(AppSettings.self) private var settings

    var isVertical: Bool = false
    var dockPosition: ToolbarDockPosition = .top
    var isDragging: Bool = false
    var maxAvailableSize: CGSize = CGSize(width: 900, height: 700)
    var onDragChanged: ((CGSize) -> Void)? = nil
    var onDragEnded: ((CGSize) -> Void)? = nil
    var onDragCancelled: (() -> Void)? = nil
    var onInsertStickyNote: (() -> Void)? = nil
    var onPasteStickyNote: (() -> Void)? = nil
    let onSnapFeedback: (Bool) -> Void

    @GestureState private var isDragGestureActive = false
    @State private var isCollapsed = false
    @State private var showPenPopover = false
    @State private var showHighlighterPopover = false
    @State private var showEraserPopover = false
    @State private var showLassoPopover = false
    @State private var showLaserPopover = false
    @State private var showStickyNotePopover = false
    @State private var showTapePopover = false
    @State private var showToolbarSizePopover = false

    private let penColors = ["#111827", "#2563EB", "#DC2626", "#16A34A", "#9333EA", "#EA580C", "#0D9488", "#FFFFFF"]
    private let highlighterColors = ["#FFE600", "#5EEB87", "#5AC8FA", "#FF7EB6", "#FFAD42", "#C084FC"]
    private let laserColors = ["#FF2D55", "#0EA5E9", "#22C55E", "#FACC15", "#A855F7"]
    private let tapeColors = ["#F59E0B", "#3B82F6", "#10B981", "#EC4899", "#8B5CF6"]

    private let penWidthsPx: [CGFloat] = [2.0, 5.0, 10.0]
    private let laserWidths: [CGFloat] = [2.0, 4.0, 8.0]
    private let highlighterWidths: [CGFloat] = [12.0, 20.0, 32.0]
    private let eraserWidths: [CGFloat] = [10.0, 22.0, 42.0]

    private var popoverArrowEdge: Edge {
        switch dockPosition {
        case .top: return .top
        case .bottom: return .bottom
        case .left: return .leading
        case .right: return .trailing
        case .floating: return .top
        }
    }

    private var hasContextRow: Bool {
        switch session.toolMode {
        case .draw, .stickyNote, .tape:
            return true
        case .text, .formAndSelect:
            return false
        }
    }

    private var showsContextRow: Bool {
        hasContextRow && settings.toolbarContextRowExpanded
    }

    private var s: CGFloat {
        CGFloat(AppSettings.clampedToolbarScale(settings.toolbarScale))
    }

    var body: some View {
        Group {
            if isCollapsed {
                collapsedPill
            } else {
                expandedBar
            }
        }
        .onChange(of: isDragGestureActive) { _, active in
            if !active && isDragging {
                onDragCancelled?()
            }
        }
    }

    private func toolbarDragGesture(minimumDistance: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: minimumDistance, coordinateSpace: .named("floatingWorkspace"))
            .updating($isDragGestureActive) { _, state, _ in
                state = true
            }
            .onChanged { value in
                onDragChanged?(value.translation)
            }
            .onEnded { value in
                onDragEnded?(value.translation)
            }
    }

    // MARK: - Collapsed Mini Pill

    private var collapsedPill: some View {
        HStack(spacing: 8 * s) {
            dragGripHandle
            Button {
                guard !isDragging else { return }
                withAnimation(.spring(duration: 0.25)) {
                    isCollapsed = false
                }
            } label: {
                HStack(spacing: 6 * s) {
                    Image(systemName: activeToolIconName)
                        .font(.system(size: 12 * s, weight: .semibold))
                        .foregroundStyle(StudioTheme.accent)
                    if let color = activeToolIndicatorColor {
                        Circle()
                            .fill(color)
                            .frame(width: 9 * s, height: 9 * s)
                            .overlay(Circle().stroke(StudioTheme.border, lineWidth: 0.8))
                    }
                    Text("Tools")
                        .font(.system(size: 12 * s, weight: .semibold))
                        .foregroundStyle(StudioTheme.textPrimary)
                }
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12 * s)
        .padding(.vertical, 8 * s)
        .background(
            Capsule()
                .fill(Color.clear)
                .contentShape(Capsule())
                .gesture(toolbarDragGesture(minimumDistance: 10))
        )
        .studioFloatingCapsule(isHighlighted: isDragging, shadowRadius: isDragging ? 12 : 7)
        .scaleEffect(isDragging ? 1.03 : 1.0)
    }

    // MARK: - Compact 2-Tier Floating Pill

    private var expandedBar: some View {
        Group {
            if isVertical {
                if maxAvailableSize.height >= 476 * s {
                    verticalPillBody
                        .fixedSize()
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        verticalPillBody
                    }
                    .frame(maxHeight: maxAvailableSize.height)
                }
            } else {
                if maxAvailableSize.width >= 456 * s {
                    horizontalPillBody
                        .fixedSize()
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        horizontalPillBody
                    }
                    .frame(maxWidth: maxAvailableSize.width)
                }
            }
        }
        .padding(.horizontal, (isVertical ? 8 : 10) * s)
        .padding(.vertical, (isVertical ? 10 : 6) * s)
        .background(
            RoundedRectangle(cornerRadius: 16 * s, style: .continuous)
                .fill(Color.clear)
                .contentShape(RoundedRectangle(cornerRadius: 16 * s, style: .continuous))
                .gesture(toolbarDragGesture(minimumDistance: 12))
        )
        .studioFloatingSurface(cornerRadius: 16 * s, isHighlighted: isDragging, shadowRadius: isDragging ? 14 : 10)
        .scaleEffect(isDragging ? 1.02 : 1.0)
        .animation(.spring(response: 0.25, dampingFraction: 0.85), value: showsContextRow)
    }

    private var horizontalPillBody: some View {
        VStack(alignment: .center, spacing: 6 * s) {
            HStack(spacing: 3 * s) {
                dragGripHandle
                drawingToolsRow
                overlayToolsRow
                hairlineDivider(vertical: true)
                undoRedoRow
                if hasContextRow {
                    contextRowToggleButton
                }
                moreUtilitiesMenu
            }

            if showsContextRow {
                Rectangle()
                    .fill(StudioTheme.border)
                    .frame(height: 1)
                    .padding(.horizontal, 4 * s)
                    .transition(.opacity)

                horizontalContextRow
                    .transition(.opacity)
            }
        }
    }

    private var verticalPillBody: some View {
        HStack(alignment: .center, spacing: 6 * s) {
            VStack(spacing: 3 * s) {
                dragGripHandle
                drawingToolsRow
                overlayToolsRow
                hairlineDivider(vertical: false)
                undoRedoRow
                if hasContextRow {
                    contextRowToggleButton
                }
                moreUtilitiesMenu
            }

            if showsContextRow {
                Rectangle()
                    .fill(StudioTheme.border)
                    .frame(width: 1)
                    .padding(.vertical, 4 * s)
                    .transition(.opacity)

                verticalContextColumn
                    .transition(.opacity)
            }
        }
    }

    // MARK: - Drag Grip Handle

    private var dragGripHandle: some View {
        Image(systemName: isVertical ? "circle.grid.3x2.fill" : "circle.grid.2x3.fill")
            .font(.system(size: 11 * s, weight: .semibold))
            .foregroundStyle(StudioTheme.textSecondary)
            .frame(width: (isVertical ? 30 : 22) * s, height: (isVertical ? 22 : 30) * s)
            .contentShape(Rectangle())
            .gesture(toolbarDragGesture(minimumDistance: 4))
            .simultaneousGesture(
                TapGesture(count: 2).onEnded {
                    withAnimation(.spring(duration: 0.25)) {
                        isCollapsed.toggle()
                    }
                }
            )
            .contextMenu {
                ForEach(ToolbarDockPosition.allCases) { pos in
                    Button {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                            settings.toolbarDockPosition = pos
                        }
                    } label: {
                        Label(
                            pos == .floating ? "Free Floating" : "Dock \(pos.displayName)",
                            systemImage: pos.iconName
                        )
                    }
                }
            }
            .accessibilityLabel("Drag or dock toolbar")
    }

    private func hairlineDivider(vertical: Bool) -> some View {
        Rectangle()
            .fill(StudioTheme.border)
            .frame(width: vertical ? 1 : 20 * s, height: vertical ? 20 * s : 1)
            .padding(.horizontal, vertical ? 2 * s : 0)
            .padding(.vertical, vertical ? 0 : 2 * s)
    }

    // MARK: - Row 1: Primary Tools, Undo/Redo, More Menu

    @ViewBuilder
    private var drawingToolsRow: some View {
        let isDraw = (session.toolMode == .draw)

        // Pen
        Button {
            if isDraw && session.activeCanvasTool == .pen {
                showPenPopover = true
            } else {
                session.selectCanvasTool(.pen)
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 1.5 * s) {
                    Image(systemName: session.penStyle.iconName)
                        .font(.system(size: 14.5 * s, weight: .semibold))
                    Capsule()
                        .fill(Color(hex: session.penColorHex))
                        .frame(width: 12 * s, height: 3 * s)
                        .overlay(Capsule().stroke(StudioTheme.border, lineWidth: 0.6))
                }
                .frame(width: 31 * s, height: 30 * s)

                if session.penStraightLineMode {
                    Image(systemName: "line.diagonal")
                        .font(.system(size: 7 * s, weight: .bold))
                        .padding(1.5 * s)
                        .background(StudioTheme.accent, in: Circle())
                        .foregroundStyle(StudioTheme.accentOn)
                        .offset(x: 1 * s, y: -1 * s)
                }
            }
            .background(isDraw && session.activeCanvasTool == .pen ? StudioTheme.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: 8 * s))
            .overlay(
                RoundedRectangle(cornerRadius: 8 * s)
                    .stroke(isDraw && session.activeCanvasTool == .pen ? StudioTheme.accentBorder : Color.clear, lineWidth: 1)
            )
            .foregroundStyle(isDraw && session.activeCanvasTool == .pen ? StudioTheme.accent : StudioTheme.textPrimary)
            .contentShape(RoundedRectangle(cornerRadius: 8 * s))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showPenPopover, arrowEdge: popoverArrowEdge) {
            penPopover
        }

        // Highlighter
        Button {
            if isDraw && session.activeCanvasTool == .highlighter {
                showHighlighterPopover = true
            } else {
                session.selectCanvasTool(.highlighter)
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 1.5 * s) {
                    Image(systemName: "highlighter")
                        .font(.system(size: 14.5 * s, weight: .semibold))
                    RoundedRectangle(cornerRadius: 1.5 * s)
                        .fill(Color(hex: session.highlighterColorHex).opacity(0.95))
                        .frame(width: 13 * s, height: 3 * s)
                        .overlay(RoundedRectangle(cornerRadius: 1.5 * s).stroke(StudioTheme.border, lineWidth: 0.6))
                }
                .frame(width: 31 * s, height: 30 * s)

                if session.highlighterStraightLineMode {
                    Image(systemName: "line.diagonal")
                        .font(.system(size: 7 * s, weight: .bold))
                        .padding(1.5 * s)
                        .background(StudioTheme.accent, in: Circle())
                        .foregroundStyle(StudioTheme.accentOn)
                        .offset(x: 1 * s, y: -1 * s)
                }
            }
            .background(isDraw && session.activeCanvasTool == .highlighter ? StudioTheme.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: 8 * s))
            .overlay(
                RoundedRectangle(cornerRadius: 8 * s)
                    .stroke(isDraw && session.activeCanvasTool == .highlighter ? StudioTheme.accentBorder : Color.clear, lineWidth: 1)
            )
            .foregroundStyle(isDraw && session.activeCanvasTool == .highlighter ? StudioTheme.accent : StudioTheme.textPrimary)
            .contentShape(RoundedRectangle(cornerRadius: 8 * s))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showHighlighterPopover, arrowEdge: popoverArrowEdge) {
            highlighterPopover
        }

        // Eraser
        Button {
            if isDraw && session.activeCanvasTool == .eraser {
                showEraserPopover = true
            } else {
                session.selectCanvasTool(.eraser)
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: session.eraserStyle == .vector ? "eraser.fill" : "eraser.line.dashed")
                    .font(.system(size: 14.5 * s, weight: .semibold))
                    .frame(width: 31 * s, height: 30 * s)
                if settings.autoDeselectEraser {
                    Image(systemName: "arrow.uturn.left")
                        .font(.system(size: 7 * s, weight: .bold))
                        .padding(1.5 * s)
                        .background(StudioTheme.accent, in: Circle())
                        .foregroundStyle(StudioTheme.accentOn)
                        .offset(x: 1 * s, y: -1 * s)
                }
            }
            .background(isDraw && session.activeCanvasTool == .eraser ? StudioTheme.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: 8 * s))
            .overlay(
                RoundedRectangle(cornerRadius: 8 * s)
                    .stroke(isDraw && session.activeCanvasTool == .eraser ? StudioTheme.accentBorder : Color.clear, lineWidth: 1)
            )
            .foregroundStyle(isDraw && session.activeCanvasTool == .eraser ? StudioTheme.accent : StudioTheme.textPrimary)
            .contentShape(RoundedRectangle(cornerRadius: 8 * s))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showEraserPopover, arrowEdge: popoverArrowEdge) {
            eraserPopover
        }

        // Lasso (Freeform & Box)
        Button {
            if isDraw && session.activeCanvasTool == .lasso {
                showLassoPopover = true
            } else {
                session.selectCanvasTool(.lasso)
            }
        } label: {
            Image(systemName: session.lassoMode.iconName)
                .font(.system(size: 14.5 * s, weight: .semibold))
                .frame(width: 31 * s, height: 30 * s)
                .background(isDraw && session.activeCanvasTool == .lasso ? StudioTheme.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: 8 * s))
                .overlay(
                    RoundedRectangle(cornerRadius: 8 * s)
                        .stroke(isDraw && session.activeCanvasTool == .lasso ? StudioTheme.accentBorder : Color.clear, lineWidth: 1)
                )
                .foregroundStyle(isDraw && session.activeCanvasTool == .lasso ? StudioTheme.accent : StudioTheme.textPrimary)
                .contentShape(RoundedRectangle(cornerRadius: 8 * s))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Lasso (\(session.lassoMode.displayName))")
        .popover(isPresented: $showLassoPopover, arrowEdge: popoverArrowEdge) {
            lassoPopover
        }

        // Laser Pointer
        Button {
            if isDraw && session.activeCanvasTool == .laser {
                showLaserPopover = true
            } else {
                session.selectCanvasTool(.laser)
            }
        } label: {
            VStack(spacing: 1.5 * s) {
                Image(systemName: "laser.burst")
                    .font(.system(size: 14.5 * s, weight: .semibold))
                Circle()
                    .fill(Color(hex: session.laserColorHex))
                    .frame(width: 5 * s, height: 5 * s)
            }
            .frame(width: 31 * s, height: 30 * s)
            .background(isDraw && session.activeCanvasTool == .laser ? Color(hex: session.laserColorHex).opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 8 * s))
            .overlay(
                RoundedRectangle(cornerRadius: 8 * s)
                    .stroke(isDraw && session.activeCanvasTool == .laser ? Color(hex: session.laserColorHex).opacity(0.55) : Color.clear, lineWidth: 1)
            )
            .foregroundStyle(isDraw && session.activeCanvasTool == .laser ? Color(hex: session.laserColorHex) : StudioTheme.textPrimary)
            .contentShape(RoundedRectangle(cornerRadius: 8 * s))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Laser Pointer")
        .popover(isPresented: $showLaserPopover, arrowEdge: popoverArrowEdge) {
            laserPopover
        }
    }

    @ViewBuilder
    private var overlayToolsRow: some View {
        compactIconButton(
            systemName: "textbox",
            label: "Text",
            isSelected: session.toolMode == .text,
            size: CGSize(width: 30, height: 30)
        ) {
            session.selectMode(.text)
        }

        Button {
            if session.toolMode == .stickyNote {
                showStickyNotePopover = true
            } else {
                session.selectMode(.stickyNote)
            }
        } label: {
            VStack(spacing: 1.5 * s) {
                Image(systemName: "note.text")
                    .font(.system(size: 13.5 * s, weight: .semibold))
                RoundedRectangle(cornerRadius: 1 * s)
                    .fill(Color(hex: session.stickyNoteColorHex))
                    .frame(width: 12 * s, height: 2.5 * s)
                    .overlay(RoundedRectangle(cornerRadius: 1 * s).stroke(StudioTheme.border, lineWidth: 0.6))
            }
            .frame(width: 30 * s, height: 30 * s)
            .background(session.toolMode == .stickyNote ? StudioTheme.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: 8 * s))
            .overlay(
                RoundedRectangle(cornerRadius: 8 * s)
                    .stroke(session.toolMode == .stickyNote ? StudioTheme.accentBorder : Color.clear, lineWidth: 1)
            )
            .foregroundStyle(session.toolMode == .stickyNote ? StudioTheme.accent : StudioTheme.textPrimary)
            .contentShape(RoundedRectangle(cornerRadius: 8 * s))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sticky Note")
        .popover(isPresented: $showStickyNotePopover, arrowEdge: popoverArrowEdge) {
            stickyNotePopover
        }

        Button {
            if session.toolMode == .tape {
                showTapePopover = true
            } else {
                session.selectMode(.tape)
            }
        } label: {
            VStack(spacing: 1.5 * s) {
                Image(systemName: "rectangle.fill")
                    .font(.system(size: 13.5 * s, weight: .semibold))
                RoundedRectangle(cornerRadius: 1 * s)
                    .fill(Color(hex: session.tapeColorHex))
                    .frame(width: 12 * s, height: 2.5 * s)
            }
            .frame(width: 30 * s, height: 30 * s)
            .background(session.toolMode == .tape ? StudioTheme.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: 8 * s))
            .overlay(
                RoundedRectangle(cornerRadius: 8 * s)
                    .stroke(session.toolMode == .tape ? StudioTheme.accentBorder : Color.clear, lineWidth: 1)
            )
            .foregroundStyle(session.toolMode == .tape ? StudioTheme.accent : StudioTheme.textPrimary)
            .contentShape(RoundedRectangle(cornerRadius: 8 * s))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showTapePopover, arrowEdge: popoverArrowEdge) {
            tapePopover
        }

        compactIconButton(
            systemName: "hand.point.up.left",
            label: "Form / Hand",
            isSelected: session.toolMode == .formAndSelect,
            size: CGSize(width: 30, height: 30)
        ) {
            session.selectMode(.formAndSelect)
        }
    }

    @ViewBuilder
    private var undoRedoRow: some View {
        compactIconButton(
            systemName: "arrow.uturn.backward",
            label: "Undo",
            isSelected: false,
            size: CGSize(width: 28, height: 28)
        ) {
            session.undo()
        }
        compactIconButton(
            systemName: "arrow.uturn.forward",
            label: "Redo",
            isSelected: false,
            size: CGSize(width: 28, height: 28)
        ) {
            session.redo()
        }
    }

    private var contextRowToggleButton: some View {
        let isExpanded = settings.toolbarContextRowExpanded
        let iconName = isVertical
            ? (isExpanded ? "chevron.left" : "chevron.right")
            : (isExpanded ? "chevron.up" : "chevron.down")
        return Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                settings.toolbarContextRowExpanded.toggle()
            }
        } label: {
            Image(systemName: iconName)
                .font(.system(size: 12 * s, weight: .semibold))
                .frame(width: 26 * s, height: 28 * s)
                .background(
                    !isExpanded ? StudioTheme.accentSoft : Color.clear,
                    in: RoundedRectangle(cornerRadius: 8 * s)
                )
                .foregroundStyle(!isExpanded ? StudioTheme.accent : StudioTheme.textSecondary)
                .contentShape(RoundedRectangle(cornerRadius: 8 * s))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isExpanded ? "Hide Tool Options" : "Show Tool Options")
    }

    private var moreUtilitiesMenu: some View {
        Menu {
            Button {
                session.penStraightLineMode.toggle()
            } label: {
                Label(
                    session.penStraightLineMode ? "Freehand Pen" : "Straight Line Pen",
                    systemImage: session.penStraightLineMode ? "checkmark" : "line.diagonal"
                )
            }

            Button {
                onSnapFeedback(session.snapLastStroke())
            } label: {
                Label("Snap Shape / Straighten", systemImage: "square.on.circle")
            }

            Button {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    settings.toolbarContextRowExpanded.toggle()
                }
            } label: {
                Label(
                    settings.toolbarContextRowExpanded ? "Hide Quick Options" : "Show Quick Options",
                    systemImage: settings.toolbarContextRowExpanded ? "chevron.up.circle" : "chevron.down.circle"
                )
            }

            Button {
                withAnimation(.spring(duration: 0.25)) {
                    isCollapsed = true
                }
            } label: {
                Label("Collapse Toolbar", systemImage: "arrow.down.right.and.arrow.up.left")
            }

            Menu("Toolbar Size") {
                ForEach([("Small", 1.0), ("Default", 1.2), ("Large", 1.4), ("Extra Large", 1.6)], id: \.0) { preset in
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            settings.toolbarScale = preset.1
                        }
                    } label: {
                        Label(
                            preset.0,
                            systemImage: abs(settings.toolbarScale - preset.1) < 0.025 ? "checkmark" : "textformat.size"
                        )
                    }
                }
                Button {
                    showToolbarSizePopover = true
                } label: {
                    Label("Custom Size…", systemImage: "slider.horizontal.3")
                }
            }

            Divider()

            Menu("Dock Position") {
                ForEach(ToolbarDockPosition.allCases) { pos in
                    Button {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                            settings.toolbarDockPosition = pos
                        }
                    } label: {
                        Label(
                            pos == .floating ? "Free Floating" : "Dock \(pos.displayName)",
                            systemImage: settings.toolbarDockPosition == pos ? "checkmark" : pos.iconName
                        )
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 14.5 * s, weight: .semibold))
                .frame(width: 28 * s, height: 28 * s)
                .background(session.isRulerActive ? StudioTheme.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: 8 * s))
                .foregroundStyle(session.isRulerActive ? StudioTheme.accent : StudioTheme.textPrimary)
                .contentShape(RoundedRectangle(cornerRadius: 8 * s))
        }
        .accessibilityLabel("Toolbar Utilities")
        .popover(isPresented: $showToolbarSizePopover, arrowEdge: popoverArrowEdge) {
            toolbarSizePopover
        }
    }

    // MARK: - Row 2: Compact Context Quick-Pick Row (Horizontal & Vertical)

    @ViewBuilder
    private var horizontalContextRow: some View {
        HStack(spacing: 8 * s) {
            if session.toolMode == .stickyNote {
                HStack(spacing: 7 * s) {
                    ForEach(StickyNoteOverlay.palette, id: \.self) { hex in
                        colorDot(hex: hex, isSelected: session.stickyNoteColorHex.uppercased() == hex.uppercased()) {
                            session.stickyNoteColorHex = hex
                        }
                    }
                    inlineColorPickerButton(
                        get: { session.stickyNoteColorHex },
                        set: { session.stickyNoteColorHex = $0 }
                    )
                }
                hairlineDivider(vertical: true)
                HStack(spacing: 4 * s) {
                    compactChip("Lined", isSelected: session.stickyNoteLined) {
                        session.stickyNoteLined.toggle()
                    }
                    if let onPasteStickyNote {
                        compactPillButton(
                            title: "Paste",
                            systemImage: "doc.on.clipboard",
                            isSelected: false
                        ) {
                            onPasteStickyNote()
                        }
                    }
                    if let onInsertStickyNote {
                        compactPillButton(
                            title: "Add",
                            systemImage: "plus",
                            isSelected: true
                        ) {
                            onInsertStickyNote()
                        }
                    }
                }
            } else if session.toolMode == .tape {
                HStack(spacing: 7 * s) {
                    ForEach(tapeColors.prefix(4), id: \.self) { hex in
                        colorDot(hex: hex, isSelected: session.tapeColorHex == hex) {
                            session.tapeColorHex = hex
                        }
                    }
                    inlineColorPickerButton(
                        get: { session.tapeColorHex },
                        set: { session.tapeColorHex = $0 }
                    )
                }
                hairlineDivider(vertical: true)
                HStack(spacing: 4 * s) {
                    ForEach(TapePattern.allCases) { p in
                        compactChip(p.displayName, isSelected: session.tapePattern == p) {
                            session.tapePattern = p
                        }
                    }
                }
            } else if session.activeCanvasTool == .highlighter {
                HStack(spacing: 7 * s) {
                    ForEach(highlighterColors.prefix(4), id: \.self) { hex in
                        colorDot(hex: hex, isSelected: session.highlighterColorHex == hex) {
                            session.highlighterColorHex = hex
                        }
                    }
                    inlineColorPickerButton(
                        get: { session.highlighterColorHex },
                        set: { session.highlighterColorHex = $0 }
                    )
                }
                hairlineDivider(vertical: true)
                HStack(spacing: 5 * s) {
                    ForEach(highlighterWidths, id: \.self) { w in
                        sizeDot(diameter: max(5, w * 0.38), isSelected: abs(session.highlighterWidth - w) < 2.5) {
                            session.highlighterWidth = w
                        }
                    }
                    compactIconButton(
                        systemName: session.highlighterTipStyle.iconName,
                        label: "Tip Style",
                        isSelected: session.highlighterTipStyle == .flat,
                        size: CGSize(width: 24, height: 24)
                    ) {
                        session.highlighterTipStyle = (session.highlighterTipStyle == .rounded) ? .flat : .rounded
                    }
                    compactIconButton(
                        systemName: "line.diagonal",
                        label: "Straight Line Highlighter",
                        isSelected: session.highlighterStraightLineMode,
                        size: CGSize(width: 24, height: 24)
                    ) {
                        session.highlighterStraightLineMode.toggle()
                    }
                }
            } else if session.activeCanvasTool == .laser {
                HStack(spacing: 7 * s) {
                    ForEach(laserColors.prefix(4), id: \.self) { hex in
                        colorDot(hex: hex, isSelected: session.laserColorHex == hex) {
                            session.laserColorHex = hex
                        }
                    }
                    inlineColorPickerButton(
                        get: { session.laserColorHex },
                        set: { session.laserColorHex = $0 }
                    )
                }
                hairlineDivider(vertical: true)
                HStack(spacing: 5 * s) {
                    ForEach(laserWidths, id: \.self) { w in
                        sizeDot(diameter: max(4.5, w * 1.55), isSelected: abs(session.laserSize - w) < 0.8) {
                            session.laserSize = w
                        }
                    }
                }
                hairlineDivider(vertical: true)
                HStack(spacing: 4 * s) {
                    let quickDurations: [Double] = [1.0, 3.0, 5.0]
                    let isCustomDuration = !quickDurations.contains { abs(session.laserTrailDuration - $0) < 0.15 }
                    ForEach(quickDurations, id: \.self) { sec in
                        compactChip("\(Int(sec))s", isSelected: abs(session.laserTrailDuration - sec) < 0.15) {
                            session.laserTrailDuration = sec
                        }
                    }
                    if isCustomDuration {
                        compactPillButton(
                            title: formatLaserDuration(session.laserTrailDuration),
                            systemImage: "timer",
                            isSelected: true,
                            accentColor: Color(hex: session.laserColorHex)
                        ) {
                            showLaserPopover = true
                        }
                    } else {
                        compactIconButton(
                            systemName: "timer",
                            label: "Custom Laser Vanish Time",
                            isSelected: showLaserPopover,
                            size: CGSize(width: 24, height: 24)
                        ) {
                            showLaserPopover = true
                        }
                    }
                }
            } else if session.activeCanvasTool == .lasso {
                HStack(spacing: 4 * s) {
                    ForEach(LassoMode.allCases) { mode in
                        compactPillButton(
                            title: mode.displayName,
                            systemImage: mode.iconName,
                            isSelected: session.lassoMode == mode
                        ) {
                            session.lassoMode = mode
                        }
                    }
                }
                hairlineDivider(vertical: true)
                HStack(spacing: 4 * s) {
                    compactChip("Ink", isSelected: session.lassoIncludeInk) {
                        session.lassoIncludeInk.toggle()
                    }
                    compactChip("HL", isSelected: session.lassoIncludeHighlights) {
                        session.lassoIncludeHighlights.toggle()
                    }
                }
            } else if session.activeCanvasTool == .eraser {
                HStack(spacing: 4 * s) {
                    compactChip("Whole", isSelected: session.eraserStyle == .vector) {
                        session.eraserStyle = .vector
                    }
                    compactChip("Pixel", isSelected: session.eraserStyle == .bitmap) {
                        session.eraserStyle = .bitmap
                    }
                }
                hairlineDivider(vertical: true)
                HStack(spacing: 4 * s) {
                    ForEach(eraserWidths, id: \.self) { w in
                        sizeDot(diameter: max(5, min(14, w * 0.32)), isSelected: abs(session.eraserWidth - w) < 5.0) {
                            session.eraserWidth = w
                        }
                    }
                }
                hairlineDivider(vertical: true)
                HStack(spacing: 3 * s) {
                    ForEach(EraserTarget.allCases) { target in
                        compactChip(target == .highlighterOnly ? "HL" : (target == .inkOnly ? "Ink" : "All"), isSelected: session.eraserTarget == target) {
                            session.eraserTarget = target
                        }
                    }
                }
            } else {
                // Custom Pen (default draw)
                HStack(spacing: 7 * s) {
                    ForEach(penColors.prefix(4), id: \.self) { hex in
                        colorDot(hex: hex, isSelected: session.penColorHex == hex) {
                            session.penColorHex = hex
                        }
                    }
                    inlineColorPickerButton(
                        get: { session.penColorHex },
                        set: { session.penColorHex = $0 }
                    )
                }
                hairlineDivider(vertical: true)
                HStack(spacing: 3 * s) {
                    ForEach(CustomPenStyle.allCases) { style in
                        compactIconButton(
                            systemName: style.iconName,
                            label: style.displayName,
                            isSelected: session.penStyle == style,
                            size: CGSize(width: 24, height: 24)
                        ) {
                            session.penStyle = style
                        }
                    }
                }
                hairlineDivider(vertical: true)
                HStack(spacing: 5 * s) {
                    ForEach(penWidthsPx, id: \.self) { px in
                        let pt = px * CGFloat(AppSettings.pointsPerPixel)
                        sizeDot(diameter: max(4.5, pt * 1.55), isSelected: abs(session.penWidthPx - px) < 0.8) {
                            session.penWidthPx = px
                        }
                    }
                    compactIconButton(
                        systemName: "line.diagonal",
                        label: "Straight Line Pen",
                        isSelected: session.penStraightLineMode,
                        size: CGSize(width: 24, height: 24)
                    ) {
                        session.penStraightLineMode.toggle()
                    }
                    compactIconButton(
                        systemName: "slider.horizontal.3",
                        label: "Pen Options",
                        isSelected: showPenPopover,
                        size: CGSize(width: 24, height: 24)
                    ) {
                        showPenPopover = true
                    }
                }
            }
        }
        .padding(.horizontal, 4 * s)
        .padding(.bottom, 1 * s)
    }

    @ViewBuilder
    private var verticalContextColumn: some View {
        VStack(spacing: 7 * s) {
            if session.toolMode == .stickyNote {
                ForEach(StickyNoteOverlay.palette.prefix(4), id: \.self) { hex in
                    colorDot(hex: hex, isSelected: session.stickyNoteColorHex.uppercased() == hex.uppercased()) {
                        session.stickyNoteColorHex = hex
                    }
                }
                inlineColorPickerButton(
                    get: { session.stickyNoteColorHex },
                    set: { session.stickyNoteColorHex = $0 }
                )
                hairlineDivider(vertical: false)
                compactIconButton(
                    systemName: "line.3.horizontal",
                    label: "Ruled Sticky Lines",
                    isSelected: session.stickyNoteLined,
                    size: CGSize(width: 24, height: 24)
                ) {
                    session.stickyNoteLined.toggle()
                }
                if let onPasteStickyNote {
                    compactIconButton(
                        systemName: "doc.on.clipboard",
                        label: "Paste as Sticky Note",
                        isSelected: false,
                        size: CGSize(width: 24, height: 24)
                    ) {
                        onPasteStickyNote()
                    }
                }
                if let onInsertStickyNote {
                    compactIconButton(
                        systemName: "plus",
                        label: "Add Sticky Note",
                        isSelected: true,
                        size: CGSize(width: 24, height: 24)
                    ) {
                        onInsertStickyNote()
                    }
                }
            } else if session.toolMode == .tape {
                ForEach(tapeColors.prefix(4), id: \.self) { hex in
                    colorDot(hex: hex, isSelected: session.tapeColorHex == hex) {
                        session.tapeColorHex = hex
                    }
                }
                inlineColorPickerButton(
                    get: { session.tapeColorHex },
                    set: { session.tapeColorHex = $0 }
                )
            } else if session.activeCanvasTool == .highlighter {
                ForEach(highlighterColors.prefix(4), id: \.self) { hex in
                    colorDot(hex: hex, isSelected: session.highlighterColorHex == hex) {
                        session.highlighterColorHex = hex
                    }
                }
                inlineColorPickerButton(
                    get: { session.highlighterColorHex },
                    set: { session.highlighterColorHex = $0 }
                )
                hairlineDivider(vertical: false)
                ForEach(highlighterWidths, id: \.self) { w in
                    sizeDot(diameter: max(5, w * 0.38), isSelected: abs(session.highlighterWidth - w) < 2.5) {
                        session.highlighterWidth = w
                    }
                }
                compactIconButton(
                    systemName: "line.diagonal",
                    label: "Straight Line Highlighter",
                    isSelected: session.highlighterStraightLineMode,
                    size: CGSize(width: 24, height: 24)
                ) {
                    session.highlighterStraightLineMode.toggle()
                }
            } else if session.activeCanvasTool == .laser {
                ForEach(laserColors.prefix(4), id: \.self) { hex in
                    colorDot(hex: hex, isSelected: session.laserColorHex == hex) {
                        session.laserColorHex = hex
                    }
                }
                inlineColorPickerButton(
                    get: { session.laserColorHex },
                    set: { session.laserColorHex = $0 }
                )
                hairlineDivider(vertical: false)
                ForEach(laserWidths, id: \.self) { w in
                    sizeDot(diameter: max(4.5, w * 1.55), isSelected: abs(session.laserSize - w) < 0.8) {
                        session.laserSize = w
                    }
                }
                compactIconButton(
                    systemName: "timer",
                    label: "Laser Vanish Time",
                    isSelected: showLaserPopover,
                    size: CGSize(width: 26, height: 26)
                ) {
                    showLaserPopover = true
                }
            } else if session.activeCanvasTool == .lasso {
                ForEach(LassoMode.allCases) { mode in
                    compactIconButton(
                        systemName: mode.iconName,
                        label: mode.displayName,
                        isSelected: session.lassoMode == mode,
                        size: CGSize(width: 26, height: 26)
                    ) {
                        session.lassoMode = mode
                    }
                }
            } else if session.activeCanvasTool == .eraser {
                compactIconButton(
                    systemName: "eraser.fill",
                    label: "Whole Stroke",
                    isSelected: session.eraserStyle == .vector,
                    size: CGSize(width: 26, height: 26)
                ) {
                    session.eraserStyle = .vector
                }
                compactIconButton(
                    systemName: "eraser.line.dashed",
                    label: "Pixel",
                    isSelected: session.eraserStyle == .bitmap,
                    size: CGSize(width: 26, height: 26)
                ) {
                    session.eraserStyle = .bitmap
                }
                hairlineDivider(vertical: false)
                ForEach(eraserWidths, id: \.self) { w in
                    sizeDot(diameter: max(5, min(14, w * 0.32)), isSelected: abs(session.eraserWidth - w) < 5.0) {
                        session.eraserWidth = w
                    }
                }
            } else {
                ForEach(penColors.prefix(4), id: \.self) { hex in
                    colorDot(hex: hex, isSelected: session.penColorHex == hex) {
                        session.penColorHex = hex
                    }
                }
                inlineColorPickerButton(
                    get: { session.penColorHex },
                    set: { session.penColorHex = $0 }
                )
                hairlineDivider(vertical: false)
                ForEach(penWidthsPx, id: \.self) { px in
                    let pt = px * CGFloat(AppSettings.pointsPerPixel)
                    sizeDot(diameter: max(4.5, pt * 1.55), isSelected: abs(session.penWidthPx - px) < 0.8) {
                        session.penWidthPx = px
                    }
                }
                compactIconButton(
                    systemName: "line.diagonal",
                    label: "Straight Line Pen",
                    isSelected: session.penStraightLineMode,
                    size: CGSize(width: 24, height: 24)
                ) {
                    session.penStraightLineMode.toggle()
                }
            }
        }
        .padding(.vertical, 2 * s)
    }

    // MARK: - Popovers

    private var penPreviewStroke: PenStroke {
        let steps = 28
        let pts: [PenPoint] = (0...steps).map { i in
            let t = Double(i) / Double(steps)
            let x = 18.0 + t * 238.0
            let y = session.penStraightLineMode
                ? 26.0
                : (26.0 - sin(t * .pi * 2.0) * 11.5)
            let pressure = 0.22 + 0.70 * sin(t * .pi)
            let altitude = session.penStyle == .pencil ? (0.45 + 0.50 * cos(t * .pi)) : (.pi / 2.0)
            return PenPoint(x: x, y: y, pressure: pressure, altitude: altitude, timestamp: t * 0.32)
        }
        return PenStroke(
            points: session.penStraightLineMode ? [pts.first!, pts.last!] : pts,
            colorHex: session.penColorHex,
            width: Double(session.penWidth),
            opacity: 1.0,
            style: session.penStyle,
            lineStyle: settings.inkLineStyle,
            pressureSensitivity: session.penPressureSensitivity,
            isStraightLine: session.penStraightLineMode
        )
    }

    private var penPopover: some View {
        @Bindable var bindableSession = session
        @Bindable var bindableSettings = settings
        let isLightInk = session.penColorHex.uppercased() == "#FFFFFF"
        return Form {
            Section("Custom Pen") {
                Picker("Style", selection: $bindableSession.penStyle) {
                    ForEach(CustomPenStyle.allCases) { style in
                        Label(style.displayName, systemImage: style.iconName).tag(style)
                    }
                }
                .pickerStyle(.segmented)

                Canvas { context, _ in
                    let geom = PenStrokeProcessor.makeRenderGeometry(for: penPreviewStroke, cacheable: false)
                    var layerCtx = context
                    layerCtx.opacity = Double(geom.opacity)
                    let inkColor = Color(hex: geom.colorHex)
                    if geom.isFilledRibbon {
                        layerCtx.fill(Path(geom.cgPath), with: .color(inkColor), style: FillStyle(eoFill: false))
                    } else {
                        layerCtx.stroke(
                            Path(geom.cgPath),
                            with: .color(inkColor),
                            style: StrokeStyle(
                                lineWidth: geom.lineWidth,
                                lineCap: .round,
                                lineJoin: .round,
                                dash: geom.dashPattern
                            )
                        )
                    }
                }
                .frame(height: 52)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(isLightInk ? Color(hex: "#181E29") : Color(hex: "#F8FAFC"))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(StudioTheme.border, lineWidth: 1)
                )
                .listRowInsets(EdgeInsets(top: 6, leading: 14, bottom: 8, trailing: 14))
            }

            Section("Color & Thickness") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 32))], spacing: 10) {
                    ForEach(penColors, id: \.self) { hex in
                        colorDot(hex: hex, isSelected: session.penColorHex == hex) {
                            session.penColorHex = hex
                        }
                    }
                }
                .padding(.vertical, 4)

                ColorPicker(
                    "Custom Color",
                    selection: customColorBinding(get: { session.penColorHex }, set: { session.penColorHex = $0 }),
                    supportsOpacity: false
                )

                recentCustomColorsRow(selectedHex: session.penColorHex) { hex in
                    session.penColorHex = hex
                }

                VStack(alignment: .leading) {
                    HStack {
                        Text("Stroke Width")
                        Spacer()
                        Text(String(format: "%.1f px", session.penWidthPx)).foregroundStyle(.secondary)
                    }
                    Slider(
                        value: $bindableSession.penWidthPx,
                        in: CGFloat(AppSettings.penWidthPxRange.lowerBound)...CGFloat(AppSettings.penWidthPxRange.upperBound),
                        step: 0.5
                    )
                }

                if session.penStyle != .monoline {
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Pressure & Dynamics")
                            Spacer()
                            Text("\(Int((session.penPressureSensitivity * 100).rounded()))%").foregroundStyle(.secondary)
                        }
                        Slider(value: $bindableSession.penPressureSensitivity, in: 0...1, step: 0.05)
                    }
                }
            }

            Section("Smart Ink") {
                Picker("Line Style", selection: $bindableSettings.inkLineStyle) {
                    ForEach(InkLineStyle.allCases) { style in
                        Label(style.displayName, systemImage: style.iconName).tag(style)
                    }
                }
                Toggle("Straight Line Mode", isOn: $bindableSession.penStraightLineMode)
                Toggle("Auto-Shape on Hold", isOn: $bindableSettings.autoShapeEnabled)
                VStack(alignment: .leading) {
                    HStack {
                        Text("Streamline Stabilization")
                        Spacer()
                        Text("\(Int(settings.stabilizationStrength * 100))%").foregroundStyle(.secondary)
                    }
                    Slider(value: $bindableSettings.stabilizationStrength, in: 0...1, step: 0.05)
                }
                Toggle("Apple Pencil Only", isOn: $bindableSettings.pencilOnlyDrawing)
                    .onChange(of: settings.pencilOnlyDrawing) { _, newValue in
                        session.updateDrawingPolicy(pencilOnly: newValue)
                    }
                Picker("Palm Rejection", selection: $bindableSettings.palmRejectionSensitivity) {
                    ForEach(PalmRejectionSensitivity.allCases) { level in
                        Text(level.displayName).tag(level)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(StudioTheme.canvas)
        .frame(width: 335, height: 590)
    }

    private var highlighterPopover: some View {
        @Bindable var bindableSession = session

        return Form {
            Section("Highlighter Color") {
                HStack(spacing: 12) {
                    ForEach(highlighterColors, id: \.self) { hex in
                        colorDot(hex: hex, isSelected: session.highlighterColorHex == hex) {
                            session.highlighterColorHex = hex
                        }
                    }
                }
                .padding(.vertical, 4)
                ColorPicker(
                    "Custom Color",
                    selection: customColorBinding(get: { session.highlighterColorHex }, set: { session.highlighterColorHex = $0 }),
                    supportsOpacity: false
                )
                recentCustomColorsRow(selectedHex: session.highlighterColorHex) { hex in
                    session.highlighterColorHex = hex
                }
            }

            Section("Tip & Straight Line") {
                Picker("Tip Style", selection: $bindableSession.highlighterTipStyle) {
                    ForEach(HighlightTipStyle.allCases) { tip in
                        Label(tip.displayName, systemImage: tip.iconName).tag(tip)
                    }
                }
                .pickerStyle(.segmented)

                Toggle("Straight Line Mode", isOn: $bindableSession.highlighterStraightLineMode)

                Text("Highlights render cleanly behind pen ink with uniform color. Hold at the end of a freehand stroke to snap straight, with ±8° horizontal/vertical alignment.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Size & Opacity") {
                HStack(spacing: 12) {
                    ForEach([10.0, 16.0, 24.0, 34.0], id: \.self) { preset in
                        Button {
                            session.highlighterWidth = preset
                        } label: {
                            Text("\(Int(preset))")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    abs(session.highlighterWidth - preset) < 2.0 ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                VStack(alignment: .leading) {
                    HStack {
                        Text("Width")
                        Spacer()
                        Text("\(Int(session.highlighterWidth)) pt").foregroundStyle(.secondary)
                    }
                    Slider(value: $bindableSession.highlighterWidth, in: 6...48, step: 1)
                }

                VStack(alignment: .leading) {
                    HStack {
                        Text("Opacity")
                        Spacer()
                        Text("\(Int(session.highlighterOpacity * 100))%").foregroundStyle(.secondary)
                    }
                    Slider(value: $bindableSession.highlighterOpacity, in: 0.20...0.65, step: 0.05)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(StudioTheme.canvas)
        .frame(width: 330, height: 470)
    }

    private var eraserPopover: some View {
        @Bindable var bindableSession = session
        @Bindable var bindableSettings = settings
        return Form {
            Section("Eraser Mode") {
                Picker("Mode", selection: $bindableSession.eraserStyle) {
                    ForEach(EraserStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("Eraser Size") {
                HStack(spacing: 12) {
                    ForEach([8.0, 16.0, 28.0, 44.0], id: \.self) { preset in
                        Button {
                            session.eraserWidth = preset
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(abs(session.eraserWidth - preset) < 4.0 ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12))
                                    .frame(width: 34, height: 34)
                                Circle()
                                    .fill(abs(session.eraserWidth - preset) < 4.0 ? Color.accentColor : Color.primary)
                                    .frame(width: max(5, min(20, preset * 0.42)), height: max(5, min(20, preset * 0.42)))
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)

                VStack(alignment: .leading) {
                    HStack {
                        Text("Width")
                        Spacer()
                        Text("\(Int(session.eraserWidth)) pt").foregroundStyle(.secondary)
                    }
                    Slider(value: $bindableSession.eraserWidth, in: 6...64, step: 1)
                }
            }

            Section("Erase Target") {
                Picker("Target", selection: $bindableSession.eraserTarget) {
                    ForEach(EraserTarget.allCases) { target in
                        Text(target.displayName).tag(target)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("Behavior") {
                Toggle("Auto-Return to Previous Tool", isOn: $bindableSettings.autoDeselectEraser)
                Text("When enabled, finishing an erase stroke switches right back to your previous Pen, Highlighter, or Lasso.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(StudioTheme.canvas)
        .frame(width: 320, height: 430)
    }

    private var lassoPopover: some View {
        @Bindable var bindableSession = session
        return Form {
            Section("Selection Shape") {
                Picker("Mode", selection: $bindableSession.lassoMode) {
                    ForEach(LassoMode.allCases) { mode in
                        Label(mode.displayName, systemImage: mode.iconName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("Selection Targets") {
                Toggle("Include Ink Strokes", isOn: $bindableSession.lassoIncludeInk)
                Toggle("Include Highlights", isOn: $bindableSession.lassoIncludeHighlights)
                Text("Select any region to copy a screenshot to the clipboard, or select ink and highlights to move, resize, recolor, duplicate, or delete.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(StudioTheme.canvas)
        .frame(width: 310, height: 270)
    }

    private var laserPopover: some View {
        @Bindable var bindableSession = session

        return Form {
            Section("Laser Color") {
                HStack(spacing: 14) {
                    ForEach(laserColors, id: \.self) { hex in
                        colorDot(hex: hex, isSelected: session.laserColorHex == hex) {
                            session.laserColorHex = hex
                        }
                    }
                }
                .padding(.vertical, 4)
                ColorPicker(
                    "Custom Color",
                    selection: customColorBinding(get: { session.laserColorHex }, set: { session.laserColorHex = $0 }),
                    supportsOpacity: false
                )
                recentCustomColorsRow(selectedHex: session.laserColorHex) { hex in
                    session.laserColorHex = hex
                }
            }

            Section("Monoline Stroke & Vanish Time") {
                VStack(alignment: .leading) {
                    HStack {
                        Text("Stroke Width")
                        Spacer()
                        Text(String(format: "%.1f pt", session.laserSize)).foregroundStyle(.secondary)
                    }
                    Slider(value: $bindableSession.laserSize, in: 1...20, step: 0.5)
                }

                HStack(spacing: 8) {
                    ForEach([1.0, 2.0, 3.0, 5.0, 10.0], id: \.self) { preset in
                        Button {
                            session.laserTrailDuration = preset
                        } label: {
                            Text("\(Int(preset))s")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(
                                    abs(session.laserTrailDuration - preset) < 0.15 ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                VStack(alignment: .leading) {
                    HStack {
                        Text("Vanish After Lift")
                        Spacer()
                        Text(formatLaserDuration(session.laserTrailDuration)).foregroundStyle(.secondary)
                    }
                    Slider(
                        value: $bindableSession.laserTrailDuration,
                        in: AppSettings.laserVanishDurationRange,
                        step: 0.5
                    )
                }

                Text("Draws like a monoline pen and stays visible while Apple Pencil touches the screen. Vanishes after Apple Pencil is lifted for the chosen duration.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(StudioTheme.canvas)
        .frame(width: 320, height: 430)
    }

    private func formatLaserDuration(_ seconds: Double) -> String {
        let clamped = AppSettings.clampedLaserVanishDuration(seconds)
        if abs(clamped.rounded() - clamped) < 0.05 {
            return "\(Int(clamped.rounded()))s"
        }
        return String(format: "%.1fs", clamped)
    }

    private var stickyNotePopover: some View {
        @Bindable var bindableSession = session
        return Form {
            Section("Sticky Note Color") {
                HStack(spacing: 12) {
                    ForEach(StickyNoteOverlay.palette, id: \.self) { hex in
                        colorDot(hex: hex, isSelected: session.stickyNoteColorHex.uppercased() == hex.uppercased()) {
                            session.stickyNoteColorHex = hex
                        }
                    }
                }
                .padding(.vertical, 4)
                ColorPicker(
                    "Custom Color",
                    selection: customColorBinding(get: { session.stickyNoteColorHex }, set: { session.stickyNoteColorHex = $0 }),
                    supportsOpacity: false
                )
                recentCustomColorsRow(selectedHex: session.stickyNoteColorHex) { hex in
                    session.stickyNoteColorHex = hex
                }
            }

            Section("Collapsed Icon Size") {
                HStack(spacing: 10) {
                    ForEach([("S", 20.0), ("M", 28.0), ("L", 40.0), ("XL", 56.0)], id: \.0) { preset in
                        Button {
                            session.stickyNoteIconSize = preset.1
                        } label: {
                            Text(preset.0)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    abs(session.stickyNoteIconSize - preset.1) < 2.0 ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                VStack(alignment: .leading) {
                    HStack {
                        Text("Icon Size")
                        Spacer()
                        Text("\(Int(session.stickyNoteIconSize.rounded())) pt").foregroundStyle(.secondary)
                    }
                    Slider(value: $bindableSession.stickyNoteIconSize, in: StickyNoteOverlay.collapsedIconSizeRange, step: 2)
                }
            }

            Section("Style & Actions") {
                Toggle("Ruled Lines", isOn: $bindableSession.stickyNoteLined)
                if let onInsertStickyNote {
                    Button {
                        showStickyNotePopover = false
                        onInsertStickyNote()
                    } label: {
                        Label("Add Sticky Note to Page", systemImage: "plus.circle.fill")
                    }
                }
                if let onPasteStickyNote {
                    Button {
                        showStickyNotePopover = false
                        onPasteStickyNote()
                    } label: {
                        Label("Paste Clipboard as Sticky Note", systemImage: "doc.on.clipboard")
                    }
                }
                Text("Write with Apple Pencil, type text, paste screenshots, or attach photos/files inside any sticky note. Collapse to a resizable icon and drag freely.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(StudioTheme.canvas)
        .frame(width: 320, height: 470)
    }

    private var tapePopover: some View {
        @Bindable var bindableSession = session
        return Form {
            Section("Study Tape Color") {
                HStack(spacing: 12) {
                    ForEach(tapeColors, id: \.self) { hex in
                        colorDot(hex: hex, isSelected: session.tapeColorHex == hex) {
                            session.tapeColorHex = hex
                        }
                    }
                }
                .padding(.vertical, 4)
                ColorPicker(
                    "Custom Color",
                    selection: customColorBinding(get: { session.tapeColorHex }, set: { session.tapeColorHex = $0 }),
                    supportsOpacity: false
                )
                recentCustomColorsRow(selectedHex: session.tapeColorHex) { hex in
                    session.tapeColorHex = hex
                }
            }

            Section("Pattern") {
                Picker("Pattern", selection: $bindableSession.tapePattern) {
                    ForEach(TapePattern.allCases) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
        .scrollContentBackground(.hidden)
        .background(StudioTheme.canvas)
        .frame(width: 300, height: 290)
    }

    private var toolbarSizePopover: some View {
        @Bindable var bindableSettings = settings
        return Form {
            Section("Toolbar Size") {
                HStack {
                    Text("Size")
                    Spacer()
                    Text("\(Int((settings.toolbarScale * 100).rounded()))%")
                        .foregroundStyle(.secondary)
                }
                Slider(value: $bindableSettings.toolbarScale, in: AppSettings.toolbarScaleRange, step: 0.05)
                Button("Reset to Default") {
                    settings.toolbarScale = AppSettings.defaultToolbarScale
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(StudioTheme.canvas)
        .frame(width: 300, height: 220)
    }

    // MARK: - Small UI Atoms

    private func customColorBinding(
        get: @escaping () -> String,
        set: @escaping (String) -> Void
    ) -> Binding<Color> {
        Binding<Color>(
            get: { Color(hex: get()) },
            set: { newColor in
                let hex = UIColor(newColor).hexString
                set(hex)
                session.recordCustomColor(hex)
            }
        )
    }

    private func inlineColorPickerButton(
        get: @escaping () -> String,
        set: @escaping (String) -> Void
    ) -> some View {
        ColorPicker(
            "",
            selection: customColorBinding(get: get, set: set),
            supportsOpacity: false
        )
        .labelsHidden()
        .scaleEffect(0.84 * s)
        .frame(width: 24 * s, height: 24 * s)
        .accessibilityLabel("Custom Color Picker")
    }

    @ViewBuilder
    private func recentCustomColorsRow(
        selectedHex: String,
        onSelect: @escaping (String) -> Void
    ) -> some View {
        if !session.customColors.isEmpty {
            HStack(spacing: 10) {
                Text("Recent")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(session.customColors, id: \.self) { hex in
                    colorDot(hex: hex, isSelected: selectedHex.uppercased() == hex.uppercased()) {
                        onSelect(hex)
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var activeToolIconName: String {
        switch session.toolMode {
        case .draw:
            switch session.activeCanvasTool {
            case .pen: return session.penStyle.iconName
            case .highlighter: return "highlighter"
            case .eraser: return session.eraserStyle == .vector ? "eraser.fill" : "eraser.line.dashed"
            case .lasso: return session.lassoMode.iconName
            case .laser: return "laser.burst"
            }
        case .text: return "textbox"
        case .stickyNote: return "note.text"
        case .tape: return "rectangle.fill"
        case .formAndSelect: return "hand.point.up.left"
        }
    }

    private var activeToolIndicatorColor: Color? {
        switch session.toolMode {
        case .draw:
            switch session.activeCanvasTool {
            case .pen: return Color(hex: session.penColorHex)
            case .highlighter: return Color(hex: session.highlighterColorHex)
            case .laser: return Color(hex: session.laserColorHex)
            case .eraser, .lasso: return nil
            }
        case .stickyNote: return Color(hex: session.stickyNoteColorHex)
        case .tape: return Color(hex: session.tapeColorHex)
        case .text, .formAndSelect: return nil
        }
    }

    private func compactIconButton(
        systemName: String,
        label: String,
        isSelected: Bool,
        size: CGSize = CGSize(width: 30, height: 30),
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14.5 * s, weight: .semibold))
                .frame(width: size.width * s, height: size.height * s)
                .background(isSelected ? StudioTheme.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: 8 * s))
                .overlay(
                    RoundedRectangle(cornerRadius: 8 * s)
                        .stroke(isSelected ? StudioTheme.accentBorder : Color.clear, lineWidth: 1)
                )
                .foregroundStyle(isSelected ? StudioTheme.accent : StudioTheme.textPrimary)
                .contentShape(RoundedRectangle(cornerRadius: 8 * s))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func compactPillButton(
        title: String,
        systemImage: String,
        isSelected: Bool,
        accentColor: Color = StudioTheme.accent,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4 * s) {
                Image(systemName: systemImage)
                    .font(.system(size: 11 * s, weight: .semibold))
                Text(title)
                    .font(.system(size: 11 * s, weight: .semibold))
            }
            .padding(.horizontal, 8 * s)
            .padding(.vertical, 4 * s)
            .background(isSelected ? accentColor.opacity(0.18) : StudioTheme.surfaceWell, in: Capsule())
            .overlay(
                Capsule().stroke(isSelected ? accentColor.opacity(0.55) : Color.clear, lineWidth: 1)
            )
            .foregroundStyle(isSelected ? accentColor : StudioTheme.textPrimary)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func compactChip(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11 * s, weight: .semibold))
                .padding(.horizontal, 7 * s)
                .padding(.vertical, 4 * s)
                .background(isSelected ? StudioTheme.accentSoft : StudioTheme.surfaceWell, in: Capsule())
                .overlay(
                    Capsule().stroke(isSelected ? StudioTheme.accentBorder : Color.clear, lineWidth: 1)
                )
                .foregroundStyle(isSelected ? StudioTheme.accent : StudioTheme.textPrimary)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func colorDot(hex: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle()
                .fill(Color(hex: hex))
                .frame(width: 19 * s, height: 19 * s)
                .overlay(Circle().stroke(StudioTheme.border, lineWidth: 0.8))
                .overlay {
                    if isSelected {
                        Circle()
                            .stroke(StudioTheme.accent, lineWidth: 2.0)
                            .padding(-2.5 * s)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

    private func sizeDot(diameter: CGFloat, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(isSelected ? StudioTheme.accentSoft : Color.clear)
                    .frame(width: 22 * s, height: 22 * s)
                Circle()
                    .fill(isSelected ? StudioTheme.accent : StudioTheme.textPrimary)
                    .frame(width: diameter * s, height: diameter * s)
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}
