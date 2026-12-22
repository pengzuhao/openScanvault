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
    private static let sharedContext = CIContext(options: [.useSoftwareRenderer: false])

    /// Decodes image data (JPEG, PNG, HEIC, TIFF) into an upright `CGImage`
    /// respecting EXIF orientation metadata.
    public static func decodeCGImage(from data: Data) throws -> CGImage {
        if let ciImage = CIImage(data: data, options: [.applyOrientationProperty: true]),
           !ciImage.extent.isEmpty,
           let cgImage = sharedContext.createCGImage(ciImage, from: ciImage.extent) {
            return cgImage
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ImageCodecError.invalidImageData
        }
        return cgImage
    }

    /// Encodes a `CGImage` as JPEG data.
    public static func encodeJPEG(_ cgImage: CGImage, quality: Double = 0.88) throws -> Data {
        let clampedQuality = min(max(quality, 0.1), 1.0)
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
