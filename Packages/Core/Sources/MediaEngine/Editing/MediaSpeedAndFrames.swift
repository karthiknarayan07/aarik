import AVFoundation
import AppCore
import CoreGraphics
import CoreMedia
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Changes playback speed (slow-motion or timelapse) into a separate verified copy.
public struct MediaSpeedEditor: Sendable {
    public init() {}

    @concurrent
    public func changeSpeed(
        source: URL,
        output: URL,
        rate: Double,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws {
        await WorkSlots.downscales.acquire()
        do {
            try await changeSpeedInSlot(source: source, output: output, rate: rate, progress: progress)
        } catch {
            await WorkSlots.downscales.release()
            throw error
        }
        await WorkSlots.downscales.release()
    }

    private func changeSpeedInSlot(
        source: URL,
        output: URL,
        rate: Double,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath: output.path) { throw DownscaleError.outputExists }
        guard rate.isFinite, rate >= 0.25, rate <= 8.0, rate != 1.0 else {
            throw MediaClipEditError.invalidRange
        }
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration)
        guard duration.seconds.isFinite, duration.seconds > 0 else {
            throw MediaClipEditError.unsupported
        }
        let tracks = try await asset.load(.tracks)
        guard let videoTrack = tracks.first(where: { $0.mediaType == .video }) else {
            throw MediaClipEditError.unsupported
        }

        let composition = AVMutableComposition()
        let fullRange = CMTimeRange(start: .zero, duration: duration)
        let scaledDuration = CMTimeMultiplyByFloat64(duration, multiplier: 1.0 / rate)

        let compVideo = composition.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        guard let compVideo else { throw MediaClipEditError.unsupported }
        try compVideo.insertTimeRange(fullRange, of: videoTrack, at: .zero)
        compVideo.preferredTransform = try await videoTrack.load(.preferredTransform)
        compVideo.scaleTimeRange(fullRange, toDuration: scaledDuration)

        if let audioTrack = tracks.first(where: { $0.mediaType == .audio }),
            let compAudio = composition.addMutableTrack(
                withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        {
            let audioRange = try await audioTrack.load(.timeRange)
            let clampedAudio = fullRange.intersection(audioRange)
            if clampedAudio.duration.seconds > 0 {
                try compAudio.insertTimeRange(clampedAudio, of: audioTrack, at: .zero)
                let scaledAudioDuration = CMTimeMultiplyByFloat64(clampedAudio.duration, multiplier: 1.0 / rate)
                compAudio.scaleTimeRange(
                    CMTimeRange(start: .zero, duration: clampedAudio.duration), toDuration: scaledAudioDuration)
            }
        }

        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality)
        else {
            throw MediaClipEditError.unsupported
        }
        export.metadata = try await asset.load(.metadata)
        let partial = AtomicOutput.partialURL(for: output)
        var committed = false
        defer { if !committed { try? FileManager.default.removeItem(at: partial) } }

        let fileType = OutputContainer.fileType(for: output)
        progress(0.2)
        try await export.export(to: partial, as: fileType)
        try Task.checkCancellation()
        try FileAttributes.copy(from: source, to: partial)

        let mime = fileType == .mov ? "video/quicktime" : "video/mp4"
        let checkAsset = AVURLAsset(url: partial, options: [AVURLAssetOverrideMIMETypeKey: mime])
        let outDuration = try await checkAsset.load(.duration).seconds
        let outVideoTracks = try await checkAsset.loadTracks(withMediaType: .video)
        guard !outVideoTracks.isEmpty, outDuration.isFinite, abs(outDuration - scaledDuration.seconds) <= 1.0 else {
            throw MediaClipEditError.verificationFailed
        }

        try Task.checkCancellation()
        try AtomicOutput.commit(partial: partial, to: output)
        committed = true
        progress(1.0)
    }
}

/// Extracts evenly spaced upright still frames from a video into a folder as PNG or JPEG files.
public struct MediaFrameExtractor: Sendable {
    public enum ImageFormat: String, Codable, CaseIterable, Sendable, Identifiable {
        case png, jpeg

        public var id: Self { self }
        public var title: String { rawValue.uppercased() }
        public var pathExtension: String { rawValue == "jpeg" ? "jpg" : "png" }
        var utType: UTType { self == .png ? .png : .jpeg }
    }

    public init() {}

    @concurrent
    public func extract(
        source: URL,
        outputDirectory: URL,
        frameCount: Int,
        format: ImageFormat = .png,
        jpegQuality: Double = 0.90,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> [URL] {
        await WorkSlots.downscales.acquire()
        do {
            let urls = try await extractInSlot(
                source: source, outputDirectory: outputDirectory, frameCount: frameCount,
                format: format, jpegQuality: jpegQuality, progress: progress)
            await WorkSlots.downscales.release()
            return urls
        } catch {
            await WorkSlots.downscales.release()
            throw error
        }
    }

    private func extractInSlot(
        source: URL,
        outputDirectory: URL,
        frameCount: Int,
        format: ImageFormat,
        jpegQuality: Double,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> [URL] {
        try Task.checkCancellation()
        guard (1...120).contains(frameCount) else { throw VideoGIFError.invalidOptions }
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration).seconds
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard duration.isFinite, duration > 0, !videoTracks.isEmpty else {
            throw VideoGIFError.unsupportedVideo
        }

        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let stem = source.deletingPathExtension().lastPathComponent
        let digits = max(3, String(frameCount).count)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        var outputs: [URL] = []
        for index in 0..<frameCount {
            try Task.checkCancellation()
            let fraction = frameCount == 1 ? 0.5 : Double(index) / Double(frameCount - 1)
            let seconds = min(max(duration * fraction, 0), max(0, duration - 0.02))
            let time = CMTime(seconds: seconds, preferredTimescale: 600)
            let cgImage = try await generator.image(at: time).image

            let number = String(format: "%0\(digits)d", index + 1)
            let dest = outputDirectory.appending(path: "\(stem)-Frame-\(number).\(format.pathExtension)")
            if FileManager.default.fileExists(atPath: dest.path) { throw DownscaleError.outputExists }

            let partial = AtomicOutput.partialURL(for: dest)
            var committed = false
            defer { if !committed { try? FileManager.default.removeItem(at: partial) } }

            guard
                let imageDest = CGImageDestinationCreateWithURL(
                    partial as CFURL, format.utType.identifier as CFString, 1, nil)
            else { throw VideoGIFError.exportFailed }
            var props: [CFString: Any] = [:]
            if format == .jpeg { props[kCGImageDestinationLossyCompressionQuality] = jpegQuality }
            CGImageDestinationAddImage(imageDest, cgImage, props as CFDictionary)
            guard CGImageDestinationFinalize(imageDest),
                let check = CGImageSourceCreateWithURL(partial as CFURL, nil),
                CGImageSourceGetCount(check) == 1
            else { throw VideoGIFError.exportFailed }

            try Task.checkCancellation()
            try AtomicOutput.commit(partial: partial, to: dest)
            committed = true
            outputs.append(dest)
            progress(Double(index + 1) / Double(frameCount))
        }
        return outputs
    }
}
