import Foundation
import Testing
@testable import ScanVaultCore

@Suite("Full-Text Search Index over OCR, Tags, and Folders")
struct SearchIndexTests {
    @Test("Searches OCR text (English & Chinese), tags, folders, and generates snippets")
    func searchOCRAndTags() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScanVaultSearch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = try VaultStore(rootURL: root)
        let financeFolder = try await store.createFolder(name: "Finance")
        let medicalFolder = try await store.createFolder(name: "Medical")
        let sample = try TestImageFactory.makeColoredDocumentJPEG()

        let invoice = try await store.createDocument(
            title: "March Utility Bill",
            folderID: financeFolder.id,
            tags: ["utilities", "reimburse"],
            pageImages: [sample, sample]
        )
        _ = try await store.updatePage(
            documentID: invoice.id,
            pageID: invoice.pages[0].id,
            ocrText: "Electric Company Statement Account 99402 Total Due $142.50"
        )
        _ = try await store.updatePage(
            documentID: invoice.id,
            pageID: invoice.pages[1].id,
            ocrText: "增值税电子普通发票 金额 880.00 元 深圳市科技园"
        )

        let labReport = try await store.createDocument(
            title: "Annual Checkup",
            folderID: medicalFolder.id,
            tags: ["health", "hospital"],
            pageImages: [sample]
        )
        _ = try await store.updatePage(
            documentID: labReport.id,
            pageID: labReport.pages[0].id,
            ocrText: "Blood Panel Complete Normal Cholesterol"
        )

        // Search English OCR text.
        let ocrHits = await store.search(query: "99402 electric")
        #expect(ocrHits.count == 1)
        #expect(ocrHits[0].document.id == invoice.id)
        #expect(ocrHits[0].matchedFields.contains(.ocrText))
        #expect(ocrHits[0].matchedPageIndices == [0])
        #expect(ocrHits[0].snippet?.contains("99402") == true)

        // Search Simplified Chinese OCR text on page 2 (index 1).
        let cjkHits = await store.search(query: "增值税 深圳")
        #expect(cjkHits.count == 1)
        #expect(cjkHits[0].document.id == invoice.id)
        #expect(cjkHits[0].matchedPageIndices == [1])

        // Search by tag + folder filter.
        let tagHits = await store.search(
            query: "reimburse",
            folderFilter: .folder(financeFolder.id),
            requiredTag: "utilities"
        )
        #expect(tagHits.count == 1)
        #expect(tagHits[0].matchedFields.contains(.tag))

        // Folder filter excludes non-matching folders.
        let wrongFolderHits = await store.search(
            query: "99402",
            folderFilter: .folder(medicalFolder.id)
        )
        #expect(wrongFolderHits.isEmpty)

        // Empty query returns all documents sorted by updatedAt.
        let allHits = await store.search(query: "   ")
        #expect(allHits.count == 2)
    }

    @Test("Handles CJK OCR line breaks, punctuation delimiters, duplicate tokens, and duplicate folder IDs safely")
    func cjkLineBreaksDelimitersAndDuplicateSafety() {
        let index = SearchIndex()
        let dupFolderID = UUID()
        let folders = [
            VaultFolder(id: dupFolderID, name: "财务票据"),
            VaultFolder(id: dupFolderID, name: "Duplicate Folder")
        ]

        let page = ScannedPage(ocrText: "增值税电子普通\n发票 总额 880.00 元")
        let doc = ScannedDocument(
            title: "差旅报销单",
            folderID: dupFolderID,
            tags: ["invoice", "报销"],
            pages: [page]
        )

        // Positive: CJK token matches across OCR newline, punctuation delimiters split cleanly, duplicate folder IDs don't crash.
        let hits = index.search(query: "普通发票、报销, invoice", in: [doc], folders: folders)
        #expect(hits.count == 1)
        #expect(hits[0].matchedFields.contains(.ocrText))
        #expect(hits[0].matchedFields.contains(.tag))
        #expect(hits[0].snippet != nil)

        // Positive: duplicate query tokens do not inflate score.
        let singleHits = index.search(query: "invoice", in: [doc], folders: folders)
        let repeatedHits = index.search(query: "invoice invoice invoice", in: [doc], folders: folders)
        #expect(singleHits.count == 1)
        #expect(repeatedHits.count == 1)
        #expect(singleHits[0].score == repeatedHits[0].score)

        // Negative: unmatched token causes AND-query to return zero hits.
        let missHits = index.search(query: "普通发票 不存在关键词", in: [doc], folders: folders)
        #expect(missHits.isEmpty)

        // Negative: delimiter-only query behaves like empty query with score 0.
        let delimiterOnlyHits = index.search(query: " , 、 ; ", in: [doc], folders: folders)
        #expect(delimiterOnlyHits.count == 1)
        #expect(delimiterOnlyHits[0].score == 0)
    }
}
