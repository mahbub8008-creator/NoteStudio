import SwiftUI
import UIKit

struct NoteCardView: View {
    let note: NoteDocument
    let thumbnail: UIImage?
    var subjects: [SubjectFolder] = []

    var onOpen: () -> Void
    var onOpenInNewTab: (() -> Void)? = nil
    var onOpenSideBySide: (() -> Void)? = nil
    var onToggleFavorite: () -> Void
    var onAssignSubject: ((SubjectFolder?) -> Void)? = nil
    var onDuplicate: () -> Void
    var onExportPDF: () -> Void
    var onExportPackage: () -> Void
    var onTrashOrRestore: () -> Void
    var onDeletePermanently: (() -> Void)?

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let thumbnail {
                            Image(uiImage: thumbnail)
                                .resizable()
                                .scaledToFill()
                        } else {
                            PaperTemplateBackgroundView(template: note.template, theme: note.theme)
                        }
                    }
                    .frame(height: 190)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(StudioTheme.border, lineWidth: 1)
                    )

                    HStack(spacing: 6) {
                        if note.kind != .blank {
                            Label(note.kind.displayName, systemImage: note.kind.iconName)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(StudioTheme.textPrimary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(StudioTheme.surfaceElevated, in: Capsule())
                                .overlay(Capsule().stroke(StudioTheme.border, lineWidth: 1))
                        }
                        if note.isFavorite {
                            Image(systemName: "star.fill")
                                .font(.caption)
                                .foregroundStyle(.yellow)
                                .padding(6)
                                .background(StudioTheme.surfaceElevated, in: Circle())
                                .overlay(Circle().stroke(StudioTheme.border, lineWidth: 1))
                        }
                    }
                    .padding(8)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(note.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(StudioTheme.textPrimary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        if let subject = note.subject {
                            Circle()
                                .fill(Color(hex: subject.colorHex))
                                .frame(width: 8, height: 8)
                            Text(subject.name)
                                .lineLimit(1)
                        }
                        Text("• \(note.pages.count)p")
                        Spacer()
                        Text(note.updatedAt.formatted(date: .abbreviated, time: .omitted))
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(StudioTheme.textSecondary)
                }
            }
            .padding(10)
            .studioCard(cornerRadius: 16)
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !note.isTrashed {
                Button(action: onOpen) {
                    Label("Open", systemImage: "doc.text.magnifyingglass")
                }
                if let onOpenInNewTab {
                    Button(action: onOpenInNewTab) {
                        Label("Open in New Tab", systemImage: "plus.rectangle.on.rectangle")
                    }
                }
                if let onOpenSideBySide {
                    Button(action: onOpenSideBySide) {
                        Label("Open Side-by-Side", systemImage: "rectangle.split.2x1")
                    }
                }
                Button(action: onToggleFavorite) {
                    Label(note.isFavorite ? "Remove Favorite" : "Favorite", systemImage: note.isFavorite ? "star.slash" : "star")
                }
                if let onAssignSubject {
                    Menu {
                        ForEach(subjects) { subject in
                            Button {
                                onAssignSubject(subject)
                            } label: {
                                Label(
                                    subject.name,
                                    systemImage: note.subject?.id == subject.id ? "checkmark" : subject.iconName
                                )
                            }
                        }
                        Divider()
                        Button {
                            onAssignSubject(nil)
                        } label: {
                            Label("Unfiled", systemImage: note.subject == nil ? "checkmark" : "doc")
                        }
                    } label: {
                        Label("Save to Subject", systemImage: "folder")
                    }
                }
                Button(action: onDuplicate) {
                    Label("Duplicate", systemImage: "plus.square.on.square")
                }
                Divider()
                Button(action: onExportPDF) {
                    Label("Export Flattened PDF", systemImage: "square.and.arrow.up")
                }
                Button(action: onExportPackage) {
                    Label("Export .notestudio Package", systemImage: "shippingbox")
                }
                Divider()
                Button(role: .destructive, action: onTrashOrRestore) {
                    Label("Move to Trash", systemImage: "trash")
                }
            } else {
                Button(action: onTrashOrRestore) {
                    Label("Restore Note", systemImage: "arrow.uturn.backward")
                }
                if let onDeletePermanently {
                    Button(role: .destructive, action: onDeletePermanently) {
                        Label("Delete Permanently", systemImage: "trash.slash")
                    }
                }
            }
        }
    }
}
