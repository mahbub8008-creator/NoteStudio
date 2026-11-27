import PencilKit
import SwiftUI
import UIKit

struct SignaturePadSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onInsertSignatureData: (Data) -> Void

    @State private var savedSignatures: [SavedSignature] = []
    @State private var signatureName = "My Signature"
    @State private var canvasView = PKCanvasView()

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if !savedSignatures.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Saved Signatures")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(savedSignatures) { sig in
                                    VStack(spacing: 6) {
                                        if let img = SignatureStore.shared.loadImage(for: sig) {
                                            Image(uiImage: img)
                                                .resizable()
                                                .scaledToFit()
                                                .frame(width: 150, height: 64)
                                                .padding(8)
                                                .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 10)
                                                        .stroke(Color.primary.opacity(0.12), lineWidth: 1)
                                                )
                                        }
                                        HStack(spacing: 8) {
                                            Text(sig.name)
                                                .font(.caption)
                                                .lineLimit(1)
                                            Button(role: .destructive) {
                                                SignatureStore.shared.deleteSignature(sig)
                                                savedSignatures = SignatureStore.shared.loadSignatures()
                                            } label: {
                                                Image(systemName: "trash")
                                                    .font(.caption2)
                                            }
                                        }
                                    }
                                    .onTapGesture {
                                        if let data = SignatureStore.shared.imageData(for: sig) {
                                            onInsertSignatureData(data)
                                            dismiss()
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Draw New Signature")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Button("Clear") {
                            canvasView.drawing = PKDrawing()
                        }
                        .font(.caption.weight(.semibold))
                    }

                    TextField("Signature label", text: $signatureName)
                        .textFieldStyle(.roundedBorder)

                    SignatureCanvasRepresentable(canvasView: $canvasView)
                        .frame(height: 220)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(Color.primary.opacity(0.15), lineWidth: 1)
                        )
                        .overlay(alignment: .bottom) {
                            Rectangle()
                                .fill(Color.secondary.opacity(0.35))
                                .frame(height: 1)
                                .padding(.horizontal, 24)
                                .padding(.bottom, 44)
                        }
                }
                .padding(.horizontal)

                Spacer()
            }
            .padding(.top, 12)
            .navigationTitle("Signature")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save & Insert") {
                        saveAndInsert()
                    }
                }
            }
            .onAppear {
                savedSignatures = SignatureStore.shared.loadSignatures()
            }
        }
    }

    private func saveAndInsert() {
        let drawing = canvasView.drawing
        guard !drawing.strokes.isEmpty else { return }
        if let saved = try? SignatureStore.shared.saveSignature(from: drawing, name: signatureName),
           let data = SignatureStore.shared.imageData(for: saved) {
            onInsertSignatureData(data)
            dismiss()
        }
    }
}

private struct SignatureCanvasRepresentable: UIViewRepresentable {
    @Binding var canvasView: PKCanvasView

    func makeUIView(context: Context) -> PKCanvasView {
        canvasView.backgroundColor = .clear
        canvasView.isOpaque = false
        canvasView.drawingPolicy = .anyInput
        canvasView.tool = PKInkingTool(.pen, color: .black, width: 3.5)
        return canvasView
    }

    func updateUIView(_ uiView: PKCanvasView, context: Context) {}
}
