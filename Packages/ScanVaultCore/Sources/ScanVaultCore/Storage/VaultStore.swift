import Foundation

public enum VaultStoreError: Error, LocalizedError, Sendable {
    case folderNotFound(UUID)
    case documentNotFound(UUID)
    case pageNotFound(UUID)
    case emptyName
    case imageNotFound(URL)
    case invalidPath(String)
    case invalidPerspectiveQuad
    case corruptedManifest(String)

    public var errorDescription: String? {
        switch self {
        case .folderNotFound(let id): return "Folder not found: \(id)"
        case .documentNotFound(let id): return "Document not found: \(id)"
        case .pageNotFound(let id): return "Page not found: \(id)"
        case .emptyName: return "Name cannot be empty."
        case .imageNotFound(let url): return "Page image file missing at \(url.path)."
        case .invalidPath(let path): return "Resolved file path escapes vault boundary: \(path)"
        case .invalidPerspectiveQuad: return "Perspective quadrilateral is invalid or degenerate."
        case .corruptedManifest(let reason): return "Vault manifest is corrupted and could not be recovered: \(reason)"
        }
    }
}

private struct VaultManifest: Codable, Sendable {
    var schemaVersion: Int = 1
    var folders: [VaultFolder] = []
    var documents: [ScannedDocument] = []
}

/// Offline JSON + FileManager storage engine for ScanVault folders, documents, and page images.
public actor VaultStore {
    public let rootURL: URL
    private let manifestURL: URL
    private let backupManifestURL: URL
    private let pagesRootURL: URL
    private let canonicalPagesRootPath: String
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let searchIndex = SearchIndex()

    private var manifest: VaultManifest
    private var preparedSearchCache: [UUID: SearchIndex.PreparedDocument] = [:]

    public init(rootURL: URL, fileManager: FileManager = .default) throws {
        self.rootURL = rootURL
        self.manifestURL = rootURL.appendingPathComponent("vault.json", isDirectory: false)
        self.backupManifestURL = rootURL.appendingPathComponent("vault.json.bak", isDirectory: false)
        self.pagesRootURL = rootURL.appendingPathComponent("pages", isDirectory: true)
        self.fileManager = fileManager

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder

        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: pagesRootURL, withIntermediateDirectories: true)
        self.canonicalPagesRootPath = pagesRootURL.resolvingSymlinksInPath().path

        if fileManager.fileExists(atPath: manifestURL.path) {
            do {
                let data = try Data(contentsOf: manifestURL)
                self.manifest = try decoder.decode(VaultManifest.self, from: data)
            } catch let primaryError {
                // Attempt automatic recovery from rolling backup if primary manifest is corrupted.
                if fileManager.fileExists(atPath: backupManifestURL.path),
                   let backupData = try? Data(contentsOf: backupManifestURL),
                   let recovered = try? decoder.decode(VaultManifest.self, from: backupData) {
                    let quarantineName = "vault.corrupted-\(Int(Date().timeIntervalSince1970)).json"
                    let quarantineURL = rootURL.appendingPathComponent(quarantineName, isDirectory: false)
                    try? fileManager.moveItem(at: manifestURL, to: quarantineURL)
                    self.manifest = recovered
                    let restoredData = try encoder.encode(recovered)
                    try Self.writeProtectedData(restoredData, to: manifestURL)
                } else {
                    throw VaultStoreError.corruptedManifest(primaryError.localizedDescription)
                }
            }
        } else if fileManager.fileExists(atPath: backupManifestURL.path),
                  let backupData = try? Data(contentsOf: backupManifestURL),
                  let recovered = try? decoder.decode(VaultManifest.self, from: backupData) {
            self.manifest = recovered
            let restoredData = try encoder.encode(recovered)
            try Self.writeProtectedData(restoredData, to: manifestURL)
        } else {
            self.manifest = VaultManifest()
            let data = try encoder.encode(self.manifest)
            try Self.writeProtectedData(data, to: manifestURL)
        }

        var initialCache: [UUID: SearchIndex.PreparedDocument] = [:]
        initialCache.reserveCapacity(self.manifest.documents.count)
        for doc in self.manifest.documents {
            initialCache[doc.id] = searchIndex.prepare(doc)
        }
        self.preparedSearchCache = initialCache
    }

    /// Default vault location inside the app's Documents directory.
    public static func defaultRootURL() -> URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("ScanVaultData", isDirectory: true)
    }

    // MARK: - Folders

    public func listFolders() -> [VaultFolder] {
        manifest.folders.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    @discardableResult
    public func createFolder(name: String, iconName: String = "folder") throws -> VaultFolder {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw VaultStoreError.emptyName }
        let folder = VaultFolder(name: trimmed, iconName: iconName)
        return try mutateManifest { manifest in
            manifest.folders.append(folder)
            return folder
        }
    }

    @discardableResult
    public func renameFolder(id: UUID, newName: String, iconName: String? = nil) throws -> VaultFolder {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw VaultStoreError.emptyName }
        return try mutateManifest { manifest in
            guard let idx = manifest.folders.firstIndex(where: { $0.id == id }) else {
                throw VaultStoreError.folderNotFound(id)
            }
            manifest.folders[idx].name = trimmed
            if let iconName {
                manifest.folders[idx].iconName = iconName
            }
            manifest.folders[idx].updatedAt = Date()
            return manifest.folders[idx]
        }
    }

    /// Deletes a folder and moves any documents inside it to Unfiled (`folderID = nil`).
    public func deleteFolder(id: UUID) throws {
        var affectedDocs: [ScannedDocument] = []
        try mutateManifest { manifest in
            guard let idx = manifest.folders.firstIndex(where: { $0.id == id }) else {
                throw VaultStoreError.folderNotFound(id)
            }
            manifest.folders.remove(at: idx)
            for docIdx in manifest.documents.indices where manifest.documents[docIdx].folderID == id {
                manifest.documents[docIdx].folderID = nil
                manifest.documents[docIdx].updatedAt = Date()
                affectedDocs.append(manifest.documents[docIdx])
            }
        }
        for doc in affectedDocs {
            preparedSearchCache[doc.id] = searchIndex.prepare(doc)
        }
    }

    // MARK: - Documents

    public func listDocuments(in filter: FolderFilter = .all) -> [ScannedDocument] {
        let docs: [ScannedDocument]
        switch filter {
        case .all:
            docs = manifest.documents
        case .unfiled:
            docs = manifest.documents.filter { $0.folderID == nil }
        case .folder(let folderID):
            docs = manifest.documents.filter { $0.folderID == folderID }
        }
        return docs.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func document(id: UUID) -> ScannedDocument? {
        manifest.documents.first { $0.id == id }
    }

    public func allTags() -> [String] {
        var seen = Set<String>()
        var tags: [String] = []
        for doc in manifest.documents {
            for tag in doc.tags {
                let key = tag.lowercased()
                if seen.insert(key).inserted {
                    tags.append(tag)
                }
            }
        }
        return tags.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// Creates a new document and persists initial page image payloads to disk.
    @discardableResult
    public func createDocument(
        title: String,
        folderID: UUID? = nil,
        tags: [String] = [],
        notes: String = "",
        pageImages: [Data] = [],
        defaultFilter: DocumentFilter = .original
    ) throws -> ScannedDocument {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw VaultStoreError.emptyName }
        if let folderID, !manifest.folders.contains(where: { $0.id == folderID }) {
            throw VaultStoreError.folderNotFound(folderID)
        }

        let docID = UUID()
        let docDir = documentPagesDirectory(documentID: docID)
        try fileManager.createDirectory(at: docDir, withIntermediateDirectories: true)

        var pages: [ScannedPage] = []
        pages.reserveCapacity(pageImages.count)
        do {
            for imageData in pageImages {
                let page = ScannedPage(filter: defaultFilter)
                let fileURL = try validatedImageURL(for: page, in: docID)
                try Self.writeProtectedData(imageData, to: fileURL)
                pages.append(page)
            }

            let doc = ScannedDocument(
                id: docID,
                title: trimmed,
                folderID: folderID,
                tags: tags,
                pages: pages,
                notes: notes
            )
            let saved = try mutateManifest { manifest in
                manifest.documents.append(doc)
                return doc
            }
            preparedSearchCache[saved.id] = searchIndex.prepare(saved)
            return saved
        } catch {
            try? fileManager.removeItem(at: docDir)
            throw error
        }
    }

    @discardableResult
    public func updateDocumentMetadata(
        id: UUID,
        title: String? = nil,
        tags: [String]? = nil,
        notes: String? = nil
    ) throws -> ScannedDocument {
        if let title {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw VaultStoreError.emptyName }
        }
        let updated = try mutateManifest { manifest in
            guard let idx = manifest.documents.firstIndex(where: { $0.id == id }) else {
                throw VaultStoreError.documentNotFound(id)
            }
            if let title {
                manifest.documents[idx].title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let tags {
                manifest.documents[idx].tags = ScannedDocument.normalizeTags(tags)
            }
            if let notes {
                manifest.documents[idx].notes = notes
            }
            manifest.documents[idx].updatedAt = Date()
            return manifest.documents[idx]
        }
        preparedSearchCache[updated.id] = searchIndex.prepare(updated)
        return updated
    }

    @discardableResult
    public func moveDocument(id: UUID, toFolder folderID: UUID?) throws -> ScannedDocument {
        let updated = try mutateManifest { manifest in
            guard let idx = manifest.documents.firstIndex(where: { $0.id == id }) else {
                throw VaultStoreError.documentNotFound(id)
            }
            if let folderID, !manifest.folders.contains(where: { $0.id == folderID }) {
                throw VaultStoreError.folderNotFound(folderID)
            }
            manifest.documents[idx].folderID = folderID
            manifest.documents[idx].updatedAt = Date()
            return manifest.documents[idx]
        }
        preparedSearchCache[updated.id] = searchIndex.prepare(updated)
        return updated
    }

    public func deleteDocument(id: UUID) throws {
        try mutateManifest { manifest in
            guard let idx = manifest.documents.firstIndex(where: { $0.id == id }) else {
                throw VaultStoreError.documentNotFound(id)
            }
            manifest.documents.remove(at: idx)
        }
        preparedSearchCache.removeValue(forKey: id)
        let docDir = documentPagesDirectory(documentID: id)
        if fileManager.fileExists(atPath: docDir.path) {
            try? fileManager.removeItem(at: docDir)
        }
    }

    // MARK: - Pages

    @discardableResult
    public func appendPages(
        to documentID: UUID,
        images: [Data],
        filter: DocumentFilter = .original
    ) throws -> ScannedDocument {
        guard manifest.documents.contains(where: { $0.id == documentID }) else {
            throw VaultStoreError.documentNotFound(documentID)
        }
        let docDir = documentPagesDirectory(documentID: documentID)
        try fileManager.createDirectory(at: docDir, withIntermediateDirectories: true)

        var newPages: [ScannedPage] = []
        var writtenURLs: [URL] = []
        newPages.reserveCapacity(images.count)
        writtenURLs.reserveCapacity(images.count)

        do {
            for data in images {
                let page = ScannedPage(filter: filter)
                let url = try validatedImageURL(for: page, in: documentID)
                try Self.writeProtectedData(data, to: url)
                writtenURLs.append(url)
                newPages.append(page)
            }

            let updated = try mutateManifest { manifest in
                guard let idx = manifest.documents.firstIndex(where: { $0.id == documentID }) else {
                    throw VaultStoreError.documentNotFound(documentID)
                }
                manifest.documents[idx].pages.append(contentsOf: newPages)
                manifest.documents[idx].updatedAt = Date()
                return manifest.documents[idx]
            }
            preparedSearchCache[updated.id] = searchIndex.prepare(updated)
            return updated
        } catch {
            for url in writtenURLs {
                try? fileManager.removeItem(at: url)
            }
            throw error
        }
    }

    @discardableResult
    public func updatePage(
        documentID: UUID,
        pageID: UUID,
        filter: DocumentFilter? = nil,
        cropRect: CropRect? = nil,
        perspectiveQuad: PerspectiveQuad?? = nil,
        rotationQuarterTurns: Int? = nil,
        ocrText: String? = nil,
        ocrBlocks: [OCRTextBlock]? = nil
    ) throws -> ScannedDocument {
        var resolvedQuadUpdate: PerspectiveQuad?? = nil
        if let perspectiveQuadUpdate = perspectiveQuad {
            if let quad = perspectiveQuadUpdate {
                let normalized = quad.normalized()
                guard normalized.isValid else {
                    throw VaultStoreError.invalidPerspectiveQuad
                }
                resolvedQuadUpdate = .some(normalized.isFull ? nil : normalized)
            } else {
                resolvedQuadUpdate = .some(nil)
            }
        }

        let updated = try mutateManifest { manifest in
            guard let docIdx = manifest.documents.firstIndex(where: { $0.id == documentID }) else {
                throw VaultStoreError.documentNotFound(documentID)
            }
            guard let pageIdx = manifest.documents[docIdx].pages.firstIndex(where: { $0.id == pageID }) else {
                throw VaultStoreError.pageNotFound(pageID)
            }
            var geometryChanged = false

            if let filter {
                manifest.documents[docIdx].pages[pageIdx].filter = filter
            }
            if let cropRect {
                if manifest.documents[docIdx].pages[pageIdx].cropRect != cropRect {
                    geometryChanged = true
                }
                manifest.documents[docIdx].pages[pageIdx].cropRect = cropRect
            }
            if let resolvedQuadUpdate {
                if manifest.documents[docIdx].pages[pageIdx].perspectiveQuad != resolvedQuadUpdate {
                    geometryChanged = true
                }
                manifest.documents[docIdx].pages[pageIdx].perspectiveQuad = resolvedQuadUpdate
            }
            if let rotationQuarterTurns {
                let normalizedTurns = ((rotationQuarterTurns % 4) + 4) % 4
                if manifest.documents[docIdx].pages[pageIdx].rotationQuarterTurns != normalizedTurns {
                    geometryChanged = true
                }
                manifest.documents[docIdx].pages[pageIdx].rotationQuarterTurns = normalizedTurns
            }
            if let ocrText {
                manifest.documents[docIdx].pages[pageIdx].ocrText = ocrText
                manifest.documents[docIdx].pages[pageIdx].ocrUpdatedAt = Date()
            }
            if let ocrBlocks {
                manifest.documents[docIdx].pages[pageIdx].ocrBlocks = ocrBlocks
                if ocrText == nil {
                    manifest.documents[docIdx].pages[pageIdx].ocrUpdatedAt = Date()
                }
            } else if geometryChanged {
                // Geometry changed without refreshed OCR blocks; clear stale bounding boxes so
                // searchable PDF export never overlays misaligned invisible text.
                manifest.documents[docIdx].pages[pageIdx].ocrBlocks = []
            }
            manifest.documents[docIdx].updatedAt = Date()
            return manifest.documents[docIdx]
        }
        preparedSearchCache[updated.id] = searchIndex.prepare(updated)
        return updated
    }

    @discardableResult
    public func reorderPages(documentID: UUID, orderedPageIDs: [UUID]) throws -> ScannedDocument {
        let updated = try mutateManifest { manifest in
            guard let docIdx = manifest.documents.firstIndex(where: { $0.id == documentID }) else {
                throw VaultStoreError.documentNotFound(documentID)
            }
            let currentPages = manifest.documents[docIdx].pages
            let lookup = Dictionary(
                currentPages.map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first }
            )

            var reordered: [ScannedPage] = []
            var used = Set<UUID>()
            for id in orderedPageIDs {
                if let page = lookup[id], used.insert(id).inserted {
                    reordered.append(page)
                }
            }
            // Preserve any pages not explicitly referenced at the end.
            for page in currentPages where !used.contains(page.id) {
                reordered.append(page)
            }

            manifest.documents[docIdx].pages = reordered
            manifest.documents[docIdx].updatedAt = Date()
            return manifest.documents[docIdx]
        }
        preparedSearchCache[updated.id] = searchIndex.prepare(updated)
        return updated
    }

    @discardableResult
    public func deletePage(documentID: UUID, pageID: UUID) throws -> ScannedDocument {
        var removedPage: ScannedPage?
        let updated = try mutateManifest { manifest in
            guard let docIdx = manifest.documents.firstIndex(where: { $0.id == documentID }) else {
                throw VaultStoreError.documentNotFound(documentID)
            }
            guard let pageIdx = manifest.documents[docIdx].pages.firstIndex(where: { $0.id == pageID }) else {
                throw VaultStoreError.pageNotFound(pageID)
            }
            removedPage = manifest.documents[docIdx].pages.remove(at: pageIdx)
            manifest.documents[docIdx].updatedAt = Date()
            return manifest.documents[docIdx]
        }
        preparedSearchCache[updated.id] = searchIndex.prepare(updated)
        if let removed = removedPage,
           let fileURL = try? validatedImageURL(for: removed, in: documentID),
           fileManager.fileExists(atPath: fileURL.path) {
            try? fileManager.removeItem(at: fileURL)
        }
        return updated
    }

    // MARK: - Page Images & PDF Export Inputs

    public func imageURL(for page: ScannedPage, in documentID: UUID) -> URL {
        // Strip any path components to prevent path traversal from untrusted manifest data.
        let safeFileName = Self.safePageFileName(page.imageFileName, fallbackPageID: page.id)
        return documentPagesDirectory(documentID: documentID)
            .appendingPathComponent(safeFileName, isDirectory: false)
    }

    public static func safePageFileName(_ raw: String, fallbackPageID: UUID) -> String {
        let fallback = "\(fallbackPageID.uuidString).jpg"
        guard !raw.contains("\0"),
              !raw.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            return fallback
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != ".." else {
            return fallback
        }
        let base = (trimmed as NSString).lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty
            || base == "."
            || base == ".."
            || base.hasPrefix(".")
            || base.contains("/")
            || base.contains("\\")
            || base.contains("\0") {
            return fallback
        }
        return base
    }

    public func loadPageImageData(documentID: UUID, pageID: UUID) throws -> Data {
        guard let doc = document(id: documentID) else {
            throw VaultStoreError.documentNotFound(documentID)
        }
        guard let page = doc.pages.first(where: { $0.id == pageID }) else {
            throw VaultStoreError.pageNotFound(pageID)
        }
        let url = try validatedImageURL(for: page, in: documentID)
        guard fileManager.fileExists(atPath: url.path) else {
            throw VaultStoreError.imageNotFound(url)
        }
        return try Data(contentsOf: url)
    }

    /// Loads in-memory `PDFPageInput` values for all pages of `documentID`.
    public func pdfInputs(for documentID: UUID) throws -> [PDFPageInput] {
        guard let doc = document(id: documentID) else {
            throw VaultStoreError.documentNotFound(documentID)
        }
        return try doc.pages.map { page in
            let url = try validatedImageURL(for: page, in: documentID)
            guard fileManager.fileExists(atPath: url.path) else {
                throw VaultStoreError.imageNotFound(url)
            }
            let data = try Data(contentsOf: url)
            return PDFPageInput(
                imageData: data,
                filter: page.filter,
                cropRect: page.cropRect,
                perspectiveQuad: page.perspectiveQuad,
                rotationQuarterTurns: page.rotationQuarterTurns,
                ocrBlocks: page.ocrBlocks
            )
        }
    }

    /// Returns file-backed `PDFPageInput` descriptors so `PDFGenerator` streams one page from disk
    /// at a time inside an `autoreleasepool` without pre-loading all pages into RAM.
    public func pdfStreamingInputs(for documentID: UUID) throws -> [PDFPageInput] {
        guard let doc = document(id: documentID) else {
            throw VaultStoreError.documentNotFound(documentID)
        }
        return try doc.pages.map { page in
            let url = try validatedImageURL(for: page, in: documentID)
            guard fileManager.fileExists(atPath: url.path) else {
                throw VaultStoreError.imageNotFound(url)
            }
            return PDFPageInput(
                imageURL: url,
                filter: page.filter,
                cropRect: page.cropRect,
                perspectiveQuad: page.perspectiveQuad,
                rotationQuarterTurns: page.rotationQuarterTurns,
                ocrBlocks: page.ocrBlocks
            )
        }
    }

    // MARK: - Full-Text Search

    public func search(
        query: String,
        folderFilter: FolderFilter = .all,
        requiredTag: String? = nil
    ) -> [SearchHit] {
        let preparedDocs = manifest.documents.map { doc in
            preparedSearchCache[doc.id] ?? searchIndex.prepare(doc)
        }
        return searchIndex.search(
            query: query,
            inPrepared: preparedDocs,
            folders: manifest.folders,
            folderFilter: folderFilter,
            requiredTag: requiredTag
        )
    }

    // MARK: - Persistence

    private func documentPagesDirectory(documentID: UUID) -> URL {
        pagesRootURL.appendingPathComponent(documentID.uuidString, isDirectory: true)
    }

    private func validatedImageURL(for page: ScannedPage, in documentID: UUID) throws -> URL {
        let candidate = imageURL(for: page, in: documentID)
        let resolvedPath = candidate.resolvingSymlinksInPath().path
        let requiredPrefix = canonicalPagesRootPath.hasSuffix("/")
            ? canonicalPagesRootPath
            : canonicalPagesRootPath + "/"
        guard resolvedPath.hasPrefix(requiredPrefix) else {
            throw VaultStoreError.invalidPath(resolvedPath)
        }
        return candidate
    }

    private func mutateManifest<T>(_ body: (inout VaultManifest) throws -> T) throws -> T {
        let snapshot = manifest
        do {
            let result = try body(&manifest)
            try persist()
            return result
        } catch {
            manifest = snapshot
            throw error
        }
    }

    private func persist() throws {
        let data = try encoder.encode(manifest)
        // Rotate current valid manifest into rolling backup before atomic replacement.
        if fileManager.fileExists(atPath: manifestURL.path),
           let currentData = try? Data(contentsOf: manifestURL) {
            try? Self.writeProtectedData(currentData, to: backupManifestURL)
        }
        try Self.writeProtectedData(data, to: manifestURL)
    }

    private static func writeProtectedData(_ data: Data, to url: URL) throws {
        #if os(iOS)
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
        let options: Data.WritingOptions = [.atomic]
        #endif
        try data.write(to: url, options: options)
    }
}
