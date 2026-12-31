import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreText
import Foundation
import MediaEngine

public enum VideoAspectPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case free
    case ratio16x9
    case ratio9x16
    case ratio1x1
    case ratio4x5
    case ratio4x3

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .free: "Free"
        case .ratio16x9: "16:9"
        case .ratio9x16: "9:16"
        case .ratio1x1: "1:1"
        case .ratio4x5: "4:5"
        case .ratio4x3: "4:3"
        }
    }

    public var aspectRatio: Double? {
        switch self {
        case .free: nil
        case .ratio16x9: 16.0 / 9.0
        case .ratio9x16: 9.0 / 16.0
        case .ratio1x1: 1.0
        case .ratio4x5: 4.0 / 5.0
        case .ratio4x3: 4.0 / 3.0
        }
    }
}

public enum VideoWatermarkPosition: String, CaseIterable, Identifiable, Codable, Sendable {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
    case center

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .topLeft: "Top Left"
        case .topRight: "Top Right"
        case .bottomLeft: "Bottom Left"
        case .bottomRight: "Bottom Right"
        case .center: "Center"
        }
    }
}

public enum VideoExportCodec: String, CaseIterable, Identifiable, Codable, Sendable {
    case hevc
    case h264

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .hevc: "HEVC (H.265)"
        case .h264: "H.264 (Universal)"
        }
    }

    public var fileExtension: String {
        switch self {
        case .hevc: "mp4"
        case .h264: "mp4"
        }
    }

    var exportPresetName: String {
        switch self {
        case .hevc: AVAssetExportPresetHEVCHighestQuality
        case .h264: AVAssetExportPresetHighestQuality
        }
    }
}

public struct NormalizedCropRect: Equatable, Hashable, Codable, Sendable {
    public static let minimumSide: Double = 0.1
    public static let full = NormalizedCropRect(x: 0, y: 0, width: 1, height: 1)

    public var x: Double {
        didSet {
            let clamped = Self.clampOrigin(x, side: width)
            if x != clamped { x = clamped }
        }
    }

    public var y: Double {
        didSet {
            let clamped = Self.clampOrigin(y, side: height)
            if y != clamped { y = clamped }
        }
    }

    public var width: Double {
        didSet {
            let clampedW = Self.clampSide(width)
            if width != clampedW { width = clampedW }
            let clampedX = Self.clampOrigin(x, side: width)
            if x != clampedX { x = clampedX }
        }
    }

    public var height: Double {
        didSet {
            let clampedH = Self.clampSide(height)
            if height != clampedH { height = clampedH }
            let clampedY = Self.clampOrigin(y, side: height)
            if y != clampedY { y = clampedY }
        }
    }

    public init(x: Double, y: Double, width: Double, height: Double) {
        let clampedW = Self.clampSide(width)
        let clampedH = Self.clampSide(height)
        let clampedX = Self.clampOrigin(x, side: clampedW)
        let clampedY = Self.clampOrigin(y, side: clampedH)
        self.x = clampedX
        self.y = clampedY
        self.width = clampedW
        self.height = clampedH
    }

    private enum CodingKeys: String, CodingKey {
        case x
        case y
        case width
        case height
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawX = try container.decode(Double.self, forKey: .x)
        let rawY = try container.decode(Double.self, forKey: .y)
        let rawW = try container.decode(Double.self, forKey: .width)
        let rawH = try container.decode(Double.self, forKey: .height)
        self.init(x: rawX, y: rawY, width: rawW, height: rawH)
    }

    /// Computes the centered largest crop rect matching `targetRatio` (width / height) inside
    /// `sourceWidth × sourceHeight`.
    public func fitted(toAspectRatio targetRatio: Double, sourceWidth: Int, sourceHeight: Int) -> NormalizedCropRect {
        guard targetRatio.isFinite, targetRatio > 0, sourceWidth > 0, sourceHeight > 0 else {
            return .full
        }
        let sourceRatio = Double(sourceWidth) / Double(sourceHeight)
        if abs(targetRatio - sourceRatio) < 1e-6 {
            return .full
        }
        if targetRatio < sourceRatio {
            let normW = targetRatio / sourceRatio
            let normX = (1.0 - normW) / 2.0
            return NormalizedCropRect(x: normX, y: 0, width: normW, height: 1.0)
        } else {
            let normH = sourceRatio / targetRatio
            let normY = (1.0 - normH) / 2.0
            return NormalizedCropRect(x: 0, y: normY, width: 1.0, height: normH)
        }
    }

    /// Computes a top-left pixel `CGRect` with even integer `width >= 16` and `height >= 16` for video encoders.
    public func pixelRect(sourceWidth: Int, sourceHeight: Int) -> CGRect {
        guard sourceWidth > 0, sourceHeight > 0 else {
            return .zero
        }
        let pixelW = Self.evenDimension(width * Double(sourceWidth), maxValue: sourceWidth)
        let pixelH = Self.evenDimension(height * Double(sourceHeight), maxValue: sourceHeight)
        let maxOriginX = max(0, sourceWidth - pixelW)
        let maxOriginY = max(0, sourceHeight - pixelH)
        let pixelX = min(max(Int((x * Double(sourceWidth)).rounded()), 0), maxOriginX)
        let pixelY = min(max(Int((y * Double(sourceHeight)).rounded()), 0), maxOriginY)
        return CGRect(x: pixelX, y: pixelY, width: pixelW, height: pixelH)
    }

    /// Converts this top-left normalized rect into bottom-left CoreImage coordinates, even-aligned.
    public func ciCropRect(extent: CGRect) -> CGRect {
        let sourceWidth = Int(extent.width.rounded())
        let sourceHeight = Int(extent.height.rounded())
        guard sourceWidth > 0, sourceHeight > 0 else {
            return .zero
        }
        let topLeft = pixelRect(sourceWidth: sourceWidth, sourceHeight: sourceHeight)
        let ciX = extent.origin.x + topLeft.origin.x
        let ciY = extent.origin.y + (CGFloat(sourceHeight) - topLeft.origin.y - topLeft.size.height)
        return CGRect(x: ciX, y: ciY, width: topLeft.size.width, height: topLeft.size.height)
    }

    private static func clampSide(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        return min(max(value, minimumSide), 1.0)
    }

    private static func clampOrigin(_ value: Double, side: Double) -> Double {
        guard value.isFinite else { return 0.0 }
        return min(max(value, 0.0), max(0.0, 1.0 - side))
    }

    private static func evenDimension(_ raw: Double, maxValue: Int) -> Int {
        let roundedEven = Int((raw / 2.0).rounded()) * 2
        let maxEven = (maxValue / 2) * 2
        if maxEven < 16 {
            return max(16, roundedEven)
        }
        return min(max(roundedEven, 16), maxEven)
    }
}

public struct VideoWatermarkOptions: Equatable, Hashable, Codable, Sendable {
    public static let opacityRange: ClosedRange<Double> = 0.1...1.0
    public static let fontScaleRange: ClosedRange<Double> = 0.02...0.08

    public var isEnabled: Bool
    public var text: String
    public var includeCreationDate: Bool
    public var position: VideoWatermarkPosition

    public var opacity: Double {
        didSet {
            let clamped = Self.clamp(opacity, to: Self.opacityRange, fallback: 0.72)
            if opacity != clamped { opacity = clamped }
        }
    }

    public var fontScale: Double {
        didSet {
            let clamped = Self.clamp(fontScale, to: Self.fontScaleRange, fallback: 0.036)
            if fontScale != clamped { fontScale = clamped }
        }
    }

    public init(
        isEnabled: Bool = false,
        text: String = "",
        includeCreationDate: Bool = false,
        position: VideoWatermarkPosition = .bottomRight,
        opacity: Double = 0.72,
        fontScale: Double = 0.036
    ) {
        self.isEnabled = isEnabled
        self.text = text
        self.includeCreationDate = includeCreationDate
        self.position = position
        self.opacity = Self.clamp(opacity, to: Self.opacityRange, fallback: 0.72)
        self.fontScale = Self.clamp(fontScale, to: Self.fontScaleRange, fallback: 0.036)
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case text
        case includeCreationDate
        case position
        case opacity
        case fontScale
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
        let text = try container.decode(String.self, forKey: .text)
        let includeCreationDate = try container.decode(Bool.self, forKey: .includeCreationDate)
        let position = try container.decode(VideoWatermarkPosition.self, forKey: .position)
        let opacity = try container.decode(Double.self, forKey: .opacity)
        let fontScale = try container.decode(Double.self, forKey: .fontScale)
        self.init(
            isEnabled: isEnabled,
            text: text,
            includeCreationDate: includeCreationDate,
            position: position,
            opacity: opacity,
            fontScale: fontScale
        )
    }

    public func resolvedText(creationDate: Date?) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts: [String] = []
        if !trimmed.isEmpty {
            parts.append(trimmed)
        }
        if includeCreationDate, let creationDate {
            let formatted = creationDate.formatted(date: .abbreviated, time: .omitted)
            if !formatted.isEmpty {
                parts.append(formatted)
            }
        }
        return parts.joined(separator: " • ")
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}

public struct VideoCropWatermarkOptions: Equatable, Hashable, Sendable {
    public var cropRect: NormalizedCropRect
    public var aspectPreset: VideoAspectPreset
    public var watermark: VideoWatermarkOptions
    public var codec: VideoExportCodec
    public var preserveMetadata: Bool
    public var muteAudio: Bool

    public init(
        cropRect: NormalizedCropRect = .full,
        aspectPreset: VideoAspectPreset = .free,
        watermark: VideoWatermarkOptions = VideoWatermarkOptions(),
        codec: VideoExportCodec = .hevc,
        preserveMetadata: Bool = true,
        muteAudio: Bool = false
    ) {
        self.cropRect = cropRect
        self.aspectPreset = aspectPreset
        self.watermark = watermark
        self.codec = codec
        self.preserveMetadata = preserveMetadata
        self.muteAudio = muteAudio
    }
}

public struct VideoCropSourceInfo: Equatable, Sendable {
    public let fileName: String
    public let durationSeconds: Double
    public let naturalWidth: Int
    public let naturalHeight: Int
    public let frameRate: Double
    public let creationDate: Date?
    public let byteSize: Int64

    public init(
        fileName: String,
        durationSeconds: Double,
        naturalWidth: Int,
        naturalHeight: Int,
        frameRate: Double,
        creationDate: Date?,
        byteSize: Int64
    ) {
        self.fileName = fileName
        self.durationSeconds = durationSeconds
        self.naturalWidth = naturalWidth
        self.naturalHeight = naturalHeight
        self.frameRate = frameRate
        self.creationDate = creationDate
        self.byteSize = byteSize
    }
}

public struct VideoCropResult: Equatable, Sendable {
    public let outputURL: URL
    public let outputWidth: Int
    public let outputHeight: Int
    public let outputBytes: Int64
    public let durationSeconds: Double

    public init(
        outputURL: URL,
        outputWidth: Int,
        outputHeight: Int,
        outputBytes: Int64,
        durationSeconds: Double
    ) {
        self.outputURL = outputURL
        self.outputWidth = outputWidth
        self.outputHeight = outputHeight
        self.outputBytes = outputBytes
        self.durationSeconds = durationSeconds
    }
}

public enum VideoCropWatermarkError: LocalizedError, Equatable, Sendable {
    case unreadableVideo
    case noVideoTrack
    case outputExists(String)
    case exportFailed(String)
    case invalidCrop

    public var errorDescription: String? {
        switch self {
        case .unreadableVideo:
            "The selected video could not be opened."
        case .noVideoTrack:
            "The selected file does not contain a readable video track."
        case .outputExists(let name):
            "A file named \"\(name)\" already exists at the destination."
        case .exportFailed(let reason):
            reason.isEmpty ? "Could not export the reframed video." : reason
        case .invalidCrop:
            "The selected crop region is too small for video export."
        }
    }
}

private struct ExportSessionBox: @unchecked Sendable {
    let session: AVAssetExportSession
}

public enum VideoCropWatermarkEngine: Sendable {
    /// Renders a semi-transparent pill badge with crisp white text positioned cleanly inside `size`.
    public static func renderWatermarkOverlay(
        text: String,
        size: CGSize,
        position: VideoWatermarkPosition,
        opacity: Double,
        fontScale: Double
    ) -> CGImage? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let width = Int(size.width.rounded())
        let height = Int(size.height.rounded())
        guard width >= 16, height >= 16 else { return nil }

        let clampedOpacity = min(
            max(opacity.isFinite ? opacity : 0.72, VideoWatermarkOptions.opacityRange.lowerBound),
            VideoWatermarkOptions.opacityRange.upperBound
        )
        let clampedScale = min(
            max(fontScale.isFinite ? fontScale : 0.036, VideoWatermarkOptions.fontScaleRange.lowerBound),
            VideoWatermarkOptions.fontScaleRange.upperBound
        )

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            return nil
        }

        let canvasRect = CGRect(x: 0, y: 0, width: width, height: height)
        context.clear(canvasRect)
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)

        let baseSide = CGFloat(min(width, height))
        let fontSize = max(9, min(96, baseSide * CGFloat(clampedScale)))
        let font = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, fontSize, nil)
        let textColor = CGColor(red: 1, green: 1, blue: 1, alpha: CGFloat(clampedOpacity))

        let margin = min(max(4, baseSide * 0.035), min(48, baseSide * 0.12))
        let padX = max(6, fontSize * 0.55)
        let padY = max(3, fontSize * 0.30)
        let availableWidth = max(8, CGFloat(width) - margin * 2)
        let availableHeight = max(8, CGFloat(height) - margin * 2)
        let maxTextWidth = max(4, availableWidth - padX * 2)

        let line = makeTruncatedCTLine(text: trimmed, font: font, color: textColor, maxWidth: maxTextWidth)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let textWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))

        let pillWidth = min(availableWidth, max(12, ceil(textWidth + padX * 2)))
        let pillHeight = min(availableHeight, max(10, ceil(ascent + descent + padY * 2)))

        let pillOrigin: CGPoint
        switch position {
        case .topLeft:
            pillOrigin = CGPoint(x: margin, y: CGFloat(height) - margin - pillHeight)
        case .topRight:
            pillOrigin = CGPoint(x: CGFloat(width) - margin - pillWidth, y: CGFloat(height) - margin - pillHeight)
        case .bottomLeft:
            pillOrigin = CGPoint(x: margin, y: margin)
        case .bottomRight:
            pillOrigin = CGPoint(x: CGFloat(width) - margin - pillWidth, y: margin)
        case .center:
            pillOrigin = CGPoint(x: (CGFloat(width) - pillWidth) / 2, y: (CGFloat(height) - pillHeight) / 2)
        }

        let pillRect = CGRect(origin: pillOrigin, size: CGSize(width: pillWidth, height: pillHeight))
        let cornerRadius = min(pillHeight / 2, pillWidth / 2)
        let pillPath = CGPath(
            roundedRect: pillRect,
            cornerWidth: cornerRadius,
            cornerHeight: cornerRadius,
            transform: nil
        )

        context.saveGState()
        context.addPath(pillPath)
        context.setFillColor(CGColor(red: 0.05, green: 0.06, blue: 0.08, alpha: CGFloat(clampedOpacity * 0.68)))
        context.fillPath()

        context.addPath(pillPath)
        context.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: CGFloat(clampedOpacity * 0.28)))
        context.setLineWidth(max(1, fontSize * 0.04))
        context.strokePath()

        context.addPath(pillPath)
        context.clip()
        context.textMatrix = .identity
        let textX = pillRect.minX + max(padX, (pillRect.width - textWidth) / 2)
        let textY = pillRect.minY + (pillRect.height - (ascent + descent)) / 2 + descent
        context.textPosition = CGPoint(x: textX, y: textY)
        CTLineDraw(line, context)
        context.restoreGState()

        return context.makeImage()
    }

    /// Crops `frame` using `options.cropRect`, translates the cropped image to `(0, 0)`, and composites `watermarkCI`
    /// over top when non-nil.
    public static func applyCropAndWatermark(
        to frame: CIImage,
        options: VideoCropWatermarkOptions,
        watermarkCI: CIImage?
    ) -> CIImage {
        let ciRect = options.cropRect.ciCropRect(extent: frame.extent)
        guard !ciRect.isEmpty else { return frame }

        var output =
            frame
            .cropped(to: ciRect)
            .transformed(by: CGAffineTransform(translationX: -ciRect.origin.x, y: -ciRect.origin.y))
        let targetExtent = CGRect(origin: .zero, size: ciRect.size)

        if let watermarkCI {
            let alignedWatermark: CIImage
            if watermarkCI.extent.origin != .zero {
                alignedWatermark = watermarkCI.transformed(
                    by: CGAffineTransform(
                        translationX: -watermarkCI.extent.origin.x,
                        y: -watermarkCI.extent.origin.y
                    )
                )
            } else {
                alignedWatermark = watermarkCI
            }
            output = alignedWatermark.composited(over: output).cropped(to: targetExtent)
        }
        return output
    }

    /// Computes a collision-free output URL (`<stem>-reframed.mp4`, `-2`, `-3`, …) inside `directory`.
    public static func suggestedOutputURL(
        for videoURL: URL,
        in directory: URL,
        codec: VideoExportCodec
    ) -> URL {
        let stem = sanitizedStem(videoURL.deletingPathExtension().lastPathComponent)
        let ext = codec.fileExtension
        for attempt in 1...10_000 {
            let fileName =
                attempt == 1
                ? "\(stem)-reframed.\(ext)"
                : "\(stem)-reframed-\(attempt).\(ext)"
            let candidate = directory.appending(path: fileName)
            if !FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return directory.appending(path: "\(stem)-reframed-\(UUID().uuidString).\(ext)")
    }

    /// Loads oriented source metadata and extracts an upright preview frame off the main actor.
    @concurrent
    public static func loadSourceInfoAndPreview(
        from videoURL: URL,
        atSeconds: Double? = nil
    ) async throws -> (info: VideoCropSourceInfo, previewFrame: CGImage) {
        try Task.checkCancellation()
        let accessed = videoURL.startAccessingSecurityScopedResource()
        defer { if accessed { videoURL.stopAccessingSecurityScopedResource() } }

        let inspected = try await inspectAsset(from: videoURL)
        try Task.checkCancellation()

        let generator = AVAssetImageGenerator(asset: inspected.asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 1280)

        let maxSeek = max(0, inspected.info.durationSeconds - 0.02)
        let targetSeconds: Double
        if let requested = atSeconds, requested.isFinite {
            targetSeconds = min(max(requested, 0), maxSeek)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
        } else {
            targetSeconds = min(1.0, min(inspected.info.durationSeconds * 0.25, maxSeek))
            if inspected.info.durationSeconds < 10 {
                generator.requestedTimeToleranceBefore = .zero
                generator.requestedTimeToleranceAfter = .zero
            } else {
                let tolerance = CMTime(seconds: 0.1, preferredTimescale: 600)
                generator.requestedTimeToleranceBefore = tolerance
                generator.requestedTimeToleranceAfter = tolerance
            }
        }

        let targetTime = CMTime(seconds: targetSeconds, preferredTimescale: 600)
        let previewFrame: CGImage
        do {
            previewFrame = try await generator.image(at: targetTime).image
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            do {
                previewFrame = try await generator.image(at: .zero).image
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw VideoCropWatermarkError.unreadableVideo
            }
        }

        return (inspected.info, previewFrame)
    }

    /// Exports a cropped and optionally watermarked copy atomically without overwriting existing files.
    @concurrent
    public static func export(
        from videoURL: URL,
        outputURL: URL,
        options: VideoCropWatermarkOptions,
        onProgress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> VideoCropResult {
        try Task.checkCancellation()

        let accessedInput = videoURL.startAccessingSecurityScopedResource()
        defer { if accessedInput { videoURL.stopAccessingSecurityScopedResource() } }

        let outputDirectory = outputURL.deletingLastPathComponent()
        let accessedOutput = outputDirectory.startAccessingSecurityScopedResource()
        defer { if accessedOutput { outputDirectory.stopAccessingSecurityScopedResource() } }

        if FileManager.default.fileExists(atPath: outputURL.path) {
            throw VideoCropWatermarkError.outputExists(outputURL.lastPathComponent)
        }

        let inspected = try await inspectAsset(from: videoURL)
        try Task.checkCancellation()

        let cropPixelRect = options.cropRect.pixelRect(
            sourceWidth: inspected.info.naturalWidth,
            sourceHeight: inspected.info.naturalHeight
        )
        guard cropPixelRect.width >= 16, cropPixelRect.height >= 16 else {
            throw VideoCropWatermarkError.invalidCrop
        }

        let watermarkText =
            options.watermark.isEnabled
            ? options.watermark.resolvedText(creationDate: inspected.info.creationDate)
            : ""
        let watermarkCG: CGImage? =
            watermarkText.isEmpty
            ? nil
            : renderWatermarkOverlay(
                text: watermarkText,
                size: cropPixelRect.size,
                position: options.watermark.position,
                opacity: options.watermark.opacity,
                fontScale: options.watermark.fontScale
            )

        let composition = AVMutableComposition()
        guard
            let compVideo = composition.addMutableTrack(
                withMediaType: .video,
                preferredTrackID: kCMPersistentTrackID_Invalid
            )
        else {
            throw VideoCropWatermarkError.exportFailed("Could not create video composition track.")
        }

        let videoTimeRange = try await inspected.videoTrack.load(.timeRange)
        let insertRange =
            videoTimeRange.duration.seconds.isFinite && videoTimeRange.duration.seconds > 0
            ? videoTimeRange
            : CMTimeRange(start: .zero, duration: inspected.durationTime)
        do {
            try compVideo.insertTimeRange(insertRange, of: inspected.videoTrack, at: .zero)
        } catch {
            throw VideoCropWatermarkError.exportFailed("Could not assemble video track for export.")
        }
        compVideo.preferredTransform = inspected.preferredTransform

        if !options.muteAudio {
            let audioTracks = (try? await inspected.asset.loadTracks(withMediaType: .audio)) ?? []
            let clipRange = CMTimeRange(start: .zero, duration: insertRange.duration)
            for audioTrack in audioTracks {
                guard
                    let compAudio = composition.addMutableTrack(
                        withMediaType: .audio,
                        preferredTrackID: kCMPersistentTrackID_Invalid
                    )
                else { continue }
                if let audioRange = try? await audioTrack.load(.timeRange) {
                    let clampedRange = clipRange.intersection(audioRange)
                    if clampedRange.duration.seconds.isFinite, clampedRange.duration.seconds > 0 {
                        try? compAudio.insertTimeRange(clampedRange, of: audioTrack, at: clampedRange.start)
                    }
                }
            }
        }

        try Task.checkCancellation()

        let capturedOptions = options
        let baseVideoComposition: AVVideoComposition
        do {
            baseVideoComposition = try await AVVideoComposition.videoComposition(
                with: composition,
                applyingCIFiltersWithHandler: { request in
                    let watermarkCI = watermarkCG.map { CIImage(cgImage: $0) }
                    let processed = Self.applyCropAndWatermark(
                        to: request.sourceImage,
                        options: capturedOptions,
                        watermarkCI: watermarkCI
                    )
                    request.finish(with: processed, context: nil)
                }
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw VideoCropWatermarkError.exportFailed(error.localizedDescription)
        }

        guard let mutableVideoComposition = baseVideoComposition.mutableCopy() as? AVMutableVideoComposition else {
            throw VideoCropWatermarkError.exportFailed("Could not configure crop render size.")
        }
        mutableVideoComposition.renderSize = CGSize(
            width: cropPixelRect.width,
            height: cropPixelRect.height
        )

        let session =
            AVAssetExportSession(asset: composition, presetName: options.codec.exportPresetName)
            ?? AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality)
        guard let session else {
            throw VideoCropWatermarkError.exportFailed("Could not create video export session.")
        }
        session.videoComposition = mutableVideoComposition
        session.shouldOptimizeForNetworkUse = true
        if options.preserveMetadata {
            session.metadata = (try? await inspected.asset.load(.metadata)) ?? []
        } else {
            session.metadata = []
        }

        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let partialURL = outputDirectory.appending(
            path: ".\(outputURL.lastPathComponent).partial-\(UUID().uuidString).mp4"
        )
        var committed = false
        defer {
            if !committed {
                try? FileManager.default.removeItem(at: partialURL)
            }
        }

        let box = ExportSessionBox(session: session)
        let progressTask = Task {
            for await state in box.session.states(updateInterval: 0.1) {
                if case .exporting(let exportProgress) = state {
                    let clamped = min(max(exportProgress.fractionCompleted, 0), 1)
                    onProgress(clamped * 0.94)
                }
            }
        }
        defer { progressTask.cancel() }

        do {
            try await session.export(to: partialURL, as: .mp4)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Task.isCancelled {
                throw CancellationError()
            }
            throw VideoCropWatermarkError.exportFailed(error.localizedDescription)
        }
        progressTask.cancel()
        try Task.checkCancellation()
        onProgress(0.95)

        let verifyAsset = AVURLAsset(
            url: partialURL,
            options: [AVURLAssetOverrideMIMETypeKey: "video/mp4"]
        )
        let verifyTracks: [AVAssetTrack]
        let verifyDuration: CMTime
        do {
            verifyTracks = try await verifyAsset.loadTracks(withMediaType: .video)
            verifyDuration = try await verifyAsset.load(.duration)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw VideoCropWatermarkError.exportFailed("Exported video failed verification.")
        }
        guard let verifiedTrack = verifyTracks.first else {
            throw VideoCropWatermarkError.exportFailed("Exported video does not contain a readable video track.")
        }

        let verifiedNaturalSize = (try? await verifiedTrack.load(.naturalSize)) ?? cropPixelRect.size
        let verifiedTransform = (try? await verifiedTrack.load(.preferredTransform)) ?? .identity
        let verifiedOriented = verifiedNaturalSize.applying(verifiedTransform)
        let outputWidth = max(1, Int(abs(verifiedOriented.width).rounded()))
        let outputHeight = max(1, Int(abs(verifiedOriented.height).rounded()))
        let outputDuration =
            verifyDuration.seconds.isFinite && verifyDuration.seconds > 0
            ? verifyDuration.seconds
            : inspected.info.durationSeconds
        let outputBytes =
            (try? partialURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        guard outputBytes > 0 else {
            throw VideoCropWatermarkError.exportFailed("Exported video file is empty.")
        }

        try Task.checkCancellation()
        do {
            try AtomicOutput.moveWithoutReplacing(partialURL, to: outputURL)
            committed = true
        } catch let posix as POSIXError where posix.code == .EEXIST {
            throw VideoCropWatermarkError.outputExists(outputURL.lastPathComponent)
        } catch {
            throw VideoCropWatermarkError.exportFailed("Could not save the exported video.")
        }

        onProgress(1.0)
        return VideoCropResult(
            outputURL: outputURL,
            outputWidth: outputWidth,
            outputHeight: outputHeight,
            outputBytes: outputBytes,
            durationSeconds: outputDuration
        )
    }

    // MARK: - Private Helpers

    private struct InspectedAsset {
        let asset: AVURLAsset
        let videoTrack: AVAssetTrack
        let durationTime: CMTime
        let preferredTransform: CGAffineTransform
        let info: VideoCropSourceInfo
    }

    private static func inspectAsset(from videoURL: URL) async throws -> InspectedAsset {
        guard FileManager.default.isReadableFile(atPath: videoURL.path) else {
            throw VideoCropWatermarkError.unreadableVideo
        }

        let asset = AVURLAsset(url: videoURL)
        let durationTime: CMTime
        let videoTracks: [AVAssetTrack]
        do {
            durationTime = try await asset.load(.duration)
            videoTracks = try await asset.loadTracks(withMediaType: .video)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw VideoCropWatermarkError.unreadableVideo
        }

        guard let videoTrack = videoTracks.first else {
            throw VideoCropWatermarkError.noVideoTrack
        }

        let durationSeconds = durationTime.seconds
        guard durationSeconds.isFinite, durationSeconds > 0 else {
            throw VideoCropWatermarkError.unreadableVideo
        }

        let trackData: (CGSize, CGAffineTransform, Float)
        do {
            trackData = try await videoTrack.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw VideoCropWatermarkError.unreadableVideo
        }
        let (naturalSize, preferredTransform, nominalFrameRate) = trackData

        let transformed = naturalSize.applying(preferredTransform)
        let naturalWidth = max(1, Int(abs(transformed.width).rounded()))
        let naturalHeight = max(1, Int(abs(transformed.height).rounded()))
        let frameRate = nominalFrameRate > 0 ? Double(nominalFrameRate) : 30.0

        var creationDate: Date?
        if let creationItem = try? await asset.load(.creationDate),
            let loadedDate = try? await creationItem.load(.dateValue)
        {
            creationDate = loadedDate
        }
        if creationDate == nil {
            creationDate = try? videoURL.resourceValues(forKeys: [.creationDateKey]).creationDate
        }

        let byteSize = (try? videoURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        let info = VideoCropSourceInfo(
            fileName: videoURL.lastPathComponent,
            durationSeconds: durationSeconds,
            naturalWidth: naturalWidth,
            naturalHeight: naturalHeight,
            frameRate: frameRate,
            creationDate: creationDate,
            byteSize: byteSize
        )

        return InspectedAsset(
            asset: asset,
            videoTrack: videoTrack,
            durationTime: durationTime,
            preferredTransform: preferredTransform,
            info: info
        )
    }

    private static func makeCTLine(text: String, font: CTFont, color: CGColor) -> CTLine {
        let attributed = NSAttributedString(
            string: text,
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            ]
        )
        return CTLineCreateWithAttributedString(attributed)
    }

    private static func makeTruncatedCTLine(
        text: String,
        font: CTFont,
        color: CGColor,
        maxWidth: CGFloat
    ) -> CTLine {
        let line = makeCTLine(text: text, font: font, color: color)
        let lineWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        guard lineWidth > maxWidth else { return line }
        let ellipsis = makeCTLine(text: "…", font: font, color: color)
        return CTLineCreateTruncatedLine(line, Double(maxWidth), .end, ellipsis) ?? line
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
