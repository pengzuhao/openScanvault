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

    @Test("Embeds invisible searchable OCR text layer verifiable via PDFKit string extraction and search")
    func searchablePDFEmbeddedInvisibleOCRTextLayer() throws {
        let generator = PDFGenerator()
        let whitePageData = try ImageCodec.encodeJPEG(makeSolidWhiteImage(width: 400, height: 560), quality: 0.95)

        let page1Blocks = [
            OCRTextBlock(
                text: "INVOICE 2026-ACME",
                confidence: 0.99,
                boundingBox: CGRect(x: 0.08, y: 0.78, width: 0.62, height: 0.07)
            ),
            OCRTextBlock(
                text: "北京电子发票 TOTAL 1420 USD",
                confidence: 0.97,
                boundingBox: CGRect(x: 0.08, y: 0.55, width: 0.75, height: 0.07)
            )
        ]
        let page2Blocks = [
            OCRTextBlock(
                text: "CONFIDENTIAL CONTRACT APPENDIX",
                confidence: 0.98,
                boundingBox: CGRect(x: 0.10, y: 0.70, width: 0.70, height: 0.06)
            )
        ]

        let pdfData = try generator.generatePDF(
            pages: [
                PDFPageInput(imageData: whitePageData, filter: .original, ocrBlocks: page1Blocks),
                PDFPageInput(imageData: whitePageData, filter: .original, ocrBlocks: page2Blocks)
            ],
            options: PDFExportOptions(pageSize: .a4, title: "Searchable OCR Bundle")
        )

        let pdfDoc = try #require(PDFDocument(data: pdfData))
        #expect(pdfDoc.pageCount == 2)

        // Full document & per-page text extraction confirms embedded searchable text.
        let fullText = pdfDoc.string ?? ""
        #expect(fullText.contains("INVOICE 2026-ACME"))
        #expect(fullText.contains("北京电子发票"))
        #expect(fullText.contains("TOTAL 1420 USD"))
        #expect(fullText.contains("CONFIDENTIAL CONTRACT APPENDIX"))

        let page0Text = pdfDoc.page(at: 0)?.string ?? ""
        let page1Text = pdfDoc.page(at: 1)?.string ?? ""
        #expect(page0Text.contains("INVOICE 2026-ACME"))
        #expect(!page0Text.contains("CONFIDENTIAL CONTRACT APPENDIX"))
        #expect(page1Text.contains("CONFIDENTIAL CONTRACT APPENDIX"))

        // PDFKit Cmd+F search matches the embedded invisible text.
        let matches = pdfDoc.findString("2026-ACME", withOptions: .caseInsensitive)
        #expect(!matches.isEmpty)

        // Render page 0 to an RGB bitmap to verify the text layer is genuinely invisible (does not paint dark ink over white paper).
        let page0 = try #require(pdfDoc.page(at: 0))
        let renderedMinChannel = minimumRGBChannelWhenRendered(page: page0)
        #expect(renderedMinChannel >= 245)
    }

    @Test("End-to-end Vision OCR -> VaultStore persistence -> searchable PDF export embeds recognized text")
    func endToEndVisionOCRToSearchablePDF() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScanVaultSearchablePDF-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let image = TestImageFactory.makeTextDocumentImage(lines: [
            "SCANVAULT SEARCHABLE",
            "RECEIPT 99420"
        ])
        let jpeg = try ImageCodec.encodeJPEG(image, quality: 0.92)

        let ocrService = OCRService()
        let ocrResult = try await ocrService.recognizeText(in: image, configuration: .default)
        #expect(!ocrResult.textBlocks.isEmpty)

        let store = try VaultStore(rootURL: root)
        let doc = try await store.createDocument(title: "OCR Receipt", pageImages: [jpeg])
        _ = try await store.updatePage(
            documentID: doc.id,
            pageID: doc.pages[0].id,
            ocrText: ocrResult.fullText,
            ocrBlocks: ocrResult.textBlocks
        )

        // Reload VaultStore from disk to confirm ocrBlocks persistence.
        let reloaded = try VaultStore(rootURL: root)
        let inputs = try await reloaded.pdfInputs(for: doc.id)
        #expect(inputs.count == 1)
        #expect(!inputs[0].ocrBlocks.isEmpty)

        let pdfData = try PDFGenerator().generatePDF(pages: inputs, options: PDFExportOptions(pageSize: .a4))
        let pdfDoc = try #require(PDFDocument(data: pdfData))
        let extracted = (pdfDoc.string ?? "").uppercased()
        #expect(extracted.contains("SCANVAULT") || extracted.contains("SEARCHABLE"))
        #expect(extracted.contains("99420"))
    }

    @Test("PDFGenerator sanitizes NaN/Inf options, rejects empty CGImages, and handles edge OCR bounding boxes")
    func pdfOptionsSanitizationAndEdgeOCRBlocks() throws {
        // Negative: non-finite options clamp to safe finite defaults; empty image list throws.
        let opts = PDFExportOptions(
            pageSize: .a4,
            marginPoints: .nan,
            jpegQuality: .infinity,
            title: "Edge Cases"
        )
        #expect(opts.marginPoints == 18)
        #expect(opts.jpegQuality == 0.85)

        let generator = PDFGenerator()
        #expect(throws: PDFGeneratorError.self) {
            _ = try generator.generatePDF(from: [])
        }
        #expect(throws: Error.self) {
            let missing = PDFPageInput(imageURL: URL(fileURLWithPath: "/nonexistent/scanvault-missing.jpg"))
            _ = try generator.generatePDF(pages: [missing])
        }

        // Positive: generatePDF(from: [CGImage]) with boundary/zero-size OCR blocks emits a valid searchable PDF.
        let white = makeSolidWhiteImage(width: 300, height: 400)
        let edgeBlocks = [
            OCRTextBlock(text: "BOUNDARY-OK", confidence: 1.0, boundingBox: CGRect(x: 1.0, y: 1.0, width: 0, height: 0)),
            OCRTextBlock(text: "   ", confidence: 0.5, boundingBox: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.05))
        ]
        let pdfData = try generator.generatePDF(
            from: [white],
            ocrBlocksPerPage: [edgeBlocks],
            options: opts
        )
        let verified = try #require(PDFDocument(data: pdfData))
        #expect(verified.pageCount == 1)
        #expect((verified.string ?? "").contains("BOUNDARY-OK"))
    }

    private func makeSolidWhiteImage(width: Int, height: Int) -> CGImage {
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }

    private func minimumRGBChannelWhenRendered(page: PDFPage) -> UInt8 {
        let bounds = page.bounds(for: .mediaBox)
        let width = max(1, Int(bounds.width / 2))
        let height = max(1, Int(bounds.height / 2))
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.scaleBy(x: 0.5, y: 0.5)
        page.draw(with: .mediaBox, to: ctx)

        var minChannel: UInt8 = 255
        for i in 0..<(width * height) {
            minChannel = min(minChannel, pixels[i * 4], pixels[i * 4 + 1], pixels[i * 4 + 2])
        }
        return minChannel
    }
}
