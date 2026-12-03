import AVFoundation
import AppCore
import CoreMedia
import Foundation

public enum MediaClipEditError: Error, Equatable, Sendable, LocalizedError {
    case invalidRange
    case unsupported
    case verificationFailed

    public var errorDescription: String? {
        switch self {
        case .invalidRange: "Choose a valid range within the video."
        case .unsupported: "This video can't be trimmed without re-encoding."
        case .verificationFailed: "The trimmed copy couldn't be verified. The original was kept."
        }
    }
}

/// Creates verified copies; the source is never modified.
public struct MediaClipEditor: Sendable {
    public init() {}

    /// Trims with compressed samples passed through. A range that can't be represented accurately or an export
    /// that changes unrequested metadata is refused before the private partial is committed.
    @concurrent
    public func trim(source: URL, output: URL, startSeconds: Double, endSeconds: Double) async throws {
        await WorkSlots.downscales.acquire()
        do {
            try await trimInSlot(source: source, output: output, startSeconds: startSeconds, endSeconds: endSeconds)
        } catch {
            await WorkSlots.downscales.release()
            throw error
        }
        await WorkSlots.downscales.release()
    }

    /// Removes audio tracks without re-encoding video. Any other metadata loss prevents publishing the copy.
    @concurrent
    public func mute(source: URL, output: URL) async throws {
        await WorkSlots.downscales.acquire()
        do {
            try await muteInSlot(source: source, output: output)
        } catch {
            await WorkSlots.downscales.release()
            throw error
        }
        await WorkSlots.downscales.release()
    }

    private func muteInSlot(source: URL, output: URL) async throws {
        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath: output.path) { throw DownscaleError.outputExists }
        let asset = AVURLAsset(url: source)
        let tracks = try await asset.load(.tracks)
        guard tracks.contains(where: { $0.mediaType == .video }) else { throw MediaClipEditError.unsupported }
        let composition = AVMutableComposition()
        for track in tracks where track.mediaType != .audio {
            guard
                let copy = composition.addMutableTrack(withMediaType: track.mediaType, preferredTrackID: track.trackID)
            else { throw MediaClipEditError.unsupported }
            let range = try await track.load(.timeRange)
            try copy.insertTimeRange(range, of: track, at: range.start)
            copy.preferredTransform = try await track.load(.preferredTransform)
            copy.isEnabled = try await track.load(.isEnabled)
            copy.languageCode = try await track.load(.languageCode)
            copy.extendedLanguageTag = try await track.load(.extendedLanguageTag)
        }
        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw MediaClipEditError.unsupported
        }
        let audioIndices = Set(
            tracks.enumerated().compactMap { index, track in
                track.mediaType == .audio ? index : nil
            })
        let original = try await MediaInspector().inventory(of: source)
        let kept = MetadataInventory(
            items: original.items.filter { item in
                if item.key.hasPrefix("audio.") { return false }
                let parts = item.key.split(separator: ".", maxSplits: 2)
                if parts.count == 3, parts[0] == "trackmeta", let index = Int(parts[1]), audioIndices.contains(index) {
                    return false
                }
                return true
            })
        export.metadata = try await asset.load(.metadata)
        let partial = AtomicOutput.partialURL(for: output)
        var committed = false
        defer { if !committed { try? FileManager.default.removeItem(at: partial) } }
        let fileType = OutputContainer.fileType(for: output)
        try await export.export(to: partial, as: fileType)
        try Task.checkCancellation()
        try FileAttributes.copy(from: source, to: partial)
        let mime = fileType == .mov ? "video/quicktime" : "video/mp4"
        let result = AVURLAsset(url: partial, options: [AVURLAssetOverrideMIMETypeKey: mime])
        let resultTracks = try await result.load(.tracks)
        let keptTracks = tracks.filter { $0.mediaType != .audio }
        guard keptTracks.count == resultTracks.count else { throw MediaClipEditError.verificationFailed }
        for (original, copy) in zip(keptTracks, resultTracks) {
            let originalRange = try await original.load(.timeRange)
            let copyRange = try await copy.load(.timeRange)
            guard original.mediaType == copy.mediaType,
                originalRange.start.seconds.isFinite, copyRange.start.seconds.isFinite,
                originalRange.duration.seconds.isFinite, copyRange.duration.seconds.isFinite,
                abs(originalRange.start.seconds - copyRange.start.seconds) < 0.1,
                abs(originalRange.duration.seconds - copyRange.duration.seconds) < 0.1
            else { throw MediaClipEditError.verificationFailed }
        }
        let after = try await MediaInspector().inventory(of: partial, asset: result)
        let diff = MetadataDiff.report(source: kept, output: after)
        guard diff.lost.isEmpty,
            diff.changed.allSatisfy({
                $0.key == "video.duration" || ($0.key.hasPrefix("timed.") && $0.key.hasSuffix(".duration"))
            })
        else { throw MediaClipEditError.verificationFailed }
        try Task.checkCancellation()
        try AtomicOutput.commit(partial: partial, to: output)
        committed = true
    }

    private func trimInSlot(source: URL, output: URL, startSeconds: Double, endSeconds: Double) async throws {
        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath: output.path) { throw DownscaleError.outputExists }
        guard startSeconds.isFinite, endSeconds.isFinite, startSeconds >= 0, endSeconds > startSeconds else {
            throw MediaClipEditError.invalidRange
        }
        let asset = AVURLAsset(url: source)
        let sourceDuration = try await asset.load(.duration).seconds
        guard sourceDuration.isFinite, endSeconds <= sourceDuration else { throw MediaClipEditError.invalidRange }
        guard !(try await asset.loadTracks(withMediaType: .video)).isEmpty,
            let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough)
        else { throw MediaClipEditError.unsupported }
        let before = try await MediaInspector().inventory(of: source)
        export.timeRange = CMTimeRange(
            start: CMTime(seconds: startSeconds, preferredTimescale: 600_000),
            duration: CMTime(seconds: endSeconds - startSeconds, preferredTimescale: 600_000))
        export.metadata = try await asset.load(.metadata)
        let partial = AtomicOutput.partialURL(for: output)
        var committed = false
        defer { if !committed { try? FileManager.default.removeItem(at: partial) } }
        try await export.export(to: partial, as: OutputContainer.fileType(for: output))
        try Task.checkCancellation()
        try FileAttributes.copy(from: source, to: partial)
        let fileType = OutputContainer.fileType(for: output)
        let mimeType = fileType == .mov ? "video/quicktime" : "video/mp4"
        let result = AVURLAsset(url: partial, options: [AVURLAssetOverrideMIMETypeKey: mimeType])
        let actualDuration = try await result.load(.duration).seconds
        guard actualDuration.isFinite, abs(actualDuration - (endSeconds - startSeconds)) < 0.1 else {
            throw MediaClipEditError.verificationFailed
        }
        let sourceTracks = try await asset.load(.tracks)
        let resultTracks = try await result.load(.tracks)
        guard sourceTracks.count == resultTracks.count else { throw MediaClipEditError.verificationFailed }
        for (sourceTrack, resultTrack) in zip(sourceTracks, resultTracks) {
            guard sourceTrack.mediaType == resultTrack.mediaType,
                TrimTrackCoverage.matches(
                    original: try await sourceTrack.load(.timeRange), selected: export.timeRange,
                    outputDuration: try await resultTrack.load(.timeRange).duration.seconds)
            else { throw MediaClipEditError.verificationFailed }
        }
        let after = try await MediaInspector().inventory(of: partial, asset: result)
        let diff = MetadataDiff.report(source: before, output: after)
        guard diff.lost.isEmpty,
            diff.changed.allSatisfy({
                $0.key == "video.duration" || $0.key.hasPrefix("audio.") && $0.key.hasSuffix(".duration")
                    || $0.key.hasPrefix("timed.") && $0.key.hasSuffix(".duration")
            })
        else {
            throw MediaClipEditError.verificationFailed
        }
        try Task.checkCancellation()
        try AtomicOutput.commit(partial: partial, to: output)
        committed = true
    }
}

enum TrimTrackCoverage {
    static func matches(original: CMTimeRange, selected: CMTimeRange, outputDuration: Double) -> Bool {
        let expected = CMTimeRangeGetIntersection(original, otherRange: selected).duration.seconds
        return expected.isFinite && expected > 0 && outputDuration.isFinite && abs(outputDuration - expected) < 0.1
    }
}
