import SwiftData
import SwiftUI

@main
struct NoteStudioApp: App {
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
                .onAppear {
                    seedInitialLibraryIfNeeded()
                }
        }
        .modelContainer(sharedModelContainer)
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
