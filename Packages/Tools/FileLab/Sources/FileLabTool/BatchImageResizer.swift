import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import MediaEngine
import UniformTypeIdentifiers

public enum BatchResizePreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case webHD = "web-hd"
    case square1080 = "square-1080"
    case openGraph = "open-graph"
    case storyPortrait = "story-portrait"
    case thumbnail800 = "thumbnail-800"
    case custom = "custom"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .webHD: "Web HD"
        case .square1080: "Square 1:1"
        case .openGraph: "Open Graph / Link Card"
        case .storyPortrait: "Story 9:16"
        case .thumbnail800: "Thumbnail"
        case .custom: "Custom"
        }
    }

    public var shortTitle: String {
        switch self {
        case .openGraph: "Open Graph"
        default: title
        }
    }

    public var defaultDimensions: (width: Int, height: Int)? {
        switch self {
        case .webHD: (1920, 1080)
        case .square1080: (1080, 1080)
        case .openGraph: (1200, 630)
        case .storyPortrait: (1080, 1920)
        case .thumbnail800: (800, 600)
        case .custom: nil
        }
    }

    public var dimensionsLabel: String {
        if let dims = defaultDimensions {
            return "\(dims.width)×\(dims.height)"
        }
        return "W×H"
    }

    public var fileTag: String { rawValue }
}

public enum BatchResizeMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case fit = "fit"
    case fillCrop = "fill-crop"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .fit: "Fit Inside"
        case .fillCrop: "Fill & Center Crop"
        }
    }

    public var summary: String {
        switch self {
        case .fit: "Preserves the full image aspect ratio without cropping."
        case .fillCrop: "Fills the exact target aspect ratio by center-cropping."
        }
    }
}

public enum BatchExportFormat: String, CaseIterable, Identifiable, Codable, Sendable {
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

public struct BatchResizeOptions: Equatable, Sendable {
    public var preset: BatchResizePreset
    public var customWidth: Int
    public var customHeight: Int
    public var mode: BatchResizeMode
    public var format: BatchExportFormat
    public var quality: Double
    public var stripMetadata: Bool
    public var allowUpscale: Bool

    public init(
        preset: BatchResizePreset = .webHD,
        customWidth: Int = 1280,
        customHeight: Int = 720,
        mode: BatchResizeMode = .fit,
        format: BatchExportFormat = .jpeg,
        quality: Double = 0.85,
        stripMetadata: Bool = true,
        allowUpscale: Bool = false
    ) {
        self.preset = preset
        self.customWidth = customWidth
        self.customHeight = customHeight
        self.mode = mode
        self.format = format
        self.quality = min(max(quality, 0.5), 1.0)
        self.stripMetadata = stripMetadata
        self.allowUpscale = allowUpscale
    }

    public var resolvedTargetSize: (width: Int, height: Int) {
        if let dims = preset.defaultDimensions {
            return dims
        }
        return (customWidth, customHeight)
    }
}

public struct BatchResizeResult: Equatable, Sendable {
    public let sourceURL: URL
    public let outputURL: URL
    public let outputWidth: Int
    public let outputHeight: Int
    public let outputBytes: Int64

    public init(
        sourceURL: URL,
        outputURL: URL,
        outputWidth: Int,
        outputHeight: Int,
        outputBytes: Int64
    ) {
        self.sourceURL = sourceURL
        self.outputURL = outputURL
        self.outputWidth = outputWidth
        self.outputHeight = outputHeight
        self.outputBytes = outputBytes
    }
}

public enum BatchResizeError: LocalizedError, Equatable, Sendable {
    case emptyInput
    case invalidTargetDimensions
    case unreadableImage(String)
    case renderFailed(String)
    case encodeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyInput:
            "Add at least one image before exporting."
        case .invalidTargetDimensions:
            "Target width and height must be between 1 and 16384 pixels."
        case .unreadableImage(let name):
            "Could not open image \"\(name)\"."
        case .renderFailed(let name):
            "Could not resize image \"\(name)\"."
        case .encodeFailed(let name):
            "Could not encode or save \"\(name)\"."
        }
    }
}

public enum BatchImageResizer {
    public static let maxTargetDimension = 16_384

    /// Computes output pixel dimensions and source crop rectangle (in source pixel coordinates).
    public static func targetDimensions(
        sourceWidth: Int,
        sourceHeight: Int,
        targetWidth: Int,
        targetHeight: Int,
        mode: BatchResizeMode,
        allowUpscale: Bool
    ) -> (canvasWidth: Int, canvasHeight: Int, cropRect: CGRect) {
        let srcW = max(1, sourceWidth)
        let srcH = max(1, sourceHeight)
        let tgtW = max(1, targetWidth)
        let tgtH = max(1, targetHeight)

        let srcWf = CGFloat(srcW)
        let srcHf = CGFloat(srcH)
        let tgtWf = CGFloat(tgtW)
        let tgtHf = CGFloat(tgtH)

        switch mode {
        case .fit:
            let cropRect = CGRect(x: 0, y: 0, width: srcW, height: srcH)
            let rawScale = min(tgtWf / srcWf, tgtHf / srcHf)
            let scale = allowUpscale ? rawScale : min(1.0, rawScale)
            let maxW = allowUpscale ? tgtW : min(srcW, tgtW)
            let maxH = allowUpscale ? tgtH : min(srcH, tgtH)
            let canvasW = min(maxW, max(1, Int((srcWf * scale).rounded())))
            let canvasH = min(maxH, max(1, Int((srcHf * scale).rounded())))
            return (canvasW, canvasH, cropRect)

        case .fillCrop:
            let sourceAspect = srcWf / srcHf
            let targetAspect = tgtWf / tgtHf

            let cropW: Int
            let cropH: Int
            if sourceAspect > targetAspect {
                cropH = srcH
                cropW = min(srcW, max(1, Int((srcHf * targetAspect).rounded())))
            } else {
                cropW = srcW
                cropH = min(srcH, max(1, Int((srcWf / targetAspect).rounded())))
            }
            let cropX = max(0, (srcW - cropW) / 2)
            let cropY = max(0, (srcH - cropH) / 2)
            let cropRect = CGRect(x: cropX, y: cropY, width: cropW, height: cropH)

            if allowUpscale || (cropW >= tgtW && cropH >= tgtH) {
                return (tgtW, tgtH, cropRect)
            }

            let downScale = min(1.0, min(tgtWf / CGFloat(cropW), tgtHf / CGFloat(cropH)))
            let canvasW = min(tgtW, max(1, Int((CGFloat(cropW) * downScale).rounded())))
            let canvasH = min(tgtH, max(1, Int((CGFloat(cropH) * downScale).rounded())))
            return (canvasW, canvasH, cropRect)
        }
    }

    /// Resizes and exports a batch of images atomically into `outputDirectory` without overwriting existing files.
    public static func resizeBatch(
        urls: [URL],
        options: BatchResizeOptions,
        outputDirectory: URL,
        progress: (@Sendable (Int, Int) -> Void)? = nil
    ) throws -> [BatchResizeResult] {
        try Task.checkCancellation()
        guard !urls.isEmpty else {
            throw BatchResizeError.emptyInput
        }

        let target = options.resolvedTargetSize
        guard
            target.width > 0, target.height > 0,
            target.width <= maxTargetDimension, target.height <= maxTargetDimension
        else {
            throw BatchResizeError.invalidTargetDimensions
        }

        let accessedOutput = outputDirectory.startAccessingSecurityScopedResource()
        defer { if accessedOutput { outputDirectory.stopAccessingSecurityScopedResource() } }
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let ciContext = CIContext()
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var results: [BatchResizeResult] = []
        results.reserveCapacity(urls.count)

        for (index, url) in urls.enumerated() {
            try Task.checkCancellation()
            let result = try resizeSingle(
                url: url,
                options: options,
                targetSize: target,
                outputDirectory: outputDirectory,
                ciContext: ciContext,
                colorSpace: colorSpace
            )
            results.append(result)
            progress?(index + 1, urls.count)
        }

        return results
    }

    private static func resizeSingle(
        url: URL,
        options: BatchResizeOptions,
        targetSize: (width: Int, height: Int),
        outputDirectory: URL,
        ciContext: CIContext,
        colorSpace: CGColorSpace
    ) throws -> BatchResizeResult {
        let accessedInput = url.startAccessingSecurityScopedResource()
        defer { if accessedInput { url.stopAccessingSecurityScopedResource() } }

        let fileName = url.lastPathComponent
        let sourceImage = try loadUprightCGImage(from: url, ciContext: ciContext, displayName: fileName)
        try Task.checkCancellation()

        let plan = targetDimensions(
            sourceWidth: sourceImage.width,
            sourceHeight: sourceImage.height,
            targetWidth: targetSize.width,
            targetHeight: targetSize.height,
            mode: options.mode,
            allowUpscale: options.allowUpscale
        )

        let fullSourceRect = CGRect(x: 0, y: 0, width: sourceImage.width, height: sourceImage.height)
        let workingImage: CGImage
        if options.mode == .fillCrop && plan.cropRect != fullSourceRect {
            guard let cropped = sourceImage.cropping(to: plan.cropRect) else {
                throw BatchResizeError.renderFailed(fileName)
            }
            workingImage = cropped
        } else {
            workingImage = sourceImage
        }

        let bitmapInfo: UInt32 =
            options.format == .jpeg
            ? CGImageAlphaInfo.noneSkipLast.rawValue
            : CGImageAlphaInfo.premultipliedLast.rawValue

        guard
            let context = CGContext(
                data: nil,
                width: plan.canvasWidth,
                height: plan.canvasHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
        else {
            throw BatchResizeError.renderFailed(fileName)
        }

        let drawRect = CGRect(x: 0, y: 0, width: plan.canvasWidth, height: plan.canvasHeight)
        if options.format == .jpeg,
            let white = CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1])
        {
            context.setFillColor(white)
            context.fill(drawRect)
        }
        context.interpolationQuality = .high
        context.draw(workingImage, in: drawRect)

        guard let rendered = context.makeImage() else {
            throw BatchResizeError.renderFailed(fileName)
        }
        try Task.checkCancellation()

        let stem = sanitizedStem(url.deletingPathExtension().lastPathComponent)
        let suffix = options.preset.fileTag
        let ext = options.format.fileExtension
        let tempURL = outputDirectory.appending(
            path: ".\(stem)_\(suffix).partial-\(UUID().uuidString).\(ext)"
        )
        var committed = false
        defer {
            if !committed {
                try? FileManager.default.removeItem(at: tempURL)
            }
        }

        guard
            let destination = CGImageDestinationCreateWithURL(
                tempURL as CFURL,
                options.format.utType.identifier as CFString,
                1,
                nil
            )
        else {
            throw BatchResizeError.encodeFailed(fileName)
        }

        var properties: [String: Any] = options.stripMetadata ? [:] : preservedMetadata(from: url)
        if options.format.isLossy {
            let quality = min(max(options.quality, 0.5), 1.0)
            properties[kCGImageDestinationLossyCompressionQuality as String] = quality
        }
        let cfProperties: CFDictionary? = properties.isEmpty ? nil : (properties as CFDictionary)
        CGImageDestinationAddImage(destination, rendered, cfProperties)
        guard CGImageDestinationFinalize(destination) else {
            throw BatchResizeError.encodeFailed(fileName)
        }

        guard
            let verifySource = CGImageSourceCreateWithURL(tempURL as CFURL, nil),
            CGImageSourceGetCount(verifySource) > 0
        else {
            throw BatchResizeError.encodeFailed(fileName)
        }

        try Task.checkCancellation()

        let outputURL = try commitAtomically(
            tempURL: tempURL,
            directory: outputDirectory,
            stem: stem,
            suffix: suffix,
            ext: ext,
            displayName: fileName
        )
        committed = true

        let outputBytes = (try? outputURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        return BatchResizeResult(
            sourceURL: url,
            outputURL: outputURL,
            outputWidth: rendered.width,
            outputHeight: rendered.height,
            outputBytes: outputBytes
        )
    }

    private static func loadUprightCGImage(
        from url: URL,
        ciContext: CIContext,
        displayName: String
    ) throws -> CGImage {
        guard
            let ciImage = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]),
            !ciImage.extent.isEmpty,
            let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent)
        else {
            throw BatchResizeError.unreadableImage(displayName)
        }
        return cgImage
    }

    private static func preservedMetadata(from url: URL) -> [String: Any] {
        guard
            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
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
        return metadata
    }

    private static func commitAtomically(
        tempURL: URL,
        directory: URL,
        stem: String,
        suffix: String,
        ext: String,
        displayName: String
    ) throws -> URL {
        for attempt in 1...10_000 {
            let fileName =
                attempt == 1
                ? "\(stem)_\(suffix).\(ext)"
                : "\(stem)_\(suffix)-\(attempt).\(ext)"
            let candidate = directory.appending(path: fileName)
            do {
                try AtomicOutput.moveWithoutReplacing(tempURL, to: candidate)
                return candidate
            } catch let posix as POSIXError where posix.code == .EEXIST {
                continue
            } catch {
                throw BatchResizeError.encodeFailed(displayName)
            }
        }
        throw BatchResizeError.encodeFailed(displayName)
    }

    private static func sanitizedStem(_ raw: String) -> String {
        let replaced = raw.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = String(replaced.drop(while: { $0 == "." }))
        return stripped.isEmpty ? "Image" : stripped
    }
}
