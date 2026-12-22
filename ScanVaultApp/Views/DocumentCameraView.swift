import SwiftUI
import UIKit
import VisionKit

/// Native Apple document scanner with automatic edge detection & perspective correction.
struct DocumentCameraView: UIViewControllerRepresentable {
    let onComplete: ([Data]) -> Void
    let onCancel: () -> Void
    let onError: (Error) -> Void

    static var isSupported: Bool {
        VNDocumentCameraViewController.isSupported
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onComplete: onComplete, onCancel: onCancel, onError: onError)
    }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let onComplete: ([Data]) -> Void
        let onCancel: () -> Void
        let onError: (Error) -> Void

        init(
            onComplete: @escaping ([Data]) -> Void,
            onCancel: @escaping () -> Void,
            onError: @escaping (Error) -> Void
        ) {
            self.onComplete = onComplete
            self.onCancel = onCancel
            self.onError = onError
        }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFinishWith scan: VNDocumentCameraScan
        ) {
            var images: [Data] = []
            images.reserveCapacity(scan.pageCount)
            for idx in 0..<scan.pageCount {
                let image = scan.imageOfPage(at: idx)
                if let jpeg = image.scanVaultJPEGData(compressionQuality: 0.9) {
                    images.append(jpeg)
                }
            }
            onComplete(images)
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            onCancel()
        }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFailWithError error: Error
        ) {
            onError(error)
        }
    }
}
