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
        let safeConf = minimumConfidence.isFinite ? minimumConfidence : 0.5
        let safeMinAR = minimumAspectRatio.isFinite ? minimumAspectRatio : 0.25
        let safeMaxAR = maximumAspectRatio.isFinite ? maximumAspectRatio : 1.0
        let safeQuadTol = quadratureTolerance.isFinite ? quadratureTolerance : 45.0
        let safeMinSize = minimumSize.isFinite ? minimumSize : 0.15
        self.minimumConfidence = min(max(safeConf, 0), 1)
        self.minimumAspectRatio = min(max(safeMinAR, 0.05), 1)
        self.maximumAspectRatio = min(max(safeMaxAR, self.minimumAspectRatio), 1)
        self.quadratureTolerance = min(max(safeQuadTol, 0), 45)
        self.minimumSize = min(max(safeMinSize, 0.05), 1)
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
    /// Performs image decoding off the caller's executor (safe to call from `@MainActor`).
    public func detectQuad(
        in imageData: Data,
        configuration: PerspectiveDetectionConfiguration = .default
    ) async throws -> PerspectiveQuad? {
        try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let cgImage = try ImageCodec.decodeCGImage(from: imageData)
            try Task.checkCancellation()
            return try Self.detectQuadSync(in: cgImage, configuration: configuration)
        }.value
    }

    /// Synchronous Vision rectangle detection helper suitable for detached background tasks.
    public static func detectQuadSync(
        in cgImage: CGImage,
        configuration: PerspectiveDetectionConfiguration = .default
    ) throws -> PerspectiveQuad? {
        guard cgImage.width >= 2, cgImage.height >= 2 else {
            return nil
        }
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
