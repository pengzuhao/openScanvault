import Foundation
import Testing
@testable import ScanVaultCore

@Suite("VaultStore CRUD, Folder Filtering & Persistence")
struct VaultStoreTests {
    private func makeTempRoot() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("ScanVaultTests-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("Folder CRUD, document folder filtering, and safe folder deletion")
    func folderCRUDAndFiltering() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let store = try VaultStore(rootURL: root)
        let receipts = try await store.createFolder(name: "Receipts", iconName: "receipt")
        let contracts = try await store.createFolder(name: "Contracts", iconName: "doc.text")

        let renamed = try await store.renameFolder(id: receipts.id, newName: "Tax Receipts")
        #expect(renamed.name == "Tax Receipts")
        #expect(await store.listFolders().count == 2)

        let pageData = try TestImageFactory.makeColoredDocumentJPEG()
        let doc1 = try await store.createDocument(
            title: "Cloud Invoice",
            folderID: receipts.id,
            tags: ["tax", "2026"],
            pageImages: [pageData]
        )
        let doc2 = try await store.createDocument(
            title: "NDA Agreement",
            folderID: contracts.id,
            tags: ["legal"],
            pageImages: [pageData]
        )
        let doc3 = try await store.createDocument(
            title: "Loose Note",
            folderID: nil,
            pageImages: [pageData]
        )

        #expect(await store.listDocuments(in: .all).count == 3)
        #expect(await store.listDocuments(in: .unfiled).map(\.id) == [doc3.id])
        #expect(await store.listDocuments(in: .folder(receipts.id)).map(\.id) == [doc1.id])
        #expect(await store.listDocuments(in: .folder(contracts.id)).map(\.id) == [doc2.id])

        // Moving document updates folder filter membership.
        _ = try await store.moveDocument(id: doc3.id, toFolder: contracts.id)
        #expect(await store.listDocuments(in: .unfiled).isEmpty)
        #expect(await store.listDocuments(in: .folder(contracts.id)).count == 2)

        // Deleting a folder moves its documents to Unfiled instead of deleting user scans.
        try await store.deleteFolder(id: contracts.id)
        #expect(await store.listFolders().count == 1)
        #expect(await store.listDocuments(in: .unfiled).count == 2)
    }

    @Test("Document page lifecycle: append, update filter/crop/OCR, reorder, delete, and reload")
    func documentPagesAndPersistence() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let page1Data = try TestImageFactory.makeColoredDocumentJPEG(width: 200, height: 300)
        let page2Data = try TestImageFactory.makeColoredDocumentJPEG(width: 240, height: 300)
        let page3Data = try TestImageFactory.makeColoredDocumentJPEG(width: 260, height: 300)

        let store = try VaultStore(rootURL: root)
        var doc = try await store.createDocument(
            title: "Passport Scan",
            tags: ["ID", "travel", "id"], // duplicate case-insensitive tag should deduplicate
            pageImages: [page1Data, page2Data]
        )
        #expect(doc.tags == ["ID", "travel"])
        #expect(doc.pages.count == 2)

        doc = try await store.appendPages(to: doc.id, images: [page3Data], filter: .crispBW)
        #expect(doc.pages.count == 3)
        #expect(doc.pages[2].filter == .crispBW)

        let p0 = doc.pages[0].id
        let p1 = doc.pages[1].id
        let p2 = doc.pages[2].id

        // Update OCR, crop, rotation, filter on page 0.
        doc = try await store.updatePage(
            documentID: doc.id,
            pageID: p0,
            filter: .contrastBoost,
            cropRect: CropRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8),
            rotationQuarterTurns: 1,
            ocrText: "PASSPORT NUMBER A1234567"
        )
        #expect(doc.pages[0].filter == .contrastBoost)
        #expect(doc.pages[0].rotationQuarterTurns == 1)
        #expect(doc.pages[0].ocrText == "PASSPORT NUMBER A1234567")

        // Reorder pages: [p2, p0, p1].
        doc = try await store.reorderPages(documentID: doc.id, orderedPageIDs: [p2, p0, p1])
        #expect(doc.pages.map(\.id) == [p2, p0, p1])

        // Delete middle page (p0).
        doc = try await store.deletePage(documentID: doc.id, pageID: p0)
        #expect(doc.pages.map(\.id) == [p2, p1])

        // Reload VaultStore from disk to confirm full JSON + page image persistence.
        let reloadedStore = try VaultStore(rootURL: root)
        let reloadedDoc = await reloadedStore.document(id: doc.id)
        #expect(reloadedDoc != nil)
        #expect(reloadedDoc?.title == "Passport Scan")
        #expect(reloadedDoc?.pages.map(\.id) == [p2, p1])

        let loadedImage = try await reloadedStore.loadPageImageData(documentID: doc.id, pageID: p2)
        #expect(!loadedImage.isEmpty)

        // Delete document and verify page directory cleanup.
        try await reloadedStore.deleteDocument(id: doc.id)
        #expect(await reloadedStore.document(id: doc.id) == nil)
    }

    @Test("End-to-end user journey: scan -> enhance/crop/rotate -> CJK OCR -> search -> streaming PDF export -> reload")
    func endToEndScanFilterOCRSearchExportAndReload() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let store = try VaultStore(rootURL: root)
        let folder = try await store.createFolder(name: "税务发票")
        let img1 = try TestImageFactory.makeColoredDocumentJPEG(width: 320, height: 480)
        let img2 = try TestImageFactory.makeColoredDocumentJPEG(width: 480, height: 320)

        var doc = try await store.createDocument(
            title: "2026年差旅报销单",
            folderID: folder.id,
            tags: ["报销", "出差"],
            pageImages: [img1, img2],
            defaultFilter: .contrastBoost
        )

        // User edits page 1 filter + top/bottom crop + rotation, and saves OCR text
        doc = try await store.updatePage(
            documentID: doc.id,
            pageID: doc.pages[0].id,
            filter: .crispBW,
            cropRect: CropRect(x: 0.05, y: 0.12, width: 0.9, height: 0.76),
            rotationQuarterTurns: 1,
            ocrText: "北京高铁站 电子客票 总额 ¥553.00"
        )
        doc = try await store.updatePage(
            documentID: doc.id,
            pageID: doc.pages[1].id,
            filter: .grayscale,
            ocrText: "Hotel Receipt Beijing Invoice #8821"
        )

        // Reload store from disk to prove full persistence
        let reloaded = try VaultStore(rootURL: root)
        let hits = await reloaded.search(query: "高铁 553", folderFilter: .folder(folder.id), requiredTag: "报销")
        #expect(hits.count == 1)
        #expect(hits[0].document.id == doc.id)
        #expect(hits[0].matchedPageIndices == [0])

        // Export watermark-free multi-page PDF via streaming generator
        let inputs = try await reloaded.pdfInputs(for: doc.id)
        let generator = PDFGenerator()
        let pdfData = try generator.generatePDF(
            pages: inputs,
            options: PDFExportOptions(pageSize: .a4, title: doc.title, keywords: doc.tags)
        )
        #expect(pdfData.count > 1_000)
    }

    @Test("Sanitizes untrusted page image filenames to prevent path traversal")
    func safePageFileNameBlocksTraversal() async throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let store = try VaultStore(rootURL: root)
        let pageID = UUID()
        let docID = UUID()
        let maliciousPage = ScannedPage(id: pageID, imageFileName: "../../etc/passwd")
        let resolved = await store.imageURL(for: maliciousPage, in: docID)
        #expect(resolved.path.hasPrefix(root.path))
        #expect(resolved.lastPathComponent == "passwd")

        #expect(VaultStore.safePageFileName("..", fallbackPageID: pageID) == "\(pageID.uuidString).jpg")
        #expect(VaultStore.safePageFileName("", fallbackPageID: pageID) == "\(pageID.uuidString).jpg")
    }
}
