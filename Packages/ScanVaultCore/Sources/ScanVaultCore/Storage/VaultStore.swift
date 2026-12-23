import Foundation

public enum VaultStoreError: Error, LocalizedError, Sendable {
    case folderNotFound(UUID)
    case documentNotFound(UUID)
    case pageNotFound(UUID)
    case emptyName
    case imageNotFound(URL)

    public var errorDescription: String? {
        switch self {
        case .folderNotFound(let id): return "Folder not found: \(id)"
        case .documentNotFound(let id): return "Document not found: \(id)"
        case .pageNotFound(let id): return "Page not found: \(id)"
        case .emptyName: return "Name cannot be empty."
        case .imageNotFound(let url): return "Page image file missing at \(url.path)."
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
    private let pagesRootURL: URL
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let searchIndex = SearchIndex()

    private var manifest: VaultManifest

    public init(rootURL: URL, fileManager: FileManager = .default) throws {
        self.rootURL = rootURL
        self.manifestURL = rootURL.appendingPathComponent("vault.json", isDirectory: false)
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

        if fileManager.fileExists(atPath: manifestURL.path) {
            let data = try Data(contentsOf: manifestURL)
            self.manifest = try decoder.decode(VaultManifest.self, from: data)
        } else {
            self.manifest = VaultManifest()
            let data = try encoder.encode(self.manifest)
            try data.write(to: manifestURL, options: .atomic)
        }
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
        manifest.folders.append(folder)
        try persist()
        return folder
    }

    @discardableResult
    public func renameFolder(id: UUID, newName: String, iconName: String? = nil) throws -> VaultFolder {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw VaultStoreError.emptyName }
        guard let idx = manifest.folders.firstIndex(where: { $0.id == id }) else {
            throw VaultStoreError.folderNotFound(id)
        }
        manifest.folders[idx].name = trimmed
        if let iconName {
            manifest.folders[idx].iconName = iconName
        }
        manifest.folders[idx].updatedAt = Date()
        try persist()
        return manifest.folders[idx]
    }

    /// Deletes a folder and moves any documents inside it to Unfiled (`folderID = nil`).
    public func deleteFolder(id: UUID) throws {
        guard let idx = manifest.folders.firstIndex(where: { $0.id == id }) else {
            throw VaultStoreError.folderNotFound(id)
        }
        manifest.folders.remove(at: idx)
        for docIdx in manifest.documents.indices where manifest.documents[docIdx].folderID == id {
            manifest.documents[docIdx].folderID = nil
            manifest.documents[docIdx].updatedAt = Date()
        }
        try persist()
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
        for imageData in pageImages {
            let page = ScannedPage(filter: defaultFilter)
            let fileURL = docDir.appendingPathComponent(page.imageFileName, isDirectory: false)
            try imageData.write(to: fileURL, options: .atomic)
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
        manifest.documents.append(doc)
        do {
            try persist()
        } catch {
            manifest.documents.removeAll { $0.id == docID }
            try? fileManager.removeItem(at: docDir)
            throw error
        }
        return doc
    }

    @discardableResult
    public func updateDocumentMetadata(
        id: UUID,
        title: String? = nil,
        tags: [String]? = nil,
        notes: String? = nil
    ) throws -> ScannedDocument {
        guard let idx = manifest.documents.firstIndex(where: { $0.id == id }) else {
            throw VaultStoreError.documentNotFound(id)
        }
        if let title {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw VaultStoreError.emptyName }
            manifest.documents[idx].title = trimmed
        }
        if let tags {
            manifest.documents[idx].tags = ScannedDocument.normalizeTags(tags)
        }
        if let notes {
            manifest.documents[idx].notes = notes
        }
        manifest.documents[idx].updatedAt = Date()
        try persist()
        return manifest.documents[idx]
    }

    @discardableResult
    public func moveDocument(id: UUID, toFolder folderID: UUID?) throws -> ScannedDocument {
        guard let idx = manifest.documents.firstIndex(where: { $0.id == id }) else {
            throw VaultStoreError.documentNotFound(id)
        }
        if let folderID, !manifest.folders.contains(where: { $0.id == folderID }) {
            throw VaultStoreError.folderNotFound(folderID)
        }
        manifest.documents[idx].folderID = folderID
        manifest.documents[idx].updatedAt = Date()
        try persist()
        return manifest.documents[idx]
    }

    public func deleteDocument(id: UUID) throws {
        guard let idx = manifest.documents.firstIndex(where: { $0.id == id }) else {
            throw VaultStoreError.documentNotFound(id)
        }
        let removed = manifest.documents.remove(at: idx)
        do {
            try persist()
        } catch {
            manifest.documents.insert(removed, at: idx)
            throw error
        }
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
        guard let idx = manifest.documents.firstIndex(where: { $0.id == documentID }) else {
            throw VaultStoreError.documentNotFound(documentID)
        }
        let docDir = documentPagesDirectory(documentID: documentID)
        try fileManager.createDirectory(at: docDir, withIntermediateDirectories: true)

        for data in images {
            let page = ScannedPage(filter: filter)
            let url = docDir.appendingPathComponent(page.imageFileName, isDirectory: false)
            try data.write(to: url, options: .atomic)
            manifest.documents[idx].pages.append(page)
        }
        manifest.documents[idx].updatedAt = Date()
        try persist()
        return manifest.documents[idx]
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
        guard let docIdx = manifest.documents.firstIndex(where: { $0.id == documentID }) else {
            throw VaultStoreError.documentNotFound(documentID)
        }
        guard let pageIdx = manifest.documents[docIdx].pages.firstIndex(where: { $0.id == pageID }) else {
            throw VaultStoreError.pageNotFound(pageID)
        }
        if let filter {
            manifest.documents[docIdx].pages[pageIdx].filter = filter
        }
        if let cropRect {
            manifest.documents[docIdx].pages[pageIdx].cropRect = cropRect
        }
        if let perspectiveQuadUpdate = perspectiveQuad {
            if let quad = perspectiveQuadUpdate, !quad.isFull {
                manifest.documents[docIdx].pages[pageIdx].perspectiveQuad = quad.normalized()
            } else {
                manifest.documents[docIdx].pages[pageIdx].perspectiveQuad = nil
            }
        }
        if let rotationQuarterTurns {
            manifest.documents[docIdx].pages[pageIdx].rotationQuarterTurns = ((rotationQuarterTurns % 4) + 4) % 4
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
        }
        manifest.documents[docIdx].updatedAt = Date()
        try persist()
        return manifest.documents[docIdx]
    }

    @discardableResult
    public func reorderPages(documentID: UUID, orderedPageIDs: [UUID]) throws -> ScannedDocument {
        guard let docIdx = manifest.documents.firstIndex(where: { $0.id == documentID }) else {
            throw VaultStoreError.documentNotFound(documentID)
        }
        let currentPages = manifest.documents[docIdx].pages
        let lookup = Dictionary(uniqueKeysWithValues: currentPages.map { ($0.id, $0) })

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
        try persist()
        return manifest.documents[docIdx]
    }

    @discardableResult
    public func deletePage(documentID: UUID, pageID: UUID) throws -> ScannedDocument {
        guard let docIdx = manifest.documents.firstIndex(where: { $0.id == documentID }) else {
            throw VaultStoreError.documentNotFound(documentID)
        }
        guard let pageIdx = manifest.documents[docIdx].pages.firstIndex(where: { $0.id == pageID }) else {
            throw VaultStoreError.pageNotFound(pageID)
        }
        let removed = manifest.documents[docIdx].pages.remove(at: pageIdx)
        let previousUpdatedAt = manifest.documents[docIdx].updatedAt
        manifest.documents[docIdx].updatedAt = Date()
        do {
            try persist()
        } catch {
            manifest.documents[docIdx].pages.insert(removed, at: pageIdx)
            manifest.documents[docIdx].updatedAt = previousUpdatedAt
            throw error
        }
        let fileURL = imageURL(for: removed, in: documentID)
        if fileManager.fileExists(atPath: fileURL.path) {
            try? fileManager.removeItem(at: fileURL)
        }
        return manifest.documents[docIdx]
    }

    // MARK: - Page Images & PDF Export Inputs

    public func imageURL(for page: ScannedPage, in documentID: UUID) -> URL {
        // Strip any path components to prevent path traversal from untrusted manifest data.
        let safeFileName = Self.safePageFileName(page.imageFileName, fallbackPageID: page.id)
        return documentPagesDirectory(documentID: documentID)
            .appendingPathComponent(safeFileName, isDirectory: false)
    }

    public static func safePageFileName(_ raw: String, fallbackPageID: UUID) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != ".." else {
            return "\(fallbackPageID.uuidString).jpg"
        }
        let base = (trimmed as NSString).lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty || base == "." || base == ".." || base.contains("/") || base.contains("\\") {
            return "\(fallbackPageID.uuidString).jpg"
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
        let url = imageURL(for: page, in: documentID)
        guard fileManager.fileExists(atPath: url.path) else {
            throw VaultStoreError.imageNotFound(url)
        }
        return try Data(contentsOf: url)
    }

    public func pdfInputs(for documentID: UUID) throws -> [PDFPageInput] {
        guard let doc = document(id: documentID) else {
            throw VaultStoreError.documentNotFound(documentID)
        }
        return try doc.pages.map { page in
            let url = imageURL(for: page, in: documentID)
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

    // MARK: - Full-Text Search

    public func search(
        query: String,
        folderFilter: FolderFilter = .all,
        requiredTag: String? = nil
    ) -> [SearchHit] {
        searchIndex.search(
            query: query,
            in: manifest.documents,
            folders: manifest.folders,
            folderFilter: folderFilter,
            requiredTag: requiredTag
        )
    }

    // MARK: - Persistence

    private func documentPagesDirectory(documentID: UUID) -> URL {
        pagesRootURL.appendingPathComponent(documentID.uuidString, isDirectory: true)
    }

    private func persist() throws {
        let data = try encoder.encode(manifest)
        try data.write(to: manifestURL, options: .atomic)
    }
}
