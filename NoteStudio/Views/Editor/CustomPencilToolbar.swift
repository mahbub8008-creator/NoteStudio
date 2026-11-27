import PencilKit
import SwiftUI
import UIKit

struct CustomPencilToolbar: View {
    let session: EditorSessionController
    @Environment(AppSettings.self) private var settings

    let onSnapFeedback: (Bool) -> Void

    @State private var isCollapsed = false
    @State private var showPenPopover = false
    @State private var showHighlighterPopover = false
    @State private var showEraserPopover = false
    @State private var showTapePopover = false

    private let penColors = ["#111827", "#2563EB", "#DC2626", "#16A34A", "#9333EA", "#EA580C", "#0D9488", "#FFFFFF"]
    private let highlighterColors = ["#FACC15", "#4ADE80", "#60A5FA", "#F472B6", "#FB923C"]
    private let tapeColors = ["#F59E0B", "#3B82F6", "#10B981", "#EC4899", "#8B5CF6"]

    private let penWidths: [CGFloat] = [2.0, 4.0, 8.0]
    private let highlighterWidths: [CGFloat] = [12.0, 20.0, 30.0]

    var body: some View {
        if isCollapsed {
            collapsedPill
        } else {
            expandedBar
        }
    }

    private var collapsedPill: some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(.spring(duration: 0.25)) {
                    isCollapsed = false
                }
            } label: {
                Label("Tools", systemImage: "pencil.and.outline")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(Color.primary.opacity(0.12), lineWidth: 1))
            }
            .buttonStyle(.plain)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private var expandedBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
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
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.primary.opacity(0.10), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.08), radius: 6, x: 0, y: 2)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var barDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.12))
            .frame(width: 1, height: 22)
    }

    @ViewBuilder
    private var undoRedoGroup: some View {
        HStack(spacing: 4) {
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
        HStack(spacing: 4) {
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
                    Circle()
                        .fill(Color(hex: session.penColorHex))
                        .frame(width: 12, height: 4)
                        .overlay(Capsule().stroke(Color.primary.opacity(0.25), lineWidth: 0.5))
                }
                .frame(width: 38, height: 34)
                .background(isDraw && session.activeCanvasTool == .pen ? Color.accentColor.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                .foregroundStyle(isDraw && session.activeCanvasTool == .pen ? Color.accentColor : .primary)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showPenPopover) {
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
                VStack(spacing: 2) {
                    Image(systemName: "highlighter")
                        .font(.system(size: 16, weight: .semibold))
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color(hex: session.highlighterColorHex).opacity(0.85))
                        .frame(width: 14, height: 4)
                }
                .frame(width: 38, height: 34)
                .background(isDraw && session.activeCanvasTool == .highlighter ? Color.accentColor.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                .foregroundStyle(isDraw && session.activeCanvasTool == .highlighter ? Color.accentColor : .primary)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showHighlighterPopover) {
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
                        .frame(width: 38, height: 34)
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
            .popover(isPresented: $showEraserPopover) {
                eraserPopover
            }

            // Lasso
            toolbarIconButton(
                systemName: "lasso",
                label: "Lasso",
                isSelected: isDraw && session.activeCanvasTool == .lasso
            ) {
                session.selectCanvasTool(.lasso)
            }
        }
    }

    @ViewBuilder
    private var overlayToolsGroup: some View {
        HStack(spacing: 4) {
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
            .popover(isPresented: $showTapePopover) {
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
            HStack(spacing: 7) {
                ForEach(tapeColors, id: \.self) { hex in
                    colorDot(hex: hex, isSelected: session.tapeColorHex == hex) {
                        session.tapeColorHex = hex
                    }
                }
            }
        } else if session.activeCanvasTool == .highlighter {
            HStack(spacing: 7) {
                ForEach(highlighterColors, id: \.self) { hex in
                    colorDot(hex: hex, isSelected: session.highlighterColorHex == hex) {
                        session.highlighterColorHex = hex
                    }
                }
                barDivider
                ForEach(highlighterWidths, id: \.self) { w in
                    sizeDot(diameter: max(6, w * 0.45), isSelected: abs(session.highlighterWidth - w) < 2) {
                        session.highlighterWidth = w
                    }
                }
            }
        } else {
            HStack(spacing: 7) {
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
        HStack(spacing: 4) {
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
        return Form {
            Section("Highlighter Color") {
                HStack(spacing: 14) {
                    ForEach(highlighterColors, id: \.self) { hex in
                        colorDot(hex: hex, isSelected: session.highlighterColorHex == hex) {
                            session.highlighterColorHex = hex
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Size & Opacity") {
                VStack(alignment: .leading) {
                    HStack {
                        Text("Width")
                        Spacer()
                        Text("\(Int(session.highlighterWidth)) pt").foregroundStyle(.secondary)
                    }
                    Slider(value: $bindableSession.highlighterWidth, in: 8...42, step: 1)
                }
                VStack(alignment: .leading) {
                    HStack {
                        Text("Opacity")
                        Spacer()
                        Text("\(Int(session.highlighterOpacity * 100))%").foregroundStyle(.secondary)
                    }
                    Slider(value: $bindableSession.highlighterOpacity, in: 0.15...0.7, step: 0.05)
                }
            }
        }
        .frame(width: 300, height: 280)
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

            Section("Behavior") {
                Toggle("Auto-Return to Previous Tool", isOn: $bindableSettings.autoDeselectEraser)
                Text("When enabled, finishing an erase stroke switches right back to your previous Pen, Highlighter, or Lasso.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 310, height: 240)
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
