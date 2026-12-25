import CoreGraphics
import CoreImage
import Foundation
import Testing
@testable import ScanVaultCore

@Suite("CoreImage Document Enhancement Pipeline")
struct DocumentEnhancerTests {
    @Test("All 4 document filters render valid images with expected visual properties")
    func filterPipelineCharacteristics() throws {
        let enhancer = DocumentEnhancer()
        let input = TestImageFactory.makeColoredDocumentImage(width: 320, height: 440)
        let originalChroma = TestImageFactory.averageChromaSpread(of: input)
        #expect(originalChroma > 15.0)

        let origOut = try enhancer.process(input, filter: .original)
        #expect(origOut.width == 320)
        #expect(origOut.height == 440)
        #expect(TestImageFactory.averageChromaSpread(of: origOut) > 15.0)

        let grayOut = try enhancer.process(input, filter: .grayscale)
        #expect(grayOut.width == 320)
        #expect(grayOut.height == 440)
        #expect(TestImageFactory.averageChromaSpread(of: grayOut) < 2.0)

        let bwOut = try enhancer.process(input, filter: .crispBW)
        #expect(bwOut.width == 320)
        #expect(bwOut.height == 440)
        #expect(TestImageFactory.averageChromaSpread(of: bwOut) < 2.0)
        // Crisp B&W should achieve stronger luminance contrast separation than the raw input.
        #expect(TestImageFactory.luminanceStdDev(of: bwOut) >= TestImageFactory.luminanceStdDev(of: input))

        let boostOut = try enhancer.process(input, filter: .contrastBoost)
        #expect(boostOut.width == 320)
        #expect(boostOut.height == 440)
        // Contrast boost preserves color while boosting visual punch.
        #expect(TestImageFactory.averageChromaSpread(of: boostOut) > 15.0)
    }

    @Test("Normalized crop and 90-degree clockwise rotations produce accurate dimensions")
    func cropAndRotationDimensions() throws {
        let enhancer = DocumentEnhancer()
        let input = TestImageFactory.makeColoredDocumentImage(width: 400, height: 600)

        // Half-width, half-height crop -> 200x300.
        let cropped = try enhancer.process(
            input,
            filter: .original,
            cropRect: CropRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
            rotationQuarterTurns: 0
        )
        #expect(cropped.width == 200)
        #expect(cropped.height == 300)

        // 90-degree clockwise rotation swaps width and height -> 300x200.
        let rotated90 = try enhancer.process(
            input,
            filter: .grayscale,
            cropRect: CropRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
            rotationQuarterTurns: 1
        )
        #expect(rotated90.width == 300)
        #expect(rotated90.height == 200)

        // 180-degree rotation preserves dimensions -> 400x600.
        let rotated180 = try enhancer.process(input, filter: .original, rotationQuarterTurns: 2)
        #expect(rotated180.width == 400)
        #expect(rotated180.height == 600)
    }

    @Test("DocumentEnhancer rejects empty/infinite CIImages and ImageCodec safely downsamples or rejects invalid data")
    func enhancerAndCodecEdgeCases() throws {
        let enhancer = DocumentEnhancer()

        // Negative: empty and infinite CIImages throw .emptyImage.
        #expect(throws: DocumentEnhancerError.self) {
            _ = try enhancer.processCIImage(CIImage.empty(), filter: .original)
        }
        #expect(throws: DocumentEnhancerError.self) {
            _ = try enhancer.processCIImage(CIImage(color: .white), filter: .grayscale)
        }

        // Negative: empty / corrupt bytes throw ImageCodecError.invalidImageData.
        #expect(throws: ImageCodecError.self) {
            _ = try ImageCodec.decodeCGImage(from: Data())
        }
        #expect(throws: ImageCodecError.self) {
            _ = try ImageCodec.decodeDownsampledCGImage(from: Data(), maxPixelSize: 320)
        }

        // Positive: downsampling scales large JPEG to <= maxPixelSize while preserving aspect ratio.
        let jpeg = try TestImageFactory.makeColoredDocumentJPEG(width: 800, height: 1200)
        let downsampled = try ImageCodec.decodeDownsampledCGImage(from: jpeg, maxPixelSize: 300)
        #expect(max(downsampled.width, downsampled.height) <= 300)
        #expect(downsampled.width > 0 && downsampled.height > 0)
    }
}
