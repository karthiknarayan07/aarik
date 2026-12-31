import AVFoundation
import CoreGraphics
import CoreMedia
import CoreText
import Foundation
import ImageIO
import MediaEngine
import UniformTypeIdentifiers

public enum StoryboardGridPreset: String, CaseIterable, Identifiable, Sendable {
    case grid3x3 = "3x3"
    case grid4x4 = "4x4"
    case grid5x4 = "5x4"
    case strip4x1 = "4x1-strip"
    case custom = "custom"

    public var id: String { rawValue }

    public var columns: Int {
        switch self {
        case .grid3x3: 3
        case .grid4x4: 4
        case .grid5x4: 5
        case .strip4x1: 4
        case .custom: 4
        }
    }

    public var rows: Int {
        switch self {
        case .grid3x3: 3
        case .grid4x4: 4
        case .grid5x4: 4
        case .strip4x1: 1
        case .custom: 4
        }
    }

    public var title: String {
        switch self {
        case .grid3x3: "3×3"
        case .grid4x4: "4×4"
        case .grid5x4: "5×4"
        case .strip4x1: "4×1 Strip"
        case .custom: "Custom"
        }
    }

    public var frameCount: Int {
        columns * rows
    }

    public static func matching(columns: Int, rows: Int) -> StoryboardGridPreset {
        switch (columns, rows) {
        case (3, 3): .grid3x3
        case (4, 4): .grid4x4
        case (5, 4): .grid5x4
        case (4, 1): .strip4x1
        default: .custom
        }
    }
}

public enum StoryboardTheme: String, CaseIterable, Identifiable, Sendable {
    case dark
    case light

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .dark: "Dark"
        case .light: "Light"
        }
    }
}

public enum StoryboardOutputFormat: String, CaseIterable, Identifiable, Sendable {
    case png
    case jpeg
    case pdf

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .png: "PNG"
        case .jpeg: "JPEG"
        case .pdf: "PDF"
        }
    }

    public var fileExtension: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        case .pdf: "pdf"
        }
    }

    public var utType: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .pdf: .pdf
        }
    }

    public var supportsImageClipboard: Bool {
        switch self {
        case .png, .jpeg: true
        case .pdf: false
        }
    }
}

public struct StoryboardOptions: Equatable, Hashable, Sendable {
    public static let columnRange = 1...8
    public static let rowRange = 1...10
    public static let tileWidthRange = 160...960
    public static let spacingRange = 0...48

    public var columns: Int {
        didSet {
            let clamped = Self.clamp(columns, to: Self.columnRange)
            if columns != clamped { columns = clamped }
        }
    }

    public var rows: Int {
        didSet {
            let clamped = Self.clamp(rows, to: Self.rowRange)
            if rows != clamped { rows = clamped }
        }
    }

    public var tileWidth: Int {
        didSet {
            let clamped = Self.clamp(tileWidth, to: Self.tileWidthRange)
            if tileWidth != clamped { tileWidth = clamped }
        }
    }

    public var spacing: Int {
        didSet {
            let clamped = Self.clamp(spacing, to: Self.spacingRange)
            if spacing != clamped { spacing = clamped }
        }
    }

    public var showHeader: Bool
    public var showTimestamps: Bool
    public var theme: StoryboardTheme
    public var format: StoryboardOutputFormat

    public var frameCount: Int {
        columns * rows
    }

    public init(
        columns: Int = 4,
        rows: Int = 4,
        tileWidth: Int = 480,
        spacing: Int = 12,
        showHeader: Bool = true,
        showTimestamps: Bool = true,
        theme: StoryboardTheme = .dark,
        format: StoryboardOutputFormat = .png
    ) {
        self.columns = Self.clamp(columns, to: Self.columnRange)
        self.rows = Self.clamp(rows, to: Self.rowRange)
        self.tileWidth = Self.clamp(tileWidth, to: Self.tileWidthRange)
        self.spacing = Self.clamp(spacing, to: Self.spacingRange)
        self.showHeader = showHeader
        self.showTimestamps = showTimestamps
        self.theme = theme
        self.format = format
    }

    private static func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

public struct StoryboardVideoInfo: Equatable, Sendable {
    public let fileName: String
    public let durationSeconds: Double
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let frameRate: Double?
    public let codecName: String
    public let isHDR: Bool
    public let byteSize: Int64

    public init(
        fileName: String,
        durationSeconds: Double,
        pixelWidth: Int,
        pixelHeight: Int,
        frameRate: Double? = nil,
        codecName: String = "Video",
        isHDR: Bool = false,
        byteSize: Int64 = 0
    ) {
        self.fileName = fileName
        self.durationSeconds = durationSeconds
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.frameRate = frameRate
        self.codecName = codecName
        self.isHDR = isHDR
        self.byteSize = byteSize
    }
}

public struct StoryboardFrameSample: Sendable {
    public let timestampSeconds: Double
    public let image: CGImage

    public init(timestampSeconds: Double, image: CGImage) {
        self.timestampSeconds = timestampSeconds
        self.image = image
    }
}

public struct StoryboardRenderResult: Equatable, Sendable {
    public let outputURL: URL
    public let canvasWidth: Int
    public let canvasHeight: Int
    public let frameCount: Int
    public let info: StoryboardVideoInfo

    public init(
        outputURL: URL,
        canvasWidth: Int,
        canvasHeight: Int,
        frameCount: Int,
        info: StoryboardVideoInfo
    ) {
        self.outputURL = outputURL
        self.canvasWidth = canvasWidth
        self.canvasHeight = canvasHeight
        self.frameCount = frameCount
        self.info = info
    }
}

public enum VideoStoryboardError: LocalizedError, Equatable, Sendable {
    case unreadableVideo
    case noVideoTrack
    case outputExists(String)
    case renderFailed

    public var errorDescription: String? {
        switch self {
        case .unreadableVideo:
            "The selected video could not be opened."
        case .noVideoTrack:
            "The selected file does not contain a readable video track."
        case .outputExists(let name):
            "A file named \"\(name)\" already exists at the destination."
        case .renderFailed:
            "Could not render or export the video contact sheet."
        }
    }
}

public enum VideoStoryboardGenerator: Sendable {
    private static let hdrTransferFunctions: Set<String> = [
        "ITU_R_2100_HLG",
        "SMPTE_ST_2084_PQ",
    ]

    private struct LayoutMetrics: Sendable {
        let columns: Int
        let rows: Int
        let tileWidth: Int
        let tileHeight: Int
        let spacing: Int
        let outerPadding: Int
        let headerHeight: Int
        let headerTotalHeight: Int
        let gridWidth: Int
        let gridHeight: Int
        let canvasWidth: Int
        let canvasHeight: Int
    }

    private struct Palette {
        let canvasBackground: CGColor
        let headerBackground: CGColor
        let headerBorder: CGColor
        let primaryText: CGColor
        let secondaryText: CGColor
        let tileBackdrop: CGColor
        let tileBorder: CGColor
        let hdrFill: CGColor
        let hdrBorder: CGColor
        let hdrText: CGColor
        let pillBackground: CGColor
        let pillBorder: CGColor
        let pillText: CGColor

        static func forTheme(_ theme: StoryboardTheme) -> Palette {
            switch theme {
            case .dark:
                Palette(
                    canvasBackground: CGColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1),
                    headerBackground: CGColor(red: 0.13, green: 0.14, blue: 0.18, alpha: 1),
                    headerBorder: CGColor(red: 1, green: 1, blue: 1, alpha: 0.10),
                    primaryText: CGColor(red: 0.96, green: 0.97, blue: 0.99, alpha: 1),
                    secondaryText: CGColor(red: 0.68, green: 0.71, blue: 0.77, alpha: 1),
                    tileBackdrop: CGColor(red: 0.04, green: 0.04, blue: 0.05, alpha: 1),
                    tileBorder: CGColor(red: 1, green: 1, blue: 1, alpha: 0.12),
                    hdrFill: CGColor(red: 0.96, green: 0.65, blue: 0.14, alpha: 0.22),
                    hdrBorder: CGColor(red: 0.96, green: 0.72, blue: 0.25, alpha: 0.70),
                    hdrText: CGColor(red: 1.00, green: 0.85, blue: 0.48, alpha: 1),
                    pillBackground: CGColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 0.78),
                    pillBorder: CGColor(red: 1, green: 1, blue: 1, alpha: 0.24),
                    pillText: CGColor(red: 0.98, green: 0.99, blue: 1, alpha: 1)
                )
            case .light:
                Palette(
                    canvasBackground: CGColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1),
                    headerBackground: CGColor(red: 1, green: 1, blue: 1, alpha: 1),
                    headerBorder: CGColor(red: 0, green: 0, blue: 0, alpha: 0.09),
                    primaryText: CGColor(red: 0.10, green: 0.11, blue: 0.14, alpha: 1),
                    secondaryText: CGColor(red: 0.38, green: 0.41, blue: 0.47, alpha: 1),
                    tileBackdrop: CGColor(red: 0.88, green: 0.89, blue: 0.91, alpha: 1),
                    tileBorder: CGColor(red: 0, green: 0, blue: 0, alpha: 0.10),
                    hdrFill: CGColor(red: 0.85, green: 0.52, blue: 0.05, alpha: 0.14),
                    hdrBorder: CGColor(red: 0.78, green: 0.46, blue: 0.04, alpha: 0.55),
                    hdrText: CGColor(red: 0.62, green: 0.35, blue: 0.02, alpha: 1),
                    pillBackground: CGColor(red: 0.06, green: 0.07, blue: 0.09, alpha: 0.78),
                    pillBorder: CGColor(red: 1, green: 1, blue: 1, alpha: 0.24),
                    pillText: CGColor(red: 0.98, green: 0.99, blue: 1, alpha: 1)
                )
            }
        }
    }

    /// Returns `count` evenly spaced timestamps avoiding exact `0.0` fade-in and `durationSeconds` fade-out.
    public static func sampleTimestamps(durationSeconds: Double, count: Int) -> [Double] {
        guard count > 0, durationSeconds.isFinite, durationSeconds > 0 else {
            return []
        }
        let divisor = Double(count)
        return (0..<count).map { index in
            ((Double(index) + 0.5) / divisor) * durationSeconds
        }
    }

    /// Formats a timestamp in seconds as `MM:SS` (under one hour) or `H:MM:SS` (one hour or more).
    public static func formatTimestamp(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else {
            return "00:00"
        }
        let totalSeconds = Int(seconds.rounded(.down))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let remainingSeconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, remainingSeconds)
        }
        return String(format: "%02d:%02d", minutes, remainingSeconds)
    }

    /// Computes deterministic pixel dimensions for the contact sheet given video info and layout options.
    public static func canvasSize(
        for info: StoryboardVideoInfo,
        options: StoryboardOptions
    ) -> (width: Int, height: Int) {
        let layout = computeLayout(info: info, firstFrame: nil, options: options)
        return (layout.canvasWidth, layout.canvasHeight)
    }

    /// Renders a deterministic CoreGraphics + CoreText contact sheet image from extracted video frames.
    public static func renderContactSheet(
        frames: [StoryboardFrameSample],
        info: StoryboardVideoInfo,
        options: StoryboardOptions
    ) throws -> CGImage {
        guard !frames.isEmpty else {
            throw VideoStoryboardError.renderFailed
        }

        let layout = computeLayout(info: info, firstFrame: frames.first?.image, options: options)
        guard layout.canvasWidth > 0, layout.canvasHeight > 0 else {
            throw VideoStoryboardError.renderFailed
        }

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil,
                width: layout.canvasWidth,
                height: layout.canvasHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
        else {
            throw VideoStoryboardError.renderFailed
        }

        let palette = Palette.forTheme(options.theme)
        let canvasRect = CGRect(x: 0, y: 0, width: layout.canvasWidth, height: layout.canvasHeight)
        context.setFillColor(palette.canvasBackground)
        context.fill(canvasRect)
        context.interpolationQuality = .high
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)

        if options.showHeader && layout.headerHeight > 0 {
            let headerRect = CGRect(
                x: CGFloat(layout.outerPadding),
                y: CGFloat(layout.canvasHeight - layout.outerPadding - layout.headerHeight),
                width: CGFloat(layout.gridWidth),
                height: CGFloat(layout.headerHeight)
            )
            drawHeader(in: context, rect: headerRect, info: info, palette: palette)
        }

        let gridTopY = CGFloat(layout.canvasHeight - layout.outerPadding - layout.headerTotalHeight)
        let tileCornerRadius = min(12, max(4, CGFloat(min(layout.tileWidth, layout.tileHeight)) * 0.03))
        let maxVisibleFrames = layout.columns * layout.rows

        for (index, sample) in frames.prefix(maxVisibleFrames).enumerated() {
            let row = index / layout.columns
            let column = index % layout.columns
            let tileX = CGFloat(layout.outerPadding + column * (layout.tileWidth + layout.spacing))
            let tileY = gridTopY - CGFloat((row + 1) * layout.tileHeight + row * layout.spacing)
            let tileRect = CGRect(
                x: tileX,
                y: tileY,
                width: CGFloat(layout.tileWidth),
                height: CGFloat(layout.tileHeight)
            )
            drawTile(
                sample,
                in: context,
                tileRect: tileRect,
                cornerRadius: tileCornerRadius,
                showTimestamp: options.showTimestamps,
                palette: palette
            )
        }

        guard let rendered = context.makeImage() else {
            throw VideoStoryboardError.renderFailed
        }
        return rendered
    }

    /// Encodes a rendered contact sheet image as PNG or JPEG bytes in memory (for clipboard or preview sharing).
    public static func encodeImageData(
        _ image: CGImage,
        format: StoryboardOutputFormat,
        jpegQuality: Double = 0.90
    ) throws -> Data {
        guard format == .png || format == .jpeg else {
            throw VideoStoryboardError.renderFailed
        }
        let mutableData = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                mutableData as CFMutableData,
                format.utType.identifier as CFString,
                1,
                nil
            )
        else {
            throw VideoStoryboardError.renderFailed
        }
        var properties: [String: Any] = [:]
        if format == .jpeg {
            properties[kCGImageDestinationLossyCompressionQuality as String] = min(max(jpegQuality, 0.5), 1.0)
        }
        let cfProperties: CFDictionary? = properties.isEmpty ? nil : (properties as CFDictionary)
        CGImageDestinationAddImage(destination, image, cfProperties)
        guard CGImageDestinationFinalize(destination) else {
            throw VideoStoryboardError.renderFailed
        }
        return mutableData as Data
    }

    /// Writes a rendered contact sheet to `outputURL` as PNG, JPEG, or single-page PDF atomically without overwriting.
    public static func writeContactSheet(
        _ image: CGImage,
        to outputURL: URL,
        format: StoryboardOutputFormat,
        jpegQuality: Double = 0.90
    ) throws {
        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath: outputURL.path) {
            throw VideoStoryboardError.outputExists(outputURL.lastPathComponent)
        }

        let directory = outputURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let partialURL = directory.appending(
            path: ".\(outputURL.lastPathComponent).partial-\(UUID().uuidString)"
        )
        var committed = false
        defer {
            if !committed {
                try? FileManager.default.removeItem(at: partialURL)
            }
        }

        switch format {
        case .png, .jpeg:
            guard
                let destination = CGImageDestinationCreateWithURL(
                    partialURL as CFURL,
                    format.utType.identifier as CFString,
                    1,
                    nil
                )
            else {
                throw VideoStoryboardError.renderFailed
            }
            var properties: [String: Any] = [:]
            if format == .jpeg {
                properties[kCGImageDestinationLossyCompressionQuality as String] = min(max(jpegQuality, 0.5), 1.0)
            }
            let cfProperties: CFDictionary? = properties.isEmpty ? nil : (properties as CFDictionary)
            CGImageDestinationAddImage(destination, image, cfProperties)
            guard
                CGImageDestinationFinalize(destination),
                let verifySource = CGImageSourceCreateWithURL(partialURL as CFURL, nil),
                CGImageSourceGetCount(verifySource) > 0
            else {
                throw VideoStoryboardError.renderFailed
            }

        case .pdf:
            var mediaBox = CGRect(x: 0, y: 0, width: CGFloat(image.width), height: CGFloat(image.height))
            guard
                let consumer = CGDataConsumer(url: partialURL as CFURL),
                let pdfContext = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
            else {
                throw VideoStoryboardError.renderFailed
            }
            let boxData = Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size) as CFData
            pdfContext.beginPDFPage([kCGPDFContextMediaBox as String: boxData] as CFDictionary)
            pdfContext.draw(image, in: mediaBox)
            pdfContext.endPDFPage()
            pdfContext.closePDF()

            guard
                let verifyPDF = CGPDFDocument(partialURL as CFURL),
                verifyPDF.numberOfPages == 1
            else {
                throw VideoStoryboardError.renderFailed
            }
        }

        try Task.checkCancellation()
        do {
            try AtomicOutput.moveWithoutReplacing(partialURL, to: outputURL)
            committed = true
        } catch let posix as POSIXError where posix.code == .EEXIST {
            throw VideoStoryboardError.outputExists(outputURL.lastPathComponent)
        } catch {
            throw VideoStoryboardError.renderFailed
        }
    }

    /// Computes a collision-free suggested output URL in `directory` for a video storyboard export.
    public static func suggestedOutputURL(
        for videoURL: URL,
        in directory: URL,
        format: StoryboardOutputFormat
    ) -> URL {
        let stem = sanitizedStem(videoURL.deletingPathExtension().lastPathComponent)
        let ext = format.fileExtension
        for attempt in 1...10_000 {
            let fileName =
                attempt == 1
                ? "\(stem)_storyboard.\(ext)"
                : "\(stem)_storyboard-\(attempt).\(ext)"
            let candidate = directory.appending(path: fileName)
            if !FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return directory.appending(path: "\(stem)_storyboard-\(UUID().uuidString).\(ext)")
    }

    /// Inspects video metadata and extracts `count` evenly spaced frames off the main actor.
    @concurrent
    public static func extractFrames(
        from videoURL: URL,
        count: Int,
        maxTileWidth: Int = 320,
        exactTiming: Bool = false,
        onProgress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> (info: StoryboardVideoInfo, frames: [StoryboardFrameSample]) {
        try Task.checkCancellation()
        let accessed = videoURL.startAccessingSecurityScopedResource()
        defer { if accessed { videoURL.stopAccessingSecurityScopedResource() } }

        let (asset, info) = try await loadAssetAndInfo(from: videoURL)
        try Task.checkCancellation()

        let timestamps = sampleTimestamps(durationSeconds: info.durationSeconds, count: max(1, count))
        guard !timestamps.isEmpty else {
            throw VideoStoryboardError.renderFailed
        }

        let aspect = resolvedAspectRatio(info: info, firstFrame: nil)
        let clampedTileWidth = max(160, min(960, maxTileWidth))
        let estimatedTileHeight = max(60, Int((CGFloat(clampedTileWidth) / aspect).rounded()))
        let maxSide = CGFloat(max(clampedTileWidth, estimatedTileHeight))

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxSide, height: maxSide)
        if exactTiming || info.durationSeconds < 10 {
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
        } else {
            let tolerance = CMTime(
                seconds: min(0.25, info.durationSeconds / Double(timestamps.count * 4)),
                preferredTimescale: 600
            )
            generator.requestedTimeToleranceBefore = tolerance
            generator.requestedTimeToleranceAfter = tolerance
        }

        var samples: [StoryboardFrameSample] = []
        samples.reserveCapacity(timestamps.count)

        for (index, seconds) in timestamps.enumerated() {
            try Task.checkCancellation()
            let time = CMTime(seconds: seconds, preferredTimescale: 600)
            let cgImage: CGImage
            do {
                cgImage = try await generator.image(at: time).image
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw VideoStoryboardError.renderFailed
            }
            samples.append(StoryboardFrameSample(timestampSeconds: seconds, image: cgImage))
            onProgress(Double(index + 1) / Double(timestamps.count))
        }

        return (info, samples)
    }

    /// Generates and writes a full-resolution video contact sheet off `@MainActor`, atomically without overwriting.
    @concurrent
    public static func generate(
        from videoURL: URL,
        outputURL: URL,
        options: StoryboardOptions,
        onProgress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> StoryboardRenderResult {
        try Task.checkCancellation()

        let outputDirectory = outputURL.deletingLastPathComponent()
        let accessedOutput = outputDirectory.startAccessingSecurityScopedResource()
        defer { if accessedOutput { outputDirectory.stopAccessingSecurityScopedResource() } }

        if FileManager.default.fileExists(atPath: outputURL.path) {
            throw VideoStoryboardError.outputExists(outputURL.lastPathComponent)
        }

        let (info, samples) = try await extractFrames(
            from: videoURL,
            count: options.frameCount,
            maxTileWidth: options.tileWidth,
            exactTiming: true
        ) { extractFraction in
            onProgress(extractFraction * 0.85)
        }

        try Task.checkCancellation()
        let sheetImage = try renderContactSheet(frames: samples, info: info, options: options)
        onProgress(0.92)

        try Task.checkCancellation()
        try writeContactSheet(sheetImage, to: outputURL, format: options.format)
        onProgress(1.0)

        return StoryboardRenderResult(
            outputURL: outputURL,
            canvasWidth: sheetImage.width,
            canvasHeight: sheetImage.height,
            frameCount: samples.count,
            info: info
        )
    }

    // MARK: - Video Inspection

    private static func loadAssetAndInfo(from videoURL: URL) async throws -> (AVURLAsset, StoryboardVideoInfo) {
        guard FileManager.default.isReadableFile(atPath: videoURL.path) else {
            throw VideoStoryboardError.unreadableVideo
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
            throw VideoStoryboardError.unreadableVideo
        }

        guard let videoTrack = videoTracks.first else {
            throw VideoStoryboardError.noVideoTrack
        }

        let durationSeconds = durationTime.seconds
        guard durationSeconds.isFinite, durationSeconds > 0 else {
            throw VideoStoryboardError.unreadableVideo
        }

        let loadedTrackData: (CGSize, CGAffineTransform, Float, [CMFormatDescription])
        do {
            loadedTrackData = try await videoTrack.load(
                .naturalSize,
                .preferredTransform,
                .nominalFrameRate,
                .formatDescriptions
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw VideoStoryboardError.unreadableVideo
        }
        let (naturalSize, preferredTransform, nominalFrameRate, formatDescriptions) = loadedTrackData

        let transformed = naturalSize.applying(preferredTransform)
        let pixelWidth = max(1, Int(abs(transformed.width).rounded()))
        let pixelHeight = max(1, Int(abs(transformed.height).rounded()))
        let frameRate: Double? = nominalFrameRate > 0 ? Double(nominalFrameRate) : nil
        let firstDescription = formatDescriptions.first
        let codecName = readableCodecName(from: firstDescription)
        let isHDR = detectHDR(from: firstDescription)
        let byteSize = (try? videoURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0

        let info = StoryboardVideoInfo(
            fileName: videoURL.lastPathComponent,
            durationSeconds: durationSeconds,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            frameRate: frameRate,
            codecName: codecName,
            isHDR: isHDR,
            byteSize: byteSize
        )
        return (asset, info)
    }

    private static func readableCodecName(from description: CMFormatDescription?) -> String {
        guard let description else { return "Video" }
        let code = CMFormatDescriptionGetMediaSubType(description)
        let fourCC = fourCCString(code)
        switch fourCC {
        case "hvc1", "hev1":
            return "HEVC"
        case "avc1", "avc3":
            return "H.264"
        case "apch", "apcn", "apcs", "apco", "ap4h", "ap4x", "aprn", "aprh":
            return "ProRes"
        case "av01":
            return "AV1"
        case "vp09":
            return "VP9"
        case "mp4v":
            return "MPEG-4"
        default:
            let trimmed = fourCC.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Video" : trimmed.uppercased()
        }
    }

    private static func fourCCString(_ code: UInt32) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> UInt32($0)) & 0xFF) }
        return String(bytes: bytes, encoding: .macOSRoman) ?? String(format: "0x%08x", code)
    }

    private static func detectHDR(from description: CMFormatDescription?) -> Bool {
        guard let description else { return false }
        if let transfer = CMFormatDescriptionGetExtension(
            description,
            extensionKey: kCMFormatDescriptionExtension_TransferFunction
        ) as? String,
            hdrTransferFunctions.contains(transfer)
        {
            return true
        }
        if let atoms = CMFormatDescriptionGetExtension(
            description,
            extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms
        ) as? [String: Any] {
            if atoms["dvcC"] != nil || atoms["dvvC"] != nil || atoms["dvwC"] != nil {
                return true
            }
        }
        return false
    }

    // MARK: - Layout & Drawing

    private static func resolvedAspectRatio(info: StoryboardVideoInfo, firstFrame: CGImage?) -> CGFloat {
        let rawAspect: CGFloat
        if info.pixelWidth > 0, info.pixelHeight > 0 {
            rawAspect = CGFloat(info.pixelWidth) / CGFloat(info.pixelHeight)
        } else if let firstFrame, firstFrame.width > 0, firstFrame.height > 0 {
            rawAspect = CGFloat(firstFrame.width) / CGFloat(firstFrame.height)
        } else {
            rawAspect = 16.0 / 9.0
        }
        return min(max(rawAspect, 0.25), 4.0)
    }

    private static func computeLayout(
        info: StoryboardVideoInfo,
        firstFrame: CGImage?,
        options: StoryboardOptions
    ) -> LayoutMetrics {
        let columns = options.columns
        let rows = options.rows
        let tileWidth = options.tileWidth
        let spacing = options.spacing
        let aspect = resolvedAspectRatio(info: info, firstFrame: firstFrame)
        let tileHeight = max(60, Int((CGFloat(tileWidth) / aspect).rounded()))
        let outerPadding = max(16, spacing * 2)
        let headerHeight = options.showHeader ? max(64, Int((CGFloat(tileWidth) * 0.16).rounded())) : 0
        let headerTotalHeight = options.showHeader ? (headerHeight + spacing) : 0
        let gridWidth = columns * tileWidth + max(0, columns - 1) * spacing
        let gridHeight = rows * tileHeight + max(0, rows - 1) * spacing
        let canvasWidth = outerPadding * 2 + gridWidth
        let canvasHeight = outerPadding * 2 + headerTotalHeight + gridHeight

        return LayoutMetrics(
            columns: columns,
            rows: rows,
            tileWidth: tileWidth,
            tileHeight: tileHeight,
            spacing: spacing,
            outerPadding: outerPadding,
            headerHeight: headerHeight,
            headerTotalHeight: headerTotalHeight,
            gridWidth: gridWidth,
            gridHeight: gridHeight,
            canvasWidth: canvasWidth,
            canvasHeight: canvasHeight
        )
    }

    private static func drawHeader(
        in context: CGContext,
        rect: CGRect,
        info: StoryboardVideoInfo,
        palette: Palette
    ) {
        let radius = min(10, rect.width / 2, rect.height / 2)
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        context.saveGState()
        context.addPath(path)
        context.setFillColor(palette.headerBackground)
        context.fillPath()
        context.addPath(path)
        context.setStrokeColor(palette.headerBorder)
        context.setLineWidth(1)
        context.strokePath()
        context.restoreGState()

        let insetX = max(14, min(28, rect.height * 0.28))
        let titleFontSize = max(14, min(24, rect.height * 0.26))
        let subtitleFontSize = max(11, min(16, rect.height * 0.18))
        let titleFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, titleFontSize, nil)
        let subtitleFont = CTFontCreateWithName("HelveticaNeue" as CFString, subtitleFontSize, nil)

        var reservedRightWidth: CGFloat = 0
        if info.isHDR && rect.width >= 260 {
            let badgeFont = CTFontCreateWithName(
                "HelveticaNeue-Bold" as CFString,
                max(10, subtitleFontSize * 0.85),
                nil
            )
            let badgeLine = makeCTLine(text: "HDR", font: badgeFont, color: palette.hdrText)
            var bAscent: CGFloat = 0
            var bDescent: CGFloat = 0
            let bWidth = CGFloat(CTLineGetTypographicBounds(badgeLine, &bAscent, &bDescent, nil))
            let bPadX: CGFloat = 10
            let bPadY: CGFloat = 4
            let badgeW = ceil(bWidth + bPadX * 2)
            let badgeH = ceil(bAscent + bDescent + bPadY * 2)
            let badgeRect = CGRect(
                x: rect.maxX - insetX - badgeW,
                y: rect.midY - badgeH / 2,
                width: badgeW,
                height: badgeH
            )
            let badgeRadius = min(badgeH / 2, badgeRect.width / 2, badgeRect.height / 2)
            let badgePath = CGPath(
                roundedRect: badgeRect,
                cornerWidth: badgeRadius,
                cornerHeight: badgeRadius,
                transform: nil
            )
            context.saveGState()
            context.addPath(badgePath)
            context.setFillColor(palette.hdrFill)
            context.fillPath()
            context.addPath(badgePath)
            context.setStrokeColor(palette.hdrBorder)
            context.setLineWidth(1)
            context.strokePath()
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: badgeRect.minX + bPadX, y: badgeRect.minY + bPadY + bDescent)
            CTLineDraw(badgeLine, context)
            context.restoreGState()
            reservedRightWidth = badgeW + 12
        }

        let maxTextWidth = max(40, rect.width - insetX * 2 - reservedRightWidth)
        let titleLine = makeTruncatedCTLine(
            text: info.fileName.isEmpty ? "Untitled Video" : info.fileName,
            font: titleFont,
            color: palette.primaryText,
            maxWidth: maxTextWidth,
            truncationType: .middle
        )
        let subtitleText = metadataSummary(for: info)
        let subtitleLine = makeTruncatedCTLine(
            text: subtitleText,
            font: subtitleFont,
            color: palette.secondaryText,
            maxWidth: maxTextWidth,
            truncationType: .end
        )

        var titleAscent: CGFloat = 0
        var titleDescent: CGFloat = 0
        _ = CTLineGetTypographicBounds(titleLine, &titleAscent, &titleDescent, nil)

        var subAscent: CGFloat = 0
        var subDescent: CGFloat = 0
        _ = CTLineGetTypographicBounds(subtitleLine, &subAscent, &subDescent, nil)

        let lineGap = max(4, rect.height * 0.08)
        let blockHeight = (titleAscent + titleDescent) + lineGap + (subAscent + subDescent)
        let blockBottom = rect.midY - blockHeight / 2
        let subtitleBaseline = blockBottom + subDescent
        let titleBaseline = blockBottom + (subAscent + subDescent) + lineGap + titleDescent

        context.saveGState()
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: rect.minX + insetX, y: titleBaseline)
        CTLineDraw(titleLine, context)
        context.textPosition = CGPoint(x: rect.minX + insetX, y: subtitleBaseline)
        CTLineDraw(subtitleLine, context)
        context.restoreGState()
    }

    private static func drawTile(
        _ sample: StoryboardFrameSample,
        in context: CGContext,
        tileRect: CGRect,
        cornerRadius: CGFloat,
        showTimestamp: Bool,
        palette: Palette
    ) {
        let radius = min(cornerRadius, tileRect.width / 2, tileRect.height / 2)
        let tilePath = CGPath(roundedRect: tileRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

        context.saveGState()
        context.addPath(tilePath)
        context.clip()

        context.setFillColor(palette.tileBackdrop)
        context.fill(tileRect)

        let imageWidth = CGFloat(max(1, sample.image.width))
        let imageHeight = CGFloat(max(1, sample.image.height))
        let scale = min(tileRect.width / imageWidth, tileRect.height / imageHeight)
        let drawWidth = imageWidth * scale
        let drawHeight = imageHeight * scale
        let drawRect = CGRect(
            x: tileRect.midX - drawWidth / 2,
            y: tileRect.midY - drawHeight / 2,
            width: drawWidth,
            height: drawHeight
        )
        context.draw(sample.image, in: drawRect)

        if showTimestamp {
            drawTimestampPill(
                timestamp: formatTimestamp(sample.timestampSeconds),
                in: context,
                tileRect: tileRect,
                palette: palette
            )
        }
        context.restoreGState()

        context.saveGState()
        context.addPath(tilePath)
        context.setStrokeColor(palette.tileBorder)
        context.setLineWidth(1)
        context.strokePath()
        context.restoreGState()
    }

    private static func drawTimestampPill(
        timestamp: String,
        in context: CGContext,
        tileRect: CGRect,
        palette: Palette
    ) {
        let fontSize = max(10, min(16, tileRect.width * 0.032))
        let font = CTFontCreateWithName("Menlo-Bold" as CFString, fontSize, nil)
        let line = makeCTLine(text: timestamp, font: font, color: palette.pillText)

        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let textWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))

        let padX = max(6, fontSize * 0.55)
        let padY = max(3, fontSize * 0.28)
        let margin = max(6, min(14, tileRect.width * 0.025))
        let pillWidth = ceil(textWidth + padX * 2)
        let pillHeight = ceil(ascent + descent + padY * 2)
        guard pillWidth + margin * 2 <= tileRect.width, pillHeight + margin * 2 <= tileRect.height else {
            return
        }

        let pillRect = CGRect(
            x: tileRect.maxX - margin - pillWidth,
            y: tileRect.minY + margin,
            width: pillWidth,
            height: pillHeight
        )
        let pillRadius = min(pillHeight / 2, pillRect.width / 2, pillRect.height / 2)
        let pillPath = CGPath(
            roundedRect: pillRect,
            cornerWidth: pillRadius,
            cornerHeight: pillRadius,
            transform: nil
        )

        context.saveGState()
        context.addPath(pillPath)
        context.setFillColor(palette.pillBackground)
        context.fillPath()
        context.addPath(pillPath)
        context.setStrokeColor(palette.pillBorder)
        context.setLineWidth(1)
        context.strokePath()
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: pillRect.minX + padX, y: pillRect.minY + padY + descent)
        CTLineDraw(line, context)
        context.restoreGState()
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
        maxWidth: CGFloat,
        truncationType: CTLineTruncationType
    ) -> CTLine {
        let line = makeCTLine(text: text, font: font, color: color)
        let lineWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        guard lineWidth > maxWidth else { return line }
        let ellipsis = makeCTLine(text: "…", font: font, color: color)
        return CTLineCreateTruncatedLine(line, Double(maxWidth), truncationType, ellipsis) ?? line
    }

    private static func metadataSummary(for info: StoryboardVideoInfo) -> String {
        var parts: [String] = [
            formatTimestamp(info.durationSeconds),
            "\(info.pixelWidth) × \(info.pixelHeight)",
        ]
        if let fps = info.frameRate, fps.isFinite, fps > 0 {
            let formattedFPS =
                abs(fps - fps.rounded()) < 0.05
                ? "\(Int(fps.rounded())) fps"
                : String(format: "%.2f fps", fps)
            parts.append(formattedFPS)
        }
        let codec = info.codecName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !codec.isEmpty {
            parts.append(codec)
        }
        if info.byteSize > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: info.byteSize, countStyle: .file))
        }
        return parts.joined(separator: "  •  ")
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
