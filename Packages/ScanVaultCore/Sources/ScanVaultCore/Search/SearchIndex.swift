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
    /// Pre-normalized document representation enabling fast repeated searches without re-folding
    /// Unicode strings for every document on every keystroke.
    public struct PreparedDocument: Sendable {
        public let document: ScannedDocument
        let normTitle: String
        let compactTitle: String
        let normTags: [String]
        let normNotes: String
        let compactNotes: String
        let normPages: [String]
        let compactPages: [String]

        public init(document: ScannedDocument) {
            self.document = document
            let normTitle = SearchIndex.normalize(document.title)
            self.normTitle = normTitle
            self.compactTitle = SearchIndex.stripWhitespace(normTitle)
            self.normTags = document.tags.map { SearchIndex.normalize($0) }
            let normNotes = SearchIndex.normalize(document.notes)
            self.normNotes = normNotes
            self.compactNotes = SearchIndex.stripWhitespace(normNotes)
            var normPages: [String] = []
            var compactPages: [String] = []
            normPages.reserveCapacity(document.pages.count)
            compactPages.reserveCapacity(document.pages.count)
            for page in document.pages {
                let norm = SearchIndex.normalize(page.ocrText)
                normPages.append(norm)
                compactPages.append(SearchIndex.stripWhitespace(norm))
            }
            self.normPages = normPages
            self.compactPages = compactPages
        }
    }

    public init() {}

    /// Builds a pre-normalized search record for `document`.
    public func prepare(_ document: ScannedDocument) -> PreparedDocument {
        PreparedDocument(document: document)
    }

    /// Searches `documents` with optional query string, folder filter, and tag filter.
    /// Multi-word queries require every token to match at least one indexed field.
    public func search(
        query: String,
        in documents: [ScannedDocument],
        folders: [VaultFolder] = [],
        folderFilter: FolderFilter = .all,
        requiredTag: String? = nil
    ) -> [SearchHit] {
        let prepared = documents.map { PreparedDocument(document: $0) }
        return search(
            query: query,
            inPrepared: prepared,
            folders: folders,
            folderFilter: folderFilter,
            requiredTag: requiredTag
        )
    }

    /// Searches pre-normalized `PreparedDocument` records with optional query string, folder filter, and tag filter.
    public func search(
        query: String,
        inPrepared preparedDocs: [PreparedDocument],
        folders: [VaultFolder] = [],
        folderFilter: FolderFilter = .all,
        requiredTag: String? = nil
    ) -> [SearchHit] {
        let folderLookup = Dictionary(
            folders.map { ($0.id, Self.normalize($0.name)) },
            uniquingKeysWith: { first, _ in first }
        )
        let normalizedRequiredTag = requiredTag.map { Self.normalize($0) }

        let filteredDocs = preparedDocs.filter { entry in
            let doc = entry.document
            switch folderFilter {
            case .all:
                break
            case .unfiled:
                if doc.folderID != nil { return false }
            case .folder(let id):
                if doc.folderID != id { return false }
            }

            if let tagFilter = normalizedRequiredTag, !tagFilter.isEmpty {
                if !entry.normTags.contains(tagFilter) { return false }
            }
            return true
        }

        let tokens = tokenize(query)
        if tokens.isEmpty {
            return filteredDocs
                .sorted { $0.document.updatedAt > $1.document.updatedAt }
                .map { entry in
                    SearchHit(
                        document: entry.document,
                        score: 0,
                        matchedFields: [],
                        matchedPageIndices: [],
                        snippet: nil
                    )
                }
        }

        var hits: [SearchHit] = []
        for entry in filteredDocs {
            let normFolder = entry.document.folderID.flatMap { folderLookup[$0] } ?? ""
            if let hit = evaluate(entry: entry, normFolder: normFolder, tokens: tokens) {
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
        entry: PreparedDocument,
        normFolder: String,
        tokens: [String]
    ) -> SearchHit? {
        let document = entry.document
        var totalScore: Double = 0
        var matchedFields = Set<SearchMatchField>()
        var matchedPages = Set<Int>()
        var firstOCRSnippet: String?

        for token in tokens {
            var tokenMatched = false
            let useCompactCJK = Self.containsCJK(token)

            if entry.normTitle.contains(token) || (useCompactCJK && entry.compactTitle.contains(token)) {
                tokenMatched = true
                matchedFields.insert(.title)
                totalScore += entry.normTitle == token ? 10.0 : 6.0
            }

            if entry.normTags.contains(where: { $0.contains(token) }) {
                tokenMatched = true
                matchedFields.insert(.tag)
                let exact = entry.normTags.contains(token)
                totalScore += exact ? 8.0 : 4.5
            }

            if !normFolder.isEmpty && normFolder.contains(token) {
                tokenMatched = true
                matchedFields.insert(.folder)
                totalScore += 3.0
            }

            if !entry.normNotes.isEmpty
                && (entry.normNotes.contains(token) || (useCompactCJK && entry.compactNotes.contains(token))) {
                tokenMatched = true
                matchedFields.insert(.notes)
                totalScore += 2.5
            }

            for index in entry.normPages.indices {
                let matchesNormalized = entry.normPages[index].contains(token)
                let matchesCompact = !matchesNormalized && useCompactCJK && entry.compactPages[index].contains(token)
                if matchesNormalized || matchesCompact {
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
        let folded = Self.normalize(query)
        let rawTokens = folded
            .split(whereSeparator: { Self.isQueryDelimiter($0) })
            .map(String.init)
            .filter { !$0.isEmpty }

        // Deduplicate query tokens while preserving order to avoid artificial score inflation.
        var seen = Set<String>()
        var unique: [String] = []
        unique.reserveCapacity(rawTokens.count)
        for token in rawTokens where seen.insert(token).inserted {
            unique.append(token)
        }
        return unique
    }

    static func normalize(_ text: String) -> String {
        let folded = text.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: nil
        )
        return folded
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    private static func stripWhitespace(_ text: String) -> String {
        String(text.filter { !$0.isWhitespace })
    }

    private static func isQueryDelimiter(_ character: Character) -> Bool {
        if character.isWhitespace { return true }
        switch character {
        case ",", ";", "，", "、", "；", "|":
            return true
        default:
            return false
        }
    }

    private static func containsCJK(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x3400...0x4DBF,
                 0x4E00...0x9FFF,
                 0xF900...0xFAFF,
                 0x3040...0x30FF,
                 0xAC00...0xD7AF,
                 0x20000...0x2A6DF:
                return true
            default:
                continue
            }
        }
        return false
    }

    private func extractSnippet(originalText: String, token: String, radius: Int = 36) -> String {
        let compact = originalText
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")

        if let range = compact.range(
            of: token,
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: nil
        ) {
            let start = compact.index(range.lowerBound, offsetBy: -radius, limitedBy: compact.startIndex) ?? compact.startIndex
            let end = compact.index(range.upperBound, offsetBy: radius, limitedBy: compact.endIndex) ?? compact.endIndex

            var snippet = String(compact[start..<end])
            if start > compact.startIndex { snippet = "…" + snippet }
            if end < compact.endIndex { snippet += "…" }
            return snippet
        }

        // Fallback for CJK tokens that matched across an OCR line break / space.
        if let firstChar = token.first,
           let range = compact.range(
               of: String(firstChar),
               options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
               locale: nil
           ) {
            let start = compact.index(range.lowerBound, offsetBy: -radius, limitedBy: compact.startIndex) ?? compact.startIndex
            let end = compact.index(range.upperBound, offsetBy: radius, limitedBy: compact.endIndex) ?? compact.endIndex
            var snippet = String(compact[start..<end])
            if start > compact.startIndex { snippet = "…" + snippet }
            if end < compact.endIndex { snippet += "…" }
            return snippet
        }

        return String(compact.prefix(radius * 2))
    }
}
