import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

public enum DocumentEnhancerError: Error, LocalizedError, Sendable {
    case emptyImage
    case invalidPerspectiveQuad
    case renderFailed

    public var errorDescription: String? {
        switch self {
        case .emptyImage: return "The input image has an empty extent."
        case .invalidPerspectiveQuad: return "The 4-corner perspective quadrilateral is invalid or degenerate."
        case .renderFailed: return "CoreImage failed to render the enhanced image."
        }
    }
}

/// Pure CoreImage document enhancement pipeline supporting 4-corner perspective correction,
/// crop, rotation, and offline document filters (original, crisp B&W, grayscale, contrast boost).
public final class DocumentEnhancer: @unchecked Sendable {
    private static let maxRenderedDimension: CGFloat = 8192

    private let context: CIContext
    private let fallbackSoftwareContext: CIContext?

    public init(context: CIContext? = nil) {
        if let context {
            self.context = context
            self.fallbackSoftwareContext = nil
        } else {
            self.context = CIContext(options: [
                .workingColorSpace: CGColorSpaceCreateDeviceRGB(),
                .cacheIntermediates: false
            ])
            self.fallbackSoftwareContext = CIContext(options: [
                .workingColorSpace: CGColorSpaceCreateDeviceRGB(),
                .cacheIntermediates: false,
                .useSoftwareRenderer: true
            ])
        }
    }

    /// Applies 4-corner CoreImage `CIPerspectiveCorrection` to a `CGImage`.
    public func applyPerspectiveCorrection(
        _ cgImage: CGImage,
        quad: PerspectiveQuad
    ) throws -> CGImage {
        guard cgImage.width > 0, cgImage.height > 0 else {
            throw DocumentEnhancerError.emptyImage
        }
        let ciInput = CIImage(cgImage: cgImage)
        let corrected = try applyPerspectiveCorrection(to: ciInput, quad: quad)
        return try renderCGImage(corrected)
    }

    /// Applies 4-corner CoreImage `CIPerspectiveCorrection` to encoded image `Data`, returning JPEG data.
    public func applyPerspectiveCorrection(
        imageData: Data,
        quad: PerspectiveQuad,
        jpegQuality: Double = 0.88
    ) throws -> Data {
        let cgImage = try ImageCodec.decodeCGImage(from: imageData)
        let corrected = try applyPerspectiveCorrection(cgImage, quad: quad)
        return try ImageCodec.encodeJPEG(corrected, quality: jpegQuality)
    }

    /// Applies 4-corner CoreImage `CIPerspectiveCorrection` to a `CIImage`, returning a normalized-origin `CIImage`.
    public func applyPerspectiveCorrection(
        to image: CIImage,
        quad: PerspectiveQuad
    ) throws -> CIImage {
        guard isValidFiniteExtent(image.extent) else {
            throw DocumentEnhancerError.emptyImage
        }

        let working = normalizeOrigin(image)
        let normalizedQuad = quad.normalized()
        guard normalizedQuad.isValid else {
            throw DocumentEnhancerError.invalidPerspectiveQuad
        }
        if normalizedQuad.isFull {
            return working
        }

        let corners = normalizedQuad.ciCorners(in: working.extent)
        let filter = CIFilter.perspectiveCorrection()
        filter.inputImage = working
        filter.topLeft = corners.topLeft
        filter.topRight = corners.topRight
        filter.bottomRight = corners.bottomRight
        filter.bottomLeft = corners.bottomLeft

        guard var output = filter.outputImage, isValidFiniteExtent(output.extent) else {
            throw DocumentEnhancerError.renderFailed
        }
        output = normalizeOrigin(output)

        // Cap extreme perspective-warped dimensions to prevent GPU texture failure / iOS Jetsam OOM.
        let longest = max(output.extent.width, output.extent.height)
        if longest > Self.maxRenderedDimension {
            let scale = Self.maxRenderedDimension / longest
            output = normalizeOrigin(output.transformed(by: CGAffineTransform(scaleX: scale, y: scale)))
        }
        return output
    }

    /// Processes a `CGImage` by applying perspective correction, crop, clockwise 90-degree rotation, and enhancement filter.
    public func process(
        _ cgImage: CGImage,
        filter: DocumentFilter = .original,
        cropRect: CropRect = .full,
        rotationQuarterTurns: Int = 0,
        perspectiveQuad: PerspectiveQuad? = nil
    ) throws -> CGImage {
        guard cgImage.width > 0, cgImage.height > 0 else {
            throw DocumentEnhancerError.emptyImage
        }
        let ciInput = CIImage(cgImage: cgImage)
        let processedCI = try processCIImage(
            ciInput,
            filter: filter,
            cropRect: cropRect,
            rotationQuarterTurns: rotationQuarterTurns,
            perspectiveQuad: perspectiveQuad
        )
        return try renderCGImage(processedCI)
    }

    /// Convenience overload working directly on encoded image `Data` (returns JPEG data).
    public func processImageData(
        _ data: Data,
        filter: DocumentFilter = .original,
        cropRect: CropRect = .full,
        rotationQuarterTurns: Int = 0,
        perspectiveQuad: PerspectiveQuad? = nil,
        jpegQuality: Double = 0.88
    ) throws -> Data {
        let cgImage = try ImageCodec.decodeCGImage(from: data)
        let enhanced = try process(
            cgImage,
            filter: filter,
            cropRect: cropRect,
            rotationQuarterTurns: rotationQuarterTurns,
            perspectiveQuad: perspectiveQuad
        )
        return try ImageCodec.encodeJPEG(enhanced, quality: jpegQuality)
    }

    /// Applies perspective correction, crop, rotation, and filter returning a normalized-origin `CIImage`.
    public func processCIImage(
        _ input: CIImage,
        filter: DocumentFilter,
        cropRect: CropRect = .full,
        rotationQuarterTurns: Int = 0,
        perspectiveQuad: PerspectiveQuad? = nil
    ) throws -> CIImage {
        guard isValidFiniteExtent(input.extent) else {
            throw DocumentEnhancerError.emptyImage
        }

        var working = normalizeOrigin(input)

        // 1. Apply 4-corner perspective correction when present and non-full.
        if let quad = perspectiveQuad, !quad.isFull {
            working = try applyPerspectiveCorrection(to: working, quad: quad)
        }

        // 2. Apply normalized crop (top-left origin).
        if !cropRect.isFull {
            let pixelRect = cropRect.ciCropRect(in: working.extent)
            if !pixelRect.isEmpty {
                working = normalizeOrigin(working.cropped(to: pixelRect))
            }
        }

        // 3. Apply clockwise 90-degree rotation turns.
        let turns = ((rotationQuarterTurns % 4) + 4) % 4
        if turns != 0 {
            let orientation: CGImagePropertyOrientation
            switch turns {
            case 1: orientation = .right
            case 2: orientation = .down
            case 3: orientation = .left
            default: orientation = .up
            }
            working = normalizeOrigin(working.oriented(orientation))
        }

        // 4. Apply document enhancement filter.
        switch filter {
        case .original:
            return working
        case .grayscale:
            return applyGrayscale(to: working)
        case .crispBW:
            return applyCrispBW(to: working)
        case .contrastBoost:
            return applyContrastBoost(to: working)
        }
    }

    // MARK: - Filter Stages

    private func applyGrayscale(to image: CIImage) -> CIImage {
        let mono = CIFilter.colorControls()
        mono.inputImage = image
        mono.saturation = 0.0
        mono.contrast = 1.18
        mono.brightness = 0.03

        let sharpen = CIFilter.unsharpMask()
        sharpen.inputImage = mono.outputImage ?? image
        sharpen.radius = 1.5
        sharpen.intensity = 0.45

        return (sharpen.outputImage ?? mono.outputImage ?? image).cropped(to: image.extent)
    }

    private func applyCrispBW(to image: CIImage) -> CIImage {
        // Desaturate and lift paper background while deepening dark ink strokes.
        let noirControls = CIFilter.colorControls()
        noirControls.inputImage = image
        noirControls.saturation = 0.0
        noirControls.contrast = 1.85
        noirControls.brightness = 0.12

        let exposure = CIFilter.exposureAdjust()
        exposure.inputImage = noirControls.outputImage ?? image
        exposure.ev = 0.35

        // S-curve tone mapping drives mid-light paper cleanly to white and ink cleanly to black.
        let toneCurve = CIFilter.toneCurve()
        toneCurve.inputImage = exposure.outputImage ?? image
        toneCurve.point0 = CGPoint(x: 0.0, y: 0.0)
        toneCurve.point1 = CGPoint(x: 0.25, y: 0.08)
        toneCurve.point2 = CGPoint(x: 0.50, y: 0.52)
        toneCurve.point3 = CGPoint(x: 0.72, y: 0.94)
        toneCurve.point4 = CGPoint(x: 1.0, y: 1.0)

        let sharpen = CIFilter.unsharpMask()
        sharpen.inputImage = toneCurve.outputImage ?? image
        sharpen.radius = 1.8
        sharpen.intensity = 0.7

        return (sharpen.outputImage ?? toneCurve.outputImage ?? image).cropped(to: image.extent)
    }

    private func applyContrastBoost(to image: CIImage) -> CIImage {
        let highlightShadow = CIFilter.highlightShadowAdjust()
        highlightShadow.inputImage = image
        highlightShadow.highlightAmount = 1.0
        highlightShadow.shadowAmount = 0.25

        let controls = CIFilter.colorControls()
        controls.inputImage = highlightShadow.outputImage ?? image
        controls.saturation = 1.18
        controls.contrast = 1.32
        controls.brightness = 0.04

        let sharpen = CIFilter.unsharpMask()
        sharpen.inputImage = controls.outputImage ?? image
        sharpen.radius = 1.6
        sharpen.intensity = 0.55

        return (sharpen.outputImage ?? controls.outputImage ?? image).cropped(to: image.extent)
    }

    private func renderCGImage(_ image: CIImage) throws -> CGImage {
        guard isValidFiniteExtent(image.extent) else {
            throw DocumentEnhancerError.emptyImage
        }
        let extent = image.extent.integral
        guard !extent.isEmpty, extent.width >= 1, extent.height >= 1 else {
            throw DocumentEnhancerError.renderFailed
        }
        if let output = context.createCGImage(image, from: extent) {
            return output
        }
        if let fallbackSoftwareContext,
           let output = fallbackSoftwareContext.createCGImage(image, from: extent) {
            return output
        }
        throw DocumentEnhancerError.renderFailed
    }

    private func isValidFiniteExtent(_ extent: CGRect) -> Bool {
        !extent.isEmpty
            && !extent.isNull
            && !extent.isInfinite
            && extent.origin.x.isFinite
            && extent.origin.y.isFinite
            && extent.width.isFinite
            && extent.height.isFinite
            && extent.width >= 1
            && extent.height >= 1
    }

    private func normalizeOrigin(_ image: CIImage) -> CIImage {
        let origin = image.extent.origin
        if origin == .zero || !origin.x.isFinite || !origin.y.isFinite { return image }
        return image.transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))
    }
}
