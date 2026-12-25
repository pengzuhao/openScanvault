import CoreGraphics
import Foundation
import Vision

public enum OCRRecognitionLevel: String, Codable, Sendable {
    case accurate
    case fast

    var visionLevel: VNRequestTextRecognitionLevel {
        switch self {
        case .accurate: return .accurate
        case .fast: return .fast
        }
    }
}

public struct OCRConfiguration: Sendable {
    public var languages: [String]
    public var recognitionLevel: OCRRecognitionLevel
    public var usesLanguageCorrection: Bool

    public static let `default` = OCRConfiguration(
        languages: ["zh-Hans", "zh-Hant", "en-US"],
        recognitionLevel: .accurate,
        usesLanguageCorrection: true
    )

    public init(
        languages: [String] = ["zh-Hans", "zh-Hant", "en-US"],
        recognitionLevel: OCRRecognitionLevel = .accurate,
        usesLanguageCorrection: Bool = true
    ) {
        self.languages = languages
        self.recognitionLevel = recognitionLevel
        self.usesLanguageCorrection = usesLanguageCorrection
    }
}

public struct OCRLine: Equatable, Sendable {
    public let text: String
    public let confidence: Float
    /// Normalized bounding box in Vision coordinate space.
    public let boundingBox: CGRect

    public init(text: String, confidence: Float, boundingBox: CGRect) {
        self.text = text
        self.confidence = confidence
        self.boundingBox = boundingBox
    }

    /// Converts this recognition line into a persistable `OCRTextBlock`.
    public var asTextBlock: OCRTextBlock {
        OCRTextBlock(text: text, confidence: confidence, boundingBox: boundingBox)
    }
}

public struct OCRResult: Equatable, Sendable {
    public let fullText: String
    public let lines: [OCRLine]
    /// Persistable OCR observations with normalized bounding boxes for searchable PDF embedding.
    public let textBlocks: [OCRTextBlock]
    public let recognizedLanguages: [String]

    public init(
        fullText: String,
        lines: [OCRLine],
        recognizedLanguages: [String],
        textBlocks: [OCRTextBlock]? = nil
    ) {
        self.fullText = fullText
        self.lines = lines
        self.textBlocks = textBlocks ?? lines.map(\.asTextBlock)
        self.recognizedLanguages = recognizedLanguages
    }
}

/// 100% offline OCR engine backed by Apple Vision's `VNRecognizeTextRequest`.
/// Supports Simplified Chinese (`zh-Hans`), Traditional Chinese (`zh-Hant`), and English (`en-US`).
public final class OCRService: Sendable {
    public init() {}

    /// Runs offline text recognition on a `CGImage`.
    public func recognizeText(
        in cgImage: CGImage,
        configuration: OCRConfiguration = .default
    ) async throws -> OCRResult {
        try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try Self.performRecognition(in: cgImage, configuration: configuration)
        }.value
    }

    /// Runs offline text recognition on encoded image `Data`.
    /// Performs image decoding off the caller's executor (safe to call from `@MainActor`).
    public func recognizeText(
        in imageData: Data,
        configuration: OCRConfiguration = .default
    ) async throws -> OCRResult {
        try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let cgImage = try ImageCodec.decodeCGImage(from: imageData)
            try Task.checkCancellation()
            return try Self.performRecognition(in: cgImage, configuration: configuration)
        }.value
    }

    /// Returns the list of languages supported by Vision on the current device/OS.
    public static func supportedLanguages(
        level: OCRRecognitionLevel = .accurate
    ) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = level.visionLevel
        return try request.supportedRecognitionLanguages()
    }

    private static func performRecognition(
        in cgImage: CGImage,
        configuration: OCRConfiguration
    ) throws -> OCRResult {
        guard cgImage.width >= 2, cgImage.height >= 2 else {
            return OCRResult(fullText: "", lines: [], recognizedLanguages: configuration.languages)
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = configuration.recognitionLevel.visionLevel
        request.usesLanguageCorrection = configuration.usesLanguageCorrection

        let requestedLanguages = configuration.languages.isEmpty
            ? OCRConfiguration.default.languages
            : configuration.languages
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        if !supported.isEmpty {
            let filtered = requestedLanguages.filter { supported.contains($0) }
            request.recognitionLanguages = filtered.isEmpty ? requestedLanguages : filtered
        } else {
            request.recognitionLanguages = requestedLanguages
        }

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])

        let observations = request.results ?? []
        let lines: [OCRLine] = observations.compactMap { observation in
            guard let top = observation.topCandidates(1).first else { return nil }
            let trimmed = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return OCRLine(
                text: trimmed,
                confidence: top.confidence,
                boundingBox: observation.boundingBox
            )
        }

        let fullText = lines.map(\.text).joined(separator: "\n")
        return OCRResult(
            fullText: fullText,
            lines: lines,
            recognizedLanguages: request.recognitionLanguages
        )
    }
}
