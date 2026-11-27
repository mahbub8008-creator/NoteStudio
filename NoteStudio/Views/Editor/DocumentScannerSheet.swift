import SwiftUI
import UIKit
import VisionKit

struct DocumentScannerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onScannedImages: ([UIImage]) -> Void

    var body: some View {
        if VNDocumentCameraViewController.isSupported {
            DocumentCameraRepresentable { images in
                dismiss()
                if !images.isEmpty {
                    onScannedImages(images)
                }
            } onCancel: {
                dismiss()
            }
            .ignoresSafeArea()
        } else {
            NavigationStack {
                ContentUnavailableView(
                    "Camera Scanner Unavailable",
                    systemImage: "doc.viewfinder",
                    description: Text("Document scanning requires a physical iPad or iPhone with a camera.")
                )
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Close") { dismiss() }
                    }
                }
            }
        }
    }
}

private struct DocumentCameraRepresentable: UIViewControllerRepresentable {
    let onFinish: ([UIImage]) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let onFinish: ([UIImage]) -> Void
        let onCancel: () -> Void

        init(onFinish: @escaping ([UIImage]) -> Void, onCancel: @escaping () -> Void) {
            self.onFinish = onFinish
            self.onCancel = onCancel
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            onCancel()
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            onCancel()
        }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFinishWith scan: VNDocumentCameraScan
        ) {
            var images: [UIImage] = []
            for idx in 0..<scan.pageCount {
                images.append(scan.imageOfPage(at: idx))
            }
            onFinish(images)
        }
    }
}
