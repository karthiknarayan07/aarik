import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreVideo
import Foundation
import ImageIO
import MediaEngine
import UniformTypeIdentifiers
import Vision

public enum ImageBackdropStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case transparent
    case ocean
    case sunset
    case midnight
    case emerald
    case lavender
    case graphite

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .transparent: "Transparent"
        case .ocean: "Ocean"
        case .sunset: "Sunset"
        case .midnight: "Midnight"
        case .emerald: "Emerald"
        case .lavender: "Lavender"
        case .graphite: "Graphite"
        }
    }

    /// Top-left to bottom-right sRGB `(r, g, b)` gradient endpoints in `0...1`, or `nil` for `.transparent`.
    public var gradientRGB: (start: (Double, Double, Double), end: (Double, Double, Double))? {
        switch self {
        case .transparent:
            nil
        case .ocean:
            ((0.08, 0.42, 0.85), (0.10, 0.78, 0.76))
        case .sunset:
            ((0.96, 0.36, 0.42), (0.98, 0.70, 0.30))
        case .midnight:
            ((0.09, 0.11, 0.24), (0.24, 0.17, 0.42))
        case .emerald:
            ((0.06, 0.56, 0.42), (0.22, 0.82, 0.54))
        case .lavender:
            ((0.52, 0.38, 0.92), (0.86, 0.55, 0.94))
        case .graphite:
            ((0.20, 0.22, 0.26), (0.38, 0.41, 0.46))
        }
    }
}

public enum ImageAspectRatioPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto
    case square
    case landscape16x9
    case classic4x3
    case portrait4x5

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto: "Auto"
        case .square: "1:1"
        case .landscape16x9: "16:9"
        case .classic4x3: "4:3"
        case .portrait4x5: "4:5"
        }
    }

    private var ratioValue: CGFloat? {
        switch self {
        case .auto: nil
        case .square: 1
        case .landscape16x9: 16.0 / 9.0
        case .classic4x3: 4.0 / 3.0
        case .portrait4x5: 4.0 / 5.0
        }
    }

    /// Computes the smallest canvas matching this preset's aspect ratio that contains `contentSize`.
    public func canvasSize(for contentSize: CGSize) -> CGSize {
        guard contentSize.width > 0, contentSize.height > 0 else { return .zero }
        guard let targetRatio = ratioValue else { return contentSize }
        let currentRatio = contentSize.width / contentSize.height
        if abs(currentRatio - targetRatio) < 1e-6 {
            return contentSize
        }
        if currentRatio > targetRatio {
            let expanded = contentSize.width / targetRatio
            let snapped = abs(expanded - expanded.rounded()) < 1e-6 ? expanded.rounded() : ceil(expanded)
            return CGSize(width: contentSize.width, height: max(contentSize.height, snapped))
        } else {
            let expanded = contentSize.height * targetRatio
            let snapped = abs(expanded - expanded.rounded()) < 1e-6 ? expanded.rounded() : ceil(expanded)
            return CGSize(width: max(contentSize.width, snapped), height: contentSize.height)
        }
    }
}

public enum RedactionStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case blur
    case pixelate

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .blur: "Blur"
        case .pixelate: "Pixelate"
        }
    }

    public var systemImage: String {
        switch self {
        case .blur: "drop.halffull"
        case .pixelate: "squareshape.split.3x3"
        }
    }
}

public struct BlurRedactionRect: Identifiable, Equatable, Hashable, Codable, Sendable {
    public let id: UUID
    public let minX: Double
    public let minY: Double
    public let width: Double
    public let height: Double
    public let style: RedactionStyle

    public init(
        id: UUID = UUID(),
        minX: Double,
        minY: Double,
        width: Double,
        height: Double,
        style: RedactionStyle = .blur
    ) {
        let clampedX = min(max(minX, 0), 1)
        let clampedY = min(max(minY, 0), 1)
        self.id = id
        self.minX = clampedX
        self.minY = clampedY
        self.width = min(max(width, 0), 1 - clampedX)
        self.height = min(max(height, 0), 1 - clampedY)
        self.style = style
    }
}

public struct ScreenshotBeautifyOptions: Equatable, Sendable {
    public var backdrop: ImageBackdropStyle
    public var paddingRatio: Double
    public var cornerRadiusRatio: Double
    public var shadowOpacity: Double
    public var aspectRatio: ImageAspectRatioPreset
    public var redactions: [BlurRedactionRect]

    public init(
        backdrop: ImageBackdropStyle = .ocean,
        paddingRatio: Double = 0.10,
        cornerRadiusRatio: Double = 0.04,
        shadowOpacity: Double = 0.45,
        aspectRatio: ImageAspectRatioPreset = .auto,
        redactions: [BlurRedactionRect] = []
    ) {
        self.backdrop = backdrop
        self.paddingRatio = paddingRatio
        self.cornerRadiusRatio = cornerRadiusRatio
        self.shadowOpacity = shadowOpacity
        self.aspectRatio = aspectRatio
        self.redactions = redactions
    }
}

public enum ImageStudioError: LocalizedError, Equatable, Sendable {
    case unreadableImage
    case noForegroundFound
    case renderFailed
    case encodeFailed

    public var errorDescription: String? {
        switch self {
        case .unreadableImage:
            "The selected image could not be opened."
        case .noForegroundFound:
            "No distinct foreground subject was found in this image."
        case .renderFailed:
            "Could not render the processed image."
        case .encodeFailed:
            "Could not encode or save the PNG image."
        }
    }
}

public enum ImageStudioProcessor {
    /// Loads an image from disk with EXIF orientation applied so rotated photos render upright.
    public static func loadCGImage(from url: URL) throws -> CGImage {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        guard
            let ciImage = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]),
            !ciImage.extent.isEmpty
        else {
            throw ImageStudioError.unreadableImage
        }
        let context = CIContext()
        guard let cgImage = context.createCGImage(ciImage, from: ciImage.extent) else {
            throw ImageStudioError.unreadableImage
        }
        return cgImage
    }

    /// Loads an image from encoded bytes (such as clipboard PNG/TIFF/JPEG data) with EXIF orientation applied.
    public static func loadCGImage(from data: Data) throws -> CGImage {
        guard
            !data.isEmpty,
            let ciImage = CIImage(data: data, options: [.applyOrientationProperty: true]),
            !ciImage.extent.isEmpty
        else {
            throw ImageStudioError.unreadableImage
        }
        let context = CIContext()
        guard let cgImage = context.createCGImage(ciImage, from: ciImage.extent) else {
            throw ImageStudioError.unreadableImage
        }
        return cgImage
    }

    /// Extracts the foreground subject onto a transparent RGBA image using on-device Vision segmentation.
    public static func removeBackground(from image: CGImage) throws -> CGImage {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            throw ImageStudioError.noForegroundFound
        }

        guard let result = request.results?.first, !result.allInstances.isEmpty else {
            throw ImageStudioError.noForegroundFound
        }

        let maskBuffer: CVPixelBuffer
        do {
            maskBuffer = try result.generateScaledMaskForImage(
                forInstances: result.allInstances,
                from: handler
            )
        } catch {
            throw ImageStudioError.noForegroundFound
        }

        let sourceCI = CIImage(cgImage: image)
        var maskCI = CIImage(cvPixelBuffer: maskBuffer)
        if maskCI.extent.size != sourceCI.extent.size,
            maskCI.extent.width > 0, maskCI.extent.height > 0
        {
            let scaleX = sourceCI.extent.width / maskCI.extent.width
            let scaleY = sourceCI.extent.height / maskCI.extent.height
            maskCI = maskCI.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
        }

        let blend = CIFilter.blendWithMask()
        blend.inputImage = sourceCI
        blend.backgroundImage = CIImage.clear.cropped(to: sourceCI.extent)
        blend.maskImage = maskCI

        guard let outputCI = blend.outputImage?.cropped(to: sourceCI.extent) else {
            throw ImageStudioError.renderFailed
        }

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let context = CIContext()
        guard
            let cgImage = context.createCGImage(
                outputCI,
                from: sourceCI.extent,
                format: .RGBA8,
                colorSpace: colorSpace
            )
        else {
            throw ImageStudioError.renderFailed
        }
        return cgImage
    }

    /// Applies Gaussian blur or pixelation strictly inside each normalized top-left redaction rectangle.
    public static func applyRedactions(_ redactions: [BlurRedactionRect], to image: CGImage) -> CGImage {
        guard !redactions.isEmpty else { return image }

        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return image }

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard
            let cgContext = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            return image
        }

        let fullRect = CGRect(x: 0, y: 0, width: width, height: height)
        cgContext.draw(image, in: fullRect)

        let sourceCI = CIImage(cgImage: image)
        let ciContext = CIContext()
        let imageWidth = CGFloat(width)
        let imageHeight = CGFloat(height)

        for redaction in redactions {
            let x = (CGFloat(redaction.minX) * imageWidth).rounded(.down)
            let rectW = (CGFloat(redaction.width) * imageWidth).rounded(.up)
            let rectH = (CGFloat(redaction.height) * imageHeight).rounded(.up)
            // Convert top-left normalized Y into bottom-left CoreGraphics/CoreImage Y.
            let y = ((1.0 - CGFloat(redaction.minY) - CGFloat(redaction.height)) * imageHeight).rounded(.down)
            let targetRect = CGRect(x: x, y: y, width: rectW, height: rectH).intersection(fullRect)
            guard targetRect.width >= 1, targetRect.height >= 1 else { continue }

            let clamped = sourceCI.clampedToExtent()
            let filteredCI: CIImage?
            switch redaction.style {
            case .blur:
                let filter = CIFilter.gaussianBlur()
                filter.inputImage = clamped
                let radius = max(8, min(28, Float(min(targetRect.width, targetRect.height) * 0.25)))
                filter.radius = radius
                filteredCI = filter.outputImage
            case .pixelate:
                let filter = CIFilter.pixellate()
                filter.inputImage = clamped
                filter.center = CGPoint(x: targetRect.midX, y: targetRect.midY)
                let scale = max(8, min(32, Float(min(targetRect.width, targetRect.height) / 5.0)))
                filter.scale = scale
                filteredCI = filter.outputImage
            }

            guard
                let patchCI = filteredCI?.cropped(to: targetRect),
                let patchCG = ciContext.createCGImage(
                    patchCI,
                    from: targetRect,
                    format: .RGBA8,
                    colorSpace: colorSpace
                )
            else { continue }

            cgContext.saveGState()
            cgContext.clip(to: targetRect)
            cgContext.clear(targetRect)
            cgContext.draw(patchCG, in: targetRect)
            cgContext.restoreGState()
        }

        return cgContext.makeImage() ?? image
    }

    /// Returns the output canvas size and centered image rect (in bottom-left CoreGraphics coordinates).
    public static func layoutMetrics(
        for contentSize: CGSize,
        options: ScreenshotBeautifyOptions
    ) -> (canvasSize: CGSize, contentRect: CGRect) {
        let contentW = max(1, contentSize.width)
        let contentH = max(1, contentSize.height)
        let paddingRatio = min(max(options.paddingRatio, 0), 0.35)
        let pad = (max(contentW, contentH) * CGFloat(paddingRatio)).rounded()
        let paddedSize = CGSize(width: contentW + pad * 2, height: contentH + pad * 2)
        let rawCanvas = options.aspectRatio.canvasSize(for: paddedSize)
        let canvasW = max(contentW, rawCanvas.width.rounded())
        let canvasH = max(contentH, rawCanvas.height.rounded())
        let drawRect = CGRect(
            x: ((canvasW - contentW) / 2).rounded(),
            y: ((canvasH - contentH) / 2).rounded(),
            width: contentW,
            height: contentH
        )
        return (CGSize(width: canvasW, height: canvasH), drawRect)
    }

    /// Applies redactions and frames the image with padding, aspect ratio, gradient backdrop, shadow,
    /// and rounded corners.
    public static func beautify(_ image: CGImage, options: ScreenshotBeautifyOptions) -> CGImage {
        let source = options.redactions.isEmpty ? image : applyRedactions(options.redactions, to: image)
        let contentSize = CGSize(width: source.width, height: source.height)
        let layout = layoutMetrics(for: contentSize, options: options)
        let canvasW = max(1, Int(layout.canvasSize.width))
        let canvasH = max(1, Int(layout.canvasSize.height))
        let drawRect = layout.contentRect

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil,
                width: canvasW,
                height: canvasH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            return source
        }

        if let rgb = options.backdrop.gradientRGB {
            let startColor = CGColor(
                colorSpace: colorSpace,
                components: [CGFloat(rgb.start.0), CGFloat(rgb.start.1), CGFloat(rgb.start.2), 1]
            )
            let endColor = CGColor(
                colorSpace: colorSpace,
                components: [CGFloat(rgb.end.0), CGFloat(rgb.end.1), CGFloat(rgb.end.2), 1]
            )
            if let startColor, let endColor,
                let gradient = CGGradient(
                    colorsSpace: colorSpace,
                    colors: [startColor, endColor] as CFArray,
                    locations: [0, 1]
                )
            {
                context.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: 0, y: CGFloat(canvasH)),
                    end: CGPoint(x: CGFloat(canvasW), y: 0),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            }
        }

        let cornerRadiusRatio = min(max(options.cornerRadiusRatio, 0), 0.15)
        let maxRadius = min(drawRect.width, drawRect.height) / 2
        let cornerRadius = min(
            maxRadius,
            (min(drawRect.width, drawRect.height) * CGFloat(cornerRadiusRatio)).rounded()
        )
        let clipPath =
            cornerRadius > 0
            ? CGPath(roundedRect: drawRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
            : CGPath(rect: drawRect, transform: nil)

        let shadowOpacity = min(max(options.shadowOpacity, 0), 1)
        context.saveGState()
        if shadowOpacity > 0 {
            let shadowBlur = max(4, min(drawRect.width, drawRect.height) * 0.06)
            let shadowOffset = CGSize(width: 0, height: -max(2, shadowBlur * 0.35))
            if let shadowColor = CGColor(colorSpace: colorSpace, components: [0, 0, 0, CGFloat(shadowOpacity)]) {
                context.setShadow(offset: shadowOffset, blur: shadowBlur, color: shadowColor)
            }
        }
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.addPath(clipPath)
        context.clip()
        context.interpolationQuality = .high
        context.draw(source, in: drawRect)
        context.endTransparencyLayer()
        context.restoreGState()

        return context.makeImage() ?? source
    }

    /// Encodes a `CGImage` into PNG data.
    public static func encodePNG(_ image: CGImage) throws -> Data {
        let mutable = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                mutable,
                UTType.png.identifier as CFString,
                1,
                nil
            )
        else {
            throw ImageStudioError.encodeFailed
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw ImageStudioError.encodeFailed
        }
        return mutable as Data
    }

    /// Encodes a `CGImage` to a sibling temp PNG, verifies it, and commits atomically without overwriting
    /// existing files.
    public static func savePNG(_ image: CGImage, to directory: URL, baseName: String) throws -> URL {
        let accessed = directory.startAccessingSecurityScopedResource()
        defer { if accessed { directory.stopAccessingSecurityScopedResource() } }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let stem = sanitizedBaseName(baseName)
        let tempURL = directory.appending(path: ".\(stem)_studio.partial-\(UUID().uuidString).png")
        var committed = false
        defer {
            if !committed {
                try? FileManager.default.removeItem(at: tempURL)
            }
        }

        guard
            let destination = CGImageDestinationCreateWithURL(
                tempURL as CFURL,
                UTType.png.identifier as CFString,
                1,
                nil
            )
        else {
            throw ImageStudioError.encodeFailed
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw ImageStudioError.encodeFailed
        }

        guard
            let verifySource = CGImageSourceCreateWithURL(tempURL as CFURL, nil),
            CGImageSourceGetCount(verifySource) > 0
        else {
            throw ImageStudioError.encodeFailed
        }

        for attempt in 1...10_000 {
            let fileName =
                attempt == 1
                ? "\(stem)_studio.png"
                : "\(stem)_studio-\(attempt).png"
            let candidate = directory.appending(path: fileName)
            do {
                try AtomicOutput.moveWithoutReplacing(tempURL, to: candidate)
                committed = true
                return candidate
            } catch let posix as POSIXError where posix.code == .EEXIST {
                continue
            } catch {
                throw ImageStudioError.encodeFailed
            }
        }
        throw ImageStudioError.encodeFailed
    }

    private static func sanitizedBaseName(_ raw: String) -> String {
        let replaced = raw.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = String(replaced.drop(while: { $0 == "." }))
        return stripped.isEmpty ? "Screenshot" : stripped
    }
}
