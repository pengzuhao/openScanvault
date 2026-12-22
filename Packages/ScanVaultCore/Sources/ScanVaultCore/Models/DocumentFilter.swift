import Foundation

/// Document enhancement preset applied by `DocumentEnhancer`.
public enum DocumentFilter: String, Codable, CaseIterable, Sendable, Identifiable {
    case original
    case crispBW
    case grayscale
    case contrastBoost

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .original: return "Original"
        case .crispBW: return "Crisp B&W"
        case .grayscale: return "Grayscale"
        case .contrastBoost: return "Contrast Boost"
        }
    }

    public var localizedChineseName: String {
        switch self {
        case .original: return "原图"
        case .crispBW: return "锐利黑白"
        case .grayscale: return "清晰灰度"
        case .contrastBoost: return "增强对比"
        }
    }
}
