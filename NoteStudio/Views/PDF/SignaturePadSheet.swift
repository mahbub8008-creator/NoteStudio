import SwiftUI
import UIKit

struct SignaturePadSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onInsertSignatureData: (Data) -> Void

    @State private var savedSignatures: [SavedSignature] = []
    @State private var signatureName = "My Signature"
    @State private var padController = SignaturePadController()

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
                            padController.clear()
                        }
                        .font(.caption.weight(.semibold))
                    }

                    TextField("Signature label", text: $signatureName)
                        .textFieldStyle(.roundedBorder)

                    SignatureCanvasRepresentable(controller: padController)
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

    @MainActor
    private func saveAndInsert() {
        let strokes = padController.strokes
        guard !strokes.isEmpty else { return }
        if let saved = try? SignatureStore.shared.saveSignature(from: strokes, name: signatureName),
           let data = SignatureStore.shared.imageData(for: saved) {
            onInsertSignatureData(data)
            dismiss()
        }
    }
}

private final class SignaturePadController {
    weak var hostView: SignaturePadUIView?

    @MainActor
    var strokes: [PenStroke] {
        hostView?.penView.strokes ?? []
    }

    @MainActor
    func clear() {
        hostView?.clear()
    }
}

private struct SignatureCanvasRepresentable: UIViewRepresentable {
    let controller: SignaturePadController

    func makeUIView(context: Context) -> SignaturePadUIView {
        let view = SignaturePadUIView()
        controller.hostView = view
        return view
    }

    func updateUIView(_ uiView: SignaturePadUIView, context: Context) {
        controller.hostView = uiView
    }
}

private final class SignaturePadUIView: UIView {
    let penView = CustomPenCanvasView()
    private var activeTouch: UITouch?
    private var startTimestamp: TimeInterval = 0
    private var activePoints: [PenPoint] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isMultipleTouchEnabled = false

        penView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(penView)
        NSLayoutConstraint.activate([
            penView.topAnchor.constraint(equalTo: topAnchor),
            penView.leadingAnchor.constraint(equalTo: leadingAnchor),
            penView.trailingAnchor.constraint(equalTo: trailingAnchor),
            penView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func clear() {
        activeTouch = nil
        activePoints.removeAll()
        penView.setStrokes([])
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard activeTouch == nil, let touch = touches.first else { return }
        activeTouch = touch
        startTimestamp = touch.timestamp
        let pt = samplePoint(from: touch)
        activePoints = [pt]
        penView.setActiveStroke(makeStroke(points: activePoints))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let tracked = activeTouch, touches.contains(tracked) else { return }
        let coalesced = event?.coalescedTouches(for: tracked) ?? [tracked]
        for sample in coalesced {
            let raw = samplePoint(from: sample)
            let filtered = activePoints.last.map {
                PenStrokeProcessor.streamlinedPoint(raw: raw, previous: $0, strength: 0.25)
            } ?? raw
            if let last = activePoints.last, hypot(filtered.x - last.x, filtered.y - last.y) < 0.4 {
                continue
            }
            activePoints.append(filtered)
        }
        var previewPts = activePoints
        if let predicted = event?.predictedTouches(for: tracked), !predicted.isEmpty {
            var prev = previewPts.last ?? samplePoint(from: tracked)
            for pTouch in predicted.prefix(2) {
                let next = PenStrokeProcessor.streamlinedPoint(raw: samplePoint(from: pTouch), previous: prev, strength: 0.35)
                previewPts.append(next)
                prev = next
            }
        }
        penView.setActiveStroke(makeStroke(points: previewPts))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let tracked = activeTouch, touches.contains(tracked) else { return }
        let finalPt = samplePoint(from: tracked)
        if let last = activePoints.last, hypot(finalPt.x - last.x, finalPt.y - last.y) >= 0.2 {
            activePoints.append(finalPt)
        }
        let smoothed = PenStrokeProcessor.smoothFreehandPoints(activePoints, strength: 0.25)
        activeTouch = nil
        activePoints.removeAll()
        penView.appendCommittedStroke(makeStroke(points: smoothed))
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let tracked = activeTouch, touches.contains(tracked) else { return }
        activeTouch = nil
        activePoints.removeAll()
        penView.setActiveStroke(nil)
    }

    private func samplePoint(from touch: UITouch) -> PenPoint {
        let loc = touch.preciseLocation(in: self)
        let pressure = PenStrokeProcessor.normalizedPressure(
            force: touch.force,
            maximumPossibleForce: touch.maximumPossibleForce,
            isPencil: touch.type == .pencil
        )
        return PenPoint(
            loc,
            pressure: pressure,
            altitude: touch.type == .pencil ? Double(touch.altitudeAngle) : (.pi / 2.0),
            azimuth: touch.type == .pencil ? Double(touch.azimuthAngle(in: self)) : 0.0,
            timestamp: max(0.0, touch.timestamp - startTimestamp)
        )
    }

    private func makeStroke(points: [PenPoint]) -> PenStroke {
        PenStroke(
            points: points,
            colorHex: "#111827",
            width: 3.2,
            opacity: 1.0,
            style: .fountain,
            lineStyle: .solid,
            pressureSensitivity: 0.72,
            isStraightLine: false
        )
    }
}
