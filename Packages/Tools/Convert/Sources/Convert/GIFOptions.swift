import Foundation
import MediaEngine

/// GIF or APNG animation options; the estimate is a rough guide, not an output limit.
public struct GIFOptions: Codable, Equatable, Sendable {
    public enum AnimatedFormat: String, Codable, CaseIterable, Sendable, Identifiable {
        case gif, apng

        public var id: Self { self }
        public var title: String {
            switch self {
            case .gif: "GIF"
            case .apng: "Animated PNG (APNG)"
            }
        }
        public var mediaFormat: VideoAnimationFormat {
            switch self {
            case .gif: .gif
            case .apng: .apng
            }
        }
    }

    public enum FrameRate: String, Codable, CaseIterable, Sendable, Identifiable {
        case compact, balanced, smooth
        public var id: Self { self }
        public var value: Int {
            switch self {
            case .compact: 5
            case .balanced: 10
            case .smooth: 20
            }
        }
        public var title: String { "\(value) fps" }
    }

    public enum Width: String, Codable, CaseIterable, Sendable, Identifiable {
        case compact, balanced, large
        public var id: Self { self }
        public var value: Int {
            switch self {
            case .compact: 320
            case .balanced: 480
            case .large: 960
            }
        }
        public var title: String { "\(value) px" }
    }

    public var format: AnimatedFormat = .gif
    public var frameRate: FrameRate = .balanced
    public var width: Width = .balanced
    public var framesPerSecond: Int { frameRate.value }
    public var maxWidth: Int { width.value }

    public init() {}

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        format = try container.decodeIfPresent(AnimatedFormat.self, forKey: .format) ?? .gif
        frameRate = try container.decodeIfPresent(FrameRate.self, forKey: .frameRate) ?? .balanced
        width = try container.decodeIfPresent(Width.self, forKey: .width) ?? .balanced
    }

    public func estimatedBytes(duration: Double, sourceWidth: Int, sourceHeight: Int) -> Int64? {
        guard duration.isFinite, duration > 0, sourceWidth > 0, sourceHeight > 0 else { return nil }
        let scale = min(1, Double(maxWidth) / Double(sourceWidth))
        let width = Double(sourceWidth) * scale
        let height = Double(sourceHeight) * scale
        // Palette compression varies greatly; assume a quarter byte per pixel per frame for an approximate preview.
        let estimate = duration * Double(framesPerSecond) * width * height * 0.25
        guard estimate.isFinite, estimate >= 1, estimate < Double(Int64.max) else { return nil }
        return Int64(estimate.rounded())
    }
}
