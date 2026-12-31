import AppCore
import CoreGraphics
import Foundation
import PhotosLibrary
import SwiftUI

/// Categories surfaced by the Photos Deep Hygiene scanner.
public enum PhotosDeepIssueKind: String, CaseIterable, Identifiable, Sendable {
    case blurry
    case darkPocket
    case overexposed
    case oldScreenshot

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .blurry: "Blurry Shot"
        case .darkPocket: "Dark / Pocket Shot"
        case .overexposed: "Overexposed"
        case .oldScreenshot: "Old Screenshot"
        }
    }

    public var shortTitle: String {
        switch self {
        case .blurry: "Blurry"
        case .darkPocket: "Dark / Pocket"
        case .overexposed: "Overexposed"
        case .oldScreenshot: "Old Screenshots"
        }
    }

    public var systemImage: String {
        switch self {
        case .blurry: "camera.aperture"
        case .darkPocket: "moon.fill"
        case .overexposed: "sun.max.fill"
        case .oldScreenshot: "rectangle.dashed.badge.record"
        }
    }

    public var tint: Color {
        switch self {
        case .blurry: .orange
        case .darkPocket: .indigo
        case .overexposed: .yellow
        case .oldScreenshot: .pink
        }
    }
}

/// Configurable thresholds and filters for a Photos Deep Hygiene scan.
public struct PhotosDeepScanOptions: Equatable, Hashable, Sendable {
    public static let screenshotMinAgeRange = 0...3650
    public static let blurThresholdRange = 2.0...120.0
    public static let darkLumaThresholdRange = 0.01...0.30
    public static let overexposedLumaThresholdRange = 0.75...0.99
    public static let maxAssetsRange = 1...5000

    public var includeBlurry: Bool
    public var includeDarkPocket: Bool
    public var includeOverexposed: Bool
    public var includeOldScreenshots: Bool
    public var excludeFavorites: Bool

    public var screenshotMinAgeDays: Int {
        didSet {
            let clamped = Self.clamp(screenshotMinAgeDays, to: Self.screenshotMinAgeRange)
            if clamped != screenshotMinAgeDays { screenshotMinAgeDays = clamped }
        }
    }

    public var blurThreshold: Double {
        didSet {
            let clamped = Self.clamp(blurThreshold, to: Self.blurThresholdRange)
            if clamped != blurThreshold { blurThreshold = clamped }
        }
    }

    public var darkLumaThreshold: Double {
        didSet {
            let clamped = Self.clamp(darkLumaThreshold, to: Self.darkLumaThresholdRange)
            if clamped != darkLumaThreshold { darkLumaThreshold = clamped }
        }
    }

    public var overexposedLumaThreshold: Double {
        didSet {
            let clamped = Self.clamp(overexposedLumaThreshold, to: Self.overexposedLumaThresholdRange)
            if clamped != overexposedLumaThreshold { overexposedLumaThreshold = clamped }
        }
    }

    public var maxAssetsToInspect: Int {
        didSet {
            let clamped = Self.clamp(maxAssetsToInspect, to: Self.maxAssetsRange)
            if clamped != maxAssetsToInspect { maxAssetsToInspect = clamped }
        }
    }

    public var hasAnyCategoryEnabled: Bool {
        includeBlurry || includeDarkPocket || includeOverexposed || includeOldScreenshots
    }

    public init(
        includeBlurry: Bool = true,
        includeDarkPocket: Bool = true,
        includeOverexposed: Bool = true,
        includeOldScreenshots: Bool = true,
        screenshotMinAgeDays: Int = 30,
        blurThreshold: Double = 18.0,
        darkLumaThreshold: Double = 0.08,
        overexposedLumaThreshold: Double = 0.94,
        excludeFavorites: Bool = true,
        maxAssetsToInspect: Int = 500
    ) {
        self.includeBlurry = includeBlurry
        self.includeDarkPocket = includeDarkPocket
        self.includeOverexposed = includeOverexposed
        self.includeOldScreenshots = includeOldScreenshots
        self.screenshotMinAgeDays = Self.clamp(screenshotMinAgeDays, to: Self.screenshotMinAgeRange)
        self.blurThreshold = Self.clamp(blurThreshold, to: Self.blurThresholdRange)
        self.darkLumaThreshold = Self.clamp(darkLumaThreshold, to: Self.darkLumaThresholdRange)
        self.overexposedLumaThreshold = Self.clamp(overexposedLumaThreshold, to: Self.overexposedLumaThresholdRange)
        self.excludeFavorites = excludeFavorites
        self.maxAssetsToInspect = Self.clamp(maxAssetsToInspect, to: Self.maxAssetsRange)
    }

    private static func clamp<T: Comparable>(_ value: T, to range: ClosedRange<T>) -> T {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

/// Pure CoreGraphics sharpness and luminance metrics computed from a small grayscale image buffer.
public struct PhotoImageQualityMetrics: Equatable, Sendable {
    private static let maxAnalysisDimension = 128

    /// Variance of the 4-neighbor discrete Laplacian (`4*c - l - r - u - d` on `0...255` pixel values).
    public let laplacianVariance: Double
    /// Mean normalized luminance in `[0, 1]`.
    public let meanLuminance: Double
    /// Standard deviation of normalized luminance in `[0, 1]`.
    public let luminanceStdDev: Double

    public init(laplacianVariance: Double, meanLuminance: Double, luminanceStdDev: Double) {
        self.laplacianVariance = laplacianVariance
        self.meanLuminance = meanLuminance
        self.luminanceStdDev = luminanceStdDev
    }

    /// Downscales `image` into an at-most 128x128 8-bit grayscale buffer and measures exposure and sharpness.
    public static func analyze(_ image: CGImage) -> PhotoImageQualityMetrics {
        autoreleasepool {
            let sourceWidth = image.width
            let sourceHeight = image.height
            guard sourceWidth > 0, sourceHeight > 0 else {
                return PhotoImageQualityMetrics(laplacianVariance: 0, meanLuminance: 0, luminanceStdDev: 0)
            }

            let maxSide = max(sourceWidth, sourceHeight)
            let scale = maxSide > maxAnalysisDimension ? Double(maxAnalysisDimension) / Double(maxSide) : 1.0
            let width = max(1, Int((Double(sourceWidth) * scale).rounded()))
            let height = max(1, Int((Double(sourceHeight) * scale).rounded()))

            var pixels = [UInt8](repeating: 0, count: width * height)
            let colorSpace = CGColorSpaceCreateDeviceGray()
            let rendered = pixels.withUnsafeMutableBytes { buffer -> Bool in
                guard
                    let baseAddress = buffer.baseAddress,
                    let context = CGContext(
                        data: baseAddress,
                        width: width,
                        height: height,
                        bitsPerComponent: 8,
                        bytesPerRow: width,
                        space: colorSpace,
                        bitmapInfo: CGImageAlphaInfo.none.rawValue
                    )
                else {
                    return false
                }
                context.interpolationQuality = .medium
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }

            guard rendered, !pixels.isEmpty else {
                return PhotoImageQualityMetrics(laplacianVariance: 0, meanLuminance: 0, luminanceStdDev: 0)
            }

            let pixelCount = Double(pixels.count)
            var lumaSum: Double = 0
            var lumaSumSquares: Double = 0
            for value in pixels {
                let normalized = Double(value) / 255.0
                lumaSum += normalized
                lumaSumSquares += normalized * normalized
            }
            let meanLuminance = lumaSum / pixelCount
            let lumaVariance = max(0, (lumaSumSquares / pixelCount) - (meanLuminance * meanLuminance))
            let luminanceStdDev = lumaVariance.squareRoot()

            var lapSum: Double = 0
            var lapSumSquares: Double = 0
            var lapSamples = 0
            if width >= 3 && height >= 3 {
                for y in 1..<(height - 1) {
                    let row = y * width
                    let upRow = (y - 1) * width
                    let downRow = (y + 1) * width
                    for x in 1..<(width - 1) {
                        let center = Int(pixels[row + x]) * 4
                        let neighbors =
                            Int(pixels[row + x - 1])
                            + Int(pixels[row + x + 1])
                            + Int(pixels[upRow + x])
                            + Int(pixels[downRow + x])
                        let lap = Double(center - neighbors)
                        lapSum += lap
                        lapSumSquares += lap * lap
                        lapSamples += 1
                    }
                }
            }

            let laplacianVariance: Double
            if lapSamples > 0 {
                let sampleCount = Double(lapSamples)
                let lapMean = lapSum / sampleCount
                laplacianVariance = max(0, (lapSumSquares / sampleCount) - (lapMean * lapMean))
            } else {
                laplacianVariance = 0
            }

            return PhotoImageQualityMetrics(
                laplacianVariance: laplacianVariance,
                meanLuminance: meanLuminance,
                luminanceStdDev: luminanceStdDev
            )
        }
    }
}

/// One photo flagged by the Photos Deep Hygiene scanner.
public struct PhotosDeepHygieneFinding: Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: PhotosDeepIssueKind
    public let fileName: String
    public let byteSize: Int64
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let creationDate: Date?
    public let sharpnessScore: Double
    public let meanLuminance: Double
    public let reason: String

    public init(
        id: String,
        kind: PhotosDeepIssueKind,
        fileName: String,
        byteSize: Int64,
        pixelWidth: Int,
        pixelHeight: Int,
        creationDate: Date?,
        sharpnessScore: Double,
        meanLuminance: Double,
        reason: String
    ) {
        self.id = id
        self.kind = kind
        self.fileName = fileName
        self.byteSize = byteSize
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.creationDate = creationDate
        self.sharpnessScore = sharpnessScore
        self.meanLuminance = meanLuminance
        self.reason = reason
    }
}

/// Summary and findings produced by `PhotosDeepHygieneScanner.scan`.
public struct PhotosDeepHygieneReport: Equatable, Sendable {
    public let totalAssetsInLibrary: Int
    public let inspectedPhotoCount: Int
    public let skippedFavoritesCount: Int
    public let findings: [PhotosDeepHygieneFinding]

    public init(
        totalAssetsInLibrary: Int,
        inspectedPhotoCount: Int,
        skippedFavoritesCount: Int,
        findings: [PhotosDeepHygieneFinding]
    ) {
        self.totalAssetsInLibrary = totalAssetsInLibrary
        self.inspectedPhotoCount = inspectedPhotoCount
        self.skippedFavoritesCount = skippedFavoritesCount
        self.findings = findings
    }

    public var totalReclaimableBytes: Int64 {
        findings.reduce(0) { $0 + $1.byteSize }
    }

    public func count(for kind: PhotosDeepIssueKind) -> Int {
        findings.count { $0.kind == kind }
    }

    public func bytes(for kind: PhotosDeepIssueKind) -> Int64 {
        findings.reduce(0) { $0 + ($1.kind == kind ? $1.byteSize : 0) }
    }

    public func findings(for kind: PhotosDeepIssueKind?) -> [PhotosDeepHygieneFinding] {
        guard let kind else { return findings }
        return findings.filter { $0.kind == kind }
    }
}

/// Progress update emitted while scanning Photos library thumbnails.
public struct PhotosDeepScanProgress: Equatable, Sendable {
    public let completed: Int
    public let total: Int
    public let fraction: Double

    public init(completed: Int, total: Int) {
        self.completed = max(0, completed)
        self.total = max(0, total)
        self.fraction = total > 0 ? min(1.0, max(0.0, Double(completed) / Double(total))) : 0.0
    }

    public init(completed: Int, total: Int, fraction: Double) {
        self.completed = max(0, completed)
        self.total = max(0, total)
        self.fraction = min(1.0, max(0.0, fraction))
    }
}

/// Offline Photos library scanner that inspects metadata and lightweight thumbnails without downloading originals
/// from iCloud, flagging blurry shots, dark/pocket frames, overexposed photos, and old screenshots.
public enum PhotosDeepHygieneScanner: Sendable {
    private static let thumbnailRequestSize = CGSize(width: 256, height: 256)
    private static let flatLuminanceStdDevCeiling = 0.08
    private static let secondsPerDay = 86_400.0
    private static let screenshotPrefixes = [
        "screenshot",
        "screen shot",
        "bildschirmfoto",
        "capture d",
    ]

    /// Returns `true` when Photos marks the asset as a screenshot or its filename matches a known screenshot prefix.
    public static func isScreenshot(_ asset: PhotoAsset, fileName: String) -> Bool {
        if asset.subtypes.contains(.screenshot) {
            return true
        }
        let resolved = (fileName.isEmpty ? asset.originalFileName : fileName).lowercased()
        return screenshotPrefixes.contains { resolved.hasPrefix($0) }
    }

    /// Scans image assets using local metadata and 256x256 thumbnails only (never downloads full-resolution iCloud
    /// originals).
    @concurrent
    public static func scan(
        store: any PhotoStore,
        options: PhotosDeepScanOptions = PhotosDeepScanOptions(),
        referenceDate: Date = Date(),
        onProgress: @escaping @Sendable (PhotosDeepScanProgress) -> Void = { _ in }
    ) async throws -> PhotosDeepHygieneReport {
        try Task.checkCancellation()
        let allAssets = try await store.mediaAssets()
        try Task.checkCancellation()

        var eligiblePhotos: [PhotoAsset] = []
        var skippedFavoritesCount = 0
        for asset in allAssets where asset.mediaKind == .image && !asset.isHidden {
            if options.excludeFavorites && asset.isFavorite {
                skippedFavoritesCount += 1
                continue
            }
            eligiblePhotos.append(asset)
        }

        guard options.hasAnyCategoryEnabled else {
            return PhotosDeepHygieneReport(
                totalAssetsInLibrary: allAssets.count,
                inspectedPhotoCount: 0,
                skippedFavoritesCount: skippedFavoritesCount,
                findings: []
            )
        }

        let candidates = Array(eligiblePhotos.prefix(options.maxAssetsToInspect))
        let missingDetailIDs = candidates.filter(\.needsResourceDetails).map(\.id)
        let detailsMap = missingDetailIDs.isEmpty ? [:] : await store.resourceDetails(for: missingDetailIDs)
        try Task.checkCancellation()

        let needsThumbnailAnalysis = options.includeDarkPocket || options.includeOverexposed || options.includeBlurry
        let minAgeSeconds = Double(options.screenshotMinAgeDays) * secondsPerDay
        let total = candidates.count

        if total > 0 {
            onProgress(PhotosDeepScanProgress(completed: 0, total: total))
        }

        var findings: [PhotosDeepHygieneFinding] = []
        var inspectedPhotoCount = 0

        for (index, asset) in candidates.enumerated() {
            try Task.checkCancellation()

            let detail = detailsMap[asset.id]
            let rawName = detail?.originalFileName ?? asset.originalFileName
            let fileName = rawName.isEmpty ? "Photo" : rawName
            let primarySize = detail?.originalByteSize ?? asset.originalByteSize ?? 0
            let pairedVideoSize = detail?.pairedVideoByteSize ?? asset.pairedVideoByteSize ?? 0
            let byteSize = primarySize + pairedVideoSize
            let pixelWidth = Int(asset.pixelSize.width)
            let pixelHeight = Int(asset.pixelSize.height)

            if options.includeOldScreenshots,
                isScreenshot(asset, fileName: rawName),
                let creationDate = asset.creationDate
            {
                let ageSeconds = referenceDate.timeIntervalSince(creationDate)
                if ageSeconds >= minAgeSeconds {
                    let ageDays = max(0, Int((ageSeconds / secondsPerDay).rounded(.down)))
                    let dayWord = ageDays == 1 ? "day" : "days"
                    findings.append(
                        PhotosDeepHygieneFinding(
                            id: asset.id,
                            kind: .oldScreenshot,
                            fileName: fileName,
                            byteSize: byteSize,
                            pixelWidth: pixelWidth,
                            pixelHeight: pixelHeight,
                            creationDate: creationDate,
                            sharpnessScore: 0,
                            meanLuminance: 0,
                            reason: "Screenshot taken \(ageDays) \(dayWord) ago"
                        ))
                    inspectedPhotoCount += 1
                    onProgress(PhotosDeepScanProgress(completed: index + 1, total: total))
                    continue
                }
            }

            if needsThumbnailAnalysis,
                let thumbnail = await store.thumbnail(for: asset.id, size: thumbnailRequestSize)
            {
                try Task.checkCancellation()
                let metrics = PhotoImageQualityMetrics.analyze(thumbnail)

                if let finding = classify(
                    asset: asset,
                    fileName: fileName,
                    byteSize: byteSize,
                    pixelWidth: pixelWidth,
                    pixelHeight: pixelHeight,
                    metrics: metrics,
                    options: options
                ) {
                    findings.append(finding)
                }
            }

            inspectedPhotoCount += 1
            onProgress(PhotosDeepScanProgress(completed: index + 1, total: total))
        }

        findings.sort { lhs, rhs in
            if lhs.byteSize != rhs.byteSize {
                return lhs.byteSize > rhs.byteSize
            }
            switch (lhs.creationDate, rhs.creationDate) {
            case (let l?, let r?) where l != r:
                return l < r
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                return lhs.id < rhs.id
            }
        }

        return PhotosDeepHygieneReport(
            totalAssetsInLibrary: allAssets.count,
            inspectedPhotoCount: inspectedPhotoCount,
            skippedFavoritesCount: skippedFavoritesCount,
            findings: findings
        )
    }

    /// Moves user-confirmed asset identifiers to Photos' Recently Deleted album via `PhotoStore.deleteAssets`.
    public static func deleteSelected(ids: [String], store: any PhotoStore) async throws {
        guard !ids.isEmpty else { return }
        try await store.deleteAssets(ids: ids)
    }

    private static func classify(
        asset: PhotoAsset,
        fileName: String,
        byteSize: Int64,
        pixelWidth: Int,
        pixelHeight: Int,
        metrics: PhotoImageQualityMetrics,
        options: PhotosDeepScanOptions
    ) -> PhotosDeepHygieneFinding? {
        if options.includeDarkPocket,
            metrics.meanLuminance <= options.darkLumaThreshold,
            metrics.luminanceStdDev <= flatLuminanceStdDevCeiling
        {
            let brightnessPct = Int((metrics.meanLuminance * 100.0).rounded())
            return PhotosDeepHygieneFinding(
                id: asset.id,
                kind: .darkPocket,
                fileName: fileName,
                byteSize: byteSize,
                pixelWidth: pixelWidth,
                pixelHeight: pixelHeight,
                creationDate: asset.creationDate,
                sharpnessScore: metrics.laplacianVariance,
                meanLuminance: metrics.meanLuminance,
                reason: "Very dark frame (\(brightnessPct)% brightness)"
            )
        }

        if options.includeOverexposed,
            metrics.meanLuminance >= options.overexposedLumaThreshold,
            metrics.luminanceStdDev <= flatLuminanceStdDevCeiling
        {
            let brightnessPct = Int((metrics.meanLuminance * 100.0).rounded())
            return PhotosDeepHygieneFinding(
                id: asset.id,
                kind: .overexposed,
                fileName: fileName,
                byteSize: byteSize,
                pixelWidth: pixelWidth,
                pixelHeight: pixelHeight,
                creationDate: asset.creationDate,
                sharpnessScore: metrics.laplacianVariance,
                meanLuminance: metrics.meanLuminance,
                reason: "Washed-out frame (\(brightnessPct)% brightness)"
            )
        }

        if options.includeBlurry, metrics.laplacianVariance < options.blurThreshold {
            let sharpnessText = String(format: "%.1f", metrics.laplacianVariance)
            return PhotosDeepHygieneFinding(
                id: asset.id,
                kind: .blurry,
                fileName: fileName,
                byteSize: byteSize,
                pixelWidth: pixelWidth,
                pixelHeight: pixelHeight,
                creationDate: asset.creationDate,
                sharpnessScore: metrics.laplacianVariance,
                meanLuminance: metrics.meanLuminance,
                reason: "Low edge sharpness (score \(sharpnessText))"
            )
        }

        return nil
    }
}
