import SwiftData
import SwiftUI
import UIKit

@main
struct NoteStudioApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var settings = AppSettings.shared

    let sharedModelContainer: ModelContainer = {
        let schema = Schema([
            NoteDivider.self,
            SubjectFolder.self,
            NoteTag.self,
            NoteDocument.self
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            fatalError("Could not initialize SwiftData ModelContainer: \(error)")
        }
    }()

    var body: some Scene {
        WindowGroup {
            LibrarySplitView()
                .environment(settings)
                .tint(StudioTheme.accent)
                .statusBarHidden(settings.hideStatusBar)
                .onAppear {
                    seedInitialLibraryIfNeeded()
                    syncIdleTimer()
                }
                .onChange(of: settings.keepScreenAwake) { _, _ in
                    syncIdleTimer()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    syncIdleTimer()
                    if newPhase == .background || newPhase == .active {
                        GoogleDriveBackupManager.shared.runAutoBackupIfNeeded(context: sharedModelContainer.mainContext)
                    }
                }
        }
        .modelContainer(sharedModelContainer)
    }

    @MainActor
    private func syncIdleTimer() {
        let hasForegroundScene = UIApplication.shared.connectedScenes.contains {
            $0.activationState == .foregroundActive
        }
        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake && (hasForegroundScene || scenePhase == .active)
    }

    @MainActor
    private func seedInitialLibraryIfNeeded() {
        let context = sharedModelContainer.mainContext
        let existingSubjects = (try? context.fetch(FetchDescriptor<SubjectFolder>())) ?? []
        let existingNotes = (try? context.fetch(FetchDescriptor<NoteDocument>())) ?? []
        guard existingSubjects.isEmpty && existingNotes.isEmpty else { return }

        let general = SubjectFolder(name: "General", colorHex: "#3B6EF6", iconName: "folder.fill", sortOrder: 0)
        let study = SubjectFolder(name: "Study & PDFs", colorHex: "#10B981", iconName: "book.closed.fill", sortOrder: 1)
        context.insert(general)
        context.insert(study)

        let welcome = NoteDocument(
            title: "Welcome to NoteStudio",
            kind: .blank,
            template: .ruledNarrow,
            theme: .white,
            subject: general
        )
        context.insert(welcome)
        try? context.save()
        try? NoteFileStore.shared.ensureNoteDirectories(for: welcome.id)
        PDFService.refreshThumbnail(for: welcome)
    }
}
