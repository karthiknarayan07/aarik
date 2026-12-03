import AVFoundation
import Foundation

public enum AudioError: LocalizedError, Equatable, Sendable {
    case invalidInput
    case noAudio
    case speechUnavailable
    case unsupportedLocale
    case emptyTranscript
    case invalidRange
    case noSpeechDetected
    case write
    case exists
    case verification(String)

    public var errorDescription: String? {
        switch self {
        case .invalidInput: "This audio or video file could not be opened."
        case .noAudio: "This file has no audio track."
        case .speechUnavailable: "On-device speech recognition is unavailable on this device."
        case .unsupportedLocale: "Speech recognition does not support the selected language."
        case .emptyTranscript: "No spoken words were recognized in this recording."
        case .invalidRange: "Choose a valid start and end time within the recording."
        case .noSpeechDetected: "No active audio remained after trimming silence."
        case .write: "The output audio could not be written."
        case .exists: "A file already exists at the destination."
        case .verification(let reason): "The output audio could not be verified (\(reason))."
        }
    }
}

public struct AudioFileInfo: Equatable, Sendable {
    public let durationSeconds: Double
    public let byteSize: Int64
    public let hasAudio: Bool
    public let hasVideo: Bool
    public let sampleRate: Double?
    public let channelCount: Int?

    public init(
        durationSeconds: Double,
        byteSize: Int64,
        hasAudio: Bool,
        hasVideo: Bool,
        sampleRate: Double? = nil,
        channelCount: Int? = nil
    ) {
        self.durationSeconds = durationSeconds
        self.byteSize = byteSize
        self.hasAudio = hasAudio
        self.hasVideo = hasVideo
        self.sampleRate = sampleRate
        self.channelCount = channelCount
    }
}

enum AudioFileInspector {
    static func inspect(_ url: URL) async throws -> AudioFileInfo {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }

        let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)

        guard !audioTracks.isEmpty else {
            throw AudioError.noAudio
        }
        guard duration.isFinite, duration > 0 else {
            throw AudioError.invalidInput
        }

        var sampleRate: Double?
        var channelCount: Int?
        if let track = audioTracks.first,
            let descriptions = try? await track.load(.formatDescriptions),
            let first = descriptions.first,
            let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(first)?.pointee
        {
            sampleRate = asbd.mSampleRate
            channelCount = Int(asbd.mChannelsPerFrame)
        }

        return AudioFileInfo(
            durationSeconds: duration,
            byteSize: size,
            hasAudio: true,
            hasVideo: !videoTracks.isEmpty,
            sampleRate: sampleRate,
            channelCount: channelCount
        )
    }

    static func coordinatedCopy(from source: URL, to destination: URL) throws {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var copyError: (any Error)?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { readable in
            do {
                try FileManager.default.copyItem(at: readable, to: destination)
            } catch {
                copyError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let copyError { throw copyError }
    }
}
