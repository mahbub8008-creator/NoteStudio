import SwiftData
import SwiftUI

struct GoogleDriveBackupView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettings.self) private var settings

    @State private var manager = GoogleDriveBackupManager.shared
    @State private var isRefreshingList = false
    @State private var pendingRestoreItem: GoogleDriveBackupItem?
    @State private var statusAlertMessage: String?

    var body: some View {
        Form {
            accountSection

            if manager.isSignedIn {
                backupControlsSection
                cloudBackupsSection
            }

            oauthConfigurationSection
        }
        .scrollContentBackground(.hidden)
        .background(StudioTheme.canvas)
        .navigationTitle("Google Drive Backup")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if manager.isSignedIn {
                await refreshList()
            }
        }
        .alert(
            "Restore Backup?",
            isPresented: Binding(
                get: { pendingRestoreItem != nil },
                set: { if !$0 { pendingRestoreItem = nil } }
            ),
            presenting: pendingRestoreItem
        ) { item in
            Button("Restore", role: .destructive) {
                pendingRestoreItem = nil
                restore(item)
            }
            Button("Cancel", role: .cancel) {
                pendingRestoreItem = nil
            }
        } message: { item in
            Text("Restore \"\(item.name)\" from Google Drive? Matching notes will be updated and missing notes restored.")
        }
        .alert(
            "Google Drive",
            isPresented: Binding(
                get: { statusAlertMessage != nil },
                set: { if !$0 { statusAlertMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(statusAlertMessage ?? "")
        }
    }

    // MARK: - Sections

    private var accountSection: some View {
        Section("Google Account") {
            if manager.isSignedIn {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Connected to Google Drive")
                            .font(.subheadline.weight(.semibold))
                        if let email = manager.accountEmail, !email.isEmpty {
                            Text(email)
                                .font(.caption)
                                .foregroundStyle(StudioTheme.textSecondary)
                        }
                    }
                    Spacer()
                }

                Button(role: .destructive) {
                    Task { await manager.signOut() }
                } label: {
                    Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                }
                .disabled(manager.isBusy)
            } else {
                Button {
                    signIn()
                } label: {
                    Label("Sign in with Google", systemImage: "person.badge.key.fill")
                }
                .disabled(!manager.hasValidClientID || manager.isBusy)

                if !manager.hasValidClientID {
                    Text("Paste your Google OAuth iOS Client ID below to enable sign-in.")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.textSecondary)
                }
            }

            if let errorMsg = manager.lastErrorMessage, !errorMsg.isEmpty {
                Label(errorMsg, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .listRowBackground(StudioTheme.surfaceElevated)
    }

    private var backupControlsSection: some View {
        @Bindable var bindableSettings = settings
        return Section("Backup") {
            Button {
                runBackupNow()
            } label: {
                HStack {
                    if manager.isBusy {
                        ProgressView()
                            .padding(.trailing, 6)
                        Text(manager.progressMessage ?? "Backing up…")
                    } else {
                        Label("Back Up Now", systemImage: "icloud.and.arrow.up")
                    }
                }
            }
            .disabled(manager.isBusy)

            if let lastDate = settings.googleDriveLastBackupDate {
                HStack {
                    Text("Last Backup")
                    Spacer()
                    Text(lastDate.formatted(date: .abbreviated, time: .shortened))
                        .foregroundStyle(StudioTheme.textSecondary)
                }
            }

            if let summary = manager.lastSummary {
                Text(formatSummary(summary))
                    .font(.caption)
                    .foregroundStyle(StudioTheme.textSecondary)
            }

            Toggle("Include Readable PDFs by Subject", isOn: $bindableSettings.googleDriveIncludePDFs)
            Toggle("Auto-Backup to Google Drive", isOn: $bindableSettings.googleDriveAutoBackupEnabled)

            if settings.googleDriveAutoBackupEnabled {
                Picker("Auto-Backup Frequency", selection: $bindableSettings.googleDriveBackupFrequency) {
                    ForEach(GoogleDriveBackupFrequency.allCases) { freq in
                        Text(freq.displayName).tag(freq)
                    }
                }
            }

            Text("Full restorable .zip snapshots (keeps latest \(GoogleDriveBackupManager.maxSnapshotCount)) are stored in \"\(GoogleDriveBackupManager.rootFolderName)/\(GoogleDriveBackupManager.snapshotsFolderName)\". Optional readable PDFs sync incrementally under \"\(GoogleDriveBackupManager.rootFolderName)/\(GoogleDriveBackupManager.notesFolderName)/<Subject>\".")
                .font(.caption)
                .foregroundStyle(StudioTheme.textSecondary)
        }
        .listRowBackground(StudioTheme.surfaceElevated)
    }

    private var cloudBackupsSection: some View {
        Section {
            if isRefreshingList && manager.backups.isEmpty {
                HStack {
                    ProgressView()
                    Text("Loading Google Drive backups…")
                        .font(.subheadline)
                        .foregroundStyle(StudioTheme.textSecondary)
                }
            } else if manager.backups.isEmpty {
                Text("No library snapshots in Google Drive yet.")
                    .font(.subheadline)
                    .foregroundStyle(StudioTheme.textSecondary)
            } else {
                ForEach(manager.backups) { item in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.name)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                            HStack(spacing: 8) {
                                if let modified = item.modifiedTime {
                                    Text(modified.formatted(date: .abbreviated, time: .shortened))
                                }
                                if item.sizeBytes > 0 {
                                    Text(ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file))
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(StudioTheme.textSecondary)
                        }
                        Spacer()
                        Button("Restore") {
                            pendingRestoreItem = item
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(manager.isBusy)

                        Button(role: .destructive) {
                            deleteBackup(item)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                        .disabled(manager.isBusy)
                    }
                }
            }
        } header: {
            HStack {
                Text("Saved Snapshots")
                Spacer()
                Button {
                    Task { await refreshList() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                }
                .disabled(isRefreshingList || manager.isBusy)
            }
        }
        .listRowBackground(StudioTheme.surfaceElevated)
    }

    private var oauthConfigurationSection: some View {
        @Bindable var bindableSettings = settings
        return Section("Google OAuth Setup") {
            VStack(alignment: .leading, spacing: 6) {
                Text("iOS OAuth Client ID")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StudioTheme.textSecondary)
                TextField("123456-abc.apps.googleusercontent.com", text: $bindableSettings.googleDriveClientID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.footnote.monospaced())
            }

            if !settings.googleDriveClientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if manager.hasValidClientID {
                    Label("Valid Google Client ID format", systemImage: "checkmark.seal.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                } else {
                    Label("Must end with .apps.googleusercontent.com", systemImage: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            DisclosureGroup("How to get a free Client ID") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. Open console.cloud.google.com and create a project.")
                    Text("2. Go to APIs & Services → Library and enable Google Drive API.")
                    Text("3. Configure OAuth Consent Screen (External) and add your Gmail address under Test Users.")
                    Text("4. Go to Credentials → Create Credentials → OAuth client ID → Application type: iOS (Bundle ID: com.notestudio.app).")
                    Text("5. Copy the generated Client ID ending in .apps.googleusercontent.com and paste it above, then tap Sign in with Google.")
                }
                .font(.caption)
                .foregroundStyle(StudioTheme.textSecondary)
                .padding(.vertical, 4)
            }
        }
        .listRowBackground(StudioTheme.surfaceElevated)
    }

    // MARK: - Actions

    private func signIn() {
        Task {
            do {
                try await manager.signIn()
            } catch GoogleDriveBackupError.authCancelled {
                // User dismissed sign-in sheet; no alert needed
            } catch {
                statusAlertMessage = error.localizedDescription
            }
        }
    }

    private func runBackupNow() {
        Task {
            do {
                let summary = try await manager.backUpNow(context: modelContext)
                statusAlertMessage = "Backup complete: \(formatSummary(summary))"
            } catch {
                statusAlertMessage = error.localizedDescription
            }
        }
    }

    private func refreshList() async {
        isRefreshingList = true
        defer { isRefreshingList = false }
        do {
            try await manager.refreshBackups()
        } catch {
            manager.lastErrorMessage = error.localizedDescription
        }
    }

    private func restore(_ item: GoogleDriveBackupItem) {
        Task {
            do {
                let count = try await manager.restoreBackup(item, context: modelContext)
                statusAlertMessage = "Restored \(count) note(s) from Google Drive."
            } catch {
                statusAlertMessage = "Restore failed: \(error.localizedDescription)"
            }
        }
    }

    private func deleteBackup(_ item: GoogleDriveBackupItem) {
        Task {
            do {
                try await manager.deleteBackup(item)
            } catch {
                statusAlertMessage = "Delete failed: \(error.localizedDescription)"
            }
        }
    }

    private func formatSummary(_ summary: GoogleDriveBackupSummary) -> String {
        var parts = ["Snapshot saved"]
        if settings.googleDriveIncludePDFs {
            parts.append("\(summary.uploadedPDFCount) PDF(s) synced")
            if summary.skippedPDFCount > 0 {
                parts.append("\(summary.skippedPDFCount) unchanged")
            }
        }
        return parts.joined(separator: " · ")
    }
}
