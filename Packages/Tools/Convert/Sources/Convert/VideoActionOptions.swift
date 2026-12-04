import Foundation
import MediaEngine

/// Session choices for a video action. The normal conversion remains the default.
public struct VideoActionOptions: Sendable, Equatable {
    public enum Mode: String, CaseIterable, Identifiable, Sendable {
        case convert, trim, mute, extractAudio, gif, speed, extractFrames

        public var id: Self { self }
        public var title: String {
            switch self {
            case .convert: "Convert Video"
            case .trim: "Trim Video"
            case .mute: "Mute Video"
            case .extractAudio: "Extract Audio"
            case .gif: "Make GIF / APNG"
            case .speed: "Change Speed"
            case .extractFrames: "Extract Still Frames"
            }
        }
    }

    public var mode = Mode.convert
    public var startSeconds = 0.0
    public var endSeconds = 1.0
    public var gif = GIFOptions()
    public var speedRate = 2.0
    public var frameCount = 5
    public var frameFormat: MediaFrameExtractor.ImageFormat = .png

    public init() {}

    public var isValid: Bool {
        switch mode {
        case .trim:
            return startSeconds.isFinite && endSeconds.isFinite && startSeconds >= 0 && endSeconds > startSeconds
        case .speed:
            return speedRate.isFinite && speedRate >= 0.25 && speedRate <= 8.0 && speedRate != 1.0
        case .extractFrames:
            return (1...120).contains(frameCount)
        default:
            return true
        }
    }

    public var action: VideoAction? {
        guard isValid else { return nil }
        switch mode {
        case .convert: return nil
        case .trim: return .trim(start: startSeconds, end: endSeconds)
        case .mute: return .mute
        case .extractAudio: return .extractAudio
        case .gif: return .gif(gif)
        case .speed: return .speed(rate: speedRate)
        case .extractFrames: return .extractFrames(count: frameCount, format: frameFormat)
        }
    }

    /// The changes the user must see and acknowledge before queueing an action.
    public var lossDescriptions: [String] {
        if let action { return action.lossDescriptions }
        return switch mode {
        case .convert: []
        case .trim: ["Footage outside the selected range"]
        case .mute: ["Audio"]
        case .extractAudio: ["Video and incompatible metadata"]
        case .gif: ["Audio and video metadata", "HDR color and full video quality"]
        case .speed: ["Original timing and frame cadence"]
        case .extractFrames: ["Motion, audio and container metadata"]
        }
    }
}
