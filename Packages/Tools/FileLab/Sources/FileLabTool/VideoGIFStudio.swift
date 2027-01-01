import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ImageIO
import MediaEngine
import UniformTypeIdentifiers

public enum AnimatedExportFormat: String, CaseIterable, Identifiable, Sendable {
    case gif
    case apng

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .gif: "Animated GIF"
        case .apng: "Animated PNG (APNG)"
        }
    }

    public var shortTitle: String {
        switch self {
        case .gif: "GIF"
        case .apng: "APNG"
        }
    }

    public var fileExtension: String {
        switch self {
        case .gif: "gif"
        case .apng: "png"
        }
    }

    public var utType: UTType {
        switch self {
        case .gif: .gif
        case .apng: .png
        }
    }
}

public enum AnimatedWidthPreset: Int, CaseIterable, Identifiable, Sendable {
    case compact = 480
    case standard = 720
    case crisp = 960
    case full = 1280

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .compact: "480 px (Slack / Chat)"
        case .standard: "720 px (GitHub PR)"
        case .crisp: "960 px (Demo / Docs)"
        case .full: "1280 px (HD)"
        }
    }

    public var shortTitle: String {
        switch self {
        case .compact: "480 px"
        case .standard: "720 px"
        case .crisp: "960 px"
        case .full: "1280 px"
        }
    }
}

public enum AnimatedSizeTarget: String, CaseIterable, Identifiable, Sendable {
    case none
    case github5MB
    case discord10MB

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: "No Cap"
        case .github5MB: "GitHub 5 MB"
        case .discord10MB: "Discord / Slack 10 MB"
        }
    }

    public var maxBytes: Int64? {
        switch self {
        case .none: nil
        case .github5MB: 5 * 1024 * 1024
        case .discord10MB: 10 * 1024 * 1024
        }
    }
}

public struct VideoGIFOptions: Equatable, Hashable, Sendable {
    public static let fpsRange = 4...24
    public static let speedOptions: [Double] = [0.5, 1.0, 1.5, 2.0]
    public static let minSpeed: Double = 0.25
    public static let maxSpeed: Double = 4.0

    public var format: AnimatedExportFormat
    public var widthPreset: AnimatedWidthPreset

    public var fps: Int {
        didSet {
            let clamped = Self.clampFPS(fps)
            if fps != clamped { fps = clamped }
        }
    }

    public var startSeconds: Double {
        didSet {
            let sanitized = Self.sanitizeSeconds(startSeconds)
            if startSeconds != sanitized { startSeconds = sanitized }
        }
    }

    public var endSeconds: Double {
        didSet {
            let sanitized = Self.sanitizeSeconds(endSeconds)
            if endSeconds != sanitized { endSeconds = sanitized }
        }
    }

    public var boomerang: Bool
    public var loopForever: Bool

    public var speedMultiplier: Double {
        didSet {
            let sanitized = Self.sanitizeSpeed(speedMultiplier)
            if speedMultiplier != sanitized { speedMultiplier = sanitized }
        }
    }

    public var sizeTarget: AnimatedSizeTarget

    public init(
        format: AnimatedExportFormat = .gif,
        widthPreset: AnimatedWidthPreset = .standard,
        fps: Int = 12,
        startSeconds: Double = 0,
        endSeconds: Double = 5,
        boomerang: Bool = false,
        loopForever: Bool = true,
        speedMultiplier: Double = 1.0,
        sizeTarget: AnimatedSizeTarget = .none
    ) {
        self.format = format
        self.widthPreset = widthPreset
        self.fps = Self.clampFPS(fps)
        self.startSeconds = Self.sanitizeSeconds(startSeconds)
        self.endSeconds = Self.sanitizeSeconds(endSeconds)
        self.boomerang = boomerang
        self.loopForever = loopForever
        self.speedMultiplier = Self.sanitizeSpeed(speedMultiplier)
        self.sizeTarget = sizeTarget
    }

    private static func clampFPS(_ value: Int) -> Int {
        min(max(value, fpsRange.lowerBound), fpsRange.upperBound)
    }

    private static func sanitizeSeconds(_ value: Double) -> Double {
        guard value.isFinite, value > 0 else { return 0 }
        return value
    }

    private static func sanitizeSpeed(_ value: Double) -> Double {
        guard value.isFinite, value > 0 else { return 1.0 }
        return min(max(value, minSpeed), maxSpeed)
    }
}

public struct VideoGIFEstimate: Equatable, Sendable {
    public let frameCount: Int
    public let outputWidth: Int
    public let outputHeight: Int
    public let estimatedBytes: Int64
    public let exceedsTarget: Bool

    public init(
        frameCount: Int,
        outputWidth: Int,
        outputHeight: Int,
        estimatedBytes: Int64,
        exceedsTarget: Bool
    ) {
        self.frameCount = frameCount
        self.outputWidth = outputWidth
        self.outputHeight = outputHeight
        self.estimatedBytes = estimatedBytes
        self.exceedsTarget = exceedsTarget
    }
}

public struct VideoGIFResult: Equatable, Sendable {
    public let outputURL: URL
    public let format: AnimatedExportFormat
    public let frameCount: Int
    public let byteSize: Int64
    public let pixelSize: CGSize

    public init(
        outputURL: URL,
        format: AnimatedExportFormat,
        frameCount: Int,
        byteSize: Int64,
        pixelSize: CGSize
    ) {
        self.outputURL = outputURL
        self.format = format
        self.frameCount = frameCount
        self.byteSize = byteSize
        self.pixelSize = pixelSize
    }
}

public enum VideoGIFStudioError: LocalizedError, Equatable, Sendable {
    case unreadableVideo
    case invalidClipRange
    case noFramesExtracted
    case encodeFailed
    case outputCollisionLimitReached(String)

    public var errorDescription: String? {
        switch self {
        case .unreadableVideo:
            "The selected video could not be opened or contains no video track."
        case .invalidClipRange:
            "Choose a clip end time after the start time."
        case .noFramesExtracted:
            "No frames could be extracted from the selected video range."
        case .encodeFailed:
            "Could not encode or verify the animated file."
        case .outputCollisionLimitReached(let name):
            "Too many existing files matched \"\(name)\" in the destination folder."
        }
    }
}

public enum VideoGIFStudioEngine: Sendable {
    public static let defaultMaxFrames = 240
    private static let gifBytesPerPixel: Double = 0.30
    private static let apngBytesPerPixel: Double = 0.65
    private static let containerOverheadBytes: Int64 = 1024
    private static let minimumFrameDelaySeconds: Double = 0.02
    private static let maxCollisionAttempts = 1_000

    /// Computes evenly distributed source timestamps for the selected clip range, frame rate, and playback speed.
    public static func frameTimestamps(
        startSeconds: Double,
        endSeconds: Double,
        fps: Int,
        speedMultiplier: Double,
        maxFrames: Int = defaultMaxFrames
    ) -> [Double] {
        guard
            startSeconds.isFinite,
            endSeconds.isFinite,
            speedMultiplier.isFinite,
            startSeconds >= 0,
            endSeconds > startSeconds,
            fps > 0,
            speedMultiplier > 0,
            maxFrames > 0
        else {
            return []
        }

        let clipDuration = endSeconds - startSeconds
        let outputDuration = clipDuration / speedMultiplier
        let rawCount = Int((outputDuration * Double(fps)).rounded())
        let count = min(maxFrames, max(1, rawCount))

        if count == 1 {
            return [startSeconds]
        }

        let step = clipDuration / Double(count)
        return (0..<count).map { index in
            startSeconds + Double(index) * step
        }
    }

    /// Estimates output dimensions, total frame count, byte size, and size-cap status for the given options.
    public static func estimate(videoSize: CGSize, options: VideoGIFOptions) -> VideoGIFEstimate {
        let baseTimestamps = frameTimestamps(
            startSeconds: options.startSeconds,
            endSeconds: options.endSeconds,
            fps: options.fps,
            speedMultiplier: options.speedMultiplier
        )
        let totalFrames = totalFrameCount(baseCount: baseTimestamps.count, boomerang: options.boomerang)

        guard
            videoSize.width.isFinite,
            videoSize.height.isFinite,
            videoSize.width > 0,
            videoSize.height > 0
        else {
            return VideoGIFEstimate(
                frameCount: totalFrames,
                outputWidth: 0,
                outputHeight: 0,
                estimatedBytes: 0,
                exceedsTarget: false
            )
        }

        let scaled = scaledDimensions(for: videoSize, widthPreset: options.widthPreset)
        let bytesPerPixel: Double
        switch options.format {
        case .gif:
            bytesPerPixel = gifBytesPerPixel
        case .apng:
            bytesPerPixel = apngBytesPerPixel
        }

        let estimatedBytes: Int64
        if totalFrames > 0 {
            let pixelCount = Double(scaled.width) * Double(scaled.height)
            let rawBytes = pixelCount * Double(totalFrames) * bytesPerPixel
            estimatedBytes = Int64(rawBytes.rounded()) + containerOverheadBytes
        } else {
            estimatedBytes = 0
        }

        let exceedsTarget: Bool
        if let maxBytes = options.sizeTarget.maxBytes {
            exceedsTarget = estimatedBytes > maxBytes
        } else {
            exceedsTarget = false
        }

        return VideoGIFEstimate(
            frameCount: totalFrames,
            outputWidth: scaled.width,
            outputHeight: scaled.height,
            estimatedBytes: estimatedBytes,
            exceedsTarget: exceedsTarget
        )
    }

    /// Inspects video duration, oriented pixel dimensions, byte size, and a representative preview frame.
    @concurrent
    public static func probe(
        url: URL
    ) async throws -> (duration: Double, size: CGSize, byteSize: Int64, previewFrame: CGImage?) {
        try Task.checkCancellation()
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let (asset, duration, displaySize, byteSize) = try await loadAssetDetails(from: url)
        try Task.checkCancellation()

        let previewTime = min(max(0, duration * 0.1), max(0, duration - 0.05))
        let preview = try await extractPreviewFrame(from: asset, at: previewTime, maxDimension: 960)
        return (duration: duration, size: displaySize, byteSize: byteSize, previewFrame: preview)
    }

    /// Extracts a single oriented preview frame at `seconds` off the main actor.
    @concurrent
    public static func previewFrame(
        from url: URL,
        at seconds: Double,
        maxDimension: CGFloat = 960
    ) async throws -> CGImage? {
        try Task.checkCancellation()
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let (asset, duration, _, _) = try await loadAssetDetails(from: url)
        try Task.checkCancellation()

        let safeSeconds = min(max(0, seconds.isFinite ? seconds : 0), max(0, duration - 0.01))
        return try await extractPreviewFrame(from: asset, at: safeSeconds, maxDimension: maxDimension)
    }

    /// Samples frames and encodes an animated GIF or APNG atomically with collision-free naming.
    @concurrent
    public static func exportAnimated(
        from url: URL,
        options: VideoGIFOptions,
        outputDirectory: URL,
        onProgress: (@Sendable (Double) async -> Void)? = nil
    ) async throws -> VideoGIFResult {
        try Task.checkCancellation()
        let accessedSource = url.startAccessingSecurityScopedResource()
        defer { if accessedSource { url.stopAccessingSecurityScopedResource() } }

        let accessedOutput = outputDirectory.startAccessingSecurityScopedResource()
        defer { if accessedOutput { outputDirectory.stopAccessingSecurityScopedResource() } }

        let (asset, duration, displaySize, _) = try await loadAssetDetails(from: url)
        try Task.checkCancellation()

        guard
            options.startSeconds.isFinite,
            options.endSeconds.isFinite,
            options.startSeconds >= 0,
            options.endSeconds > options.startSeconds
        else {
            throw VideoGIFStudioError.invalidClipRange
        }

        let effectiveEnd = min(options.endSeconds, duration)
        guard effectiveEnd > options.startSeconds else {
            throw VideoGIFStudioError.invalidClipRange
        }

        let baseTimestamps = frameTimestamps(
            startSeconds: options.startSeconds,
            endSeconds: effectiveEnd,
            fps: options.fps,
            speedMultiplier: options.speedMultiplier
        )
        guard !baseTimestamps.isEmpty else {
            throw VideoGIFStudioError.invalidClipRange
        }

        let sequenceTimestamps: [Double]
        if options.boomerang && baseTimestamps.count > 2 {
            let reversedInner = Array(baseTimestamps.dropFirst().dropLast().reversed())
            sequenceTimestamps = baseTimestamps + reversedInner
        } else {
            sequenceTimestamps = baseTimestamps
        }

        let totalFrames = sequenceTimestamps.count
        let clipDuration = effectiveEnd - options.startSeconds
        let outputDuration = clipDuration / options.speedMultiplier
        let frameDelay = max(minimumFrameDelaySeconds, outputDuration / Double(baseTimestamps.count))

        let scaled = scaledDimensions(for: displaySize, widthPreset: options.widthPreset)
        let maxSize = CGSize(width: CGFloat(scaled.width), height: CGFloat(scaled.height))

        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let stem = sanitizedStem(url.deletingPathExtension().lastPathComponent)
        let basePrefix = options.boomerang ? "\(stem)-boomerang" : "\(stem)-loop"
        let partialURL = outputDirectory.appending(
            path: ".\(basePrefix).\(options.format.fileExtension).partial-\(UUID().uuidString)"
        )
        var committed = false
        defer {
            if !committed {
                try? FileManager.default.removeItem(at: partialURL)
            }
        }

        guard
            let destination = CGImageDestinationCreateWithURL(
                partialURL as CFURL,
                options.format.utType.identifier as CFString,
                totalFrames,
                nil
            )
        else {
            throw VideoGIFStudioError.encodeFailed
        }

        let containerProperties = makeContainerProperties(
            format: options.format,
            loopForever: options.loopForever
        )
        CGImageDestinationSetProperties(destination, containerProperties)

        let frameProperties = makeFrameProperties(format: options.format, delay: frameDelay)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = maxSize
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        let maxSeekTime = max(0, duration - 0.001)
        var lastExtractedFrame: CGImage?
        var outputPixelSize: CGSize = .zero

        for (index, timestamp) in sequenceTimestamps.enumerated() {
            try Task.checkCancellation()
            let clampedTime = min(max(0, timestamp), maxSeekTime)
            let cmTime = CMTime(seconds: clampedTime, preferredTimescale: 600)

            let frameImage: CGImage
            do {
                frameImage = try await generator.image(at: cmTime).image
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if let fallback = lastExtractedFrame {
                    frameImage = fallback
                } else {
                    throw VideoGIFStudioError.noFramesExtracted
                }
            }

            if outputPixelSize == .zero {
                outputPixelSize = CGSize(width: frameImage.width, height: frameImage.height)
            }
            lastExtractedFrame = frameImage

            autoreleasepool {
                CGImageDestinationAddImage(destination, frameImage, frameProperties)
            }

            if let onProgress {
                let fraction = Double(index + 1) / Double(totalFrames + 1)
                await onProgress(fraction)
            }
        }

        guard outputPixelSize != .zero else {
            throw VideoGIFStudioError.noFramesExtracted
        }

        try Task.checkCancellation()
        guard CGImageDestinationFinalize(destination) else {
            throw VideoGIFStudioError.encodeFailed
        }

        try Task.checkCancellation()
        try verifyEncodedAnimation(at: partialURL, expectedFrames: totalFrames)

        try Task.checkCancellation()
        let finalURL = try commitCollisionFree(
            partialURL: partialURL,
            in: outputDirectory,
            basePrefix: basePrefix,
            fileExtension: options.format.fileExtension
        )
        committed = true

        let byteSize = (try? finalURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        if let onProgress {
            await onProgress(1.0)
        }

        return VideoGIFResult(
            outputURL: finalURL,
            format: options.format,
            frameCount: totalFrames,
            byteSize: byteSize,
            pixelSize: outputPixelSize
        )
    }

    // MARK: - Helpers

    private static func totalFrameCount(baseCount: Int, boomerang: Bool) -> Int {
        if boomerang && baseCount > 2 {
            return baseCount * 2 - 2
        }
        return baseCount
    }

    private static func scaledDimensions(
        for videoSize: CGSize,
        widthPreset: AnimatedWidthPreset
    ) -> (width: Int, height: Int) {
        let scale = min(1.0, Double(widthPreset.rawValue) / Double(videoSize.width))
        let outputWidth = max(1, Int((Double(videoSize.width) * scale).rounded()))
        let outputHeight = max(1, Int((Double(videoSize.height) * scale).rounded()))
        return (outputWidth, outputHeight)
    }

    private static func makeContainerProperties(
        format: AnimatedExportFormat,
        loopForever: Bool
    ) -> CFDictionary {
        let loopCount = loopForever ? 0 : 1
        let properties: [CFString: Any]
        switch format {
        case .gif:
            properties = [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFLoopCount: loopCount
                ]
            ]
        case .apng:
            properties = [
                kCGImagePropertyPNGDictionary: [
                    kCGImagePropertyAPNGLoopCount: loopCount
                ]
            ]
        }
        return properties as CFDictionary
    }

    private static func makeFrameProperties(
        format: AnimatedExportFormat,
        delay: Double
    ) -> CFDictionary {
        let properties: [CFString: Any]
        switch format {
        case .gif:
            properties = [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFUnclampedDelayTime: delay,
                    kCGImagePropertyGIFDelayTime: delay,
                ]
            ]
        case .apng:
            properties = [
                kCGImagePropertyPNGDictionary: [
                    kCGImagePropertyAPNGUnclampedDelayTime: delay,
                    kCGImagePropertyAPNGDelayTime: delay,
                ]
            ]
        }
        return properties as CFDictionary
    }

    private static func loadAssetDetails(
        from url: URL
    ) async throws -> (asset: AVURLAsset, duration: Double, size: CGSize, byteSize: Int64) {
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw VideoGIFStudioError.unreadableVideo
        }

        let asset = AVURLAsset(url: url)
        let durationTime: CMTime
        let videoTracks: [AVAssetTrack]
        do {
            durationTime = try await asset.load(.duration)
            videoTracks = try await asset.loadTracks(withMediaType: .video)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw VideoGIFStudioError.unreadableVideo
        }

        guard let videoTrack = videoTracks.first else {
            throw VideoGIFStudioError.unreadableVideo
        }

        let duration = durationTime.seconds
        guard duration.isFinite, duration > 0 else {
            throw VideoGIFStudioError.unreadableVideo
        }

        let naturalSize: CGSize
        let preferredTransform: CGAffineTransform
        do {
            (naturalSize, preferredTransform) = try await videoTrack.load(.naturalSize, .preferredTransform)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw VideoGIFStudioError.unreadableVideo
        }

        let orientedRect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform).standardized
        let width = abs(orientedRect.width)
        let height = abs(orientedRect.height)
        guard width.isFinite, height.isFinite, width > 0, height > 0 else {
            throw VideoGIFStudioError.unreadableVideo
        }

        let displaySize = CGSize(width: width.rounded(), height: height.rounded())
        let byteSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        return (asset, duration, displaySize, byteSize)
    }

    private static func extractPreviewFrame(
        from asset: AVURLAsset,
        at seconds: Double,
        maxDimension: CGFloat
    ) async throws -> CGImage? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxDimension, height: maxDimension)
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        do {
            return try await generator.image(at: time).image
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return nil
        }
    }

    private static func verifyEncodedAnimation(at url: URL, expectedFrames: Int) throws {
        guard
            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            CGImageSourceGetCount(source) == expectedFrames,
            CGImageSourceCreateImageAtIndex(source, 0, nil) != nil
        else {
            throw VideoGIFStudioError.encodeFailed
        }
        if expectedFrames > 1, CGImageSourceCreateImageAtIndex(source, expectedFrames - 1, nil) == nil {
            throw VideoGIFStudioError.encodeFailed
        }
    }

    private static func commitCollisionFree(
        partialURL: URL,
        in directory: URL,
        basePrefix: String,
        fileExtension: String
    ) throws -> URL {
        for attempt in 1...maxCollisionAttempts {
            try Task.checkCancellation()
            let fileName: String
            if attempt == 1 {
                fileName = "\(basePrefix).\(fileExtension)"
            } else {
                fileName = "\(basePrefix)-\(attempt).\(fileExtension)"
            }
            let candidateURL = directory.appending(path: fileName)
            do {
                try AtomicOutput.moveWithoutReplacing(partialURL, to: candidateURL)
                return candidateURL
            } catch let posix as POSIXError where posix.code == .EEXIST {
                continue
            } catch {
                throw VideoGIFStudioError.encodeFailed
            }
        }
        throw VideoGIFStudioError.outputCollisionLimitReached("\(basePrefix).\(fileExtension)")
    }

    private static func sanitizedStem(_ raw: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/:\\\n\r\t")
        let cleaned = raw.components(separatedBy: forbidden).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "clip" : cleaned
    }
}
