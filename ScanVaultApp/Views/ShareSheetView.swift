import SwiftUI
import UIKit

/// Native iOS Share Sheet wrapper for exporting watermark-free PDFs to Files, Mail, AirDrop, etc.
struct ShareSheetView: UIViewControllerRepresentable {
    let items: [Any]
    var onComplete: (@MainActor @Sendable () -> Void)? = nil

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        let completion = onComplete
        controller.completionWithItemsHandler = { _, _, _, _ in
            Task { @MainActor in
                completion?()
            }
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
