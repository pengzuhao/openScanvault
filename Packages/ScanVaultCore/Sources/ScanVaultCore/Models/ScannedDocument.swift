import Foundation

/// A multi-page scanned document stored offline in ScanVault.
public struct ScannedDocument: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var title: String
    public var folderID: UUID?
    public var tags: [String]
    public var pages: [ScannedPage]
    public var notes: String
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        folderID: UUID? = nil,
        tags: [String] = [],
        pages: [ScannedPage] = [],
        notes: String = "",
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.folderID = folderID
        self.tags = Self.normalizeTags(tags)
        self.pages = pages
        self.notes = notes
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// Concatenated OCR text across all pages in page order.
    public var combinedOCRText: String {
        pages
            .map { $0.ocrText.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    public var pageCount: Int { pages.count }

    public static func normalizeTags(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for tag in raw {
            let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                result.append(trimmed)
            }
        }
        return result
    }
}
