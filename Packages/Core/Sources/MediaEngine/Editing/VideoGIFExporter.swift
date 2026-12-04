import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum VideoGIFError: Error, Equatable, Sendable, LocalizedError {
    case invalidOptions
    case unsupportedVideo
    case exportFailed

    public var errorDescription: String? {
        switch self {
        case .invalidOptions: "Choose a frame rate from 1 to 30 and a width from 1 to 4096 pixels."
        case .unsupportedVideo: "This video can't be turned into an animation."
        case .exportFailed: "The animation couldn't be created or verified."
        }
    }
}

public enum VideoAnimationFormat: String, Codable, CaseIterable, Sendable {
    case gif, apng

    public var pathExtension: String {
        switch self {
        case .gif: "gif"
        case .apng: "png"
        }
    }

    var utType: UTType {
        switch self {
        case .gif: .gif
        case .apng: .png
        }
    }
}

/// Exports frames one at a time to a private partial GIF or APNG, then reopens it before an exclusive commit.
public struct VideoGIFExporter: Sendable {
    public init() {}

    @concurrent
    public func export(
        source: URL, output: URL, framesPerSecond: Int, maxWidth: Int,
        format: VideoAnimationFormat = .gif,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        await WorkSlots.downscales.acquire()
        do {
            try await exportInSlot(
                source: source, output: output, framesPerSecond: framesPerSecond, maxWidth: maxWidth,
                format: format, progress: progress)
        } catch {
            await WorkSlots.downscales.release()
            throw error
        }
        await WorkSlots.downscales.release()
    }

    private func exportInSlot(
        source: URL, output: URL, framesPerSecond: Int, maxWidth: Int,
        format: VideoAnimationFormat,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath: output.path) { throw DownscaleError.outputExists }
        guard (1...30).contains(framesPerSecond), (1...4096).contains(maxWidth),
            output.pathExtension.lowercased() == format.pathExtension
        else { throw VideoGIFError.invalidOptions }
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0, duration * Double(framesPerSecond) <= 18_000,
            let track = try await asset.loadTracks(withMediaType: .video).first
        else { throw VideoGIFError.unsupportedVideo }
        let size = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let displaySize = CGRect(origin: .zero, size: size).applying(transform).standardized.size
        guard displaySize.width > 0, displaySize.height > 0 else { throw VideoGIFError.unsupportedVideo }
        let scale = min(1, CGFloat(maxWidth) / displaySize.width)
        let count = max(1, Int((duration * Double(framesPerSecond)).rounded(.up)))
        let partial = AtomicOutput.partialURL(for: output)
        var committed = false
        defer { if !committed { try? FileManager.default.removeItem(at: partial) } }
        guard
            let destination = CGImageDestinationCreateWithURL(
                partial as CFURL, format.utType.identifier as CFString, count, nil)
        else { throw VideoGIFError.exportFailed }
        let containerProps: CFDictionary =
            switch format {
            case .gif: [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary
            case .apng: [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]] as CFDictionary
            }
        CGImageDestinationSetProperties(destination, containerProps)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.maximumSize = CGSize(width: displaySize.width * scale, height: displaySize.height * scale)
        let delay = 1.0 / Double(framesPerSecond)
        let frameProperties: CFDictionary =
            switch format {
            case .gif: [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary
            case .apng: [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: delay]] as CFDictionary
            }
        for index in 0..<count {
            try Task.checkCancellation()
            let time = CMTime(value: Int64(index), timescale: CMTimeScale(framesPerSecond))
            let frame = try await generator.image(at: time).image
            CGImageDestinationAddImage(destination, frame, frameProperties)
            progress(Double(index + 1) / Double(count + 1))
        }
        guard CGImageDestinationFinalize(destination) else { throw VideoGIFError.exportFailed }
        try Task.checkCancellation()
        guard let check = CGImageSourceCreateWithURL(partial as CFURL, nil), CGImageSourceGetCount(check) == count,
            CGImageSourceCreateImageAtIndex(check, 0, nil) != nil,
            CGImageSourceCreateImageAtIndex(check, count - 1, nil) != nil
        else { throw VideoGIFError.exportFailed }
        try Task.checkCancellation()
        try AtomicOutput.commit(partial: partial, to: output)
        committed = true
        progress(1)
    }
}
