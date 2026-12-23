import Foundation
import Observation
import ScanVaultCore
import UIKit

@MainActor
@Observable
final class VaultViewModel {
    private let store: VaultStore
    private let enhancer = DocumentEnhancer()
    private let perspectiveDetector = PerspectiveDetector()
    private let pdfGenerator = PDFGenerator()
    private let ocrService = OCRService()

    var folders: [VaultFolder] = []
    var searchHits: [SearchHit] = []
    var allTags: [String] = []

    var selectedFolderFilter: FolderFilter = .all
    var selectedTag: String? = nil
    var searchQuery: String = ""

    var isBusy: Bool = false
    var busyMessage: String = ""
    var errorMessage: String? = nil
    var statusMessage: String? = nil

    init(store: VaultStore) {
        self.store = store
    }

    static func makeDefault() -> VaultViewModel {
        let primaryURL = VaultStore.defaultRootURL()
        if let store = try? VaultStore(rootURL: primaryURL) {
            return VaultViewModel(store: store)
        }
        // Fallback to an isolated temporary vault if Documents is unavailable or corrupted.
        let fallback = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScanVaultFallback-\(UUID().uuidString)", isDirectory: true)
        if let store = try? VaultStore(rootURL: fallback) {
            let vm = VaultViewModel(store: store)
            vm.errorMessage = "Could not open primary vault storage. Using temporary storage for this session."
            return vm
        }
        preconditionFailure("Unable to initialize ScanVault storage directory.")
    }

    func showStatus(_ message: String) {
        statusMessage = message
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.2))
            if self?.statusMessage == message {
                self?.statusMessage = nil
            }
        }
    }

    func beginLoading(message: String) {
        isBusy = true
        busyMessage = message
    }

    func endLoading() {
        isBusy = false
        busyMessage = ""
    }

    var currentFolderTitle: String {
        switch selectedFolderFilter {
        case .all:
            return "All Scans"
        case .unfiled:
            return "Unfiled"
        case .folder(let id):
            return folders.first(where: { $0.id == id })?.name ?? "Folder"
        }
    }

    func refresh() async {
        folders = await store.listFolders()
        allTags = await store.allTags()
        searchHits = await store.search(
            query: searchQuery,
            folderFilter: selectedFolderFilter,
            requiredTag: selectedTag
        )
    }

    func document(id: UUID) async -> ScannedDocument? {
        await store.document(id: id)
    }

    func folderName(for folderID: UUID?) -> String? {
        guard let folderID else { return nil }
        return folders.first(where: { $0.id == folderID })?.name
    }

    // MARK: - Folders

    func createFolder(name: String, iconName: String = "folder") async {
        do {
            _ = try await store.createFolder(name: name, iconName: iconName)
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func renameFolder(id: UUID, newName: String) async {
        do {
            _ = try await store.renameFolder(id: id, newName: newName)
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteFolder(id: UUID) async {
        do {
            try await store.deleteFolder(id: id)
            if selectedFolderFilter == .folder(id) {
                selectedFolderFilter = .all
            }
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Documents

    @discardableResult
    func createDocument(
        title: String? = nil,
        images: [Data],
        autoOCR: Bool = true
    ) async -> ScannedDocument? {
        guard !images.isEmpty else { return nil }
        isBusy = true
        busyMessage = "Saving scan…"
        defer {
            isBusy = false
            busyMessage = ""
        }

        let resolvedTitle: String
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedTitle = title
        } else {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH:mm"
            resolvedTitle = "Scan \(formatter.string(from: Date()))"
        }

        let targetFolderID: UUID?
        if case .folder(let id) = selectedFolderFilter {
            targetFolderID = id
        } else {
            targetFolderID = nil
        }

        do {
            var doc = try await store.createDocument(
                title: resolvedTitle,
                folderID: targetFolderID,
                pageImages: images,
                defaultFilter: .contrastBoost
            )
            await refresh()

            if autoOCR {
                busyMessage = "Running offline OCR…"
                doc = await performOCRForAllPages(document: doc)
                await refresh()
            }
            return doc
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func appendPages(to documentID: UUID, images: [Data], autoOCR: Bool = true) async -> ScannedDocument? {
        guard !images.isEmpty else { return nil }
        isBusy = true
        busyMessage = "Adding pages…"
        defer {
            isBusy = false
            busyMessage = ""
        }

        do {
            let previousIDs = Set((await store.document(id: documentID))?.pages.map(\.id) ?? [])
            var updated = try await store.appendPages(to: documentID, images: images, filter: .contrastBoost)
            if autoOCR {
                busyMessage = "Running offline OCR…"
                for page in updated.pages where !previousIDs.contains(page.id) {
                    if let doc = await runOCRForSinglePage(documentID: documentID, page: page) {
                        updated = doc
                    }
                }
            }
            await refresh()
            return updated
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func updateDocumentMetadata(
        id: UUID,
        title: String? = nil,
        tags: [String]? = nil,
        notes: String? = nil
    ) async -> ScannedDocument? {
        do {
            let doc = try await store.updateDocumentMetadata(id: id, title: title, tags: tags, notes: notes)
            await refresh()
            return doc
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func moveDocument(id: UUID, toFolder folderID: UUID?) async -> ScannedDocument? {
        do {
            let doc = try await store.moveDocument(id: id, toFolder: folderID)
            await refresh()
            return doc
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func deleteDocument(id: UUID) async {
        do {
            try await store.deleteDocument(id: id)
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Pages

    func updatePage(
        documentID: UUID,
        pageID: UUID,
        filter: DocumentFilter? = nil,
        cropRect: CropRect? = nil,
        perspectiveQuad: PerspectiveQuad?? = nil,
        rotationQuarterTurns: Int? = nil
    ) async -> ScannedDocument? {
        do {
            let doc = try await store.updatePage(
                documentID: documentID,
                pageID: pageID,
                filter: filter,
                cropRect: cropRect,
                perspectiveQuad: perspectiveQuad,
                rotationQuarterTurns: rotationQuarterTurns
            )
            await refresh()
            return doc
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func detectPerspectiveQuad(documentID: UUID, pageID: UUID) async -> PerspectiveQuad? {
        do {
            let data = try await store.loadPageImageData(documentID: documentID, pageID: pageID)
            return try await perspectiveDetector.detectQuad(in: data)
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func reorderPages(documentID: UUID, orderedPageIDs: [UUID]) async -> ScannedDocument? {
        do {
            let doc = try await store.reorderPages(documentID: documentID, orderedPageIDs: orderedPageIDs)
            await refresh()
            return doc
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func deletePage(documentID: UUID, pageID: UUID) async -> ScannedDocument? {
        do {
            let doc = try await store.deletePage(documentID: documentID, pageID: pageID)
            await refresh()
            return doc
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    // MARK: - Preview Rendering

    func renderPreview(
        documentID: UUID,
        page: ScannedPage,
        overrideFilter: DocumentFilter? = nil,
        overrideCrop: CropRect? = nil,
        overridePerspectiveQuad: PerspectiveQuad?? = nil,
        overrideRotation: Int? = nil,
        maxDimension: CGFloat = 1200
    ) async -> UIImage? {
        do {
            let data = try await store.loadPageImageData(documentID: documentID, pageID: page.id)
            let filter = overrideFilter ?? page.filter
            let crop = overrideCrop ?? page.cropRect
            let quad: PerspectiveQuad? = overridePerspectiveQuad ?? page.perspectiveQuad
            let rotation = overrideRotation ?? page.rotationQuarterTurns
            let enhancer = self.enhancer

            return try await Task.detached(priority: .userInitiated) {
                let decoded = try ImageCodec.decodeCGImage(from: data)
                let processed = try enhancer.process(
                    decoded,
                    filter: filter,
                    cropRect: crop,
                    rotationQuarterTurns: rotation,
                    perspectiveQuad: quad
                )
                return UIImage.previewImage(from: processed, maxDimension: maxDimension)
            }.value
        } catch {
            return nil
        }
    }

    // MARK: - Offline OCR

    func runOCR(documentID: UUID, page: ScannedPage) async -> ScannedDocument? {
        isBusy = true
        busyMessage = "Extracting text offline…"
        defer {
            isBusy = false
            busyMessage = ""
        }
        let doc = await runOCRForSinglePage(documentID: documentID, page: page)
        await refresh()
        return doc
    }

    func runOCRForAllPages(documentID: UUID) async -> ScannedDocument? {
        guard let doc = await store.document(id: documentID) else { return nil }
        isBusy = true
        busyMessage = "Extracting text across \(doc.pages.count) page(s)…"
        defer {
            isBusy = false
            busyMessage = ""
        }
        let updated = await performOCRForAllPages(document: doc)
        await refresh()
        return updated
    }

    private func performOCRForAllPages(document: ScannedDocument) async -> ScannedDocument {
        var latest = document
        for page in document.pages {
            if let updated = await runOCRForSinglePage(documentID: document.id, page: page) {
                latest = updated
            }
        }
        return latest
    }

    private func runOCRForSinglePage(documentID: UUID, page: ScannedPage) async -> ScannedDocument? {
        do {
            let data = try await store.loadPageImageData(documentID: documentID, pageID: page.id)
            let enhancer = self.enhancer
            let processed: CGImage = try await Task.detached(priority: .userInitiated) {
                let decoded = try ImageCodec.decodeCGImage(from: data)
                return try enhancer.process(
                    decoded,
                    filter: page.filter,
                    cropRect: page.cropRect,
                    rotationQuarterTurns: page.rotationQuarterTurns,
                    perspectiveQuad: page.perspectiveQuad
                )
            }.value

            let result = try await ocrService.recognizeText(in: processed, configuration: .default)
            return try await store.updatePage(
                documentID: documentID,
                pageID: page.id,
                ocrText: result.fullText,
                ocrBlocks: result.textBlocks
            )
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    // MARK: - Watermark-Free PDF Export

    func exportPDF(documentID: UUID, pageSize: PDFPageSize = .a4) async -> URL? {
        guard let doc = await store.document(id: documentID) else { return nil }
        isBusy = true
        busyMessage = "Building watermark-free PDF…"
        defer {
            isBusy = false
            busyMessage = ""
        }

        do {
            let inputs = try await store.pdfInputs(for: documentID)
            let safeName = sanitizeFilename(doc.title)
            let exportURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(safeName).pdf", isDirectory: false)
            let options = PDFExportOptions(
                pageSize: pageSize,
                title: doc.title,
                keywords: doc.tags
            )
            let generator = self.pdfGenerator
            return try await Task.detached(priority: .userInitiated) {
                try generator.exportPDF(pages: inputs, to: exportURL, options: options)
            }.value
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    private func sanitizeFilename(_ raw: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.controlCharacters)
        let cleaned = raw
            .components(separatedBy: invalid)
            .joined(separator: "-")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        let capped = String(cleaned.prefix(120)).trimmingCharacters(in: .whitespacesAndNewlines)
        return capped.isEmpty ? "ScanVault-Document" : capped
    }
}
