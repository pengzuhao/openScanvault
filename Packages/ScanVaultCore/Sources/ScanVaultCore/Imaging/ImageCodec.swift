import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageCodecError: Error, LocalizedError, Sendable {
    case invalidImageData
    case encodingFailed
    case unsupportedFormat

    public var errorDescription: String? {
        switch self {
        case .invalidImageData: return "Failed to decode image data."
        case .encodingFailed: return "Failed to encode image data."
        case .unsupportedFormat: return "Unsupported image format."
        }
    }
}

/// Cross-platform (iOS & macOS) CGImage encoder/decoder backed by ImageIO and CoreImage.
public enum ImageCodec {
    private static let hardwareContext = CIContext(options: [
        .useSoftwareRenderer: false,
        .cacheIntermediates: false
    ])
    private static let softwareContext = CIContext(options: [
        .useSoftwareRenderer: true,
        .cacheIntermediates: false
    ])

    /// Decodes image data (JPEG, PNG, HEIC, TIFF) into an upright `CGImage`
    /// respecting EXIF orientation metadata.
    public static func decodeCGImage(from data: Data) throws -> CGImage {
        guard !data.isEmpty else {
            throw ImageCodecError.invalidImageData
        }

        // Fast-path: if EXIF orientation is already upright (or unspecified), decode directly via ImageIO
        // without an unnecessary CoreImage GPU round-trip.
        if let source = CGImageSourceCreateWithData(data as CFData, nil) {
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let rawOrientation = (props?[kCGImagePropertyOrientation] as? UInt32) ?? 1
            if rawOrientation == 1,
               let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil),
               cgImage.width > 0,
               cgImage.height > 0 {
                return cgImage
            }
        }

        if let ciImage = CIImage(data: data, options: [.applyOrientationProperty: true]),
           !ciImage.extent.isEmpty,
           !ciImage.extent.isInfinite {
            if let cgImage = hardwareContext.createCGImage(ciImage, from: ciImage.extent),
               cgImage.width > 0, cgImage.height > 0 {
                return cgImage
            }
            if let cgImage = softwareContext.createCGImage(ciImage, from: ciImage.extent),
               cgImage.width > 0, cgImage.height > 0 {
                return cgImage
            }
        }

        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil),
              cgImage.width > 0,
              cgImage.height > 0 else {
            throw ImageCodecError.invalidImageData
        }
        return cgImage
    }

    /// Memory-efficiently decodes and downscales an image to fit within `maxPixelSize` on its longest edge
    /// while applying EXIF orientation transforms. Ideal for thumbnails and interactive previews.
    public static func decodeDownsampledCGImage(from data: Data, maxPixelSize: Int) throws -> CGImage {
        guard !data.isEmpty, maxPixelSize > 0 else {
            throw ImageCodecError.invalidImageData
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw ImageCodecError.invalidImageData
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        if let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
           thumb.width > 0,
           thumb.height > 0 {
            return thumb
        }
        return try decodeCGImage(from: data)
    }

    /// Encodes a `CGImage` as JPEG data.
    public static func encodeJPEG(_ cgImage: CGImage, quality: Double = 0.88) throws -> Data {
        guard cgImage.width > 0, cgImage.height > 0 else {
            throw ImageCodecError.invalidImageData
        }
        let safeQuality = quality.isFinite ? quality : 0.88
        let clampedQuality = min(max(safeQuality, 0.1), 1.0)
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw ImageCodecError.encodingFailed
        }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: clampedQuality
        ]
        CGImageDestinationAddImage(destination, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ImageCodecError.encodingFailed
        }
        return mutableData as Data
    }

    /// Encodes a `CGImage` as lossless PNG data.
    public static func encodePNG(_ cgImage: CGImage) throws -> Data {
        guard cgImage.width > 0, cgImage.height > 0 else {
            throw ImageCodecError.invalidImageData
        }
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw ImageCodecError.encodingFailed
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw ImageCodecError.encodingFailed
        }
        return mutableData as Data
    }
}
