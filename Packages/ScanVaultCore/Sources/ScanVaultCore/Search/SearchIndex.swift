import Foundation

public enum SearchMatchField: String, Hashable, Sendable {
    case title
    case tag
    case folder
    case notes
    case ocrText
}

public struct SearchHit: Equatable, Identifiable, Sendable {
    public var id: UUID { document.id }
    public let document: ScannedDocument
    public let score: Double
    public let matchedFields: Set<SearchMatchField>
    public let matchedPageIndices: [Int]
    public let snippet: String?

    public init(
        document: ScannedDocument,
        score: Double,
        matchedFields: Set<SearchMatchField>,
        matchedPageIndices: [Int],
        snippet: String?
    ) {
        self.document = document
        self.score = score
        self.matchedFields = matchedFields
        self.matchedPageIndices = matchedPageIndices
        self.snippet = snippet
    }
}

public enum FolderFilter: Equatable, Sendable {
    case all
    case unfiled
    case folder(UUID)
}

/// Offline full-text search index over document titles, tags, notes, folder names, and per-page OCR text.
public struct SearchIndex: Sendable {
    public init() {}

    /// Searches `documents` with optional query string, folder filter, and tag filter.
    /// Multi-word queries require every whitespace-delimited token to match at least one indexed field.
    public func search(
        query: String,
        in documents: [ScannedDocument],
        folders: [VaultFolder] = [],
        folderFilter: FolderFilter = .all,
        requiredTag: String? = nil
    ) -> [SearchHit] {
        let folderLookup = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0.name) })
        let normalizedRequiredTag = requiredTag?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        let filteredDocs = documents.filter { doc in
            switch folderFilter {
            case .all:
                break
            case .unfiled:
                if doc.folderID != nil { return false }
            case .folder(let id):
                if doc.folderID != id { return false }
            }

            if let tagFilter = normalizedRequiredTag, !tagFilter.isEmpty {
                let hasTag = doc.tags.contains { $0.lowercased() == tagFilter }
                if !hasTag { return false }
            }
            return true
        }

        let tokens = tokenize(query)
        if tokens.isEmpty {
            return filteredDocs
                .sorted { $0.updatedAt > $1.updatedAt }
                .map { doc in
                    SearchHit(
                        document: doc,
                        score: 0,
                        matchedFields: [],
                        matchedPageIndices: [],
                        snippet: nil
                    )
                }
        }

        var hits: [SearchHit] = []
        for doc in filteredDocs {
            let folderName = doc.folderID.flatMap { folderLookup[$0] } ?? ""
            if let hit = evaluate(document: doc, folderName: folderName, tokens: tokens) {
                hits.append(hit)
            }
        }

        return hits.sorted { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            return lhs.document.updatedAt > rhs.document.updatedAt
        }
    }

    private func evaluate(
        document: ScannedDocument,
        folderName: String,
        tokens: [String]
    ) -> SearchHit? {
        let normTitle = normalize(document.title)
        let normTags = document.tags.map { normalize($0) }
        let normFolder = normalize(folderName)
        let normNotes = normalize(document.notes)
        let normPages = document.pages.map { normalize($0.ocrText) }

        var totalScore: Double = 0
        var matchedFields = Set<SearchMatchField>()
        var matchedPages = Set<Int>()
        var firstOCRSnippet: String?

        for token in tokens {
            var tokenMatched = false

            if normTitle.contains(token) {
                tokenMatched = true
                matchedFields.insert(.title)
                totalScore += normTitle == token ? 10.0 : 6.0
            }

            if normTags.contains(where: { $0.contains(token) }) {
                tokenMatched = true
                matchedFields.insert(.tag)
                let exact = normTags.contains(token)
                totalScore += exact ? 8.0 : 4.5
            }

            if !normFolder.isEmpty && normFolder.contains(token) {
                tokenMatched = true
                matchedFields.insert(.folder)
                totalScore += 3.0
            }

            if !normNotes.isEmpty && normNotes.contains(token) {
                tokenMatched = true
                matchedFields.insert(.notes)
                totalScore += 2.5
            }

            for (index, pageText) in normPages.enumerated() {
                if pageText.contains(token) {
                    tokenMatched = true
                    matchedFields.insert(.ocrText)
                    matchedPages.insert(index)
                    totalScore += 3.5
                    if firstOCRSnippet == nil {
                        firstOCRSnippet = extractSnippet(
                            originalText: document.pages[index].ocrText,
                            token: token
                        )
                    }
                }
            }

            // All query tokens must match somewhere in the document.
            if !tokenMatched {
                return nil
            }
        }

        return SearchHit(
            document: document,
            score: totalScore,
            matchedFields: matchedFields,
            matchedPageIndices: matchedPages.sorted(),
            snippet: firstOCRSnippet
        )
    }

    private func tokenize(_ query: String) -> [String] {
        normalize(query)
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    private func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func extractSnippet(originalText: String, token: String, radius: Int = 36) -> String {
        let compact = originalText
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        guard let range = compact.range(
            of: token,
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        ) else {
            return String(compact.prefix(radius * 2))
        }

        let start = compact.index(range.lowerBound, offsetBy: -radius, limitedBy: compact.startIndex) ?? compact.startIndex
        let end = compact.index(range.upperBound, offsetBy: radius, limitedBy: compact.endIndex) ?? compact.endIndex

        var snippet = String(compact[start..<end])
        if start > compact.startIndex { snippet = "…" + snippet }
        if end < compact.endIndex { snippet += "…" }
        return snippet
    }
}
