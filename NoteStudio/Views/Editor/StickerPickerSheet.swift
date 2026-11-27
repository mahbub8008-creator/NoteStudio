import PhotosUI
import SwiftUI

struct StickerPickerSheet: View {
    @Environment(\.dismiss) private var dismiss

    let onSelectSymbolSticker: (String, String) -> Void
    let onSelectCustomImageData: (Data) -> Void

    @State private var selectedTint = "#3B6EF6"
    @State private var selectedPhoto: PhotosPickerItem?

    private let tints = ["#3B6EF6", "#10B981", "#F59E0B", "#EF4444", "#8B5CF6", "#EC4899"]

    private let symbolStickers: [(category: String, items: [String])] = [
        ("Study Badges", ["star.fill", "checkmark.seal.fill", "bookmark.fill", "flag.fill", "flame.fill", "lightbulb.fill", "exclamationmark.triangle.fill", "questionmark.circle.fill"]),
        ("Science & Math", ["atom", "function", "sum", "percent", "chart.line.uptrend.xyaxis", "brain.head.profile", "testtube.2", "globe.americas.fill"]),
        ("Arrows & Callouts", ["arrow.right.circle.fill", "arrow.up.right.circle.fill", "bubble.left.fill", "megaphone.fill", "pin.fill", "paperclip", "calendar.badge.clock", "checkmark.circle.fill"])
    ]

    private let emojiStickers = ["⭐", "🔥", "💡", "📌", "✅", "❗", "❓", "🎯", "📚", "🧠", "🧪", "📐", "📝", "⏰", "🏆", "👍"]

    var body: some View {
        NavigationStack {
            List {
                Section("Symbol Tint") {
                    HStack(spacing: 14) {
                        ForEach(tints, id: \.self) { hex in
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 28, height: 28)
                                .overlay {
                                    if selectedTint == hex {
                                        Circle().stroke(Color.primary, lineWidth: 2.5).padding(-3)
                                    }
                                }
                                .onTapGesture { selectedTint = hex }
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("Custom Image Sticker") {
                    PhotosPicker(selection: $selectedPhoto, matching: .images) {
                        Label("Choose Photo as Sticker", systemImage: "photo.on.rectangle")
                    }
                }

                Section("Quick Emoji Stickers") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 52))], spacing: 12) {
                        ForEach(emojiStickers, id: \.self) { emoji in
                            Button {
                                onSelectSymbolSticker(emoji, selectedTint)
                                dismiss()
                            } label: {
                                Text(emoji)
                                    .font(.largeTitle)
                                    .frame(width: 50, height: 50)
                                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }

                ForEach(symbolStickers, id: \.category) { group in
                    Section(group.category) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 56))], spacing: 12) {
                            ForEach(group.items, id: \.self) { symbol in
                                Button {
                                    onSelectSymbolSticker(symbol, selectedTint)
                                    dismiss()
                                } label: {
                                    Image(systemName: symbol)
                                        .font(.title2)
                                        .foregroundStyle(Color(hex: selectedTint))
                                        .frame(width: 52, height: 52)
                                        .background(Color(hex: selectedTint).opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
            .navigationTitle("Insert Sticker")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .onChange(of: selectedPhoto) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        await MainActor.run {
                            onSelectCustomImageData(data)
                            dismiss()
                        }
                    }
                }
            }
        }
    }
}
