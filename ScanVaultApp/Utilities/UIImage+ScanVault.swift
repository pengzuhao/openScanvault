import CoreGraphics
import Foundation
import ScanVaultCore
import UIKit

extension UIImage {
    /// Normalizes UIImage orientation and encodes as high-quality JPEG data for storage in VaultStore.
    func scanVaultJPEGData(compressionQuality: CGFloat = 0.9) -> Data? {
        if imageOrientation == .up, let data = jpegData(compressionQuality: compressionQuality) {
            return data
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let normalized = renderer.image { _ in
            draw(in: CGRect(origin: .zero, size: size))
        }
        return normalized.jpegData(compressionQuality: compressionQuality)
    }

    /// Downscales a CGImage while preserving aspect ratio for smooth SwiftUI previews.
    static func previewImage(from cgImage: CGImage, maxDimension: CGFloat) -> UIImage {
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        let longest = max(width, height)
        guard longest > maxDimension, maxDimension > 0 else {
            return UIImage(cgImage: cgImage)
        }
        let scale = maxDimension / longest
        let targetSize = CGSize(width: floor(width * scale), height: floor(height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { _ in
            UIImage(cgImage: cgImage).draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }
}
