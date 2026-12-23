import Foundation

/// A single scanned page belonging to a `ScannedDocument`.
public struct ScannedPage: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: UUID
    /// Relative filename stored under the document's pages directory (e.g. `<id>.jpg`).
    public var imageFileName: String
    public var filter: DocumentFilter
    public var cropRect: CropRect
    /// Optional 4-corner normalized perspective correction quad (applied before crop/rotation).
    public var perspectiveQuad: PerspectiveQuad?
    /// Clockwise 90-degree increments in `0...3`.
    public var rotationQuarterTurns: Int
    public var ocrText: String
    /// Per-line Vision OCR text observations with normalized bounding boxes for searchable PDFs.
    public var ocrBlocks: [OCRTextBlock]
    public var ocrUpdatedAt: Date?
    public var createdAt: Date

    private enum CodingKeys: String, CodingKey {
        case id
        case imageFileName
        case filter
        case cropRect
        case perspectiveQuad
        case rotationQuarterTurns
        case ocrText
        case ocrBlocks
        case ocrUpdatedAt
        case createdAt
    }

    public init(
        id: UUID = UUID(),
        imageFileName: String? = nil,
        filter: DocumentFilter = .original,
        cropRect: CropRect = .full,
        perspectiveQuad: PerspectiveQuad? = nil,
        rotationQuarterTurns: Int = 0,
        ocrText: String = "",
        ocrBlocks: [OCRTextBlock] = [],
        ocrUpdatedAt: Date? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.imageFileName = imageFileName ?? "\(id.uuidString).jpg"
        self.filter = filter
        self.cropRect = cropRect
        self.perspectiveQuad = perspectiveQuad
        self.rotationQuarterTurns = ((rotationQuarterTurns % 4) + 4) % 4
        self.ocrText = ocrText
        self.ocrBlocks = ocrBlocks
        self.ocrUpdatedAt = ocrUpdatedAt
        self.createdAt = createdAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.imageFileName = try container.decode(String.self, forKey: .imageFileName)
        self.filter = try container.decodeIfPresent(DocumentFilter.self, forKey: .filter) ?? .original
        self.cropRect = try container.decodeIfPresent(CropRect.self, forKey: .cropRect) ?? .full
        self.perspectiveQuad = try container.decodeIfPresent(PerspectiveQuad.self, forKey: .perspectiveQuad)
        let rawTurns = try container.decodeIfPresent(Int.self, forKey: .rotationQuarterTurns) ?? 0
        self.rotationQuarterTurns = ((rawTurns % 4) + 4) % 4
        self.ocrText = try container.decodeIfPresent(String.self, forKey: .ocrText) ?? ""
        self.ocrBlocks = try container.decodeIfPresent([OCRTextBlock].self, forKey: .ocrBlocks) ?? []
        self.ocrUpdatedAt = try container.decodeIfPresent(Date.self, forKey: .ocrUpdatedAt)
        self.createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}
