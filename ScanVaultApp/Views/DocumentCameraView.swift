import SwiftUI
import UIKit
import VisionKit

/// Native Apple document scanner with automatic edge detection & perspective correction.
struct DocumentCameraView: UIViewControllerRepresentable {
    let onComplete: @MainActor @Sendable ([Data]) -> Void
    let onCancel: @MainActor @Sendable () -> Void
    let onError: @MainActor @Sendable (Error) -> Void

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
        let onComplete: @MainActor @Sendable ([Data]) -> Void
        let onCancel: @MainActor @Sendable () -> Void
        let onError: @MainActor @Sendable (Error) -> Void

        init(
            onComplete: @escaping @MainActor @Sendable ([Data]) -> Void,
            onCancel: @escaping @MainActor @Sendable () -> Void,
            onError: @escaping @MainActor @Sendable (Error) -> Void
        ) {
            self.onComplete = onComplete
            self.onCancel = onCancel
            self.onError = onError
        }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFinishWith scan: VNDocumentCameraScan
        ) {
            let pageImages: [UIImage] = (0..<scan.pageCount).map { scan.imageOfPage(at: $0) }
            let onComplete = self.onComplete
            Task { @MainActor in
                let encoded = await Task.detached(priority: .userInitiated) {
                    var images: [Data] = []
                    images.reserveCapacity(pageImages.count)
                    for image in pageImages {
                        autoreleasepool {
                            if let jpeg = image.scanVaultJPEGData(compressionQuality: 0.9) {
                                images.append(jpeg)
                            }
                        }
                    }
                    return images
                }.value
                onComplete(encoded)
            }
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            let onCancel = self.onCancel
            Task { @MainActor in onCancel() }
        }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFailWithError error: Error
        ) {
            let onError = self.onError
            Task { @MainActor in onError(error) }
        }
    }
}
