import SwiftUI
import UIKit

/// Native iOS Share Sheet wrapper for exporting watermark-free PDFs to Files, Mail, AirDrop, etc.
struct ShareSheetView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
