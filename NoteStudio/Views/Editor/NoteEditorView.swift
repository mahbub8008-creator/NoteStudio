import SwiftUI

/// Single-document wrapper delegating to MultiDocumentWorkspaceView with the custom PencilKit toolbar.
struct NoteEditorView: View {
    let note: NoteDocument
    let onClose: () -> Void

    @State private var workspace = WorkspaceState()

    var body: some View {
        MultiDocumentWorkspaceView(workspace: workspace, onDismissToLibrary: onClose)
            .onAppear {
                if workspace.openNoteIDs.isEmpty {
                    workspace.openNote(note.id)
                }
            }
    }
}
