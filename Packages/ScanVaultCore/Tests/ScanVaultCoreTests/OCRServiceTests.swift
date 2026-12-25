import Foundation
import Testing
@testable import ScanVaultCore

@Suite("Offline Apple Vision OCR Service")
struct OCRServiceTests {
    @Test("Vision supports zh-Hans, zh-Hant, and en-US recognition languages")
    func supportedLanguagesIncludesCJKAndEnglish() throws {
        let supported = try OCRService.supportedLanguages(level: .accurate)
        #expect(supported.contains("en-US"))
        #expect(supported.contains("zh-Hans"))
        #expect(supported.contains("zh-Hant"))
    }

    @Test("Extracts offline text from a crisp synthetic document image")
    func recognizeSyntheticDocumentText() async throws {
        let image = TestImageFactory.makeTextDocumentImage(lines: [
            "SCANVAULT RECEIPT",
            "TOTAL 2026 USD"
        ])
        let service = OCRService()
        let result = try await service.recognizeText(in: image, configuration: .default)

        let upper = result.fullText.uppercased()
        #expect(!result.lines.isEmpty)
        #expect(upper.contains("SCANVAULT") || upper.contains("RECEIPT"))
        #expect(upper.contains("2026"))
    }

    @Test("OCRService and PerspectiveDetector handle tiny 1x1 images gracefully and reject invalid image bytes")
    func tinyImageAndInvalidDataGuards() async throws {
        let tiny = TestImageFactory.makeColoredDocumentImage(width: 1, height: 1)
        let ocrResult = try await OCRService().recognizeText(in: tiny)
        #expect(ocrResult.fullText.isEmpty)
        #expect(ocrResult.lines.isEmpty)

        let detected = try await PerspectiveDetector().detectQuad(in: tiny)
        #expect(detected == nil)

        await #expect(throws: ImageCodecError.self) {
            _ = try await OCRService().recognizeText(in: Data())
        }
        await #expect(throws: ImageCodecError.self) {
            _ = try await PerspectiveDetector().detectQuad(in: Data())
        }
    }
}
