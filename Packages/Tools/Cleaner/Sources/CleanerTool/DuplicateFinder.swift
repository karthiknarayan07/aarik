import AppCore
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// File item evaluated for duplicates, similarity, resolution, and sharpness.
public struct CleanableFileItem: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { url.standardizedFileURL.path }
    public let url: URL
    public let fileSize: Int64
    public let creationDate: Date?
    public let pixelCount: Int
    public let sharpnessScore: Double
    public let isVisualMedia: Bool

    public var name: String { url.lastPathComponent }

    public init(
        url: URL,
        fileSize: Int64,
        creationDate: Date?,
        pixelCount: Int,
        sharpnessScore: Double,
        isVisualMedia: Bool
    ) {
        self.url = url
        self.fileSize = fileSize
        self.creationDate = creationDate
        self.pixelCount = pixelCount
        self.sharpnessScore = sharpnessScore
        self.isVisualMedia = isVisualMedia
    }
}

/// Reason a group was clustered together.
public enum DuplicateClusterKind: String, Sendable, Equatable {
    case exactCopy = "Exact Copies"
    case visualMatch = "Similar / Burst"
}

/// A cluster of exact copies or visually similar images with one recommended keeper.
public struct DuplicateCluster: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let kind: DuplicateClusterKind
    public let items: [CleanableFileItem]
    public let recommendedKeepID: String

    public init(id: UUID = UUID(), kind: DuplicateClusterKind, items: [CleanableFileItem], recommendedKeepID: String) {
        self.id = id
        self.kind = kind
        self.items = items
        self.recommendedKeepID = recommendedKeepID
    }

    /// Reclaimable bytes assuming the recommended keeper stays untouched.
    public var estimatedSavingsBytes: Int64 {
        items.filter { $0.id != recommendedKeepID }.reduce(0) { $0 + $1.fileSize }
    }
}

/// Result returned from Trash/Recently Deleted cleanup.
public struct TrashBatchSummary: Equatable, Sendable {
    public let movedCount: Int
    public let reclaimedBytes: Int64
    public let destinationURLs: [URL]

    public var statusText: String {
        let formatted = ByteCountFormatter.string(fromByteCount: reclaimedBytes, countStyle: .file)
        return movedCount == 1
            ? "Moved 1 file (\(formatted)) to Trash."
            : "Moved \(movedCount) files (\(formatted)) to Trash."
    }
}

/// Scans folders or file sets for byte-identical duplicates and visually similar burst shots using SHA-256 and
/// Apple Vision feature prints, ranking candidates by resolution and spatial sharpness.
public enum DuplicateFinder {
    private static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tiff", "tif", "webp"]

    private struct SizeCandidate: Sendable {
        let size: Int64
        let url: URL
    }

    private struct DuplicateDigestKey: Hashable, Sendable {
        let size: Int64
        let digest: String
    }

    /// Finds exact byte duplicates and (when sensitivity != `.exactOnly`) Vision feature-print visual clusters,
    /// hashing same-size candidates in bounded parallel via `StudioBatchExecutor.mapResilient`.
    @concurrent
    public static func scan(
        urls: [URL],
        sensitivity: SimilaritySensitivity = .balanced,
        policy: StudioBatchPolicy = .recommended(),
        checkpoint: @escaping @Sendable () throws -> Void = { try Task.checkCancellation() }
    ) async throws -> [DuplicateCluster] {
        let allFiles = expandFiles(urls)
        try checkpoint()

        var sizeBuckets: [Int64: [URL]] = [:]
        for file in allFiles {
            if let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init), size > 0 {
                sizeBuckets[size, default: []].append(file)
            }
        }

        // Phase 1: Exact byte-identical duplicates (only hash sizes shared by 2+ files in bounded parallel).
        let hashCandidates: [SizeCandidate] = sizeBuckets
            .filter { $0.value.count >= 2 }
            .sorted { $0.key > $1.key }
            .flatMap { size, candidates in
                candidates
                    .sorted { $0.standardizedFileURL.path < $1.standardizedFileURL.path }
                    .map { SizeCandidate(size: size, url: $0) }
            }

        var clusters: [DuplicateCluster] = []
        var assignedPaths = Set<String>()

        if !hashCandidates.isEmpty {
            try checkpoint()
            let hashOutcomes = try await StudioBatchExecutor.mapResilient(
                hashCandidates,
                policy: policy
            ) { _, candidate in
                try checkpoint()
                try Task.checkCancellation()
                return try sha256Hex(of: candidate.url)
            }
            try checkpoint()

            var byKey: [DuplicateDigestKey: [URL]] = [:]
            var keyOrder: [DuplicateDigestKey] = []
            for (candidate, outcome) in zip(hashCandidates, hashOutcomes) {
                guard let digest = outcome.value else { continue }
                let key = DuplicateDigestKey(size: candidate.size, digest: digest)
                if byKey[key] == nil {
                    keyOrder.append(key)
                }
                byKey[key, default: []].append(candidate.url)
            }

            for key in keyOrder {
                guard let matches = byKey[key], matches.count >= 2 else { continue }
                try checkpoint()
                let evaluated = matches.map { url in
                    autoreleasepool { evaluateFile(url) }
                }
                let keeper = chooseKeeper(from: evaluated)
                clusters.append(
                    DuplicateCluster(
                        kind: .exactCopy,
                        items: sortedClusterItems(evaluated, keeperID: keeper.id),
                        recommendedKeepID: keeper.id
                    )
                )
                for item in evaluated { assignedPaths.insert(item.id) }
            }
        }

        // Phase 2: Visually similar / burst photos via `VNGenerateImageFeaturePrintRequest`.
        if sensitivity != .exactOnly {
            let unassignedImages = allFiles.filter { url in
                !assignedPaths.contains(url.standardizedFileURL.path)
                    && imageExtensions.contains(url.pathExtension.lowercased())
            }

            var features: [(item: CleanableFileItem, print: ImageFingerprint)] = []
            for imageURL in unassignedImages {
                try checkpoint()
                if let observation = autoreleasepool(invoking: { fingerprint(for: imageURL) }) {
                    let evaluated = autoreleasepool { evaluateFile(imageURL) }
                    features.append((evaluated, observation))
                }
            }

            let threshold = sensitivity.maxFeatureDistance
            let maxHamming = sensitivity.maxPerceptualHammingDistance
            var used = Set<Int>()
            for i in features.indices where !used.contains(i) {
                try checkpoint()
                var groupIndices = [i]
                for j in (i + 1)..<features.count where !used.contains(j) {
                    if features[i].print.isSimilar(
                        to: features[j].print, visionThreshold: threshold, maxHammingDistance: maxHamming)
                    {
                        groupIndices.append(j)
                    }
                }
                if groupIndices.count >= 2 {
                    for idx in groupIndices { used.insert(idx) }
                    let evaluated = groupIndices.map { features[$0].item }
                    let keeper = chooseKeeper(from: evaluated)
                    clusters.append(
                        DuplicateCluster(
                            kind: .visualMatch,
                            items: sortedClusterItems(evaluated, keeperID: keeper.id),
                            recommendedKeepID: keeper.id
                        )
                    )
                }
            }
        }

        return clusters.sorted { lhs, rhs in
            if lhs.estimatedSavingsBytes != rhs.estimatedSavingsBytes {
                return lhs.estimatedSavingsBytes > rhs.estimatedSavingsBytes
            }
            return lhs.recommendedKeepID < rhs.recommendedKeepID
        }
    }

    // MARK: - Sharpness & Selection Helpers

    /// Ranks highest resolution first, then spatial sharpness score, then earliest creation date, then byte size.
    static func chooseKeeper(from items: [CleanableFileItem]) -> CleanableFileItem {
        items.max { lhs, rhs in
            if lhs.pixelCount != rhs.pixelCount { return lhs.pixelCount < rhs.pixelCount }
            let lhsSharp = Int((lhs.sharpnessScore * 100).rounded())
            let rhsSharp = Int((rhs.sharpnessScore * 100).rounded())
            if lhsSharp != rhsSharp { return lhsSharp < rhsSharp }
            let lDate = lhs.creationDate ?? .distantFuture
            let rDate = rhs.creationDate ?? .distantFuture
            if lDate != rDate { return lDate > rDate }
            if lhs.fileSize != rhs.fileSize { return lhs.fileSize < rhs.fileSize }
            return lhs.id > rhs.id
        } ?? items[0]
    }

    private static func sortedClusterItems(_ items: [CleanableFileItem], keeperID: String) -> [CleanableFileItem] {
        items.sorted { lhs, rhs in
            if lhs.id == keeperID { return true }
            if rhs.id == keeperID { return false }
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            return lhs.id < rhs.id
        }
    }

    static func evaluateFile(_ url: URL) -> CleanableFileItem {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey])
        let size = Int64(values?.fileSize ?? 0)
        let created = values?.creationDate
        let isImage = imageExtensions.contains(url.pathExtension.lowercased())

        var pixels = 0
        var sharpness = 0.0
        if isImage, let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
            if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
                let w = (props[kCGImagePropertyPixelWidth] as? Int) ?? 0
                let h = (props[kCGImagePropertyPixelHeight] as? Int) ?? 0
                pixels = w * h
            }
            sharpness = computeSharpnessScore(source: source)
        }

        return CleanableFileItem(
            url: url,
            fileSize: size,
            creationDate: created,
            pixelCount: pixels,
            sharpnessScore: sharpness,
            isVisualMedia: isImage)
    }

    /// Computes edge/gradient energy density on a 128px grayscale thumbnail; crisp shots score significantly higher
    /// than blurred/out-of-focus burst frames.
    static func computeSharpnessScore(source: CGImageSource) -> Double {
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 128,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else { return 0 }
        let width = thumb.width
        let height = thumb.height
        guard width >= 4, height >= 4 else { return 0 }

        var pixels = [UInt8](repeating: 0, count: width * height)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard
            let ctx = CGContext(
                data: &pixels,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            )
        else { return 0 }

        ctx.draw(thumb, in: CGRect(x: 0, y: 0, width: width, height: height))

        var totalLaplacian: Double = 0
        var samples = 0
        for y in 1..<(height - 1) {
            let row = y * width
            for x in 1..<(width - 1) {
                let center = Int(pixels[row + x]) * 4
                let neighbors =
                    Int(pixels[row + x - 1]) + Int(pixels[row + x + 1])
                    + Int(pixels[(y - 1) * width + x]) + Int(pixels[(y + 1) * width + x])
                let lap = abs(center - neighbors)
                totalLaplacian += Double(lap * lap)
                samples += 1
            }
        }
        guard samples > 0 else { return 0 }
        return totalLaplacian / Double(samples)
    }

    private enum ImageFingerprint {
        case vision(VNFeaturePrintObservation)
        case dHash(UInt64)

        func isSimilar(to other: ImageFingerprint, visionThreshold: Float, maxHammingDistance: Int) -> Bool {
            switch (self, other) {
            case (.vision(let a), .vision(let b)):
                var distance: Float = .greatestFiniteMagnitude
                try? a.computeDistance(&distance, to: b)
                return distance <= visionThreshold
            case (.dHash(let a), .dHash(let b)):
                return (a ^ b).nonzeroBitCount <= maxHammingDistance
            default:
                return false
            }
        }
    }

    private static func fingerprint(for url: URL) -> ImageFingerprint? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceThumbnailMaxPixelSize: 512,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }

        let request = VNGenerateImageFeaturePrintRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([request])
        if let observation = request.results?.first {
            return .vision(observation)
        }
        return differenceHash(of: image).map { .dHash($0) }
    }

    /// 64-bit perceptual difference hash (9x8 grayscale horizontal gradients), used when Vision feature-print
    /// compute context is unavailable (e.g. headless Simulator).
    private static func differenceHash(of image: CGImage) -> UInt64? {
        let w = 9
        let h = 8
        var pixels = [UInt8](repeating: 0, count: w * h)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard
            let ctx = CGContext(
                data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                space: colorSpace, bitmapInfo: CGImageAlphaInfo.none.rawValue
            )
        else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        var hash: UInt64 = 0
        var bit = 0
        for row in 0..<h {
            let offset = row * w
            for col in 0..<8 {
                if pixels[offset + col] > pixels[offset + col + 1] {
                    hash |= (1 << bit)
                }
                bit += 1
            }
        }
        return hash
    }

    static func sha256Hex(of url: URL) throws -> String {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            try Task.checkCancellation()
            let chunk = try autoreleasepool {
                try handle.read(upToCount: 256 * 1024) ?? Data()
            }
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func expandFiles(_ roots: [URL]) -> [URL] {
        var result: [URL] = []
        var seen = Set<String>()
        let fm = FileManager.default

        for root in roots {
            let accessed = root.startAccessingSecurityScopedResource()
            defer { if accessed { root.stopAccessingSecurityScopedResource() } }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: root.path, isDirectory: &isDir) else { continue }
            if !isDir.boolValue {
                let path = root.standardizedFileURL.path
                if seen.insert(path).inserted { result.append(root) }
                continue
            }
            if let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) {
                for case let url as URL in enumerator {
                    let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                    if vals?.isDirectory == true || vals?.isPackage == true { continue }
                    let path = url.standardizedFileURL.path
                    if seen.insert(path).inserted { result.append(url) }
                }
            }
        }
        return result
    }
}
