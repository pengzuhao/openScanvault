import Foundation
import PDFKit
import Testing
@testable import ScanVaultCore

@Suite("Watermark-Free Multi-Page PDF Generator")
struct PDFGeneratorTests {
    @Test("Generates valid multi-page A4 PDF with exact page count, metadata, and no watermark text")
    func multiPageA4PDFGeneration() throws {
        let generator = PDFGenerator()
        let page1 = try TestImageFactory.makeColoredDocumentJPEG(width: 400, height: 560)
        let page2 = try TestImageFactory.makeColoredDocumentJPEG(width: 560, height: 400) // landscape
        let page3 = try TestImageFactory.makeColoredDocumentJPEG(width: 400, height: 560)

        let inputs = [
            PDFPageInput(imageData: page1, filter: .crispBW),
            PDFPageInput(imageData: page2, filter: .contrastBoost),
            PDFPageInput(imageData: page3, filter: .grayscale, rotationQuarterTurns: 1)
        ]

        let options = PDFExportOptions(
            pageSize: .a4,
            marginPoints: 18,
            jpegQuality: 0.85,
            title: "ScanVault Test Bundle",
            subject: "Offline Scan",
            keywords: ["invoice", "offline"]
        )

        let pdfData = try generator.generatePDF(pages: inputs, options: options)
        #expect(pdfData.count > 1_000)

        let pdfDoc = try #require(PDFDocument(data: pdfData))
        #expect(pdfDoc.pageCount == 3)

        // Verify portrait A4 on page 0 and auto-landscape A4 on page 1.
        let bounds0 = try #require(pdfDoc.page(at: 0)?.bounds(for: .mediaBox))
        #expect(abs(bounds0.width - 595.28) < 1.0)
        #expect(abs(bounds0.height - 841.89) < 1.0)

        let bounds1 = try #require(pdfDoc.page(at: 1)?.bounds(for: .mediaBox))
        #expect(abs(bounds1.width - 841.89) < 1.0)
        #expect(abs(bounds1.height - 595.28) < 1.0)

        // Verify PDF metadata and zero injected watermark text.
        let attrs = pdfDoc.documentAttributes
        #expect(attrs?[PDFDocumentAttribute.titleAttribute] as? String == "ScanVault Test Bundle")
        #expect(attrs?[PDFDocumentAttribute.creatorAttribute] as? String == "ScanVault")
        let extractedText = (pdfDoc.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(extractedText.isEmpty)
    }

    @Test("Exports PDF file atomically to disk and rejects empty page input")
    func exportPDFToDiskAndEmptyValidation() throws {
        let generator = PDFGenerator()
        #expect(throws: PDFGeneratorError.self) {
            _ = try generator.generatePDF(pages: [])
        }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScanVaultPDF-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let pageData = try TestImageFactory.makeColoredDocumentJPEG(width: 300, height: 420)
        let exportedURL = try generator.exportPDF(
            pages: [PDFPageInput(imageData: pageData, filter: .original)],
            to: tempURL,
            options: PDFExportOptions(pageSize: .fitToImage, title: "Single Page")
        )
        #expect(FileManager.default.fileExists(atPath: exportedURL.path))

        let loaded = try #require(PDFDocument(url: exportedURL))
        #expect(loaded.pageCount == 1)
        let bounds = try #require(loaded.page(at: 0)?.bounds(for: .mediaBox))
        #expect(bounds.width == 300)
        #expect(bounds.height == 420)
    }
}
