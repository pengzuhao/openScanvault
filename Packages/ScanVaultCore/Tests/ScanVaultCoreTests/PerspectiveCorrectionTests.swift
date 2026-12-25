import CoreGraphics
import Foundation
import Testing
@testable import ScanVaultCore

@Suite("4-Corner Perspective Detection & CoreImage Correction")
struct PerspectiveCorrectionTests {
    @Test("PerspectiveQuad validates convex quads, clamps coordinates, and rejects degenerate or self-intersecting shapes")
    func quadValidationAndClamping() {
        #expect(PerspectiveQuad.full.isValid)
        #expect(PerspectiveQuad.full.isFull)
        #expect(abs(PerspectiveQuad.full.area - 1.0) < 1e-6)

        // Out-of-range and NaN coordinates clamp safely into [0, 1].
        let clamped = PerspectiveQuad(
            topLeft: CGPoint(x: -0.5, y: CGFloat.nan),
            topRight: CGPoint(x: 1.8, y: -0.2),
            bottomRight: CGPoint(x: 1.3, y: 1.4),
            bottomLeft: CGPoint(x: -0.1, y: 1.9)
        )
        #expect(clamped == .full)
        #expect(clamped.isValid)

        // Collapsed zero-area line is invalid.
        let collapsed = PerspectiveQuad(
            topLeft: CGPoint(x: 0.2, y: 0.2),
            topRight: CGPoint(x: 0.8, y: 0.2),
            bottomRight: CGPoint(x: 0.8, y: 0.2),
            bottomLeft: CGPoint(x: 0.2, y: 0.2)
        )
        #expect(!collapsed.isValid)

        // Tiny sub-1% area quad is invalid.
        let tiny = PerspectiveQuad(
            topLeft: CGPoint(x: 0.48, y: 0.48),
            topRight: CGPoint(x: 0.52, y: 0.48),
            bottomRight: CGPoint(x: 0.52, y: 0.52),
            bottomLeft: CGPoint(x: 0.48, y: 0.52)
        )
        #expect(!tiny.isValid)

        // Self-intersecting bowtie (swapped bottom corners) is invalid before normalization.
        let bowtie = PerspectiveQuad(
            topLeft: CGPoint(x: 0.1, y: 0.1),
            topRight: CGPoint(x: 0.9, y: 0.1),
            bottomRight: CGPoint(x: 0.1, y: 0.9),
            bottomLeft: CGPoint(x: 0.9, y: 0.9)
        )
        #expect(!bowtie.isValid)

        // Concave dart quadrilateral is invalid.
        let concave = PerspectiveQuad(
            topLeft: CGPoint(x: 0.1, y: 0.1),
            topRight: CGPoint(x: 0.9, y: 0.1),
            bottomRight: CGPoint(x: 0.4, y: 0.35),
            bottomLeft: CGPoint(x: 0.1, y: 0.9)
        )
        #expect(!concave.isValid)
    }

    @Test("Clamps out-of-range JSON values on Codable decode and guards infinite/zero extents and configs")
    func codableSanitizationAndEdgeExtents() throws {
        // Negative JSON inputs for CropRect, PerspectiveQuad, and OCRTextBlock are clamped during decode.
        let badCropJSON = Data(#"{"x": -2.0, "y": 5.0, "width": 0.0, "height": -1.0}"#.utf8)
        let decodedCrop = try JSONDecoder().decode(CropRect.self, from: badCropJSON)
        #expect(decodedCrop.x == 0)
        #expect(decodedCrop.y == 0.95)
        #expect(decodedCrop.width >= 0.05)
        #expect(decodedCrop.height >= 0.05)
        #expect(decodedCrop.ciCropRect(in: .infinite) == .zero)
        #expect(decodedCrop.ciCropRect(in: .zero) == .zero)

        let badQuadJSON = Data(#"{"topLeft":[-1,-1],"topRight":[2,-1],"bottomRight":[2,2],"bottomLeft":[-1,2]}"#.utf8)
        let decodedQuad = try JSONDecoder().decode(PerspectiveQuad.self, from: badQuadJSON)
        #expect(decodedQuad == .full)
        let infiniteCorners = decodedQuad.ciCorners(in: .infinite)
        #expect(infiniteCorners.topLeft == .zero && infiniteCorners.bottomRight == .zero)

        let badBlockJSON = Data(#"{"text":"Hi","confidence":9.5,"boundingBox":[[-0.5,1.5],[2.0,-3.0]]}"#.utf8)
        let decodedBlock = try JSONDecoder().decode(OCRTextBlock.self, from: badBlockJSON)
        #expect(decodedBlock.confidence == 1.0)
        #expect(decodedBlock.boundingBox.origin.x == 0)
        #expect(decodedBlock.boundingBox.origin.y == 1)
        #expect(decodedBlock.boundingBox.size.width >= 0 && decodedBlock.boundingBox.size.height == 0)

        // PerspectiveDetectionConfiguration sanitizes NaN/Inf.
        let cfg = PerspectiveDetectionConfiguration(
            minimumConfidence: .nan,
            minimumAspectRatio: .infinity,
            maximumAspectRatio: -.infinity,
            quadratureTolerance: .nan,
            minimumSize: .nan,
            maximumObservations: 0
        )
        #expect(cfg.minimumConfidence == 0.5)
        #expect(cfg.minimumAspectRatio == 0.25)
        #expect(cfg.maximumAspectRatio == 1.0)
        #expect(cfg.maximumObservations == 1)
    }

    @Test("PerspectiveQuad.normalized() reorders scrambled corners into canonical clockwise top-left order")
    func quadNormalizationAndCoordinateMapping() {
        let scrambled = PerspectiveQuad(
            topLeft: CGPoint(x: 0.85, y: 0.90),     // actually bottomRight
            topRight: CGPoint(x: 0.12, y: 0.88),    // actually bottomLeft
            bottomRight: CGPoint(x: 0.15, y: 0.10), // actually topLeft
            bottomLeft: CGPoint(x: 0.88, y: 0.14)   // actually topRight
        )

        let normalized = scrambled.normalized()
        #expect(normalized.isValid)
        #expect(normalized.topLeft == CGPoint(x: 0.15, y: 0.10))
        #expect(normalized.topRight == CGPoint(x: 0.88, y: 0.14))
        #expect(normalized.bottomRight == CGPoint(x: 0.85, y: 0.90))
        #expect(normalized.bottomLeft == CGPoint(x: 0.12, y: 0.88))

        // Vision bottom-left -> top-left flip verification.
        let fromVision = PerspectiveQuad.fromVision(
            topLeft: CGPoint(x: 0.1, y: 0.9),
            topRight: CGPoint(x: 0.9, y: 0.9),
            bottomRight: CGPoint(x: 0.9, y: 0.1),
            bottomLeft: CGPoint(x: 0.1, y: 0.1)
        )
        #expect(abs(fromVision.topLeft.x - 0.1) < 1e-6)
        #expect(abs(fromVision.topLeft.y - 0.1) < 1e-6)
        #expect(abs(fromVision.bottomRight.x - 0.9) < 1e-6)
        #expect(abs(fromVision.bottomRight.y - 0.9) < 1e-6)

        // CoreImage bottom-left pixel mapping verification.
        let extent = CGRect(x: 0, y: 0, width: 1000, height: 500)
        let ci = fromVision.ciCorners(in: extent)
        #expect(abs(ci.topLeft.x - 100) < 1e-3)
        #expect(abs(ci.topLeft.y - 450) < 1e-3)
        #expect(abs(ci.bottomRight.x - 900) < 1e-3)
        #expect(abs(ci.bottomRight.y - 50) < 1e-3)
    }

    @Test("DocumentEnhancer.applyPerspectiveCorrection rectifies a skewed paper quadrilateral and rejects invalid quads")
    func applyPerspectiveCorrectionOutputVerification() throws {
        // Draw a bright white trapezoid document on a dark charcoal desk background.
        let quad = PerspectiveQuad(
            topLeft: CGPoint(x: 0.22, y: 0.18),
            topRight: CGPoint(x: 0.78, y: 0.15),
            bottomRight: CGPoint(x: 0.88, y: 0.85),
            bottomLeft: CGPoint(x: 0.14, y: 0.82)
        )
        let deskImage = makeSkewedPaperOnDarkDeskImage(width: 600, height: 800, paperQuad: quad)
        let rawAverageLuma = averageLuminance(of: deskImage)
        // Much of the raw frame is dark desk, so mean luminance is moderate.
        #expect(rawAverageLuma < 185)

        let enhancer = DocumentEnhancer()
        let rectified = try enhancer.applyPerspectiveCorrection(deskImage, quad: quad)
        #expect(rectified.width > 150)
        #expect(rectified.height > 200)
        #expect(rectified.width < deskImage.width)
        #expect(rectified.height < deskImage.height)

        // After perspective correction, the dark desk margins are gone and the output is bright white paper.
        let rectifiedAverageLuma = averageLuminance(of: rectified)
        #expect(rectifiedAverageLuma > 235)

        // Integrated pipeline with perspective + rotation + filter works cleanly.
        let processed = try enhancer.process(
            deskImage,
            filter: .grayscale,
            cropRect: .full,
            rotationQuarterTurns: 1,
            perspectiveQuad: quad
        )
        #expect(processed.width == rectified.height)
        #expect(processed.height == rectified.width)

        // Degenerate quad throws invalidPerspectiveQuad.
        let invalidQuad = PerspectiveQuad(
            topLeft: CGPoint(x: 0.5, y: 0.5),
            topRight: CGPoint(x: 0.5, y: 0.5),
            bottomRight: CGPoint(x: 0.5, y: 0.5),
            bottomLeft: CGPoint(x: 0.5, y: 0.5)
        )
        #expect(throws: DocumentEnhancerError.self) {
            _ = try enhancer.applyPerspectiveCorrection(deskImage, quad: invalidQuad)
        }
    }

    @Test("PerspectiveDetector detects a high-contrast skewed document sheet via VNDetectRectanglesRequest")
    func visionAutoRectangleDetection() async throws {
        let expected = PerspectiveQuad(
            topLeft: CGPoint(x: 0.20, y: 0.16),
            topRight: CGPoint(x: 0.80, y: 0.18),
            bottomRight: CGPoint(x: 0.84, y: 0.84),
            bottomLeft: CGPoint(x: 0.16, y: 0.82)
        )
        let image = makeSkewedPaperOnDarkDeskImage(width: 800, height: 1000, paperQuad: expected)
        let detector = PerspectiveDetector()
        let detected = try await detector.detectQuad(in: image)

        let quad = try #require(detected)
        #expect(quad.isValid)
        #expect(abs(quad.topLeft.x - expected.topLeft.x) < 0.08)
        #expect(abs(quad.topLeft.y - expected.topLeft.y) < 0.08)
        #expect(abs(quad.bottomRight.x - expected.bottomRight.x) < 0.08)
        #expect(abs(quad.bottomRight.y - expected.bottomRight.y) < 0.08)
    }

    // MARK: - Synthetic Helpers

    private func makeSkewedPaperOnDarkDeskImage(
        width: Int,
        height: Int,
        paperQuad: PerspectiveQuad
    ) -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        // Dark charcoal desk background.
        ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Draw white quadrilateral using bottom-left CoreGraphics pixel coordinates.
        let extent = CGRect(x: 0, y: 0, width: width, height: height)
        let corners = paperQuad.ciCorners(in: extent)
        ctx.beginPath()
        ctx.move(to: corners.topLeft)
        ctx.addLine(to: corners.topRight)
        ctx.addLine(to: corners.bottomRight)
        ctx.addLine(to: corners.bottomLeft)
        ctx.closePath()
        ctx.setFillColor(CGColor(red: 0.99, green: 0.99, blue: 0.99, alpha: 1.0))
        ctx.fillPath()

        return ctx.makeImage()!
    }

    private func averageLuminance(of image: CGImage) -> Double {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        let total = width * height
        var sum = 0.0
        for i in 0..<total {
            sum += 0.299 * Double(pixels[i * 4]) + 0.587 * Double(pixels[i * 4 + 1]) + 0.114 * Double(pixels[i * 4 + 2])
        }
        return sum / Double(max(1, total))
    }
}
