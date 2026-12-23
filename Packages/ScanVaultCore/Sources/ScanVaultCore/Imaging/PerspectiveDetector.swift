import CoreGraphics
import Foundation
import Vision

/// Tuning parameters for Vision rectangle detection.
public struct PerspectiveDetectionConfiguration: Sendable {
    public var minimumConfidence: Float
    public var minimumAspectRatio: Float
    public var maximumAspectRatio: Float
    public var quadratureTolerance: Float
    public var minimumSize: Float
    public var maximumObservations: Int

    public static let `default` = PerspectiveDetectionConfiguration()

    public init(
        minimumConfidence: Float = 0.5,
        minimumAspectRatio: Float = 0.25,
        maximumAspectRatio: Float = 1.0,
        quadratureTolerance: Float = 45.0,
        minimumSize: Float = 0.15,
        maximumObservations: Int = 5
    ) {
        self.minimumConfidence = min(max(minimumConfidence, 0), 1)
        self.minimumAspectRatio = min(max(minimumAspectRatio, 0.05), 1)
        self.maximumAspectRatio = min(max(maximumAspectRatio, self.minimumAspectRatio), 1)
        self.quadratureTolerance = min(max(quadratureTolerance, 0), 45)
        self.minimumSize = min(max(minimumSize, 0.05), 1)
        self.maximumObservations = max(1, maximumObservations)
    }
}

/// Offline document boundary detector backed by Apple Vision's `VNDetectRectanglesRequest`.
public final class PerspectiveDetector: Sendable {
    public init() {}

    /// Detects the most prominent document quadrilateral in `cgImage`, returning `nil` if none is found.
    public func detectQuad(
        in cgImage: CGImage,
        configuration: PerspectiveDetectionConfiguration = .default
    ) async throws -> PerspectiveQuad? {
        try await Task.detached(priority: .userInitiated) {
            try Self.detectQuadSync(in: cgImage, configuration: configuration)
        }.value
    }

    /// Detects the most prominent document quadrilateral in encoded image `Data`.
    public func detectQuad(
        in imageData: Data,
        configuration: PerspectiveDetectionConfiguration = .default
    ) async throws -> PerspectiveQuad? {
        let cgImage = try ImageCodec.decodeCGImage(from: imageData)
        return try await detectQuad(in: cgImage, configuration: configuration)
    }

    /// Synchronous Vision rectangle detection helper suitable for detached background tasks.
    public static func detectQuadSync(
        in cgImage: CGImage,
        configuration: PerspectiveDetectionConfiguration = .default
    ) throws -> PerspectiveQuad? {
        let request = VNDetectRectanglesRequest()
        request.minimumConfidence = configuration.minimumConfidence
        request.minimumAspectRatio = configuration.minimumAspectRatio
        request.maximumAspectRatio = configuration.maximumAspectRatio
        request.quadratureTolerance = configuration.quadratureTolerance
        request.minimumSize = configuration.minimumSize
        request.maximumObservations = configuration.maximumObservations

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])

        guard let observations = request.results, !observations.isEmpty else {
            return nil
        }

        // Prefer the highest-scoring valid quad weighted by confidence and normalized area.
        var bestQuad: PerspectiveQuad?
        var bestScore: Double = -1

        for observation in observations {
            let quad = PerspectiveQuad.fromVision(
                topLeft: observation.topLeft,
                topRight: observation.topRight,
                bottomRight: observation.bottomRight,
                bottomLeft: observation.bottomLeft
            )
            guard quad.isValid else { continue }
            let score = Double(observation.confidence) * quad.area
            if score > bestScore {
                bestScore = score
                bestQuad = quad
            }
        }

        return bestQuad
    }
}
