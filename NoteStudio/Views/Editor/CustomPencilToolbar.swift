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
    let onSnapFeedback: (Bool) -> Void

    @State private var isCollapsed = false
    @State private var showPenPopover = false
    @State private var showHighlighterPopover = false
    @State private var showEraserPopover = false
    @State private var showLassoPopover = false
    @State private var showLaserPopover = false
    @State private var showTapePopover = false

    private let penColors = ["#111827", "#2563EB", "#DC2626", "#16A34A", "#9333EA", "#EA580C", "#0D9488", "#FFFFFF"]
    private let highlighterColors = ["#FFE600", "#5EEB87", "#5AC8FA", "#FF7EB6", "#FFAD42", "#C084FC"]
    private let laserColors = ["#FF2D55", "#0EA5E9", "#22C55E", "#FACC15", "#A855F7"]
    private let tapeColors = ["#F59E0B", "#3B82F6", "#10B981", "#EC4899", "#8B5CF6"]

    private let penWidths: [CGFloat] = [2.0, 4.0, 8.0]
    private let highlighterWidths: [CGFloat] = [12.0, 20.0, 32.0]

    private var popoverArrowEdge: Edge {
        switch dockPosition {
        case .top: return .top
        case .bottom: return .bottom
        case .left: return .leading
        case .right: return .trailing
        case .floating: return .top
        }
    }

    var body: some View {
        if isCollapsed {
            collapsedPill
        } else {
            expandedBar
        }
    }

    private var collapsedPill: some View {
        HStack(spacing: 8) {
            dragGripHandle
            Button {
                withAnimation(.spring(duration: 0.25)) {
                    isCollapsed = false
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: activeToolIconName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                    if let color = activeToolIndicatorColor {
                        Circle()
                            .fill(color)
                            .frame(width: 9, height: 9)
                            .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 0.6))
                    }
                    Text("Tools")
                        .font(.caption.weight(.semibold))
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(isDragging ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.14), lineWidth: isDragging ? 1.5 : 1))
        .shadow(color: .black.opacity(isDragging ? 0.18 : 0.10), radius: isDragging ? 12 : 6, x: 0, y: 3)
        .scaleEffect(isDragging ? 1.03 : 1.0)
    }

    private var expandedBar: some View {
        Group {
            if isVertical {
                ViewThatFits(in: .vertical) {
                    toolbarStack
                    ScrollView(.vertical, showsIndicators: false) {
                        toolbarStack
                    }
                }
                .frame(maxHeight: maxAvailableSize.height)
            } else {
                ViewThatFits(in: .horizontal) {
                    toolbarStack
                    ScrollView(.horizontal, showsIndicators: false) {
                        toolbarStack
                    }
                }
                .frame(maxWidth: maxAvailableSize.width)
            }
        }
        .padding(.horizontal, isVertical ? 7 : 12)
        .padding(.vertical, isVertical ? 12 : 7)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(isDragging ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.12), lineWidth: isDragging ? 1.6 : 1)
        )
        .shadow(color: .black.opacity(isDragging ? 0.20 : 0.12), radius: isDragging ? 14 : 8, x: 0, y: 4)
        .scaleEffect(isDragging ? 1.02 : 1.0)
    }

    @ViewBuilder
    private var toolbarStack: some View {
        adaptiveStack(spacing: 8) {
            dragGripHandle
            barDivider
            undoRedoGroup
            barDivider
            drawingToolsGroup
            barDivider
            overlayToolsGroup
            barDivider
            quickFavoritesGroup
            barDivider
            utilitiesGroup
        }
    }

    private var dragGripHandle: some View {
        Image(systemName: isVertical ? "circle.grid.3x2.fill" : "circle.grid.2x3.fill")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(width: isVertical ? 34 : 22, height: isVertical ? 22 : 34)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .named("floatingWorkspace"))
                    .onChanged { value in
                        onDragChanged?(value.translation)
                    }
                    .onEnded { value in
                        onDragEnded?(value.translation)
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation(.spring(duration: 0.25)) {
                    isCollapsed.toggle()
                }
            }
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

    @ViewBuilder
    private var barDivider: some View {
        if isVertical {
            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 22, height: 1)
        } else {
            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 1, height: 22)
        }
    }

    @ViewBuilder
    private func adaptiveStack<Content: View>(
        spacing: CGFloat,
        @ViewBuilder content: () -> Content
    ) -> some View {
        if isVertical {
            VStack(spacing: spacing, content: content)
        } else {
            HStack(spacing: spacing, content: content)
        }
    }

    @ViewBuilder
    private var undoRedoGroup: some View {
        adaptiveStack(spacing: 4) {
            toolbarIconButton(systemName: "arrow.uturn.backward", label: "Undo", isSelected: false) {
                session.undo()
            }
            toolbarIconButton(systemName: "arrow.uturn.forward", label: "Redo", isSelected: false) {
                session.redo()
            }
        }
    }

    @ViewBuilder
    private var drawingToolsGroup: some View {
        let isDraw = (session.toolMode == .draw)
        adaptiveStack(spacing: 4) {
            // Pen
            Button {
                if isDraw && session.activeCanvasTool == .pen {
                    showPenPopover = true
                } else {
                    session.selectCanvasTool(.pen)
                }
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: session.penStyle.iconName)
                        .font(.system(size: 16, weight: .semibold))
                    Capsule()
                        .fill(Color(hex: session.penColorHex))
                        .frame(width: 14, height: 4)
                        .overlay(Capsule().stroke(Color.primary.opacity(0.25), lineWidth: 0.5))
                }
                .frame(width: 36, height: 34)
                .background(isDraw && session.activeCanvasTool == .pen ? Color.accentColor.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                .foregroundStyle(isDraw && session.activeCanvasTool == .pen ? Color.accentColor : .primary)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showPenPopover, arrowEdge: popoverArrowEdge) {
                penPopover
            }

            // Highlighter (Notability-style)
            Button {
                if isDraw && session.activeCanvasTool == .highlighter {
                    showHighlighterPopover = true
                } else {
                    session.selectCanvasTool(.highlighter)
                }
            } label: {
                ZStack(alignment: .topTrailing) {
                    VStack(spacing: 2) {
                        Image(systemName: "highlighter")
                            .font(.system(size: 16, weight: .semibold))
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color(hex: session.highlighterColorHex).opacity(0.92))
                            .frame(width: 15, height: 4)
                            .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.primary.opacity(0.18), lineWidth: 0.5))
                    }
                    .frame(width: 36, height: 34)

                    if session.highlighterStraightLineMode {
                        Image(systemName: "line.diagonal")
                            .font(.system(size: 8, weight: .bold))
                            .padding(2)
                            .background(Color.accentColor, in: Circle())
                            .foregroundStyle(.white)
                            .offset(x: 1, y: -1)
                    }
                }
                .background(isDraw && session.activeCanvasTool == .highlighter ? Color.accentColor.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                .foregroundStyle(isDraw && session.activeCanvasTool == .highlighter ? Color.accentColor : .primary)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showHighlighterPopover, arrowEdge: popoverArrowEdge) {
                highlighterPopover
            }

            // Eraser (with auto-return badge)
            Button {
                if isDraw && session.activeCanvasTool == .eraser {
                    showEraserPopover = true
                } else {
                    session.selectCanvasTool(.eraser)
                }
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: session.eraserStyle == .vector ? "eraser.fill" : "eraser.line.dashed")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 36, height: 34)
                    if settings.autoDeselectEraser {
                        Image(systemName: "arrow.uturn.left")
                            .font(.system(size: 8, weight: .bold))
                            .padding(2)
                            .background(Color.accentColor, in: Circle())
                            .foregroundStyle(.white)
                            .offset(x: 1, y: -1)
                    }
                }
                .background(isDraw && session.activeCanvasTool == .eraser ? Color.accentColor.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                .foregroundStyle(isDraw && session.activeCanvasTool == .eraser ? Color.accentColor : .primary)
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
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 36, height: 34)
                    .background(isDraw && session.activeCanvasTool == .lasso ? Color.accentColor.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                    .foregroundStyle(isDraw && session.activeCanvasTool == .lasso ? Color.accentColor : .primary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Lasso (\(session.lassoMode.displayName))")
            .popover(isPresented: $showLassoPopover, arrowEdge: popoverArrowEdge) {
                lassoPopover
            }

            // Laser Pointer (Dot & Trail)
            Button {
                if isDraw && session.activeCanvasTool == .laser {
                    showLaserPopover = true
                } else {
                    session.selectCanvasTool(.laser)
                }
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "laser.burst")
                        .font(.system(size: 16, weight: .semibold))
                    Circle()
                        .fill(Color(hex: session.laserColorHex))
                        .frame(width: 6, height: 6)
                }
                .frame(width: 36, height: 34)
                .background(isDraw && session.activeCanvasTool == .laser ? Color(hex: session.laserColorHex).opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                .foregroundStyle(isDraw && session.activeCanvasTool == .laser ? Color(hex: session.laserColorHex) : .primary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Laser Pointer")
            .popover(isPresented: $showLaserPopover, arrowEdge: popoverArrowEdge) {
                laserPopover
            }
        }
    }

    @ViewBuilder
    private var overlayToolsGroup: some View {
        adaptiveStack(spacing: 4) {
            toolbarIconButton(
                systemName: "textbox",
                label: "Text",
                isSelected: session.toolMode == .text
            ) {
                session.selectMode(.text)
            }

            Button {
                if session.toolMode == .tape {
                    showTapePopover = true
                } else {
                    session.selectMode(.tape)
                }
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "rectangle.fill")
                        .font(.system(size: 15, weight: .semibold))
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color(hex: session.tapeColorHex))
                        .frame(width: 14, height: 3)
                }
                .frame(width: 36, height: 34)
                .background(session.toolMode == .tape ? Color.accentColor.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                .foregroundStyle(session.toolMode == .tape ? Color.accentColor : .primary)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showTapePopover, arrowEdge: popoverArrowEdge) {
                tapePopover
            }

            toolbarIconButton(
                systemName: "hand.point.up.left",
                label: "Form / Hand",
                isSelected: session.toolMode == .formAndSelect
            ) {
                session.selectMode(.formAndSelect)
            }
        }
    }

    @ViewBuilder
    private var quickFavoritesGroup: some View {
        if session.toolMode == .tape {
            adaptiveStack(spacing: 7) {
                ForEach(tapeColors, id: \.self) { hex in
                    colorDot(hex: hex, isSelected: session.tapeColorHex == hex) {
                        session.tapeColorHex = hex
                    }
                }
            }
        } else if session.activeCanvasTool == .highlighter {
            adaptiveStack(spacing: 7) {
                ForEach(highlighterColors.prefix(5), id: \.self) { hex in
                    colorDot(hex: hex, isSelected: session.highlighterColorHex == hex) {
                        session.highlighterColorHex = hex
                    }
                }
                barDivider
                ForEach(highlighterWidths, id: \.self) { w in
                    sizeDot(diameter: max(6, w * 0.42), isSelected: abs(session.highlighterWidth - w) < 2.5) {
                        session.highlighterWidth = w
                    }
                }
                toolbarIconButton(
                    systemName: "line.diagonal",
                    label: "Straight Line Highlighter",
                    isSelected: session.highlighterStraightLineMode
                ) {
                    session.highlighterStraightLineMode.toggle()
                }
            }
        } else if session.activeCanvasTool == .laser {
            adaptiveStack(spacing: 7) {
                ForEach(laserColors, id: \.self) { hex in
                    colorDot(hex: hex, isSelected: session.laserColorHex == hex) {
                        session.laserColorHex = hex
                    }
                }
                barDivider
                ForEach(LaserPointerStyle.allCases) { style in
                    toolbarIconButton(
                        systemName: style.iconName,
                        label: style.displayName,
                        isSelected: session.laserStyle == style
                    ) {
                        session.laserStyle = style
                    }
                }
            }
        } else if session.activeCanvasTool == .lasso {
            adaptiveStack(spacing: 4) {
                ForEach(LassoMode.allCases) { mode in
                    toolbarIconButton(
                        systemName: mode.iconName,
                        label: mode.displayName,
                        isSelected: session.lassoMode == mode
                    ) {
                        session.lassoMode = mode
                    }
                }
            }
        } else {
            adaptiveStack(spacing: 7) {
                ForEach(penColors.prefix(5), id: \.self) { hex in
                    colorDot(hex: hex, isSelected: session.penColorHex == hex) {
                        session.penColorHex = hex
                        if session.toolMode != .draw || session.activeCanvasTool != .pen {
                            session.selectCanvasTool(.pen)
                        }
                    }
                }
                barDivider
                ForEach(penWidths, id: \.self) { w in
                    sizeDot(diameter: max(5, w * 1.7), isSelected: abs(session.penWidth - w) < 0.8) {
                        session.penWidth = w
                        if session.toolMode != .draw || session.activeCanvasTool != .pen {
                            session.selectCanvasTool(.pen)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var utilitiesGroup: some View {
        adaptiveStack(spacing: 4) {
            toolbarIconButton(
                systemName: "ruler",
                label: "Ruler",
                isSelected: session.isRulerActive
            ) {
                session.isRulerActive.toggle()
            }

            toolbarIconButton(
                systemName: "square.on.circle",
                label: "Snap Shape",
                isSelected: false
            ) {
                onSnapFeedback(session.snapLastStroke())
            }

            toolbarIconButton(
                systemName: "chevron.up.chevron.down",
                label: "Collapse",
                isSelected: false
            ) {
                withAnimation(.spring(duration: 0.25)) {
                    isCollapsed = true
                }
            }
        }
    }

    // MARK: - Popovers

    private var penPopover: some View {
        @Bindable var bindableSession = session
        @Bindable var bindableSettings = settings
        return Form {
            Section("Pen Style") {
                Picker("Style", selection: $bindableSession.penStyle) {
                    ForEach(CustomPenStyle.allCases) { style in
                        Label(style.displayName, systemImage: style.iconName).tag(style)
                    }
                }
                .pickerStyle(.segmented)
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

                VStack(alignment: .leading) {
                    HStack {
                        Text("Stroke Width")
                        Spacer()
                        Text(String(format: "%.1f pt", session.penWidth)).foregroundStyle(.secondary)
                    }
                    Slider(value: $bindableSession.penWidth, in: 1...20, step: 0.5)
                }
            }

            Section("Smart Ink") {
                Picker("Line Style", selection: $bindableSettings.inkLineStyle) {
                    ForEach(InkLineStyle.allCases) { style in
                        Label(style.displayName, systemImage: style.iconName).tag(style)
                    }
                }
                Toggle("Auto-Shape on Hold", isOn: $bindableSettings.autoShapeEnabled)
                Toggle("Apple Pencil Only", isOn: $bindableSettings.pencilOnlyDrawing)
                    .onChange(of: settings.pencilOnlyDrawing) { _, newValue in
                        session.updateDrawingPolicy(pencilOnly: newValue)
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
        }
        .frame(width: 330, height: 470)
    }

    private var highlighterPopover: some View {
        @Bindable var bindableSession = session
        let customColorBinding = Binding<Color>(
            get: { Color(hex: session.highlighterColorHex) },
            set: { newColor in
                let ui = UIColor(newColor)
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                ui.getRed(&r, green: &g, blue: &b, alpha: &a)
                session.highlighterColorHex = String(
                    format: "#%02X%02X%02X",
                    Int(round(r * 255)),
                    Int(round(g * 255)),
                    Int(round(b * 255))
                )
            }
        )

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
                ColorPicker("Custom Color", selection: customColorBinding, supportsOpacity: false)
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
        .frame(width: 320, height: 320)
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

            if session.lassoMode == .box {
                Section("Box Selection Targets") {
                    Toggle("Include Ink Strokes", isOn: $bindableSession.lassoIncludeInk)
                    Toggle("Include Highlights", isOn: $bindableSession.lassoIncludeHighlights)
                    Text("Drag a rectangle around ink or highlights to move, resize, recolor, duplicate, or delete.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    Text("Draw a freeform loop around ink strokes to move, copy, or delete them.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 310, height: 260)
    }

    private var laserPopover: some View {
        @Bindable var bindableSession = session
        return Form {
            Section("Laser Style") {
                Picker("Style", selection: $bindableSession.laserStyle) {
                    ForEach(LaserPointerStyle.allCases) { style in
                        Label(style.displayName, systemImage: style.iconName).tag(style)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("Laser Color") {
                HStack(spacing: 14) {
                    ForEach(laserColors, id: \.self) { hex in
                        colorDot(hex: hex, isSelected: session.laserColorHex == hex) {
                            session.laserColorHex = hex
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Fade Timing") {
                VStack(alignment: .leading) {
                    HStack {
                        Text("Trail Duration")
                        Spacer()
                        Text(String(format: "%.1f s", session.laserTrailDuration)).foregroundStyle(.secondary)
                    }
                    Slider(value: $bindableSession.laserTrailDuration, in: 0.6...2.5, step: 0.1)
                }
            }
        }
        .frame(width: 310, height: 300)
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
        .frame(width: 300, height: 220)
    }

    // MARK: - Small UI Atoms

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
        case .tape: return Color(hex: session.tapeColorHex)
        case .text, .formAndSelect: return nil
        }
    }

    private func toolbarIconButton(
        systemName: String,
        label: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 34, height: 34)
                .background(isSelected ? Color.accentColor.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                .foregroundStyle(isSelected ? Color.accentColor : .primary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func colorDot(hex: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle()
                .fill(Color(hex: hex))
                .frame(width: 22, height: 22)
                .overlay(Circle().stroke(Color.primary.opacity(0.2), lineWidth: 0.8))
                .overlay {
                    if isSelected {
                        Circle()
                            .stroke(Color.accentColor, lineWidth: 2.2)
                            .padding(-3)
                    }
                }
        }
        .buttonStyle(.plain)
    }

    private func sizeDot(diameter: CGFloat, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.clear)
                    .frame(width: 24, height: 24)
                Circle()
                    .fill(isSelected ? Color.accentColor : Color.primary)
                    .frame(width: diameter, height: diameter)
            }
        }
        .buttonStyle(.plain)
    }
}
