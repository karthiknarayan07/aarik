import AVFoundation
import AppCore
import Foundation
import MediaEngine

/// Actions create separate copies; they never replace or trash a source.
public enum VideoAction: Codable, Equatable, Sendable {
    case trim(start: Double, end: Double)
    case mute
    case extractAudio
    case gif(GIFOptions)

    public var title: String {
        switch self {
        case .trim: "Trim Video"
        case .mute: "Mute Video"
        case .extractAudio: "Extract Audio"
        case .gif: "Make GIF"
        }
    }

    public var lossDescriptions: [String] {
        switch self {
        case .trim: ["Footage outside the selected range"]
        case .mute: ["Audio"]
        case .extractAudio: ["Video and incompatible metadata"]
        case .gif: ["Audio and video metadata", "HDR color and full video quality"]
        }
    }
}

public enum VideoActionError: Error, Sendable, Equatable, LocalizedError {
    case copyDestinationRequired
    case changesNotAcknowledged

    public var errorDescription: String? {
        switch self {
        case .copyDestinationRequired: "Choose a folder for this copy; the original cannot be replaced."
        case .changesNotAcknowledged: "Review the changes to the copy before adding this action."
        }
    }
}

/// Runs a media action in a chosen folder, reserving space and selecting an exclusive output name.
public struct VideoActionService: Sendable {
    private let diskSpace: DiskSpaceCheck

    public init(diskSpace: DiskSpaceCheck = DiskSpaceCheck()) {
        self.diskSpace = diskSpace
    }

    @concurrent
    public func run(
        source: URL, destination: URL, action: VideoAction, nameAfter: URL? = nil,
        reservationOwner: UUID? = nil, additionalSpace: [SpaceNeed] = [],
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        try Task.checkCancellation()
        let size = Int64(try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        let asset = AVURLAsset(url: source)
        let estimatedSpace: Int64
        switch action {
        case .gif(let options):
            estimatedSpace = try await Self.gifReservation(asset: asset, options: options, sourceSize: size)
        case .extractAudio:
            estimatedSpace = try Self.audioReservation(
                duration: try await asset.load(.duration).seconds, sourceSize: size)
        case .trim, .mute:
            estimatedSpace = size
        }
        let owner = reservationOwner ?? UUID()
        defer { if reservationOwner == nil { diskSpace.release(owner: owner) } }
        try diskSpace.verify(
            additionalSpace + [SpaceNeed(url: destination, bytes: estimatedSpace)], reservingFor: owner)
        let (label, pathExtension): (String, String)
        switch action {
        case .trim:
            (label, pathExtension) = ("Trimmed", try await OutputContainer.pathExtension(forSource: source))
        case .mute:
            (label, pathExtension) = ("Muted", try await OutputContainer.pathExtension(forSource: source))
        case .extractAudio:
            (label, pathExtension) = ("Audio", "m4a")
        case .gif:
            (label, pathExtension) = ("Animation", "gif")
        }
        let candidate = OutputNamer.url(
            for: nameAfter ?? source, label: label, in: destination, pathExtension: pathExtension)
        let lease = try await VideoActionDirectoryLease.acquire(directory: destination, output: candidate)
        defer { withExtendedLifetime(lease) {} }
        for _ in 0..<3 {
            try Task.checkCancellation()
            let output = OutputNamer.url(
                for: nameAfter ?? source, label: label, in: destination, pathExtension: pathExtension)
            do {
                switch action {
                case .trim(let start, let end):
                    try await MediaClipEditor().trim(
                        source: source, output: output, startSeconds: start, endSeconds: end)
                case .mute:
                    try await MediaClipEditor().mute(source: source, output: output)
                case .extractAudio:
                    try await VideoAudioExtractor().extract(source: source, output: output)
                case .gif(let options):
                    try await VideoGIFExporter().export(
                        source: source, output: output, framesPerSecond: options.framesPerSecond,
                        maxWidth: options.maxWidth, progress: progress)
                }
            } catch DownscaleError.outputExists {
                continue
            }
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: output)
                throw CancellationError()
            }
            progress(1)
            return output
        }
        throw ConvertRunnerError.nameTaken
    }

    static func audioReservation(duration: Double, sourceSize: Int64) throws -> Int64 {
        // Leave room for a high-rate AAC stream even when the source audio is much more compressed.
        let bound = duration * 192_000 + 1_000_000
        guard duration.isFinite, duration > 0, bound.isFinite, bound < Double(Int64.max) else {
            throw VideoAudioExtractionError.unsupported
        }
        return max(sourceSize, Int64(bound.rounded(.up)))
    }

    private static func gifReservation(asset: AVURLAsset, options: GIFOptions, sourceSize: Int64) async throws -> Int64
    {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw VideoGIFError.unsupportedVideo
        }
        let size = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let display = CGRect(origin: .zero, size: size).applying(transform).standardized.size
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0, display.width > 0, display.height > 0 else {
            throw VideoGIFError.unsupportedVideo
        }
        let scale = min(1, Double(options.maxWidth) / Double(display.width))
        // GIF LZW can be much larger than its preview estimate; reserve two bytes per pixel per frame plus headers.
        let bound =
            ceil(duration * Double(options.framesPerSecond)) * Double(display.width * display.height)
            * scale * scale * 2 + 1_000_000
        guard bound.isFinite, bound < Double(Int64.max) else { throw VideoGIFError.unsupportedVideo }
        return max(sourceSize, Int64(bound.rounded(.up)))
    }
}
