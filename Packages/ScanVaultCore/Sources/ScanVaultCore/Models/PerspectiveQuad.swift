import CoreGraphics
import Foundation

/// Identifies one of the four corners of a `PerspectiveQuad`.
public enum PerspectiveCorner: String, CaseIterable, Hashable, Identifiable, Sendable {
    case topLeft
    case topRight
    case bottomRight
    case bottomLeft

    public var id: String { rawValue }
}

/// Normalized 4-corner document quadrilateral with origin at top-left (values in `[0, 1]`).
///
/// Corners are ordered clockwise in top-left (UI) coordinate space:
/// `topLeft -> topRight -> bottomRight -> bottomLeft`.
public struct PerspectiveQuad: Codable, Equatable, Hashable, Sendable {
    public var topLeft: CGPoint
    public var topRight: CGPoint
    public var bottomRight: CGPoint
    public var bottomLeft: CGPoint

    /// Full image bounds (identity quadrilateral).
    public static let full = PerspectiveQuad(
        topLeft: CGPoint(x: 0, y: 0),
        topRight: CGPoint(x: 1, y: 0),
        bottomRight: CGPoint(x: 1, y: 1),
        bottomLeft: CGPoint(x: 0, y: 1)
    )

    /// Slightly inset default quad useful when manually framing a document without auto-detection.
    public static let defaultInset = PerspectiveQuad(
        topLeft: CGPoint(x: 0.08, y: 0.08),
        topRight: CGPoint(x: 0.92, y: 0.08),
        bottomRight: CGPoint(x: 0.92, y: 0.92),
        bottomLeft: CGPoint(x: 0.08, y: 0.92)
    )

    public init(
        topLeft: CGPoint,
        topRight: CGPoint,
        bottomRight: CGPoint,
        bottomLeft: CGPoint
    ) {
        self.topLeft = Self.clamp(topLeft, fallback: CGPoint(x: 0, y: 0))
        self.topRight = Self.clamp(topRight, fallback: CGPoint(x: 1, y: 0))
        self.bottomRight = Self.clamp(bottomRight, fallback: CGPoint(x: 1, y: 1))
        self.bottomLeft = Self.clamp(bottomLeft, fallback: CGPoint(x: 0, y: 1))
    }

    private enum CodingKeys: String, CodingKey {
        case topLeft, topRight, bottomRight, bottomLeft
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let tl = try container.decode(CGPoint.self, forKey: .topLeft)
        let tr = try container.decode(CGPoint.self, forKey: .topRight)
        let br = try container.decode(CGPoint.self, forKey: .bottomRight)
        let bl = try container.decode(CGPoint.self, forKey: .bottomLeft)
        self.init(topLeft: tl, topRight: tr, bottomRight: br, bottomLeft: bl)
    }

    public var points: [CGPoint] {
        [topLeft, topRight, bottomRight, bottomLeft]
    }

    public func point(for corner: PerspectiveCorner) -> CGPoint {
        switch corner {
        case .topLeft: return topLeft
        case .topRight: return topRight
        case .bottomRight: return bottomRight
        case .bottomLeft: return bottomLeft
        }
    }

    public func updating(_ corner: PerspectiveCorner, to point: CGPoint) -> PerspectiveQuad {
        var copy = self
        let clamped = Self.clamp(point, fallback: self.point(for: corner))
        switch corner {
        case .topLeft: copy.topLeft = clamped
        case .topRight: copy.topRight = clamped
        case .bottomRight: copy.bottomRight = clamped
        case .bottomLeft: copy.bottomLeft = clamped
        }
        return copy
    }

    /// True when all four corners are essentially at the full image boundaries.
    public var isFull: Bool {
        Self.distance(topLeft, CGPoint(x: 0, y: 0)) < 0.002 &&
        Self.distance(topRight, CGPoint(x: 1, y: 0)) < 0.002 &&
        Self.distance(bottomRight, CGPoint(x: 1, y: 1)) < 0.002 &&
        Self.distance(bottomLeft, CGPoint(x: 0, y: 1)) < 0.002
    }

    /// Normalized area in `[0, 1]` calculated via the Shoelace formula.
    public var area: Double {
        let pts = points
        var sum = 0.0
        for i in 0..<4 {
            let a = pts[i]
            let b = pts[(i + 1) % 4]
            sum += Double(a.x) * Double(b.y) - Double(b.x) * Double(a.y)
        }
        return abs(sum) * 0.5
    }

    /// True when the quad is strictly convex in clockwise top-left order and covers at least 1% of the image.
    public var isValid: Bool {
        let pts = points
        for pt in pts {
            guard pt.x.isFinite, pt.y.isFinite,
                  pt.x >= 0, pt.x <= 1,
                  pt.y >= 0, pt.y <= 1 else {
                return false
            }
        }
        guard area >= 0.01 else { return false }

        // In top-left Y-down space, clockwise traversal has strictly positive 2D cross products at every vertex.
        for i in 0..<4 {
            let p0 = pts[i]
            let p1 = pts[(i + 1) % 4]
            let p2 = pts[(i + 2) % 4]
            let cross = Double(p1.x - p0.x) * Double(p2.y - p1.y) - Double(p1.y - p0.y) * Double(p2.x - p1.x)
            if cross <= 1e-5 {
                return false
            }
        }
        return true
    }

    /// Clamps all corners into `[0, 1]` and reorders arbitrary corner arrangements into canonical
    /// clockwise order starting from `topLeft`.
    public func normalized() -> PerspectiveQuad {
        let clamped = points.map { Self.clamp($0, fallback: CGPoint(x: 0.5, y: 0.5)) }
        let cx = clamped.reduce(0.0) { $0 + Double($1.x) } / 4.0
        let cy = clamped.reduce(0.0) { $0 + Double($1.y) } / 4.0

        // Sort clockwise around centroid in Y-down space (increasing atan2).
        let sorted = clamped.sorted { a, b in
            let angleA = atan2(Double(a.y) - cy, Double(a.x) - cx)
            let angleB = atan2(Double(b.y) - cy, Double(b.x) - cx)
            return angleA < angleB
        }

        // Rotate so the point closest to (0, 0) (minimum x + y) becomes topLeft.
        let startIndex = sorted.indices.min { lhs, rhs in
            (sorted[lhs].x + sorted[lhs].y) < (sorted[rhs].x + sorted[rhs].y)
        } ?? 0

        let ordered = (0..<4).map { sorted[(startIndex + $0) % 4] }
        return PerspectiveQuad(
            topLeft: ordered[0],
            topRight: ordered[1],
            bottomRight: ordered[2],
            bottomLeft: ordered[3]
        )
    }

    /// Converts Vision bottom-left normalized coordinates into a canonical top-left `PerspectiveQuad`.
    public static func fromVision(
        topLeft: CGPoint,
        topRight: CGPoint,
        bottomRight: CGPoint,
        bottomLeft: CGPoint
    ) -> PerspectiveQuad {
        PerspectiveQuad(
            topLeft: CGPoint(x: topLeft.x, y: 1.0 - topLeft.y),
            topRight: CGPoint(x: topRight.x, y: 1.0 - topRight.y),
            bottomRight: CGPoint(x: bottomRight.x, y: 1.0 - bottomRight.y),
            bottomLeft: CGPoint(x: bottomLeft.x, y: 1.0 - bottomLeft.y)
        ).normalized()
    }

    /// Maps normalized top-left corners to CoreImage bottom-left pixel coordinates clamped to `extent`.
    public func ciCorners(in extent: CGRect) -> (
        topLeft: CGPoint,
        topRight: CGPoint,
        bottomRight: CGPoint,
        bottomLeft: CGPoint
    ) {
        guard !extent.isEmpty,
              !extent.isInfinite,
              extent.origin.x.isFinite,
              extent.origin.y.isFinite,
              extent.width.isFinite,
              extent.height.isFinite,
              extent.width > 0,
              extent.height > 0 else {
            return (.zero, .zero, .zero, .zero)
        }
        func mapPoint(_ pt: CGPoint) -> CGPoint {
            let nx = pt.x.isFinite ? min(max(pt.x, 0), 1) : 0
            let ny = pt.y.isFinite ? min(max(pt.y, 0), 1) : 0
            let x = extent.origin.x + nx * extent.width
            // Flip Y from top-left UI space to bottom-left CoreImage space.
            let y = extent.origin.y + (1.0 - ny) * extent.height
            return CGPoint(
                x: min(max(x, extent.minX), extent.maxX),
                y: min(max(y, extent.minY), extent.maxY)
            )
        }
        return (
            topLeft: mapPoint(topLeft),
            topRight: mapPoint(topRight),
            bottomRight: mapPoint(bottomRight),
            bottomLeft: mapPoint(bottomLeft)
        )
    }

    public func hash(into hasher: inout Hasher) {
        for pt in points {
            hasher.combine(Double(pt.x))
            hasher.combine(Double(pt.y))
        }
    }

    private static func clamp(_ point: CGPoint, fallback: CGPoint) -> CGPoint {
        let x = point.x.isFinite ? min(max(point.x, 0), 1) : fallback.x
        let y = point.y.isFinite ? min(max(point.y, 0), 1) : fallback.y
        return CGPoint(x: x, y: y)
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        hypot(Double(a.x - b.x), Double(a.y - b.y))
    }
}
