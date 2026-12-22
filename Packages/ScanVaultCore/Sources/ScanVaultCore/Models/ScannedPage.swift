import Foundation

/// A single scanned page belonging to a `ScannedDocument`.
public struct ScannedPage: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: UUID
    /// Relative filename stored under the document's pages directory (e.g. `<id>.jpg`).
    public var imageFileName: String
    public var filter: DocumentFilter
    public var cropRect: CropRect
    /// Clockwise 90-degree increments in `0...3`.
    public var rotationQuarterTurns: Int
    public var ocrText: String
    public var ocrUpdatedAt: Date?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        imageFileName: String? = nil,
        filter: DocumentFilter = .original,
        cropRect: CropRect = .full,
        rotationQuarterTurns: Int = 0,
        ocrText: String = "",
        ocrUpdatedAt: Date? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.imageFileName = imageFileName ?? "\(id.uuidString).jpg"
        self.filter = filter
        self.cropRect = cropRect
        self.rotationQuarterTurns = ((rotationQuarterTurns % 4) + 4) % 4
        self.ocrText = ocrText
        self.ocrUpdatedAt = ocrUpdatedAt
        self.createdAt = createdAt
    }
}
