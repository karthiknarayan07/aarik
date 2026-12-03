import AVFoundation
import Foundation

public enum VideoAudioExtractionError: Error, Equatable, Sendable, LocalizedError {
    case noAudio
    case unsupported
    case verificationFailed

    public var errorDescription: String? {
        switch self {
        case .noAudio: "This video has no audio to extract."
        case .unsupported: "Audio couldn't be extracted from this video."
        case .verificationFailed: "The extracted audio couldn't be verified. The original was kept."
        }
    }
}

/// Creates an M4A copy of a video's audio; the source remains untouched.
public struct VideoAudioExtractor: Sendable {
    public init() {}

    @concurrent
    public func extract(source: URL, output: URL) async throws {
        await WorkSlots.downscales.acquire()
        do {
            try await extractInSlot(source: source, output: output)
        } catch {
            await WorkSlots.downscales.release()
            throw error
        }
        await WorkSlots.downscales.release()
    }

    private func extractInSlot(source: URL, output: URL) async throws {
        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath: output.path) { throw DownscaleError.outputExists }
        guard output.pathExtension.lowercased() == "m4a" else { throw VideoAudioExtractionError.unsupported }
        let asset = AVURLAsset(url: source)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard !audioTracks.isEmpty else { throw VideoAudioExtractionError.noAudio }
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw VideoAudioExtractionError.unsupported
        }
        export.metadata = try await asset.load(.metadata)
        let partial = AtomicOutput.partialURL(for: output)
        var committed = false
        defer { if !committed { try? FileManager.default.removeItem(at: partial) } }
        try await export.export(to: partial, as: .m4a)
        try Task.checkCancellation()
        let audio = AVURLAsset(url: partial, options: [AVURLAssetOverrideMIMETypeKey: "audio/mp4"])
        let resultTracks = try await audio.loadTracks(withMediaType: .audio)
        let videoTracks = try await audio.loadTracks(withMediaType: .video)
        let duration = try await audio.load(.duration).seconds
        let sourceDuration = try await asset.load(.duration).seconds
        let size = try partial.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard !resultTracks.isEmpty, videoTracks.isEmpty, duration.isFinite, sourceDuration.isFinite,
            abs(duration - sourceDuration) < 0.1, size > 0
        else { throw VideoAudioExtractionError.verificationFailed }
        try FileAttributes.copy(from: source, to: partial)
        try Task.checkCancellation()
        try AtomicOutput.commit(partial: partial, to: output)
        committed = true
    }
}
