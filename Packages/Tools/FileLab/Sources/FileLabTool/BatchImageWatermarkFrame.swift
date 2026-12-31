import AppCore
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import MediaEngine
import UniformTypeIdentifiers
import os

public struct PhotoEXIFStampInfo: Equatable, Hashable, Sendable {
    public var cameraModel: String?
    public var lensModel: String?
    public var focalLengthMM: String?
    public var aperture: String?
    public var shutterSpeed: String?
    public var iso: String?
    public var captureDateText: String?

    public init(
        cameraModel: String? = nil,
        lensModel: String? = nil,
        focalLengthMM: String? = nil,
        aperture: String? = nil,
        shutterSpeed: String? = nil,
        iso: String? = nil,
        captureDateText: String? = nil
    ) {
        self.cameraModel = cameraModel
        self.lensModel = lensModel
        self.focalLengthMM = focalLengthMM
        self.aperture = aperture
        self.shutterSpeed = shutterSpeed
        self.iso = iso
        self.captureDateText = captureDateText
    }

    public var primaryLine: String {
        let model = Self.trimmedNonEmpty(cameraModel)
        let lens = Self.trimmedNonEmpty(lensModel)
        let focal = Self.formattedFocalLength(focalLengthMM)

        if let model {
            if let focal, !model.localizedCaseInsensitiveContains(focal) {
                return "\(model) · \(focal)"
            }
            return model
        }
        if let lens {
            if let focal, !lens.localizedCaseInsensitiveContains(focal) {
                return "\(lens) · \(focal)"
            }
            return lens
        }
        return focal ?? ""
    }

    public var technicalLine: String {
        var parts: [String] = []
        if let apertureText = Self.formattedAperture(aperture) {
            parts.append(apertureText)
        }
        if let shutterText = Self.formattedShutterSpeed(shutterSpeed) {
            parts.append(shutterText)
        }
        if let isoText = Self.formattedISO(iso) {
            parts.append(isoText)
        }
        return parts.joined(separator: " · ")
    }

    public var hasMetadata: Bool {
        !primaryLine.isEmpty
            || !technicalLine.isEmpty
            || Self.trimmedNonEmpty(captureDateText) != nil
    }

    /// Reads camera EXIF and TIFF properties directly from image headers without decoding full pixel buffers.
    public static func read(from url: URL) -> PhotoEXIFStampInfo {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        guard
            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        else {
            return PhotoEXIFStampInfo()
        }

        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]

        let cameraModel =
            trimmedNonEmpty(tiff[kCGImagePropertyTIFFModel as String] as? String)
            ?? trimmedNonEmpty(tiff[kCGImagePropertyTIFFMake as String] as? String)
        let lensModel = trimmedNonEmpty(exif[kCGImagePropertyExifLensModel as String] as? String)

        let focalLengthMM: String?
        if let focal35 = numericDouble(exif[kCGImagePropertyExifFocalLenIn35mmFilm as String]), focal35 > 0 {
            focalLengthMM = formatFocalNumber(focal35)
        } else if let focalActual = numericDouble(exif[kCGImagePropertyExifFocalLength as String]), focalActual > 0 {
            focalLengthMM = formatFocalNumber(focalActual)
        } else {
            focalLengthMM = nil
        }

        let aperture: String?
        if let fNumber = numericDouble(exif[kCGImagePropertyExifFNumber as String]), fNumber > 0 {
            aperture = formatApertureNumber(fNumber)
        } else if let apexAperture = numericDouble(exif[kCGImagePropertyExifApertureValue as String]) {
            let derivedFNumber = pow(2.0, apexAperture / 2.0)
            aperture = derivedFNumber.isFinite && derivedFNumber > 0 ? formatApertureNumber(derivedFNumber) : nil
        } else {
            aperture = nil
        }

        let shutterSpeed: String?
        if let exposure = numericDouble(exif[kCGImagePropertyExifExposureTime as String]), exposure > 0 {
            shutterSpeed = formatExposureSeconds(exposure)
        } else {
            shutterSpeed = nil
        }

        let iso = extractISO(from: exif[kCGImagePropertyExifISOSpeedRatings as String])

        let rawDate =
            trimmedNonEmpty(exif[kCGImagePropertyExifDateTimeOriginal as String] as? String)
            ?? trimmedNonEmpty(exif[kCGImagePropertyExifDateTimeDigitized as String] as? String)
            ?? trimmedNonEmpty(tiff[kCGImagePropertyTIFFDateTime as String] as? String)
        let captureDateText = rawDate.map(normalizeEXIFDate)

        return PhotoEXIFStampInfo(
            cameraModel: cameraModel,
            lensModel: lensModel,
            focalLengthMM: focalLengthMM,
            aperture: aperture,
            shutterSpeed: shutterSpeed,
            iso: iso,
            captureDateText: captureDateText
        )
    }

    private static func trimmedNonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func formattedFocalLength(_ raw: String?) -> String? {
        guard let value = trimmedNonEmpty(raw) else { return nil }
        if value.lowercased().hasSuffix("mm") {
            return value
        }
        return "\(value)mm"
    }

    private static func formattedAperture(_ raw: String?) -> String? {
        guard let value = trimmedNonEmpty(raw) else { return nil }
        let lower = value.lowercased()
        if lower.hasPrefix("f/") || lower.hasPrefix("ƒ/") {
            return value
        }
        return "f/\(value)"
    }

    private static func formattedShutterSpeed(_ raw: String?) -> String? {
        guard let value = trimmedNonEmpty(raw) else { return nil }
        let lower = value.lowercased()
        if lower.hasSuffix("s") || value.hasSuffix("\"") {
            return value
        }
        return "\(value)s"
    }

    private static func formattedISO(_ raw: String?) -> String? {
        guard let value = trimmedNonEmpty(raw) else { return nil }
        if value.uppercased().hasPrefix("ISO") {
            return value
        }
        return "ISO \(value)"
    }

    private static func numericDouble(_ raw: Any?) -> Double? {
        if let number = raw as? NSNumber {
            let value = number.doubleValue
            return value.isFinite ? value : nil
        }
        if let value = raw as? Double, value.isFinite {
            return value
        }
        if let value = raw as? Int {
            return Double(value)
        }
        return nil
    }

    private static func formatFocalNumber(_ mm: Double) -> String {
        if abs(mm - mm.rounded()) < 0.05 {
            return "\(Int(mm.rounded()))mm"
        }
        return String(format: "%.1fmm", mm)
    }

    private static func formatApertureNumber(_ fNumber: Double) -> String {
        if abs(fNumber - fNumber.rounded()) < 0.05 {
            return "f/\(Int(fNumber.rounded()))"
        }
        return String(format: "f/%.1f", fNumber)
    }

    private static func formatExposureSeconds(_ seconds: Double) -> String {
        if seconds >= 1.0 {
            if abs(seconds - seconds.rounded()) < 0.05 {
                return "\(Int(seconds.rounded()))s"
            }
            return String(format: "%.1fs", seconds)
        }
        let denominator = max(1, Int((1.0 / seconds).rounded()))
        return "1/\(denominator)s"
    }

    private static func extractISO(from raw: Any?) -> String? {
        if let ratings = raw as? [NSNumber], let first = ratings.first, first.intValue > 0 {
            return "ISO \(first.intValue)"
        }
        if let ratings = raw as? [Int], let first = ratings.first, first > 0 {
            return "ISO \(first)"
        }
        if let single = raw as? NSNumber, single.intValue > 0 {
            return "ISO \(single.intValue)"
        }
        return nil
    }

    private static func normalizeEXIFDate(_ raw: String) -> String {
        let prefix = String(raw.prefix(10))
        let chars = Array(prefix)
        if chars.count == 10, chars[4] == ":", chars[7] == ":" {
            return "\(String(chars[0...3]))-\(String(chars[5...6]))-\(String(chars[8...9]))"
        }
        return raw
    }
}

public enum ImageFrameStyle: String, CaseIterable, Identifiable, Sendable {
    case none = "none"
    case galleryWhite = "gallery-white"
    case galleryDark = "gallery-dark"
    case polaroid = "polaroid"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: "No Frame (Watermark Only)"
        case .galleryWhite: "Gallery White EXIF Border"
        case .galleryDark: "Gallery Obsidian EXIF Border"
        case .polaroid: "Polaroid Bottom Chin"
        }
    }

    public var shortTitle: String {
        switch self {
        case .none: "None"
        case .galleryWhite: "Gallery White"
        case .galleryDark: "Gallery Obsidian"
        case .polaroid: "Polaroid"
        }
    }

    public var systemImage: String {
        switch self {
        case .none: "rectangle.dashed"
        case .galleryWhite: "photo.artframe"
        case .galleryDark: "rectangle.inset.filled"
        case .polaroid: "rectangle.bottomthird.inset.filled"
        }
    }

    public var addsBorder: Bool {
        self != .none
    }
}

public enum ImageWatermarkPlacement: String, CaseIterable, Identifiable, Sendable {
    case none = "none"
    case bottomRight = "bottom-right"
    case bottomLeft = "bottom-left"
    case topRight = "top-right"
    case topLeft = "top-left"
    case center = "center"
    case tiledDiagonal = "tiled-diagonal"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: "None"
        case .bottomRight: "Bottom Right"
        case .bottomLeft: "Bottom Left"
        case .topRight: "Top Right"
        case .topLeft: "Top Left"
        case .center: "Center"
        case .tiledDiagonal: "Tiled Diagonal"
        }
    }

    public var systemImage: String {
        switch self {
        case .none: "nosign"
        case .bottomRight: "arrow.down.right"
        case .bottomLeft: "arrow.down.left"
        case .topRight: "arrow.up.right"
        case .topLeft: "arrow.up.left"
        case .center: "viewfinder"
        case .tiledDiagonal: "rectangle.grid.2x2"
        }
    }
}

public enum WatermarkOutputFormat: String, CaseIterable, Identifiable, Sendable {
    case jpeg = "jpeg"
    case png = "png"
    case heic = "heic"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .jpeg: "JPEG"
        case .png: "PNG"
        case .heic: "HEIC"
        }
    }

    public var fileExtension: String {
        switch self {
        case .jpeg: "jpg"
        case .png: "png"
        case .heic: "heic"
        }
    }

    public var utType: UTType {
        switch self {
        case .jpeg: .jpeg
        case .png: .png
        case .heic: .heic
        }
    }

    public var isLossy: Bool {
        switch self {
        case .jpeg, .heic: true
        case .png: false
        }
    }
}

public struct BatchWatermarkFrameOptions: Equatable, Hashable, Sendable {
    public var frameStyle: ImageFrameStyle
    public var showCameraEXIF: Bool
    public var customCaption: String
    public var watermarkPlacement: ImageWatermarkPlacement
    public var watermarkText: String
    public var watermarkOpacity: Double
    public var borderThicknessRatio: Double
    public var outputFormat: WatermarkOutputFormat
    public var quality: Double
    public var stripGPSMetadata: Bool

    public init(
        frameStyle: ImageFrameStyle = .galleryWhite,
        showCameraEXIF: Bool = true,
        customCaption: String = "",
        watermarkPlacement: ImageWatermarkPlacement = .bottomRight,
        watermarkText: String = "",
        watermarkOpacity: Double = 0.55,
        borderThicknessRatio: Double = 0.05,
        outputFormat: WatermarkOutputFormat = .jpeg,
        quality: Double = 0.92,
        stripGPSMetadata: Bool = true
    ) {
        self.frameStyle = frameStyle
        self.showCameraEXIF = showCameraEXIF
        self.customCaption = customCaption
        self.watermarkPlacement = watermarkPlacement
        self.watermarkText = watermarkText
        self.watermarkOpacity = min(max(watermarkOpacity.isFinite ? watermarkOpacity : 0.55, 0.1), 1.0)
        self.borderThicknessRatio = min(max(borderThicknessRatio.isFinite ? borderThicknessRatio : 0.05, 0.02), 0.14)
        self.outputFormat = outputFormat
        self.quality = min(max(quality.isFinite ? quality : 0.92, 0.5), 1.0)
        self.stripGPSMetadata = stripGPSMetadata
    }
}

public struct WatermarkBatchProgress: Equatable, Sendable {
    public let completed: Int
    public let total: Int
    public let currentFileName: String
    public let fraction: Double

    public init(completed: Int, total: Int, currentFileName: String, fraction: Double) {
        self.completed = completed
        self.total = total
        self.currentFileName = currentFileName
        self.fraction = min(max(fraction.isFinite ? fraction : 0, 0), 1)
    }
}

public struct WatermarkBatchResult: Equatable, Sendable {
    public let outputURLs: [URL]
    public let totalBytes: Int64

    public init(outputURLs: [URL], totalBytes: Int64) {
        self.outputURLs = outputURLs
        self.totalBytes = totalBytes
    }
}

public enum BatchImageWatermarkError: LocalizedError, Equatable, Sendable {
    case noImages
    case unreadableImage(String)
    case renderFailed
    case outputCollisionLimitReached(String)

    public var errorDescription: String? {
        switch self {
        case .noImages:
            "Add at least one photo before exporting."
        case .unreadableImage(let name):
            "Could not open image \"\(name)\"."
        case .renderFailed:
            "Could not render or save the framed photo."
        case .outputCollisionLimitReached(let name):
            "Could not find a free filename for \"\(name)\" without overwriting existing files."
        }
    }
}

public enum BatchImageWatermarkEngine: Sendable {
    public static let maxBatchCount = 50
    private static let maxCollisionAttempts = 10_000

    private struct FrameInsets {
        let top: Int
        let left: Int
        let right: Int
        let bottom: Int
    }

    private struct FramePalette {
        let background: (CGFloat, CGFloat, CGFloat, CGFloat)
        let innerStroke: (CGFloat, CGFloat, CGFloat, CGFloat)
        let primaryText: (CGFloat, CGFloat, CGFloat, CGFloat)
        let secondaryText: (CGFloat, CGFloat, CGFloat, CGFloat)
    }

    /// Renders an optional EXIF gallery or Polaroid frame and corner or tiled diagonal watermark onto `image`.
    public static func render(
        _ image: CGImage,
        exif: PhotoEXIFStampInfo,
        options: BatchWatermarkFrameOptions
    ) throws -> CGImage {
        let imgW = image.width
        let imgH = image.height
        guard imgW > 0, imgH > 0 else {
            throw BatchImageWatermarkError.renderFailed
        }

        let borderRatio = CGFloat(
            min(max(options.borderThicknessRatio.isFinite ? options.borderThicknessRatio : 0.05, 0.02), 0.14)
        )
        let insets = frameInsets(for: options.frameStyle, width: imgW, height: imgH, ratio: borderRatio)
        let canvasW = imgW + insets.left + insets.right
        let canvasH = imgH + insets.top + insets.bottom

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let preserveAlpha = options.frameStyle == .none && options.outputFormat != .jpeg
        let bitmapInfo =
            preserveAlpha
            ? CGImageAlphaInfo.premultipliedLast.rawValue
            : CGImageAlphaInfo.noneSkipLast.rawValue

        guard
            let context = CGContext(
                data: nil,
                width: canvasW,
                height: canvasH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
        else {
            throw BatchImageWatermarkError.renderFailed
        }

        let fullRect = CGRect(x: 0, y: 0, width: canvasW, height: canvasH)
        let imageRect = CGRect(
            x: CGFloat(insets.left),
            y: CGFloat(insets.bottom),
            width: CGFloat(imgW),
            height: CGFloat(imgH)
        )

        if let palette = framePalette(for: options.frameStyle) {
            if let fill = makeColor(palette.background, in: colorSpace) {
                context.setFillColor(fill)
                context.fill(fullRect)
            }
        } else if !preserveAlpha, let white = makeColor((1, 1, 1, 1), in: colorSpace) {
            context.setFillColor(white)
            context.fill(fullRect)
        }

        context.interpolationQuality = .high
        context.draw(image, in: imageRect)

        if let palette = framePalette(for: options.frameStyle) {
            if let stroke = makeColor(palette.innerStroke, in: colorSpace) {
                context.saveGState()
                context.setStrokeColor(stroke)
                context.setLineWidth(max(1, min(CGFloat(min(imgW, imgH)) * 0.002, 2)))
                context.stroke(imageRect.insetBy(dx: 0.5, dy: 0.5))
                context.restoreGState()
            }
            let chinRect = CGRect(
                x: CGFloat(insets.left),
                y: 0,
                width: CGFloat(imgW),
                height: CGFloat(insets.bottom)
            )
            drawFrameFooter(
                exif: exif,
                options: options,
                palette: palette,
                in: chinRect,
                context: context,
                colorSpace: colorSpace
            )
        }

        drawWatermark(
            options: options,
            in: imageRect,
            context: context,
            colorSpace: colorSpace
        )

        guard let output = context.makeImage() else {
            throw BatchImageWatermarkError.renderFailed
        }
        return output
    }

    /// Loads an image from disk with EXIF orientation applied via ImageIO thumbnail decoding.
    public static func loadOrientedImage(from url: URL, maxPixelSize: Int? = nil) throws -> CGImage {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let displayName = url.lastPathComponent
        guard
            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            CGImageSourceGetCount(source) > 0
        else {
            throw BatchImageWatermarkError.unreadableImage(displayName)
        }

        let pixelLimit: Int
        if let maxPixelSize, maxPixelSize > 0 {
            pixelLimit = maxPixelSize
        } else if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
            let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
            let height = properties[kCGImagePropertyPixelHeight as String] as? Int,
            max(width, height) > 0
        {
            pixelLimit = max(width, height)
        } else {
            pixelLimit = 16_384
        }

        let thumbnailOptions: [String: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways as String: true,
            kCGImageSourceCreateThumbnailWithTransform as String: true,
            kCGImageSourceShouldCacheImmediately as String: true,
            kCGImageSourceThumbnailMaxPixelSize as String: pixelLimit,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
            throw BatchImageWatermarkError.unreadableImage(displayName)
        }
        return cgImage
    }

    private struct PlannedWatermarkInput: Sendable {
        let url: URL
        let baseName: String
        let startingAttempt: Int
    }

    private struct SingleWatermarkOutput: Sendable {
        let url: URL
        let bytes: Int64
    }

    /// Processes a batch of photos in bounded parallel off the main actor via `StudioBatchExecutor`,
    /// preserving input order and writing collision-free atomic outputs into `directory`.
    @concurrent
    public static func processBatch(
        urls: [URL],
        options: BatchWatermarkFrameOptions,
        into directory: URL,
        policy: StudioBatchPolicy = .recommended(),
        onProgress: @escaping @Sendable (WatermarkBatchProgress) -> Void = { _ in }
    ) async throws -> WatermarkBatchResult {
        try Task.checkCancellation()
        let boundedURLs = Array(urls.prefix(maxBatchCount))
        guard !boundedURLs.isEmpty else {
            throw BatchImageWatermarkError.noImages
        }

        let accessedDir = directory.startAccessingSecurityScopedResource()
        defer { if accessedDir { directory.stopAccessingSecurityScopedResource() } }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let ext = options.outputFormat.fileExtension
        let plannedInputs = planInputs(urls: boundedURLs, ext: ext, directory: directory)
        let total = plannedInputs.count
        let firstFileName = boundedURLs[0].lastPathComponent
        let lastFileName = OSAllocatedUnfairLock(initialState: firstFileName)

        onProgress(
            WatermarkBatchProgress(
                completed: 0,
                total: total,
                currentFileName: firstFileName,
                fraction: 0
            )
        )

        let itemResults = try await StudioBatchExecutor.mapOrdered(
            plannedInputs,
            policy: policy,
            onProgress: { update in
                let fileName = lastFileName.withLock { $0 }
                onProgress(
                    WatermarkBatchProgress(
                        completed: update.completed,
                        total: update.total,
                        currentFileName: fileName,
                        fraction: update.fraction
                    )
                )
            }
        ) { _, item in
            let output = try autoreleasepool {
                try processSingleImage(item: item, options: options, into: directory)
            }
            lastFileName.withLock { $0 = item.url.lastPathComponent }
            return output
        }

        let outputURLs = itemResults.map(\.url)
        let totalBytes = itemResults.reduce(Int64(0)) { $0 + $1.bytes }
        return WatermarkBatchResult(outputURLs: outputURLs, totalBytes: totalBytes)
    }

    private static func planInputs(
        urls: [URL],
        ext: String,
        directory: URL
    ) -> [PlannedWatermarkInput] {
        let existing = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        var reserved = Set(existing.map { $0.lowercased() })
        var planned: [PlannedWatermarkInput] = []
        planned.reserveCapacity(urls.count)

        for url in urls {
            let stem = sanitizedStem(url.deletingPathExtension().lastPathComponent)
            let baseName = "\(stem)-framed"
            let startingAttempt = reserveAttempt(
                baseName: baseName,
                ext: ext,
                directory: directory,
                reservedLowercasedNames: &reserved
            )
            planned.append(
                PlannedWatermarkInput(url: url, baseName: baseName, startingAttempt: startingAttempt)
            )
        }
        return planned
    }

    private static func reserveAttempt(
        baseName: String,
        ext: String,
        directory: URL,
        reservedLowercasedNames: inout Set<String>
    ) -> Int {
        for attempt in 1...maxCollisionAttempts {
            let fileName = attempt == 1 ? "\(baseName).\(ext)" : "\(baseName)-\(attempt).\(ext)"
            let key = fileName.lowercased()
            if !reservedLowercasedNames.contains(key),
                !FileManager.default.fileExists(atPath: directory.appending(path: fileName).path)
            {
                reservedLowercasedNames.insert(key)
                return attempt
            }
        }
        return 1
    }

    // MARK: - Frame & Typography Helpers

    private static func frameInsets(
        for style: ImageFrameStyle,
        width: Int,
        height: Int,
        ratio: CGFloat
    ) -> FrameInsets {
        let minDim = CGFloat(min(width, height))
        switch style {
        case .none:
            return FrameInsets(top: 0, left: 0, right: 0, bottom: 0)
        case .galleryWhite, .galleryDark:
            let side = max(12, Int((minDim * ratio).rounded()))
            let bottom = max(32, Int((minDim * max(ratio * 2.4, 0.12)).rounded()))
            return FrameInsets(top: side, left: side, right: side, bottom: bottom)
        case .polaroid:
            let side = max(12, Int((minDim * ratio).rounded()))
            let bottom = max(48, Int((minDim * max(ratio * 3.6, 0.22)).rounded()))
            return FrameInsets(top: side, left: side, right: side, bottom: bottom)
        }
    }

    private static func framePalette(for style: ImageFrameStyle) -> FramePalette? {
        switch style {
        case .none:
            nil
        case .galleryWhite:
            FramePalette(
                background: (0.985, 0.985, 0.982, 1.0),
                innerStroke: (0.0, 0.0, 0.0, 0.08),
                primaryText: (0.11, 0.11, 0.13, 1.0),
                secondaryText: (0.42, 0.43, 0.47, 1.0)
            )
        case .galleryDark:
            FramePalette(
                background: (0.075, 0.078, 0.090, 1.0),
                innerStroke: (1.0, 1.0, 1.0, 0.12),
                primaryText: (0.95, 0.95, 0.97, 1.0),
                secondaryText: (0.62, 0.64, 0.69, 1.0)
            )
        case .polaroid:
            FramePalette(
                background: (0.975, 0.968, 0.948, 1.0),
                innerStroke: (0.0, 0.0, 0.0, 0.12),
                primaryText: (0.14, 0.13, 0.12, 1.0),
                secondaryText: (0.44, 0.42, 0.39, 1.0)
            )
        }
    }

    private static func makeColor(
        _ rgba: (CGFloat, CGFloat, CGFloat, CGFloat),
        in colorSpace: CGColorSpace
    ) -> CGColor? {
        CGColor(colorSpace: colorSpace, components: [rgba.0, rgba.1, rgba.2, rgba.3])
    }

    private static func drawFrameFooter(
        exif: PhotoEXIFStampInfo,
        options: BatchWatermarkFrameOptions,
        palette: FramePalette,
        in chinRect: CGRect,
        context: CGContext,
        colorSpace: CGColorSpace
    ) {
        let customCaption = options.customCaption.trimmingCharacters(in: .whitespacesAndNewlines)
        let primaryEXIF = options.showCameraEXIF ? exif.primaryLine : ""
        let technicalEXIF = options.showCameraEXIF ? exif.technicalLine : ""
        let dateText =
            options.showCameraEXIF
            ? (exif.captureDateText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
            : ""

        let headline: String
        let sublineParts: [String]
        if !customCaption.isEmpty {
            headline = customCaption
            sublineParts = [primaryEXIF, technicalEXIF, dateText].filter { !$0.isEmpty }
        } else {
            headline = primaryEXIF
            sublineParts = [technicalEXIF, dateText].filter { !$0.isEmpty }
        }
        let subline = sublineParts.joined(separator: " · ")

        guard !headline.isEmpty || !subline.isEmpty else { return }
        guard chinRect.width >= 24, chinRect.height >= 16 else { return }
        guard
            let primaryColor = makeColor(palette.primaryText, in: colorSpace),
            let secondaryColor = makeColor(palette.secondaryText, in: colorSpace)
        else {
            return
        }

        let maxTextWidth = max(16, chinRect.width - 16)
        let headlineSize = max(9, min(chinRect.height * 0.28, chinRect.width * 0.042))
        let sublineSize = max(8, min(chinRect.height * 0.19, chinRect.width * 0.028))

        let headlineLine =
            headline.isEmpty
            ? nil
            : makeTruncatedLine(
                headline,
                fontName: "Helvetica-Bold",
                fontSize: headlineSize,
                color: primaryColor,
                maxWidth: maxTextWidth
            )
        let sublineLine =
            subline.isEmpty
            ? nil
            : makeTruncatedLine(
                subline,
                fontName: "Helvetica",
                fontSize: sublineSize,
                color: secondaryColor,
                maxWidth: maxTextWidth
            )

        context.saveGState()
        context.textMatrix = .identity

        if let head = headlineLine, let sub = sublineLine {
            let gap = max(2, chinRect.height * 0.08)
            let totalHeight = head.height + gap + sub.height
            let blockBottom = chinRect.midY - totalHeight / 2

            context.textPosition = CGPoint(
                x: chinRect.midX - sub.width / 2,
                y: blockBottom + sub.descent
            )
            CTLineDraw(sub.line, context)

            context.textPosition = CGPoint(
                x: chinRect.midX - head.width / 2,
                y: blockBottom + sub.height + gap + head.descent
            )
            CTLineDraw(head.line, context)
        } else if let single = headlineLine ?? sublineLine {
            context.textPosition = CGPoint(
                x: chinRect.midX - single.width / 2,
                y: chinRect.midY - single.height / 2 + single.descent
            )
            CTLineDraw(single.line, context)
        }

        context.restoreGState()
    }

    private static func drawWatermark(
        options: BatchWatermarkFrameOptions,
        in imageRect: CGRect,
        context: CGContext,
        colorSpace: CGColorSpace
    ) {
        guard options.watermarkPlacement != .none else { return }
        let text = options.watermarkText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, imageRect.width >= 20, imageRect.height >= 20 else { return }

        let opacity = CGFloat(
            min(max(options.watermarkOpacity.isFinite ? options.watermarkOpacity : 0.55, 0.1), 1.0)
        )
        guard
            let fillColor = makeColor((1, 1, 1, opacity), in: colorSpace),
            let shadowColor = makeColor((0, 0, 0, opacity * 0.55), in: colorSpace)
        else {
            return
        }

        context.saveGState()
        context.clip(to: imageRect)
        context.textMatrix = .identity

        let minEdge = min(imageRect.width, imageRect.height)

        switch options.watermarkPlacement {
        case .none:
            break

        case .tiledDiagonal:
            let fontSize = max(12, min(minEdge * 0.055, 72))
            let maxTileWidth = max(40, imageRect.width * 0.72)
            let fillLine = makeTruncatedLine(
                text,
                fontName: "Helvetica-Bold",
                fontSize: fontSize,
                color: fillColor,
                maxWidth: maxTileWidth
            )
            let shadowLine = makeTruncatedLine(
                text,
                fontName: "Helvetica-Bold",
                fontSize: fontSize,
                color: shadowColor,
                maxWidth: maxTileWidth
            )

            let diag = hypot(imageRect.width, imageRect.height)
            let stepX = max(fillLine.width + fontSize * 2.2, diag * 0.28)
            let stepY = max(fillLine.height * 3.2, diag * 0.20)
            let rowCount = max(1, Int(ceil(diag / stepY)))
            let colCount = max(1, Int(ceil(diag / stepX)))
            let shadowShift = max(1, fontSize * 0.05)

            context.translateBy(x: imageRect.midX, y: imageRect.midY)
            context.rotate(by: -CGFloat.pi / 6)

            for row in (-rowCount)...rowCount {
                let stagger = (row % 2 == 0) ? 0 : stepX * 0.5
                let baseY = CGFloat(row) * stepY - fillLine.height / 2 + fillLine.descent
                for col in (-colCount)...colCount {
                    let baseX = CGFloat(col) * stepX + stagger - fillLine.width / 2
                    context.textPosition = CGPoint(x: baseX + shadowShift, y: baseY - shadowShift)
                    CTLineDraw(shadowLine.line, context)
                    context.textPosition = CGPoint(x: baseX, y: baseY)
                    CTLineDraw(fillLine.line, context)
                }
            }

        case .bottomRight, .bottomLeft, .topRight, .topLeft, .center:
            let fontSize = max(11, min(minEdge * 0.048, imageRect.width * 0.08))
            let maxTextWidth = max(24, imageRect.width * 0.84)
            let fillLine = makeTruncatedLine(
                text,
                fontName: "Helvetica-Bold",
                fontSize: fontSize,
                color: fillColor,
                maxWidth: maxTextWidth
            )
            let shadowLine = makeTruncatedLine(
                text,
                fontName: "Helvetica-Bold",
                fontSize: fontSize,
                color: shadowColor,
                maxWidth: maxTextWidth
            )

            let margin = max(10, minEdge * 0.032)
            let origin: CGPoint
            switch options.watermarkPlacement {
            case .bottomRight:
                origin = CGPoint(
                    x: imageRect.maxX - margin - fillLine.width,
                    y: imageRect.minY + margin + fillLine.descent
                )
            case .bottomLeft:
                origin = CGPoint(
                    x: imageRect.minX + margin,
                    y: imageRect.minY + margin + fillLine.descent
                )
            case .topRight:
                origin = CGPoint(
                    x: imageRect.maxX - margin - fillLine.width,
                    y: imageRect.maxY - margin - fillLine.ascent
                )
            case .topLeft:
                origin = CGPoint(
                    x: imageRect.minX + margin,
                    y: imageRect.maxY - margin - fillLine.ascent
                )
            case .center:
                origin = CGPoint(
                    x: imageRect.midX - fillLine.width / 2,
                    y: imageRect.midY - fillLine.height / 2 + fillLine.descent
                )
            case .none, .tiledDiagonal:
                origin = .zero
            }

            let shadowShift = max(1, fontSize * 0.06)
            context.textPosition = CGPoint(x: origin.x + shadowShift, y: origin.y - shadowShift)
            CTLineDraw(shadowLine.line, context)
            context.textPosition = origin
            CTLineDraw(fillLine.line, context)
        }

        context.restoreGState()
    }

    private struct MeasuredTextLine {
        let line: CTLine
        let width: CGFloat
        let ascent: CGFloat
        let descent: CGFloat
        var height: CGFloat { ascent + descent }
    }

    private static func makeTruncatedLine(
        _ text: String,
        fontName: String,
        fontSize: CGFloat,
        color: CGColor,
        maxWidth: CGFloat
    ) -> MeasuredTextLine {
        let font = CTFontCreateWithName(fontName as CFString, fontSize, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        let attributed = NSAttributedString(string: text, attributes: attributes)
        let rawLine = CTLineCreateWithAttributedString(attributed as CFAttributedString)
        let naturalWidth = CGFloat(CTLineGetTypographicBounds(rawLine, nil, nil, nil))

        let finalLine: CTLine
        if naturalWidth > maxWidth {
            let ellipsis = NSAttributedString(string: "…", attributes: attributes)
            let token = CTLineCreateWithAttributedString(ellipsis as CFAttributedString)
            finalLine = CTLineCreateTruncatedLine(rawLine, Double(maxWidth), .end, token) ?? rawLine
        } else {
            finalLine = rawLine
        }

        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(finalLine, &ascent, &descent, nil))
        return MeasuredTextLine(line: finalLine, width: width, ascent: ascent, descent: descent)
    }

    // MARK: - Single-Image Batch Pipeline

    private static func processSingleImage(
        item: PlannedWatermarkInput,
        options: BatchWatermarkFrameOptions,
        into directory: URL
    ) throws -> SingleWatermarkOutput {
        try Task.checkCancellation()

        let url = item.url
        let accessedInput = url.startAccessingSecurityScopedResource()
        defer { if accessedInput { url.stopAccessingSecurityScopedResource() } }

        let displayName = url.lastPathComponent
        let exif = PhotoEXIFStampInfo.read(from: url)
        let sourceImage = try loadOrientedImage(from: url)
        try Task.checkCancellation()

        let rendered = try render(sourceImage, exif: exif, options: options)
        try Task.checkCancellation()

        let ext = options.outputFormat.fileExtension
        let baseName = item.baseName
        let tempURL = directory.appending(path: ".\(baseName).partial-\(UUID().uuidString).\(ext)")
        var committed = false
        defer {
            if !committed {
                try? FileManager.default.removeItem(at: tempURL)
            }
        }

        try writeImage(rendered, sourceURL: url, to: tempURL, options: options)
        try Task.checkCancellation()

        let finalURL = try commitAtomically(
            tempURL: tempURL,
            directory: directory,
            baseName: baseName,
            ext: ext,
            startingAttempt: item.startingAttempt,
            displayName: displayName
        )
        committed = true

        let bytes = (try? finalURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        return SingleWatermarkOutput(url: finalURL, bytes: bytes)
    }

    private static func writeImage(
        _ image: CGImage,
        sourceURL: URL,
        to tempURL: URL,
        options: BatchWatermarkFrameOptions
    ) throws {
        guard
            let destination = CGImageDestinationCreateWithURL(
                tempURL as CFURL,
                options.outputFormat.utType.identifier as CFString,
                1,
                nil
            )
        else {
            throw BatchImageWatermarkError.renderFailed
        }

        var properties = outputMetadata(from: sourceURL, stripGPS: options.stripGPSMetadata)
        if options.outputFormat.isLossy {
            let quality = min(max(options.quality.isFinite ? options.quality : 0.92, 0.5), 1.0)
            properties[kCGImageDestinationLossyCompressionQuality as String] = quality
        }

        let cfProperties: CFDictionary? = properties.isEmpty ? nil : (properties as CFDictionary)
        CGImageDestinationAddImage(destination, image, cfProperties)
        guard CGImageDestinationFinalize(destination) else {
            throw BatchImageWatermarkError.renderFailed
        }

        guard
            let verifySource = CGImageSourceCreateWithURL(tempURL as CFURL, nil),
            CGImageSourceGetCount(verifySource) > 0
        else {
            throw BatchImageWatermarkError.renderFailed
        }
    }

    private static func outputMetadata(from sourceURL: URL, stripGPS: Bool) -> [String: Any] {
        guard
            let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
            let raw = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        else {
            return [:]
        }

        var metadata = raw
        metadata.removeValue(forKey: kCGImagePropertyOrientation as String)
        metadata.removeValue(forKey: kCGImagePropertyPixelWidth as String)
        metadata.removeValue(forKey: kCGImagePropertyPixelHeight as String)

        let tiffKey = kCGImagePropertyTIFFDictionary as String
        if var tiff = metadata[tiffKey] as? [String: Any] {
            tiff.removeValue(forKey: kCGImagePropertyTIFFOrientation as String)
            metadata[tiffKey] = tiff
        }

        if stripGPS {
            metadata.removeValue(forKey: kCGImagePropertyGPSDictionary as String)
        }
        return metadata
    }

    private static func commitAtomically(
        tempURL: URL,
        directory: URL,
        baseName: String,
        ext: String,
        startingAttempt: Int,
        displayName: String
    ) throws -> URL {
        let firstAttempt = max(1, startingAttempt)
        guard firstAttempt <= maxCollisionAttempts else {
            throw BatchImageWatermarkError.outputCollisionLimitReached(displayName)
        }
        for attempt in firstAttempt...maxCollisionAttempts {
            let fileName = attempt == 1 ? "\(baseName).\(ext)" : "\(baseName)-\(attempt).\(ext)"
            let candidate = directory.appending(path: fileName)
            do {
                try AtomicOutput.moveWithoutReplacing(tempURL, to: candidate)
                return candidate
            } catch let posix as POSIXError where posix.code == .EEXIST {
                continue
            } catch {
                throw BatchImageWatermarkError.renderFailed
            }
        }
        throw BatchImageWatermarkError.outputCollisionLimitReached(displayName)
    }

    private static func sanitizedStem(_ raw: String) -> String {
        let replaced =
            raw.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = String(replaced.drop(while: { $0 == "." }))
        return stripped.isEmpty ? "Photo" : stripped
    }
}
