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
        let safeX = x.isFinite ? x : 0
        let safeY = y.isFinite ? y : 0
        let safeW = width.isFinite ? width : 1
        let safeH = height.isFinite ? height : 1
        let clampedX = min(max(safeX, 0), 0.95)
        let clampedY = min(max(safeY, 0), 0.95)
        let maxW = max(0.05, 1.0 - clampedX)
        let maxH = max(0.05, 1.0 - clampedY)
        self.x = clampedX
        self.y = clampedY
        self.width = min(max(safeW, 0.05), maxW)
        self.height = min(max(safeH, 0.05), maxH)
    }

    private enum CodingKeys: String, CodingKey {
        case x, y, width, height
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawX = try container.decodeIfPresent(Double.self, forKey: .x) ?? 0
        let rawY = try container.decodeIfPresent(Double.self, forKey: .y) ?? 0
        let rawW = try container.decodeIfPresent(Double.self, forKey: .width) ?? 1
        let rawH = try container.decodeIfPresent(Double.self, forKey: .height) ?? 1
        self.init(x: rawX, y: rawY, width: rawW, height: rawH)
    }

    public var isFull: Bool {
        abs(x) < 0.001 && abs(y) < 0.001 && abs(width - 1.0) < 0.001 && abs(height - 1.0) < 0.001
    }

    /// Converts top-left normalized coordinates into a CoreImage lower-left pixel rect
    /// inside the provided `extent`.
    public func ciCropRect(in extent: CGRect) -> CGRect {
        guard !extent.isEmpty,
              !extent.isInfinite,
              extent.origin.x.isFinite,
              extent.origin.y.isFinite,
              extent.width.isFinite,
              extent.height.isFinite,
              extent.width > 0,
              extent.height > 0 else {
            return .zero
        }
        let cropX = extent.origin.x + CGFloat(x) * extent.width
        let cropW = CGFloat(width) * extent.width
        let cropH = CGFloat(height) * extent.height
        // CoreImage has origin at bottom-left, while CropRect has origin at top-left.
        let cropY = extent.origin.y + extent.height - (CGFloat(y) * extent.height) - cropH
        let result = CGRect(x: cropX, y: cropY, width: cropW, height: cropH).integral.intersection(extent)
        return result.isNull ? .zero : result
    }
}
