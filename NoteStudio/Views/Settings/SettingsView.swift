import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettings.self) private var settings

    @State private var shareBackupItem: ShareURLItem?
    @State private var showRestoreImporter = false
    @State private var statusMessage: String?

    var body: some View {
        @Bindable var bindableSettings = settings

        NavigationStack {
            Form {
                Section("Default Paper") {
                    Picker("Template", selection: $bindableSettings.defaultTemplate) {
                        ForEach(PaperTemplate.allCases) { t in
                            Label(t.displayName, systemImage: t.iconName).tag(t)
                        }
                    }
                    Picker("Page Size", selection: $bindableSettings.defaultPaperSize) {
                        ForEach(PaperSize.allCases) { size in
                            Text(size.displayName).tag(size)
                        }
                    }
                    Picker("Theme", selection: $bindableSettings.defaultTheme) {
                        ForEach(PaperTheme.allCases) { th in
                            Text(th.displayName).tag(th)
                        }
                    }
                    Text("New notebooks use this page size. Existing notes keep their own size.")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.textSecondary)
                }
                .listRowBackground(StudioTheme.surfaceElevated)

                Section("Display") {
                    Toggle("Keep iPad Awake", isOn: $bindableSettings.keepScreenAwake)
                    Toggle("Hide Status Bar (Date & Time)", isOn: $bindableSettings.hideStatusBar)
                    Text("Keep the screen from auto-locking or hide the top iPad date, time, and battery bar while using NoteStudio.")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.textSecondary)
                }
                .listRowBackground(StudioTheme.surfaceElevated)

                Section("Apple Pencil & Ink") {
                    Toggle("Draw with Apple Pencil Only", isOn: $bindableSettings.pencilOnlyDrawing)
                    Picker("Palm Rejection", selection: $bindableSettings.palmRejectionSensitivity) {
                        ForEach(PalmRejectionSensitivity.allCases) { level in
                            Text(level.displayName).tag(level)
                        }
                    }
                    Toggle("Double-Tap Toggles Eraser", isOn: $bindableSettings.doubleTapTogglesEraser)
                    Toggle("Auto-Return to Previous Tool After Erasing", isOn: $bindableSettings.autoDeselectEraser)
                    Toggle("Live Hover Size Ring", isOn: $bindableSettings.showHoverPreview)
                    Toggle("Auto-Shape Recognition (Hold Stroke)", isOn: $bindableSettings.autoShapeEnabled)
                    Toggle("Straight-Line Pen Mode", isOn: $bindableSettings.penStraightLineMode)

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Pen Pressure & Dynamics")
                            Spacer()
                            Text("\(Int((settings.penPressureSensitivity * 100).rounded()))%")
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $bindableSettings.penPressureSensitivity, in: 0...1, step: 0.05)
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Streamline Stabilization")
                            Spacer()
                            Text("\(Int(settings.stabilizationStrength * 100))%")
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $bindableSettings.stabilizationStrength, in: 0...1, step: 0.05)
                    }

                    Picker("Default Line Style", selection: $bindableSettings.inkLineStyle) {
                        ForEach(InkLineStyle.allCases) { style in
                            Label(style.displayName, systemImage: style.iconName).tag(style)
                        }
                    }
                }
                .listRowBackground(StudioTheme.surfaceElevated)

                Section("Toolbar & Tools") {
                    Picker("Default Toolbar Dock", selection: $bindableSettings.toolbarDockPosition) {
                        ForEach(ToolbarDockPosition.allCases) { pos in
                            Label(pos.displayName, systemImage: pos.iconName).tag(pos)
                        }
                    }
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Toolbar Size")
                            Spacer()
                            Text("\(Int((settings.toolbarScale * 100).rounded()))%").foregroundStyle(.secondary)
                        }
                        Slider(value: $bindableSettings.toolbarScale, in: AppSettings.toolbarScaleRange, step: 0.05)
                    }
                    Picker("Highlighter Tip", selection: $bindableSettings.highlighterTipStyle) {
                        ForEach(HighlightTipStyle.allCases) { tip in
                            Label(tip.displayName, systemImage: tip.iconName).tag(tip)
                        }
                    }
                    Toggle("Straight-Line Highlighter Mode", isOn: $bindableSettings.highlighterStraightLineMode)
                    Picker("Default Eraser Target", selection: $bindableSettings.eraserTarget) {
                        ForEach(EraserTarget.allCases) { target in
                            Text(target.displayName).tag(target)
                        }
                    }
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Default Eraser Size")
                            Spacer()
                            Text("\(Int(settings.eraserWidth)) pt").foregroundStyle(.secondary)
                        }
                        Slider(value: $bindableSettings.eraserWidth, in: 6...64, step: 1)
                    }
                    Picker("Default Lasso Mode", selection: $bindableSettings.lassoMode) {
                        ForEach(LassoMode.allCases) { mode in
                            Label(mode.displayName, systemImage: mode.iconName).tag(mode)
                        }
                    }
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Laser Vanish Time")
                            Spacer()
                            Text(String(format: "%.1f s", settings.laserTrailDuration))
                                .foregroundStyle(.secondary)
                        }
                        Slider(
                            value: $bindableSettings.laserTrailDuration,
                            in: AppSettings.laserVanishDurationRange,
                            step: 0.5
                        )
                    }
                }
                .listRowBackground(StudioTheme.surfaceElevated)

                Section("Cloud & Local Backup") {
                    NavigationLink {
                        GoogleDriveBackupView()
                    } label: {
                        HStack {
                            Label("Google Drive Backup", systemImage: "icloud.and.arrow.up")
                            Spacer()
                            if GoogleDriveBackupManager.shared.isSignedIn {
                                if let lastDate = settings.googleDriveLastBackupDate {
                                    Text(lastDate.formatted(date: .abbreviated, time: .omitted))
                                        .font(.caption)
                                        .foregroundStyle(StudioTheme.textSecondary)
                                } else {
                                    Text("Connected")
                                        .font(.caption)
                                        .foregroundStyle(.green)
                                }
                            } else {
                                Text("Off")
                                    .font(.caption)
                                    .foregroundStyle(StudioTheme.textSecondary)
                            }
                        }
                    }

                    Button {
                        exportBackup()
                    } label: {
                        Label("Export Full Library Backup (.zip)", systemImage: "arrow.up.doc")
                    }

                    Button {
                        showRestoreImporter = true
                    } label: {
                        Label("Restore Backup (.zip)", systemImage: "arrow.down.doc")
                    }

                    Text("Backups include all notebooks, PDFs, ink drawings, sticky notes, tape strips, links, folders, and tags.")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.textSecondary)
                }
                .listRowBackground(StudioTheme.surfaceElevated)
            }
            .scrollContentBackground(.hidden)
            .background(StudioTheme.canvas)
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $shareBackupItem) { item in
                ActivityShareSheet(items: [item.url])
            }
            .fileImporter(
                isPresented: $showRestoreImporter,
                allowedContentTypes: [.zip],
                allowsMultipleSelection: false
            ) { result in
                restoreBackup(result)
            }
            .alert("Backup", isPresented: Binding(get: { statusMessage != nil }, set: { if !$0 { statusMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(statusMessage ?? "")
            }
        }
        .statusBarHidden(settings.hideStatusBar)
    }

    private func exportBackup() {
        do {
            let url = try NoteFileStore.shared.exportLibraryBackupZip(context: modelContext)
            shareBackupItem = ShareURLItem(url: url)
        } catch {
            statusMessage = "Export failed: \(error.localizedDescription)"
        }
    }

    private func restoreBackup(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            statusMessage = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let count = try NoteFileStore.shared.restoreLibraryBackupZip(from: url, context: modelContext)
                statusMessage = "Restored \(count) note(s) successfully."
            } catch {
                statusMessage = "Restore failed: \(error.localizedDescription)"
            }
        }
    }
}
