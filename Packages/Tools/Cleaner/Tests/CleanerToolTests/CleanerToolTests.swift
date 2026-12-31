import AppCore
import CoreGraphics
import Foundation
import ImageIO
import MediaTestSupport
import PhotosLibrary
import Synchronization
import Testing
import UniformTypeIdentifiers

@testable import CleanerTool

private final class RecordingTrasher: FileTrasher, Sendable {
    let trashDirectory: URL
    let trashed = Mutex<[URL]>([])

    init(trashDirectory: URL) {
        self.trashDirectory = trashDirectory
        try? FileManager.default.createDirectory(at: trashDirectory, withIntermediateDirectories: true)
    }

    func moveToTrash(_ url: URL) throws -> URL {
        let dest = trashDirectory.appending(path: url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: dest)
        trashed.withLock { $0.append(url) }
        return dest
    }
}

private func makeTempDir() throws -> URL {
    let dir = URL.temporaryDirectory.appending(path: "cleaner-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func makeDetailedPNG(at url: URL, width: Int, height: Int, sharpPattern: Bool) throws {
    let cs = CGColorSpaceCreateDeviceRGB()
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            let offset = (y * width + x) * 4
            if sharpPattern {
                // High-frequency alternating checkerboard creates crisp Laplacian gradient edges.
                let bright: UInt8 = ((x / 4 + y / 4) % 2 == 0) ? 240 : 20
                pixels[offset] = bright
                pixels[offset + 1] = bright
                pixels[offset + 2] = bright
            } else {
                // Uniform smooth gradient scores near-zero spatial variance.
                let gray = UInt8((x * 200) / max(1, width))
                pixels[offset] = gray
                pixels[offset + 1] = gray
                pixels[offset + 2] = gray
            }
            pixels[offset + 3] = 255
        }
    }
    let ctx = try #require(
        CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let img = try #require(ctx.makeImage())
    let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, img, nil)
    #expect(CGImageDestinationFinalize(dest))
}

private func makePhotoScene(at url: URL, width: Int, height: Int, format: UTType) throws {
    let cs = CGColorSpaceCreateDeviceRGB()
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            let offset = (y * width + x) * 4
            // Asymmetric gradient + horizon scene invariant to resizing & recompression.
            let nx = Double(x) / Double(max(1, width))
            let ny = Double(y) / Double(max(1, height))
            let base = ny < 0.5 ? (180.0 - nx * 120.0) : (40.0 + nx * 160.0)
            let v = UInt8(max(0, min(255, base)))
            pixels[offset] = v
            pixels[offset + 1] = UInt8(max(0, min(255, Int(base * 0.8))))
            pixels[offset + 2] = UInt8(max(0, min(255, 255 - Int(base * 0.5))))
            pixels[offset + 3] = 255
        }
    }
    let ctx = try #require(
        CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let img = try #require(ctx.makeImage())
    let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, format.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, img, nil)
    #expect(CGImageDestinationFinalize(dest))
}

@Suite struct CleanerToolTests {
    @Test func catalogIncludesAllActionsWithDistinctIDs() {
        let tool = CleanerTool()
        #expect(tool.id == "cleaner")
        #expect(CleanerAction.allCases.count == 6)
        #expect(Set(CleanerAction.allCases.map(\.id)).count == 6)
        #expect(CleanerAction.from(page: "folderDiff") == .folderDiff)
        #expect(CleanerAction.from(page: "organizeFolder") == .organizeFolder)
        #expect(CleanerAction.from(page: "photosDeepHygiene") == .photosDeepHygiene)
    }

    @Test func exactDuplicateFinderGroupsIdenticalCopiesAndIgnoresUniqueFiles() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let original = dir.appending(path: "doc.bin")
        let duplicate = dir.appending(path: "doc-copy.bin")
        let unique = dir.appending(path: "other.bin")

        let payload = Data(repeating: 0xAB, count: 4096)
        try payload.write(to: original)
        try payload.write(to: duplicate)
        try Data(repeating: 0xCD, count: 4096).write(to: unique)

        let clusters = try await DuplicateFinder.scan(urls: [dir], sensitivity: .exactOnly)
        #expect(clusters.count == 1)
        #expect(clusters[0].kind == .exactCopy)
        #expect(clusters[0].items.count == 2)
        #expect(clusters[0].estimatedSavingsBytes == 4096)
    }

    @Test func sharpnessScorerPrefersHigherResolutionOrSharperCopy() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sharp = dir.appending(path: "sharp.png")
        let blurry = dir.appending(path: "blurry.png")
        try makeDetailedPNG(at: sharp, width: 120, height: 120, sharpPattern: true)
        try makeDetailedPNG(at: blurry, width: 120, height: 120, sharpPattern: false)

        let sharpItem = DuplicateFinder.evaluateFile(sharp)
        let blurryItem = DuplicateFinder.evaluateFile(blurry)
        #expect(sharpItem.sharpnessScore > blurryItem.sharpnessScore)

        let picked = DuplicateFinder.chooseKeeper(from: [blurryItem, sharpItem])
        #expect(picked.id == sharpItem.id)
    }

    @Test func folderClutterScannerIdentifiesScreenshotsRecordingsAndLargeFiles() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let shot = dir.appending(path: "Screenshot 2026-10-01.png")
        let rec = dir.appending(path: "Screen Recording 2026-10-02.mov")
        let large = dir.appending(path: "archive.dat")
        let small = dir.appending(path: "tiny.txt")

        try makeDetailedPNG(at: shot, width: 64, height: 64, sharpPattern: false)
        try Data(repeating: 1, count: 2048).write(to: rec)
        try Data(repeating: 2, count: 1_200_000).write(to: large)
        try Data("hi".utf8).write(to: small)

        let findings = try await FolderClutterScanner.scan(
            urls: [dir],
            minLargeFileBytes: ClutterSizeThreshold.mb1.rawValue,
            includeScreenshots: true,
            includeScreenRecordings: true)

        #expect(findings.count == 3)
        #expect(findings.contains { $0.name == large.lastPathComponent && $0.category == .largeFile })
        #expect(findings.contains { $0.name == shot.lastPathComponent && $0.category == .oldScreenshot })
        #expect(findings.contains { $0.name == rec.lastPathComponent && $0.category == .screenRecording })
        #expect(!findings.contains { $0.name == small.lastPathComponent })
    }

    @Test func visualSimilarityGroupsDifferentEncodingsOfSameImage() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let highRes = dir.appending(path: "burst-1.png")
        let lowerRes = dir.appending(path: "burst-2.jpg")
        try makePhotoScene(at: highRes, width: 160, height: 120, format: .png)
        try makePhotoScene(at: lowerRes, width: 120, height: 90, format: .jpeg)

        let clusters = try await DuplicateFinder.scan(urls: [dir], sensitivity: .balanced)
        #expect(clusters.count == 1)
        let first = try #require(clusters.first)
        #expect(first.kind == .visualMatch)
        #expect(first.items.count == 2)
        // Picks higher pixel resolution copy automatically.
        #expect(URL(filePath: first.recommendedKeepID).lastPathComponent == "burst-1.png")
    }

    @MainActor
    @Test func modelEnforcesKeeperGuardrailAndUsesFakeTrasherSafely() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let a = dir.appending(path: "photo_a.png")
        let b = dir.appending(path: "photo_b.png")
        try makeDetailedPNG(at: a, width: 96, height: 96, sharpPattern: true)
        try Data(contentsOf: a).write(to: b)

        let fakeTrasher = RecordingTrasher(trashDirectory: dir.appending(path: "trash", directoryHint: .isDirectory))
        let workspace = CleanerWorkspace(trasher: fakeTrasher)
        let model = workspace.model(for: .duplicates)
        model.sensitivity = .exactOnly
        model.addLocations([dir])
        model.startScan()

        for _ in 0..<40 where model.isWorking {
            try await Task.sleep(for: .milliseconds(50))
        }

        #expect(model.clusters.count == 1)
        let cluster = try #require(model.clusters.first)
        // Best pick stays kept while duplicate is marked by default.
        #expect(model.markedForTrashIDs.count == 1)
        #expect(!model.markedForTrashIDs.contains(cluster.recommendedKeepID))

        // Trying to also mark the recommended keeper is blocked so both copies are never lost together.
        model.toggleTrashMark(itemID: cluster.recommendedKeepID)
        #expect(!model.markedForTrashIDs.contains(cluster.recommendedKeepID))
        #expect(model.error != nil)

        // Confirming moves ONLY the marked duplicate via FileTrasher and preserves the kept file!
        model.moveMarkedToTrash()
        for _ in 0..<40 where model.isWorking {
            try await Task.sleep(for: .milliseconds(50))
        }

        #expect(model.lastTrashSummary?.movedCount == 1)
        #expect(fakeTrasher.trashed.withLock { $0.count } == 1)
        #expect(FileManager.default.fileExists(atPath: cluster.recommendedKeepID))
    }

    @Test func photosHygieneAuditMeasuresLivePhotoAnd4KVideoBloatWithoutTouchingLibrary() async throws {
        let videoAsset = PhotoAsset(
            id: "vid-1", mediaKind: .video, pixelSize: CGSize(width: 3840, height: 2160), duration: 30,
            originalFileName: "IMG_4K.MOV", originalByteSize: 120_000_000)
        let liveAsset = PhotoAsset(
            id: "live-1", mediaKind: .image, pixelSize: CGSize(width: 4032, height: 3024),
            subtypes: [.livePhoto], originalFileName: "IMG_LIVE.HEIC",
            originalByteSize: 2_500_000, pairedVideoByteSize: 4_500_000)
        let rawAsset = PhotoAsset(
            id: "raw-1", mediaKind: .image, pixelSize: CGSize(width: 4032, height: 3024),
            subtypes: [.rawPhoto], originalFileName: "IMG_RAW.DNG", originalByteSize: 28_000_000)
        let fakeStore = FakePhotoStore(assets: [videoAsset, liveAsset, rawAsset])

        let report = try await PhotosHygieneAuditor.audit(store: fakeStore)
        #expect(report.totalAssetsScanned == 3)
        #expect(report.largeVideosCount == 1)
        #expect(report.largeVideosBytes == 120_000_000)
        #expect(report.livePhotosCount == 1)
        #expect(report.livePhotoPairedVideoBytes == 4_500_000)
        #expect(report.rawPhotosCount == 1)
        #expect(report.findings.count == 3)
    }

    @Test(.timeLimit(.minutes(1)))
    func duplicateFinderParallelHashingIsDeterministicAcrossDuplicateBasenames() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let folderA = dir.appending(path: "folder-a", directoryHint: .isDirectory)
        let folderB = dir.appending(path: "folder-b", directoryHint: .isDirectory)
        let folderC = dir.appending(path: "folder-c", directoryHint: .isDirectory)
        for folder in [folderA, folderB, folderC] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        let payloadLarge = Data(repeating: 0x3A, count: 8192)
        let payloadSmall = Data(repeating: 0x5C, count: 4096)
        let uniqueLarge = Data(repeating: 0x7E, count: 8192)
        let uniqueSmall = Data(repeating: 0x9F, count: 4096)

        try payloadLarge.write(to: folderA.appending(path: "shared.bin"))
        try payloadLarge.write(to: folderB.appending(path: "shared.bin"))
        try payloadLarge.write(to: folderC.appending(path: "shared.bin"))

        try payloadSmall.write(to: folderA.appending(path: "data.bin"))
        try payloadSmall.write(to: folderB.appending(path: "data.bin"))

        try uniqueLarge.write(to: folderC.appending(path: "unique-large.bin"))
        try uniqueSmall.write(to: folderC.appending(path: "unique-small.bin"))

        let serialClusters = try await DuplicateFinder.scan(
            urls: [dir],
            sensitivity: .exactOnly,
            policy: StudioBatchPolicy(maxConcurrency: 1)
        )
        let parallelClusters = try await DuplicateFinder.scan(
            urls: [dir],
            sensitivity: .exactOnly,
            policy: StudioBatchPolicy(maxConcurrency: 3)
        )

        #expect(serialClusters.count == 2)
        #expect(parallelClusters.count == 2)
        #expect(parallelClusters.map(\.estimatedSavingsBytes) == [16_384, 4096])
        #expect(parallelClusters.map(\.recommendedKeepID) == serialClusters.map(\.recommendedKeepID))
        #expect(
            parallelClusters.map { $0.items.map(\.id) } == serialClusters.map { $0.items.map(\.id) }
        )
        #expect(parallelClusters[0].items.count == 3)
        #expect(parallelClusters[1].items.count == 2)
    }

    @Test(.timeLimit(.minutes(1)))
    func duplicateFinderParallelScanRespectsCancellation() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let payload = Data(repeating: 0x42, count: 8192)
        try payload.write(to: dir.appending(path: "copy-1.bin"))
        try payload.write(to: dir.appending(path: "copy-2.bin"))
        try payload.write(to: dir.appending(path: "copy-3.bin"))

        let cancelledTask = Task {
            while !Task.isCancelled {
                await Task.yield()
            }
            return try await DuplicateFinder.scan(
                urls: [dir],
                sensitivity: .exactOnly,
                policy: StudioBatchPolicy(maxConcurrency: 3)
            )
        }
        cancelledTask.cancel()

        await #expect(throws: CancellationError.self) {
            _ = try await cancelledTask.value
        }

        final class CheckpointCounter: Sendable {
            private let count = Mutex<Int>(0)

            func increment() -> Int {
                count.withLock { current in
                    current += 1
                    return current
                }
            }
        }

        let counter = CheckpointCounter()
        await #expect(throws: CancellationError.self) {
            _ = try await DuplicateFinder.scan(
                urls: [dir],
                sensitivity: .exactOnly,
                policy: StudioBatchPolicy(maxConcurrency: 3),
                checkpoint: {
                    if counter.increment() >= 2 {
                        throw CancellationError()
                    }
                }
            )
        }
    }
}
