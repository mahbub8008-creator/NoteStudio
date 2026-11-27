import PDFKit
import SwiftData
import SwiftUI

struct PageManagerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let note: NoteDocument
    @Binding var currentPageIndex: Int
    let onPagesMutated: () -> Void

    @State private var errorMessage: String?

    private let columns = [
        GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 16)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(Array(note.pages.enumerated()), id: \.element.id) { index, pageMeta in
                        VStack(spacing: 8) {
                            PageThumbnailView(note: note, pageIndex: index, pageMeta: pageMeta)
                                .frame(height: 195)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(
                                            currentPageIndex == index ? Color.accentColor : Color.primary.opacity(0.15),
                                            lineWidth: currentPageIndex == index ? 3 : 1
                                        )
                                )
                                .onTapGesture {
                                    currentPageIndex = index
                                    dismiss()
                                }

                            HStack(spacing: 8) {
                                Text("Page \(index + 1)")
                                    .font(.caption.weight(.semibold))
                                Spacer()
                                Menu {
                                    Button {
                                        insertBlank(after: index)
                                    } label: {
                                        Label("Insert Blank After", systemImage: "plus.rectangle")
                                    }
                                    Button {
                                        duplicate(at: index)
                                    } label: {
                                        Label("Duplicate", systemImage: "plus.square.on.square")
                                    }
                                    Button {
                                        rotate(at: index, clockwise: true)
                                    } label: {
                                        Label("Rotate 90° Right", systemImage: "rotate.right")
                                    }
                                    Button {
                                        rotate(at: index, clockwise: false)
                                    } label: {
                                        Label("Rotate 90° Left", systemImage: "rotate.left")
                                    }
                                    if index > 0 {
                                        Button {
                                            move(from: index, to: index - 1)
                                        } label: {
                                            Label("Move Earlier", systemImage: "arrow.left")
                                        }
                                    }
                                    if index < note.pages.count - 1 {
                                        Button {
                                            move(from: index, to: index + 1)
                                        } label: {
                                            Label("Move Later", systemImage: "arrow.right")
                                        }
                                    }
                                    if note.pages.count > 1 {
                                        Divider()
                                        Button(role: .destructive) {
                                            delete(at: index)
                                        } label: {
                                            Label("Delete Page", systemImage: "trash")
                                        }
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                        .font(.title3)
                                }
                            }
                        }
                        .padding(8)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                    }
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Pages (\(note.pages.count))")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        insertBlank(after: currentPageIndex)
                    } label: {
                        Label("Insert Page", systemImage: "plus")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Page Action", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func insertBlank(after index: Int) {
        do {
            _ = try PDFService.insertBlankPage(into: note, afterIndex: index)
            try modelContext.save()
            currentPageIndex = min(index + 1, note.pages.count - 1)
            onPagesMutated()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func duplicate(at index: Int) {
        do {
            _ = try PDFService.duplicatePage(in: note, at: index)
            try modelContext.save()
            currentPageIndex = index + 1
            onPagesMutated()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func rotate(at index: Int, clockwise: Bool) {
        do {
            try PDFService.rotatePage(in: note, at: index, clockwise: clockwise)
            try modelContext.save()
            onPagesMutated()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func move(from source: Int, to dest: Int) {
        do {
            try PDFService.movePage(in: note, from: source, to: dest)
            try modelContext.save()
            currentPageIndex = dest
            onPagesMutated()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete(at index: Int) {
        do {
            try PDFService.deletePage(in: note, at: index)
            try modelContext.save()
            currentPageIndex = max(0, min(currentPageIndex, note.pages.count - 1))
            onPagesMutated()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct PageThumbnailView: View {
    let note: NoteDocument
    let pageIndex: Int
    let pageMeta: PageMeta

    var body: some View {
        ZStack {
            if note.kind == .pdf,
               let doc = PDFDocument(url: NoteFileStore.shared.sourcePDFURL(for: note.id)),
               let page = doc.page(at: pageIndex) {
                Image(uiImage: page.thumbnail(of: CGSize(width: 240, height: 310), for: .mediaBox))
                    .resizable()
                    .scaledToFit()
            } else {
                PaperTemplateBackgroundView(
                    template: pageMeta.templateOverride ?? note.template,
                    theme: note.theme
                )
            }

            let drawing = NoteFileStore.shared.loadDrawing(noteID: note.id, pageID: pageMeta.id)
            if !drawing.strokes.isEmpty {
                let inkImg = drawing.image(from: CGRect(origin: .zero, size: PDFService.defaultPageSize), scale: 0.5)
                Image(uiImage: inkImg)
                    .resizable()
                    .scaledToFit()
            }
        }
        .background(Color.white)
    }
}
