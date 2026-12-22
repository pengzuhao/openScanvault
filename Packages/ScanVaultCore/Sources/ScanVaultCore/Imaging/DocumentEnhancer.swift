import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

public enum DocumentEnhancerError: Error, LocalizedError, Sendable {
    case emptyImage
    case renderFailed

    public var errorDescription: String? {
        switch self {
        case .emptyImage: return "The input image has an empty extent."
        case .renderFailed: return "CoreImage failed to render the enhanced image."
        }
    }
}

/// Pure CoreImage document enhancement pipeline supporting crop, rotation, and
/// offline document filters (original, crisp B&W, grayscale, contrast boost).
public final class DocumentEnhancer: @unchecked Sendable {
    private let context: CIContext

    public init(context: CIContext? = nil) {
        self.context = context ?? CIContext(options: [
            .workingColorSpace: CGColorSpaceCreateDeviceRGB(),
            .cacheIntermediates: false
        ])
    }

    /// Processes a `CGImage` by applying crop, clockwise 90-degree rotation, and enhancement filter.
    public func process(
        _ cgImage: CGImage,
        filter: DocumentFilter = .original,
        cropRect: CropRect = .full,
        rotationQuarterTurns: Int = 0
    ) throws -> CGImage {
        let ciInput = CIImage(cgImage: cgImage)
        let processedCI = try processCIImage(
            ciInput,
            filter: filter,
            cropRect: cropRect,
            rotationQuarterTurns: rotationQuarterTurns
        )
        let extent = processedCI.extent.integral
        guard !extent.isEmpty,
              let output = context.createCGImage(processedCI, from: extent) else {
            throw DocumentEnhancerError.renderFailed
        }
        return output
    }

    /// Convenience overload working directly on encoded image `Data` (returns JPEG data).
    public func processImageData(
        _ data: Data,
        filter: DocumentFilter = .original,
        cropRect: CropRect = .full,
        rotationQuarterTurns: Int = 0,
        jpegQuality: Double = 0.88
    ) throws -> Data {
        let cgImage = try ImageCodec.decodeCGImage(from: data)
        let enhanced = try process(
            cgImage,
            filter: filter,
            cropRect: cropRect,
            rotationQuarterTurns: rotationQuarterTurns
        )
        return try ImageCodec.encodeJPEG(enhanced, quality: jpegQuality)
    }

    /// Applies crop, rotation, and filter returning a normalized-origin `CIImage`.
    public func processCIImage(
        _ input: CIImage,
        filter: DocumentFilter,
        cropRect: CropRect = .full,
        rotationQuarterTurns: Int = 0
    ) throws -> CIImage {
        guard !input.extent.isEmpty else {
            throw DocumentEnhancerError.emptyImage
        }

        var working = normalizeOrigin(input)

        // 1. Apply normalized crop (top-left origin).
        if !cropRect.isFull {
            let pixelRect = cropRect.ciCropRect(in: working.extent)
            if !pixelRect.isEmpty {
                working = normalizeOrigin(working.cropped(to: pixelRect))
            }
        }

        // 2. Apply clockwise 90-degree rotation turns.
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

        // 3. Apply document enhancement filter.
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

    private func normalizeOrigin(_ image: CIImage) -> CIImage {
        let origin = image.extent.origin
        if origin == .zero { return image }
        return image.transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))
    }
}
