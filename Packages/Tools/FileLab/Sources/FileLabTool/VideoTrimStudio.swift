import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import MediaEngine

public enum VideoTrimExportMode: String, CaseIterable, Identifiable, Sendable {
    case losslessPassthrough
    case frameAccurateHEVC

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .losslessPassthrough: "Lossless (Instant)"
        case .frameAccurateHEVC: "Frame-Accurate"
        }
    }

    public var subtitle: String {
        switch self {
        case .losslessPassthrough: "Zero re-encoding, preserves original quality & HDR"
        case .frameAccurateHEVC: "Re-encodes cleanly to exact cut points"
        }
    }

    var exportPresetName: String {
        switch self {
        case .losslessPassthrough: AVAssetExportPresetPassthrough
        case .frameAccurateHEVC: AVAssetExportPresetHighestQuality
        }
    }
}

public struct VideoTrimRange: Equatable, Hashable, Sendable {
    public var startSeconds: Double
    public var endSeconds: Double

    public var durationSeconds: Double {
        max(0, endSeconds - startSeconds)
    }

    public init(startSeconds: Double, endSeconds: Double) {
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
    }

    /// Clamps `start` and `end` within `[0, totalDuration]`, normalizing reversed bounds and
    /// enforcing at least `min(minLength, totalDuration)` seconds.
    public static func clamped(
        start: Double,
        end: Double,
        totalDuration: Double,
        minLength: Double = 0.25
    ) -> VideoTrimRange {
        guard totalDuration.isFinite, totalDuration > 0 else {
            return VideoTrimRange(startSeconds: 0, endSeconds: 0)
        }
        let sanitizedMin = minLength.isFinite ? max(0, minLength) : 0
        let effectiveMin = min(sanitizedMin, totalDuration)

        var lower = start.isFinite ? start : 0
        var upper = end.isFinite ? end : totalDuration
        if lower > upper {
            swap(&lower, &upper)
        }

        lower = min(max(lower, 0), totalDuration)
        upper = min(max(upper, 0), totalDuration)

        if upper - lower < effectiveMin {
            upper = lower + effectiveMin
            if upper > totalDuration {
                upper = totalDuration
                lower = max(0, totalDuration - effectiveMin)
            }
        }
        return VideoTrimRange(startSeconds: lower, endSeconds: upper)
    }

    /// Formats `seconds` as `MM:SS.t` (or `H:MM:SS.t` for one hour or longer), e.g. `"01:23.4"`.
    public static func formatTimecode(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else {
            return "00:00.0"
        }
        let totalTenths = max(0, Int((seconds * 10.0).rounded()))
        let tenths = totalTenths % 10
        let wholeSeconds = totalTenths / 10
        let hours = wholeSeconds / 3600
        let minutes = (wholeSeconds % 3600) / 60
        let remainingSeconds = wholeSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d.%d", hours, minutes, remainingSeconds, tenths)
        }
        return String(format: "%02d:%02d.%d", minutes, remainingSeconds, tenths)
    }

    /// Estimates output byte size proportionally from source size and selected trim duration.
    public static func estimatedByteSize(
        totalBytes: Int64,
        totalDuration: Double,
        rangeDuration: Double
    ) -> Int64 {
        guard
            totalBytes > 0,
            totalDuration.isFinite,
            totalDuration > 0,
            rangeDuration.isFinite,
            rangeDuration > 0
        else {
            return 0
        }
        let fraction = min(max(rangeDuration / totalDuration, 0), 1)
        return Int64((Double(totalBytes) * fraction).rounded())
    }
}

public struct VideoTrimProbe: Equatable, Sendable {
    public let url: URL
    public let fileName: String
    public let durationSeconds: Double
    public let byteSize: Int64
    public let pixelSize: CGSize
    public let nominalFrameRate: Double

    public init(
        url: URL,
        fileName: String,
        durationSeconds: Double,
        byteSize: Int64,
        pixelSize: CGSize,
        nominalFrameRate: Double
    ) {
        self.url = url
        self.fileName = fileName
        self.durationSeconds = durationSeconds
        self.byteSize = byteSize
        self.pixelSize = pixelSize
        self.nominalFrameRate = nominalFrameRate
    }
}

public struct VideoTrimResult: Equatable, Sendable {
    public let outputURLs: [URL]
    public let mode: VideoTrimExportMode
    public let totalOutputBytes: Int64

    public init(
        outputURLs: [URL],
        mode: VideoTrimExportMode,
        totalOutputBytes: Int64
    ) {
        self.outputURLs = outputURLs
        self.mode = mode
        self.totalOutputBytes = totalOutputBytes
    }
}

public enum VideoTrimStudioError: LocalizedError, Equatable, Sendable {
    case unreadableVideo
    case invalidTrimRange
    case noVideoTrack
    case exportFailed(String)
    case outputCollisionLimitReached(String)

    public var errorDescription: String? {
        switch self {
        case .unreadableVideo:
            "The selected video could not be opened."
        case .invalidTrimRange:
            "Choose a valid trim or split point within the video's duration."
        case .noVideoTrack:
            "The selected file does not contain a readable video track."
        case .exportFailed(let reason):
            reason.isEmpty ? "Could not export the trimmed video." : reason
        case .outputCollisionLimitReached(let baseName):
            "Could not find an available filename for \"\(baseName)\" at the destination."
        }
    }
}

private struct TrimExportSessionBox: @unchecked Sendable {
    let session: AVAssetExportSession
}

public enum VideoTrimStudioEngine: Sendable {
    private static let minimumSplitPartSeconds: Double = 0.1
    private static let minimumTrimDurationSeconds: Double = 0.05
    private static let maxCollisionAttempts: Int = 1_000

    /// Probes a video file off `@MainActor`, returning oriented dimensions, duration, frame rate, and byte size.
    @concurrent
    public static func probe(url: URL) async throws -> VideoTrimProbe {
        try Task.checkCancellation()
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let inspected = try await inspectAsset(from: url)
        return inspected.probe
    }

    /// Extracts evenly spaced upright filmstrip thumbnails off `@MainActor`.
    @concurrent
    public static func generateFilmstrip(
        url: URL,
        frameCount: Int = 10,
        maxHeight: CGFloat = 120
    ) async throws -> [CGImage] {
        try Task.checkCancellation()
        guard frameCount > 0 else { return [] }

        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let inspected = try await inspectAsset(from: url)
        try Task.checkCancellation()

        let clampedHeight = max(24, min(720, maxHeight.isFinite ? maxHeight : 120))
        let aspect: CGFloat
        if inspected.probe.pixelSize.height > 0 {
            aspect = max(0.25, min(4.0, inspected.probe.pixelSize.width / inspected.probe.pixelSize.height))
        } else {
            aspect = 16.0 / 9.0
        }
        let maxWidth = max(24, (clampedHeight * aspect).rounded())

        let generator = AVAssetImageGenerator(asset: inspected.asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxWidth, height: clampedHeight)
        if inspected.probe.durationSeconds < 10 {
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
        } else {
            let tolerance = CMTime(
                seconds: min(0.2, inspected.probe.durationSeconds / Double(frameCount * 4)),
                preferredTimescale: 600
            )
            generator.requestedTimeToleranceBefore = tolerance
            generator.requestedTimeToleranceAfter = tolerance
        }

        let divisor = Double(frameCount)
        let timestamps = (0..<frameCount).map { index in
            ((Double(index) + 0.5) / divisor) * inspected.probe.durationSeconds
        }

        var frames: [CGImage] = []
        frames.reserveCapacity(frameCount)

        for seconds in timestamps {
            try Task.checkCancellation()
            let time = CMTime(seconds: seconds, preferredTimescale: 600)
            let rawFrame: CGImage
            do {
                rawFrame = try await generator.image(at: time).image
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                continue
            }
            let normalized = autoreleasepool {
                Self.downscaleThumbnail(rawFrame, maxHeight: clampedHeight)
            }
            frames.append(normalized)
        }

        if frames.isEmpty {
            try Task.checkCancellation()
            let fallback: CGImage
            do {
                fallback = try await generator.image(at: .zero).image
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw VideoTrimStudioError.unreadableVideo
            }
            let normalized = autoreleasepool {
                Self.downscaleThumbnail(fallback, maxHeight: clampedHeight)
            }
            frames.append(normalized)
        }

        return frames
    }

    /// Extracts a crisp upright preview frame near `atSeconds` off `@MainActor`.
    @concurrent
    public static func previewFrame(
        url: URL,
        atSeconds: Double,
        maxHeight: CGFloat = 720
    ) async throws -> CGImage {
        try Task.checkCancellation()
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let inspected = try await inspectAsset(from: url)
        try Task.checkCancellation()

        let clampedHeight = max(120, min(1440, maxHeight.isFinite ? maxHeight : 720))
        let aspect: CGFloat
        if inspected.probe.pixelSize.height > 0 {
            aspect = max(0.25, min(4.0, inspected.probe.pixelSize.width / inspected.probe.pixelSize.height))
        } else {
            aspect = 16.0 / 9.0
        }
        let maxWidth = max(120, (clampedHeight * aspect).rounded())

        let generator = AVAssetImageGenerator(asset: inspected.asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxWidth, height: clampedHeight)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        let maxSeek = max(0, inspected.probe.durationSeconds - 0.02)
        let targetSeconds: Double
        if atSeconds.isFinite {
            targetSeconds = min(max(atSeconds, 0), maxSeek)
        } else {
            targetSeconds = 0
        }
        let targetTime = CMTime(seconds: targetSeconds, preferredTimescale: 600)

        let rawFrame: CGImage
        do {
            rawFrame = try await generator.image(at: targetTime).image
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            do {
                rawFrame = try await generator.image(at: .zero).image
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw VideoTrimStudioError.unreadableVideo
            }
        }

        return autoreleasepool {
            Self.downscaleThumbnail(rawFrame, maxHeight: clampedHeight)
        }
    }

    /// Exports the trimmed `range` to a sibling hidden `.partial-<uuid>` file and commits it atomically with
    /// collision-free `-2`/`-3` naming via `AtomicOutput.moveWithoutReplacing`.
    @concurrent
    public static func trim(
        url: URL,
        range: VideoTrimRange,
        mode: VideoTrimExportMode,
        outputDirectory: URL,
        onProgress: (@Sendable (Double) async -> Void)? = nil
    ) async throws -> VideoTrimResult {
        try Task.checkCancellation()

        let accessedInput = url.startAccessingSecurityScopedResource()
        defer { if accessedInput { url.stopAccessingSecurityScopedResource() } }

        let accessedOutput = outputDirectory.startAccessingSecurityScopedResource()
        defer { if accessedOutput { outputDirectory.stopAccessingSecurityScopedResource() } }

        let inspected = try await inspectAsset(from: url)
        try Task.checkCancellation()

        let validated = try validatedRange(range, totalDuration: inspected.probe.durationSeconds)
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let container = resolvedContainer(for: url, mode: mode)
        let stem = sanitizedStem(url.deletingPathExtension().lastPathComponent)
        let baseName = "\(stem)-trimmed"

        let partial = try await exportPartialClip(
            asset: inspected.asset,
            range: validated,
            mode: mode,
            container: container,
            baseName: baseName,
            outputDirectory: outputDirectory,
            onProgress: onProgress
        )

        var committed = false
        defer {
            if !committed {
                try? FileManager.default.removeItem(at: partial.url)
            }
        }

        try Task.checkCancellation()
        let finalURL = try commitCollisionFree(
            partialURL: partial.url,
            baseName: baseName,
            fileExtension: container.fileExtension,
            in: outputDirectory
        )
        committed = true

        if let onProgress {
            await onProgress(1.0)
        }

        return VideoTrimResult(
            outputURLs: [finalURL],
            mode: mode,
            totalOutputBytes: partial.byteSize
        )
    }

    /// Splits a video at `splitSeconds` into Part 1 and Part 2 clips, checking cancellation between parts and
    /// committing both atomically with collision-free naming.
    @concurrent
    public static func splitAt(
        url: URL,
        splitSeconds: Double,
        mode: VideoTrimExportMode,
        outputDirectory: URL,
        onProgress: (@Sendable (Double) async -> Void)? = nil
    ) async throws -> VideoTrimResult {
        try Task.checkCancellation()

        let accessedInput = url.startAccessingSecurityScopedResource()
        defer { if accessedInput { url.stopAccessingSecurityScopedResource() } }

        let accessedOutput = outputDirectory.startAccessingSecurityScopedResource()
        defer { if accessedOutput { outputDirectory.stopAccessingSecurityScopedResource() } }

        let inspected = try await inspectAsset(from: url)
        try Task.checkCancellation()

        let totalDuration = inspected.probe.durationSeconds
        guard
            splitSeconds.isFinite,
            splitSeconds >= minimumSplitPartSeconds,
            totalDuration - splitSeconds >= minimumSplitPartSeconds
        else {
            throw VideoTrimStudioError.invalidTrimRange
        }

        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let container = resolvedContainer(for: url, mode: mode)
        let stem = sanitizedStem(url.deletingPathExtension().lastPathComponent)
        let part1BaseName = "\(stem)-part-1"
        let part2BaseName = "\(stem)-part-2"

        let part1Range = VideoTrimRange(startSeconds: 0, endSeconds: splitSeconds)
        let part2Range = VideoTrimRange(startSeconds: splitSeconds, endSeconds: totalDuration)

        let part1Progress: (@Sendable (Double) async -> Void)?
        if let onProgress {
            part1Progress = { fraction in
                await onProgress(min(max(fraction, 0), 1) * 0.49)
            }
        } else {
            part1Progress = nil
        }

        let partial1 = try await exportPartialClip(
            asset: inspected.asset,
            range: part1Range,
            mode: mode,
            container: container,
            baseName: part1BaseName,
            outputDirectory: outputDirectory,
            onProgress: part1Progress
        )

        var committed1 = false
        defer {
            if !committed1 {
                try? FileManager.default.removeItem(at: partial1.url)
            }
        }

        try Task.checkCancellation()

        let part2Progress: (@Sendable (Double) async -> Void)?
        if let onProgress {
            part2Progress = { fraction in
                await onProgress(0.49 + min(max(fraction, 0), 1) * 0.49)
            }
        } else {
            part2Progress = nil
        }

        let partial2 = try await exportPartialClip(
            asset: inspected.asset,
            range: part2Range,
            mode: mode,
            container: container,
            baseName: part2BaseName,
            outputDirectory: outputDirectory,
            onProgress: part2Progress
        )

        var committed2 = false
        defer {
            if !committed2 {
                try? FileManager.default.removeItem(at: partial2.url)
            }
        }

        try Task.checkCancellation()

        let finalURL1 = try commitCollisionFree(
            partialURL: partial1.url,
            baseName: part1BaseName,
            fileExtension: container.fileExtension,
            in: outputDirectory
        )
        committed1 = true

        let finalURL2 = try commitCollisionFree(
            partialURL: partial2.url,
            baseName: part2BaseName,
            fileExtension: container.fileExtension,
            in: outputDirectory
        )
        committed2 = true

        if let onProgress {
            await onProgress(1.0)
        }

        return VideoTrimResult(
            outputURLs: [finalURL1, finalURL2],
            mode: mode,
            totalOutputBytes: partial1.byteSize + partial2.byteSize
        )
    }

    // MARK: - Private Helpers

    private struct InspectedAsset {
        let asset: AVURLAsset
        let probe: VideoTrimProbe
    }

    private struct ContainerDescriptor {
        let fileExtension: String
        let fileType: AVFileType
        let mimeType: String
    }

    private struct VerifiedPartialClip {
        let url: URL
        let byteSize: Int64
    }

    private static func inspectAsset(from url: URL) async throws -> InspectedAsset {
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw VideoTrimStudioError.unreadableVideo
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
            throw VideoTrimStudioError.unreadableVideo
        }

        guard let videoTrack = videoTracks.first else {
            throw VideoTrimStudioError.noVideoTrack
        }

        let durationSeconds = durationTime.seconds
        guard durationSeconds.isFinite, durationSeconds > 0 else {
            throw VideoTrimStudioError.unreadableVideo
        }

        let trackData: (CGSize, CGAffineTransform, Float)
        do {
            trackData = try await videoTrack.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw VideoTrimStudioError.unreadableVideo
        }
        let (naturalSize, preferredTransform, nominalFrameRate) = trackData
        let oriented = naturalSize.applying(preferredTransform)
        let pixelSize = CGSize(
            width: max(1, abs(oriented.width).rounded()),
            height: max(1, abs(oriented.height).rounded())
        )
        let frameRate = nominalFrameRate > 0 ? Double(nominalFrameRate) : 30.0
        let byteSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0

        let probe = VideoTrimProbe(
            url: url,
            fileName: url.lastPathComponent,
            durationSeconds: durationSeconds,
            byteSize: byteSize,
            pixelSize: pixelSize,
            nominalFrameRate: frameRate
        )
        return InspectedAsset(asset: asset, probe: probe)
    }

    private static func validatedRange(
        _ range: VideoTrimRange,
        totalDuration: Double
    ) throws -> VideoTrimRange {
        guard
            range.startSeconds.isFinite,
            range.endSeconds.isFinite,
            range.startSeconds >= 0,
            range.endSeconds > range.startSeconds,
            range.startSeconds < totalDuration,
            range.endSeconds <= totalDuration + 0.05
        else {
            throw VideoTrimStudioError.invalidTrimRange
        }
        let clampedEnd = min(range.endSeconds, totalDuration)
        let validated = VideoTrimRange(startSeconds: range.startSeconds, endSeconds: clampedEnd)
        guard validated.durationSeconds >= minimumTrimDurationSeconds else {
            throw VideoTrimStudioError.invalidTrimRange
        }
        return validated
    }

    private static func resolvedContainer(
        for sourceURL: URL,
        mode: VideoTrimExportMode
    ) -> ContainerDescriptor {
        guard mode == .losslessPassthrough else {
            return ContainerDescriptor(fileExtension: "mp4", fileType: .mp4, mimeType: "video/mp4")
        }
        return switch sourceURL.pathExtension.lowercased() {
        case "mov": ContainerDescriptor(fileExtension: "mov", fileType: .mov, mimeType: "video/quicktime")
        case "m4v": ContainerDescriptor(fileExtension: "m4v", fileType: .m4v, mimeType: "video/x-m4v")
        default: ContainerDescriptor(fileExtension: "mp4", fileType: .mp4, mimeType: "video/mp4")
        }
    }

    private static func exportPartialClip(
        asset: AVURLAsset,
        range: VideoTrimRange,
        mode: VideoTrimExportMode,
        container: ContainerDescriptor,
        baseName: String,
        outputDirectory: URL,
        onProgress: (@Sendable (Double) async -> Void)?
    ) async throws -> VerifiedPartialClip {
        try Task.checkCancellation()

        guard let session = AVAssetExportSession(asset: asset, presetName: mode.exportPresetName) else {
            throw VideoTrimStudioError.exportFailed("Could not create video export session.")
        }

        let startTime = CMTime(seconds: range.startSeconds, preferredTimescale: 600_000)
        let durationTime = CMTime(seconds: range.durationSeconds, preferredTimescale: 600_000)
        session.timeRange = CMTimeRange(start: startTime, duration: durationTime)
        session.shouldOptimizeForNetworkUse = true
        session.metadata = (try? await asset.load(.metadata)) ?? []

        let partialURL = outputDirectory.appending(
            path: ".\(baseName).partial-\(UUID().uuidString).\(container.fileExtension)"
        )
        var verified = false
        defer {
            if !verified {
                try? FileManager.default.removeItem(at: partialURL)
            }
        }

        let progressTask: Task<Void, Never>?
        if let onProgress {
            let box = TrimExportSessionBox(session: session)
            progressTask = Task {
                for await state in box.session.states(updateInterval: 0.1) {
                    if Task.isCancelled { break }
                    if case .exporting(let exportProgress) = state {
                        let fraction = min(max(exportProgress.fractionCompleted, 0), 1)
                        await onProgress(fraction * 0.94)
                    }
                }
            }
        } else {
            progressTask = nil
        }
        defer { progressTask?.cancel() }

        do {
            try await session.export(to: partialURL, as: container.fileType)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Task.isCancelled {
                throw CancellationError()
            }
            throw VideoTrimStudioError.exportFailed(error.localizedDescription)
        }
        progressTask?.cancel()
        try Task.checkCancellation()

        if let onProgress {
            await onProgress(0.95)
        }

        let verifyAsset = AVURLAsset(
            url: partialURL,
            options: [AVURLAssetOverrideMIMETypeKey: container.mimeType]
        )
        let verifyTracks: [AVAssetTrack]
        let verifyDuration: CMTime
        do {
            verifyTracks = try await verifyAsset.loadTracks(withMediaType: .video)
            verifyDuration = try await verifyAsset.load(.duration)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw VideoTrimStudioError.exportFailed("Exported clip failed verification.")
        }

        guard !verifyTracks.isEmpty else {
            throw VideoTrimStudioError.exportFailed("Exported clip does not contain a readable video track.")
        }
        guard verifyDuration.seconds.isFinite, verifyDuration.seconds > 0 else {
            throw VideoTrimStudioError.exportFailed("Exported clip has an invalid duration.")
        }

        let byteSize = (try? partialURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        guard byteSize > 0 else {
            throw VideoTrimStudioError.exportFailed("Exported clip is empty.")
        }

        verified = true
        return VerifiedPartialClip(url: partialURL, byteSize: byteSize)
    }

    private static func commitCollisionFree(
        partialURL: URL,
        baseName: String,
        fileExtension: String,
        in outputDirectory: URL
    ) throws -> URL {
        for attempt in 1...maxCollisionAttempts {
            let fileName: String
            if attempt == 1 {
                fileName = "\(baseName).\(fileExtension)"
            } else {
                fileName = "\(baseName)-\(attempt).\(fileExtension)"
            }
            let candidate = outputDirectory.appending(path: fileName)
            do {
                try AtomicOutput.moveWithoutReplacing(partialURL, to: candidate)
                return candidate
            } catch let posix as POSIXError where posix.code == .EEXIST {
                continue
            } catch {
                throw VideoTrimStudioError.exportFailed(
                    "Could not save exported clip: \(error.localizedDescription)"
                )
            }
        }
        throw VideoTrimStudioError.outputCollisionLimitReached("\(baseName).\(fileExtension)")
    }

    private static func downscaleThumbnail(_ image: CGImage, maxHeight: CGFloat) -> CGImage {
        let srcWidth = image.width
        let srcHeight = image.height
        guard srcWidth > 0, srcHeight > 0, CGFloat(srcHeight) > maxHeight else {
            return image
        }
        let scale = maxHeight / CGFloat(srcHeight)
        let targetWidth = max(1, Int((CGFloat(srcWidth) * scale).rounded()))
        let targetHeight = max(1, Int(maxHeight.rounded()))
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil,
                width: targetWidth,
                height: targetHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            return image
        }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        return context.makeImage() ?? image
    }

    private static func sanitizedStem(_ raw: String) -> String {
        let replaced =
            raw
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = String(replaced.drop(while: { $0 == "." }))
        return stripped.isEmpty ? "Video" : stripped
    }
}
