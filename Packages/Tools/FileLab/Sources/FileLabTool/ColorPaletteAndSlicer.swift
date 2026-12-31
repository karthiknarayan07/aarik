import CoreGraphics
import CoreImage
import Darwin
import Foundation
import ImageIO
import MediaEngine
import UniformTypeIdentifiers

public struct ExtractedColorSwatch: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let red: Double
    public let green: Double
    public let blue: Double
    public let coveragePercent: Double

    public init(red: Double, green: Double, blue: Double, coveragePercent: Double = 0) {
        let clampedR = Self.clampUnit(red)
        let clampedG = Self.clampUnit(green)
        let clampedB = Self.clampUnit(blue)
        let clampedCoverage = coveragePercent.isFinite ? min(max(coveragePercent, 0), 100) : 0
        self.red = clampedR
        self.green = clampedG
        self.blue = clampedB
        self.coveragePercent = clampedCoverage
        self.id = Self.formatHex(red: clampedR, green: clampedG, blue: clampedB)
    }

    public var hexString: String {
        Self.formatHex(red: red, green: green, blue: blue)
    }

    public var rgbString: String {
        "rgb(\(Self.byteChannel(red)), \(Self.byteChannel(green)), \(Self.byteChannel(blue)))"
    }

    public var swiftUICode: String {
        String(
            format: "Color(red: %.2f, green: %.2f, blue: %.2f)",
            locale: Locale(identifier: "en_US_POSIX"),
            red,
            green,
            blue
        )
    }

    /// Relative luminance computed with the WCAG 2.1 sRGB linearization formula.
    public var relativeLuminance: Double {
        let r = Self.linearizeSRGB(red)
        let g = Self.linearizeSRGB(green)
        let b = Self.linearizeSRGB(blue)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    private static func clampUnit(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }

    private static func byteChannel(_ value: Double) -> Int {
        min(max(Int((value * 255.0).rounded()), 0), 255)
    }

    private static func formatHex(red: Double, green: Double, blue: Double) -> String {
        String(
            format: "#%02X%02X%02X",
            locale: Locale(identifier: "en_US_POSIX"),
            byteChannel(red),
            byteChannel(green),
            byteChannel(blue)
        )
    }

    private static func linearizeSRGB(_ channel: Double) -> Double {
        let clamped = clampUnit(channel)
        if clamped <= 0.04045 {
            return clamped / 12.92
        }
        return pow((clamped + 0.055) / 1.055, 2.4)
    }
}

public struct WCAGContrastReport: Equatable, Sendable {
    public let ratio: Double
    public let passesAALarge: Bool
    public let passesAA: Bool
    public let passesAAALarge: Bool
    public let passesAAA: Bool

    public init(ratio: Double) {
        let clamped = ratio.isFinite ? min(max(ratio, 1.0), 21.0) : 1.0
        self.ratio = clamped
        self.passesAALarge = clamped >= 3.0
        self.passesAA = clamped >= 4.5
        self.passesAAALarge = clamped >= 4.5
        self.passesAAA = clamped >= 7.0
    }

    public var formattedRatio: String {
        String(format: "%.2f:1", locale: Locale(identifier: "en_US_POSIX"), ratio)
    }
}

public enum PaletteTokenFormat: String, CaseIterable, Identifiable, Sendable {
    case cssVariables = "css-variables"
    case swiftUI = "swiftui"
    case json = "json"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .cssVariables: "CSS Variables"
        case .swiftUI: "SwiftUI"
        case .json: "JSON"
        }
    }
}

public enum AssetSlicePreset: String, CaseIterable, Identifiable, Sendable {
    case appleAppIcon = "apple-app-icon"
    case webFavicon = "web-favicon"
    case retinaScaleSet = "retina-scale-set"
    case socialCards = "social-cards"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .appleAppIcon: "Apple App Icon"
        case .webFavicon: "Web Favicon Pack"
        case .retinaScaleSet: "Retina @1x/@2x/@3x"
        case .socialCards: "Social Cards"
        }
    }

    public var summary: String {
        switch self {
        case .appleAppIcon:
            "7 square PNG icon sizes from 16×16 to 1024×1024 px."
        case .webFavicon:
            "6 favicon and web manifest PNG sizes from 16×16 to 512×512 px."
        case .retinaScaleSet:
            "3 scale-factor PNGs at @1x (128 px), @2x (256 px), and @3x (384 px)."
        case .socialCards:
            "Open Graph (1200×630), Square (1080×1080), and Story (1080×1920) PNGs."
        }
    }

    public var folderSuffix: String { rawValue }
}

public struct AssetSliceSpec: Identifiable, Equatable, Hashable, Sendable {
    public let fileName: String
    public let width: Int
    public let height: Int

    public var id: String { fileName }

    public init(fileName: String, width: Int, height: Int) {
        self.fileName = fileName
        self.width = width
        self.height = height
    }
}

public struct AssetSliceResult: Equatable, Sendable {
    public let outputDirectory: URL
    public let producedURLs: [URL]

    public init(outputDirectory: URL, producedURLs: [URL]) {
        self.outputDirectory = outputDirectory
        self.producedURLs = producedURLs
    }
}

public enum ColorPaletteSlicerError: LocalizedError, Equatable, Sendable {
    case unreadableImage(String)
    case renderFailed(String)
    case encodeFailed(String)
    case outputDirectoryFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unreadableImage(let name):
            "Could not open image \"\(name)\"."
        case .renderFailed(let name):
            "Could not render asset slice \"\(name)\"."
        case .encodeFailed(let name):
            "Could not encode or save \"\(name)\"."
        case .outputDirectoryFailed(let name):
            "Could not create an output folder in \"\(name)\"."
        }
    }
}

public enum ColorPaletteAnalyzer: Sendable {
    private static let maxSampleDimension = 64
    private static let kMeansIterations = 12

    private struct WeightedColor {
        let packedRGB: UInt32
        let r: Double
        let g: Double
        let b: Double
        let weight: Int
    }

    private struct Centroid {
        var r: Double
        var g: Double
        var b: Double
    }

    private struct PaletteJSONEntry: Encodable {
        let name: String
        let hex: String
        let rgb: String
        let red: Double
        let green: Double
        let blue: Double
        let coveragePercent: Double
        let relativeLuminance: Double
    }

    /// Extracts a deterministic dominant color palette sorted by coverage descending.
    public static func extractPalette(from image: CGImage, count: Int = 6) -> [ExtractedColorSwatch] {
        guard count > 0, image.width > 0, image.height > 0 else { return [] }

        let targetCount = min(count, 24)
        let (sampleWidth, sampleHeight) = sampleDimensions(width: image.width, height: image.height)
        guard let rgba = sampleRGBA(from: image, width: sampleWidth, height: sampleHeight) else {
            return []
        }

        var histogram: [UInt32: Int] = [:]
        var totalWeight = 0
        for offset in stride(from: 0, to: rgba.count, by: 4) {
            let alpha = rgba[offset + 3]
            guard alpha > 0 else { continue }
            let rByte: UInt8
            let gByte: UInt8
            let bByte: UInt8
            if alpha == 255 {
                rByte = rgba[offset]
                gByte = rgba[offset + 1]
                bByte = rgba[offset + 2]
            } else {
                let scale = 255.0 / Double(alpha)
                rByte = UInt8(min(255, Int((Double(rgba[offset]) * scale).rounded())))
                gByte = UInt8(min(255, Int((Double(rgba[offset + 1]) * scale).rounded())))
                bByte = UInt8(min(255, Int((Double(rgba[offset + 2]) * scale).rounded())))
            }
            let packed = (UInt32(rByte) << 16) | (UInt32(gByte) << 8) | UInt32(bByte)
            histogram[packed, default: 0] += 1
            totalWeight += 1
        }

        guard totalWeight > 0 else { return [] }

        let weightedColors: [WeightedColor] = histogram.map { packed, weight in
            let r = Double((packed >> 16) & 0xFF) / 255.0
            let g = Double((packed >> 8) & 0xFF) / 255.0
            let b = Double(packed & 0xFF) / 255.0
            return WeightedColor(packedRGB: packed, r: r, g: g, b: b, weight: weight)
        }.sorted { lhs, rhs in
            if lhs.weight != rhs.weight {
                return lhs.weight > rhs.weight
            }
            return lhs.packedRGB < rhs.packedRGB
        }

        if weightedColors.count <= targetCount {
            return weightedColors.map { entry in
                let coverage = (Double(entry.weight) / Double(totalWeight)) * 100.0
                return ExtractedColorSwatch(
                    red: entry.r,
                    green: entry.g,
                    blue: entry.b,
                    coveragePercent: coverage
                )
            }
        }

        var centroids = initialCentroids(from: weightedColors, count: targetCount)
        var assignments = [Int](repeating: 0, count: weightedColors.count)

        for _ in 0..<kMeansIterations {
            var changed = false
            for idx in weightedColors.indices {
                let sample = weightedColors[idx]
                let nearest = nearestCentroidIndex(for: sample, centroids: centroids)
                if assignments[idx] != nearest {
                    assignments[idx] = nearest
                    changed = true
                }
            }

            var sumR = [Double](repeating: 0, count: centroids.count)
            var sumG = [Double](repeating: 0, count: centroids.count)
            var sumB = [Double](repeating: 0, count: centroids.count)
            var sumW = [Int](repeating: 0, count: centroids.count)

            for idx in weightedColors.indices {
                let cluster = assignments[idx]
                let sample = weightedColors[idx]
                let w = Double(sample.weight)
                sumR[cluster] += sample.r * w
                sumG[cluster] += sample.g * w
                sumB[cluster] += sample.b * w
                sumW[cluster] += sample.weight
            }

            for cluster in centroids.indices where sumW[cluster] > 0 {
                let w = Double(sumW[cluster])
                centroids[cluster] = Centroid(r: sumR[cluster] / w, g: sumG[cluster] / w, b: sumB[cluster] / w)
            }

            if !changed {
                break
            }
        }

        var finalWeight = [Int](repeating: 0, count: centroids.count)
        for idx in weightedColors.indices {
            finalWeight[assignments[idx]] += weightedColors[idx].weight
        }

        var mergedByHex: [String: (rWeighted: Double, gWeighted: Double, bWeighted: Double, weight: Int)] = [:]
        for cluster in centroids.indices where finalWeight[cluster] > 0 {
            let centroid = centroids[cluster]
            let weight = finalWeight[cluster]
            let probe = ExtractedColorSwatch(red: centroid.r, green: centroid.g, blue: centroid.b)
            let existing = mergedByHex[probe.hexString] ?? (0, 0, 0, 0)
            let w = Double(weight)
            mergedByHex[probe.hexString] = (
                existing.rWeighted + centroid.r * w,
                existing.gWeighted + centroid.g * w,
                existing.bWeighted + centroid.b * w,
                existing.weight + weight
            )
        }

        return mergedByHex.values.map { bucket in
            let w = Double(bucket.weight)
            let coverage = (w / Double(totalWeight)) * 100.0
            return ExtractedColorSwatch(
                red: bucket.rWeighted / w,
                green: bucket.gWeighted / w,
                blue: bucket.bWeighted / w,
                coveragePercent: coverage
            )
        }.sorted { lhs, rhs in
            if abs(lhs.coveragePercent - rhs.coveragePercent) > 1e-9 {
                return lhs.coveragePercent > rhs.coveragePercent
            }
            return lhs.id < rhs.id
        }
    }

    /// Loads an image file with EXIF orientation applied and extracts its dominant color palette.
    public static func extractPalette(from url: URL, count: Int = 6) throws -> [ExtractedColorSwatch] {
        let image = try loadUprightCGImage(from: url)
        return extractPalette(from: image, count: count)
    }

    /// Computes the WCAG 2.1 contrast ratio and AA/AAA compliance flags between two swatches.
    public static func contrastReport(
        foreground: ExtractedColorSwatch,
        background: ExtractedColorSwatch
    ) -> WCAGContrastReport {
        let l1 = max(foreground.relativeLuminance, background.relativeLuminance)
        let l2 = min(foreground.relativeLuminance, background.relativeLuminance)
        let ratio = (l1 + 0.05) / (l2 + 0.05)
        return WCAGContrastReport(ratio: ratio)
    }

    /// Formats palette swatches into developer-ready CSS variables, SwiftUI Color extensions, or JSON.
    public static func exportPaletteTokens(
        _ swatches: [ExtractedColorSwatch],
        format: PaletteTokenFormat
    ) -> String {
        let posixLocale = Locale(identifier: "en_US_POSIX")
        switch format {
        case .cssVariables:
            guard !swatches.isEmpty else { return ":root {\n}" }
            let lines = swatches.enumerated().map { index, swatch in
                let pct = String(format: "%.1f%%", locale: posixLocale, swatch.coveragePercent)
                return "    --palette-color-\(index + 1): \(swatch.hexString); /* \(pct) */"
            }
            return ":root {\n" + lines.joined(separator: "\n") + "\n}"

        case .swiftUI:
            guard !swatches.isEmpty else { return "import SwiftUI\n\nextension Color {\n}" }
            let lines = swatches.enumerated().map { index, swatch in
                let pct = String(format: "%.1f%%", locale: posixLocale, swatch.coveragePercent)
                return "    static let paletteColor\(index + 1) = \(swatch.swiftUICode) // \(swatch.hexString) (\(pct))"
            }
            return "import SwiftUI\n\nextension Color {\n" + lines.joined(separator: "\n") + "\n}"

        case .json:
            guard !swatches.isEmpty else { return "[]" }
            let entries = swatches.enumerated().map { index, swatch in
                PaletteJSONEntry(
                    name: "palette-color-\(index + 1)",
                    hex: swatch.hexString,
                    rgb: swatch.rgbString,
                    red: (swatch.red * 10_000).rounded() / 10_000,
                    green: (swatch.green * 10_000).rounded() / 10_000,
                    blue: (swatch.blue * 10_000).rounded() / 10_000,
                    coveragePercent: (swatch.coveragePercent * 100).rounded() / 100,
                    relativeLuminance: (swatch.relativeLuminance * 10_000).rounded() / 10_000
                )
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            guard let data = try? encoder.encode(entries), let text = String(data: data, encoding: .utf8) else {
                return "[]"
            }
            return text
        }
    }

    static func loadUprightCGImage(from url: URL) throws -> CGImage {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let displayName = url.lastPathComponent
        let ciContext = CIContext()
        if let ciImage = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]),
            !ciImage.extent.isEmpty,
            let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent)
        {
            return cgImage
        }
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        {
            return cgImage
        }
        throw ColorPaletteSlicerError.unreadableImage(displayName)
    }

    private static func sampleDimensions(width: Int, height: Int) -> (Int, Int) {
        if width <= maxSampleDimension && height <= maxSampleDimension {
            return (width, height)
        }
        if width >= height {
            let scaledHeight = max(1, Int((Double(height) * Double(maxSampleDimension) / Double(width)).rounded()))
            return (maxSampleDimension, scaledHeight)
        }
        let scaledWidth = max(1, Int((Double(width) * Double(maxSampleDimension) / Double(height)).rounded()))
        return (scaledWidth, maxSampleDimension)
    }

    private static func sampleRGBA(from image: CGImage, width: Int, height: Int) -> [UInt8]? {
        let bytesPerRow = width * 4
        var buffer = [UInt8](repeating: 0, count: bytesPerRow * height)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: &buffer,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            return nil
        }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }

    /// Deterministic weighted k-means++ seeding: picks the highest-weight color first, then iteratively selects
    /// the color maximizing `minSquaredDistance * weight`.
    private static func initialCentroids(from colors: [WeightedColor], count: Int) -> [Centroid] {
        var centroids: [Centroid] = []
        centroids.reserveCapacity(count)

        let first = colors[0]
        centroids.append(Centroid(r: first.r, g: first.g, b: first.b))

        var minDistances = [Double](repeating: Double.greatestFiniteMagnitude, count: colors.count)
        for _ in 1..<count {
            let latest = centroids[centroids.count - 1]
            var bestIndex = 0
            var bestScore = -1.0

            for idx in colors.indices {
                let sample = colors[idx]
                let distSq = squaredDistance(sample, latest)
                if distSq < minDistances[idx] {
                    minDistances[idx] = distSq
                }
                let score = minDistances[idx] * Double(sample.weight)
                if score > bestScore {
                    bestScore = score
                    bestIndex = idx
                }
            }

            let chosen = colors[bestIndex]
            centroids.append(Centroid(r: chosen.r, g: chosen.g, b: chosen.b))
        }

        return centroids
    }

    private static func nearestCentroidIndex(for sample: WeightedColor, centroids: [Centroid]) -> Int {
        var bestIndex = 0
        var bestDistance = Double.greatestFiniteMagnitude
        for idx in centroids.indices {
            let dist = squaredDistance(sample, centroids[idx])
            if dist < bestDistance {
                bestDistance = dist
                bestIndex = idx
            }
        }
        return bestIndex
    }

    private static func squaredDistance(_ sample: WeightedColor, _ centroid: Centroid) -> Double {
        let dr = sample.r - centroid.r
        let dg = sample.g - centroid.g
        let db = sample.b - centroid.b
        return dr * dr + dg * dg + db * db
    }
}

public enum AssetSlicerService: Sendable {
    private static let retinaBaseSize = 128

    /// Returns the deterministic list of PNG filenames and pixel dimensions for a preset.
    public static func specs(for preset: AssetSlicePreset, baseName: String) -> [AssetSliceSpec] {
        let stem = sanitizedStem(baseName)
        switch preset {
        case .appleAppIcon:
            return [16, 32, 64, 128, 256, 512, 1024].map { size in
                AssetSliceSpec(fileName: "\(stem)-icon-\(size)x\(size).png", width: size, height: size)
            }

        case .webFavicon:
            return [
                AssetSliceSpec(fileName: "\(stem)-favicon-16x16.png", width: 16, height: 16),
                AssetSliceSpec(fileName: "\(stem)-favicon-32x32.png", width: 32, height: 32),
                AssetSliceSpec(fileName: "\(stem)-favicon-48x48.png", width: 48, height: 48),
                AssetSliceSpec(fileName: "\(stem)-apple-touch-icon-180x180.png", width: 180, height: 180),
                AssetSliceSpec(fileName: "\(stem)-android-chrome-192x192.png", width: 192, height: 192),
                AssetSliceSpec(fileName: "\(stem)-android-chrome-512x512.png", width: 512, height: 512),
            ]

        case .retinaScaleSet:
            return [1, 2, 3].map { scale in
                let size = retinaBaseSize * scale
                return AssetSliceSpec(fileName: "\(stem)@\(scale)x.png", width: size, height: size)
            }

        case .socialCards:
            return [
                AssetSliceSpec(fileName: "\(stem)-opengraph-1200x630.png", width: 1200, height: 630),
                AssetSliceSpec(fileName: "\(stem)-square-1080x1080.png", width: 1080, height: 1080),
                AssetSliceSpec(fileName: "\(stem)-story-1080x1920.png", width: 1080, height: 1920),
            ]
        }
    }

    /// Slices `sourceURL` into every PNG in `preset` inside a collision-free subfolder of `destinationDirectory`.
    public static func slice(
        sourceURL: URL,
        preset: AssetSlicePreset,
        destinationDirectory: URL
    ) throws -> AssetSliceResult {
        try Task.checkCancellation()

        let accessedDest = destinationDirectory.startAccessingSecurityScopedResource()
        defer { if accessedDest { destinationDirectory.stopAccessingSecurityScopedResource() } }

        let sourceImage = try ColorPaletteAnalyzer.loadUprightCGImage(from: sourceURL)
        try Task.checkCancellation()

        try FileManager.default.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)

        let stem = sanitizedStem(sourceURL.deletingPathExtension().lastPathComponent)
        let outputFolder = try createCollisionFreeSubfolder(
            in: destinationDirectory,
            baseFolderName: "\(stem)-\(preset.folderSuffix)"
        )

        var succeeded = false
        defer {
            if !succeeded {
                try? FileManager.default.removeItem(at: outputFolder)
            }
        }

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let sliceSpecs = specs(for: preset, baseName: stem)
        var producedURLs: [URL] = []
        producedURLs.reserveCapacity(sliceSpecs.count)

        for spec in sliceSpecs {
            try Task.checkCancellation()
            let rendered = try renderAspectFill(
                sourceImage: sourceImage,
                targetWidth: spec.width,
                targetHeight: spec.height,
                colorSpace: colorSpace,
                sliceName: spec.fileName
            )
            try Task.checkCancellation()
            let finalURL = try writePNGAtomically(
                image: rendered,
                fileName: spec.fileName,
                directory: outputFolder
            )
            producedURLs.append(finalURL)
        }

        succeeded = true
        return AssetSliceResult(outputDirectory: outputFolder, producedURLs: producedURLs)
    }

    private static func createCollisionFreeSubfolder(
        in parentDirectory: URL,
        baseFolderName: String
    ) throws -> URL {
        for attempt in 1...10_000 {
            let folderName = attempt == 1 ? baseFolderName : "\(baseFolderName)-\(attempt)"
            let candidate = parentDirectory.appending(path: folderName, directoryHint: .isDirectory)
            if mkdir(candidate.path(percentEncoded: false), 0o755) == 0 {
                return candidate
            }
            let code = errno
            if code == EEXIST {
                continue
            }
            throw ColorPaletteSlicerError.outputDirectoryFailed(parentDirectory.lastPathComponent)
        }
        throw ColorPaletteSlicerError.outputDirectoryFailed(parentDirectory.lastPathComponent)
    }

    private static func renderAspectFill(
        sourceImage: CGImage,
        targetWidth: Int,
        targetHeight: Int,
        colorSpace: CGColorSpace,
        sliceName: String
    ) throws -> CGImage {
        let cropRect = aspectFillCropRect(
            sourceWidth: sourceImage.width,
            sourceHeight: sourceImage.height,
            targetWidth: targetWidth,
            targetHeight: targetHeight
        )
        let fullRect = CGRect(x: 0, y: 0, width: sourceImage.width, height: sourceImage.height)
        let croppedImage: CGImage
        if cropRect != fullRect {
            guard let cropped = sourceImage.cropping(to: cropRect) else {
                throw ColorPaletteSlicerError.renderFailed(sliceName)
            }
            croppedImage = cropped
        } else {
            croppedImage = sourceImage
        }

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
            throw ColorPaletteSlicerError.renderFailed(sliceName)
        }

        context.interpolationQuality = .high
        context.draw(croppedImage, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        guard let output = context.makeImage() else {
            throw ColorPaletteSlicerError.renderFailed(sliceName)
        }
        return output
    }

    private static func aspectFillCropRect(
        sourceWidth: Int,
        sourceHeight: Int,
        targetWidth: Int,
        targetHeight: Int
    ) -> CGRect {
        let srcW = max(1, sourceWidth)
        let srcH = max(1, sourceHeight)
        let srcAspect = Double(srcW) / Double(srcH)
        let tgtAspect = Double(max(1, targetWidth)) / Double(max(1, targetHeight))

        let cropW: Int
        let cropH: Int
        if srcAspect > tgtAspect {
            cropH = srcH
            cropW = min(srcW, max(1, Int((Double(srcH) * tgtAspect).rounded())))
        } else {
            cropW = srcW
            cropH = min(srcH, max(1, Int((Double(srcW) / tgtAspect).rounded())))
        }
        let cropX = max(0, (srcW - cropW) / 2)
        let cropY = max(0, (srcH - cropH) / 2)
        return CGRect(x: cropX, y: cropY, width: cropW, height: cropH)
    }

    private static func writePNGAtomically(
        image: CGImage,
        fileName: String,
        directory: URL
    ) throws -> URL {
        let tempURL = directory.appending(path: ".\(fileName).partial-\(UUID().uuidString).png")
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
            throw ColorPaletteSlicerError.encodeFailed(fileName)
        }

        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw ColorPaletteSlicerError.encodeFailed(fileName)
        }

        guard
            let verifySource = CGImageSourceCreateWithURL(tempURL as CFURL, nil),
            CGImageSourceGetCount(verifySource) > 0
        else {
            throw ColorPaletteSlicerError.encodeFailed(fileName)
        }

        try Task.checkCancellation()

        let finalURL = directory.appending(path: fileName)
        do {
            try AtomicOutput.moveWithoutReplacing(tempURL, to: finalURL)
        } catch {
            throw ColorPaletteSlicerError.encodeFailed(fileName)
        }
        committed = true
        return finalURL
    }

    private static func sanitizedStem(_ raw: String) -> String {
        let replaced = raw.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = String(replaced.drop(while: { $0 == "." }))
        return stripped.isEmpty ? "Asset" : stripped
    }
}
