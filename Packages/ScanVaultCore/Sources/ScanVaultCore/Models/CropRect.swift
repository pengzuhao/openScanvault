import CoreGraphics
import Foundation

/// Normalized crop rectangle with origin at top-left (values in `[0, 1]`).
public struct CropRect: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public static let full = CropRect(x: 0, y: 0, width: 1, height: 1)

    public init(x: Double, y: Double, width: Double, height: Double) {
        let clampedX = min(max(x, 0), 0.95)
        let clampedY = min(max(y, 0), 0.95)
        let maxW = max(0.05, 1.0 - clampedX)
        let maxH = max(0.05, 1.0 - clampedY)
        self.x = clampedX
        self.y = clampedY
        self.width = min(max(width, 0.05), maxW)
        self.height = min(max(height, 0.05), maxH)
    }

    public var isFull: Bool {
        abs(x) < 0.001 && abs(y) < 0.001 && abs(width - 1.0) < 0.001 && abs(height - 1.0) < 0.001
    }

    /// Converts top-left normalized coordinates into a CoreImage lower-left pixel rect
    /// inside the provided `extent`.
    public func ciCropRect(in extent: CGRect) -> CGRect {
        let cropX = extent.origin.x + CGFloat(x) * extent.width
        let cropW = CGFloat(width) * extent.width
        let cropH = CGFloat(height) * extent.height
        // CoreImage has origin at bottom-left, while CropRect has origin at top-left.
        let cropY = extent.origin.y + extent.height - (CGFloat(y) * extent.height) - cropH
        return CGRect(x: cropX, y: cropY, width: cropW, height: cropH).integral.intersection(extent)
    }
}
