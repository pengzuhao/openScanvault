import CoreGraphics
import Foundation

/// Persisted OCR text observation with its normalized bounding box in Vision/PDF
/// bottom-left coordinate space (`x`, `y`, `width`, `height` in `[0, 1]`).
public struct OCRTextBlock: Codable, Equatable, Hashable, Sendable {
    public let text: String
    public let confidence: Float
    /// Normalized bounding box with origin at bottom-left (matches Vision & CoreGraphics PDF).
    public let boundingBox: CGRect

    public init(text: String, confidence: Float = 1.0, boundingBox: CGRect) {
        self.text = text
        self.confidence = confidence.isFinite ? min(max(confidence, 0), 1) : 0
        let bx = boundingBox.origin.x.isFinite ? min(max(boundingBox.origin.x, 0), 1) : 0
        let by = boundingBox.origin.y.isFinite ? min(max(boundingBox.origin.y, 0), 1) : 0
        let maxW = max(0, 1.0 - bx)
        let maxH = max(0, 1.0 - by)
        let bw = boundingBox.size.width.isFinite ? min(max(boundingBox.size.width, 0), maxW) : 0
        let bh = boundingBox.size.height.isFinite ? min(max(boundingBox.size.height, 0), maxH) : 0
        self.boundingBox = CGRect(x: bx, y: by, width: bw, height: bh)
    }

    private enum CodingKeys: String, CodingKey {
        case text, confidence, boundingBox
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let text = try container.decode(String.self, forKey: .text)
        let confidence = try container.decodeIfPresent(Float.self, forKey: .confidence) ?? 1.0
        let box = try container.decode(CGRect.self, forKey: .boundingBox)
        self.init(text: text, confidence: confidence, boundingBox: box)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(text)
        hasher.combine(confidence)
        hasher.combine(Double(boundingBox.origin.x))
        hasher.combine(Double(boundingBox.origin.y))
        hasher.combine(Double(boundingBox.size.width))
        hasher.combine(Double(boundingBox.size.height))
    }
}
