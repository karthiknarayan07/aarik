import AppCore
import CoreGraphics
import Foundation
import PhotosLibrary
import Synchronization
import Testing

@testable import CleanerTool

private func makeGrayscaleTestImage(
    width: Int = 128,
    height: Int = 128,
    pixelValue: (_ x: Int, _ y: Int) -> UInt8
) throws -> CGImage {
    var pixels = [UInt8](repeating: 0, count: width * height)
    for y in 0..<height {
        let row = y * width
        for x in 0..<width {
            pixels[row + x] = pixelValue(x, y)
        }
    }

    let colorSpace = CGColorSpaceCreateDeviceGray()
    let image: CGImage? = pixels.withUnsafeMutableBytes { buffer in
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
            return nil
        }
        return context.makeImage()
    }
    return try #require(image)
}

private func makeSharpCheckerboardImage(width: Int = 128, height: Int = 128) throws -> CGImage {
    try makeGrayscaleTestImage(width: width, height: height) { x, y in
        ((x / 4 + y / 4) % 2 == 0) ? 240 : 20
    }
}

private func makeBlurryGradientImage(width: Int = 128, height: Int = 128) throws -> CGImage {
    try makeGrayscaleTestImage(width: width, height: height) { x, _ in
        let ratio = Double(x) / Double(max(1, width - 1))
        return UInt8((50.0 + ratio * 150.0).rounded())
    }
}

private func makeSolidGrayImage(level: UInt8, width: Int = 128, height: Int = 128) throws -> CGImage {
    try makeGrayscaleTestImage(width: width, height: height) { _, _ in
        level
    }
}

@Suite struct PhotosDeepHygieneTests {
    @Test func imageQualityMetricsDistinguishesSharpBlurryDarkAndOverexposed() throws {
        let sharpImage = try makeSharpCheckerboardImage()
        let blurryImage = try makeBlurryGradientImage()
        let darkImage = try makeSolidGrayImage(level: 6)
        let overexposedImage = try makeSolidGrayImage(level: 250)

        let sharp = PhotoImageQualityMetrics.analyze(sharpImage)
        let blurry = PhotoImageQualityMetrics.analyze(blurryImage)
        let dark = PhotoImageQualityMetrics.analyze(darkImage)
        let overexposed = PhotoImageQualityMetrics.analyze(overexposedImage)

        #expect(sharp.laplacianVariance > 100.0)
        #expect(sharp.meanLuminance > 0.35 && sharp.meanLuminance < 0.65)
        #expect(sharp.luminanceStdDev > 0.30)

        #expect(blurry.laplacianVariance < 5.0)
        #expect(blurry.laplacianVariance < sharp.laplacianVariance)
        #expect(blurry.meanLuminance > 0.35 && blurry.meanLuminance < 0.65)

        #expect(dark.meanLuminance <= 0.08)
        #expect(dark.luminanceStdDev <= 0.02)

        #expect(overexposed.meanLuminance >= 0.94)
        #expect(overexposed.luminanceStdDev <= 0.02)
    }

    @Test func scanOptionsClampThresholdsAndLimits() {
        var options = PhotosDeepScanOptions(
            screenshotMinAgeDays: -10,
            blurThreshold: 999.0,
            darkLumaThreshold: 0.0,
            overexposedLumaThreshold: 1.5,
            maxAssetsToInspect: 0
        )

        #expect(options.screenshotMinAgeDays == 0)
        #expect(options.blurThreshold == 120.0)
        #expect(options.darkLumaThreshold == 0.01)
        #expect(options.overexposedLumaThreshold == 0.99)
        #expect(options.maxAssetsToInspect == 1)

        options.screenshotMinAgeDays = 9999
        options.blurThreshold = 0.5
        options.darkLumaThreshold = 0.9
        options.overexposedLumaThreshold = 0.2
        options.maxAssetsToInspect = 50_000

        #expect(options.screenshotMinAgeDays == 3650)
        #expect(options.blurThreshold == 2.0)
        #expect(options.darkLumaThreshold == 0.30)
        #expect(options.overexposedLumaThreshold == 0.75)
        #expect(options.maxAssetsToInspect == 5000)
    }

    @Test func isScreenshotMatchesSubtypeAndLocalizedFilenamePrefixes() {
        let subtypeAsset = PhotoAsset(
            id: "sub",
            mediaKind: .image,
            pixelSize: CGSize(width: 1170, height: 2532),
            subtypes: [.screenshot],
            originalFileName: "IMG_9999.PNG"
        )
        let plainAsset = PhotoAsset(
            id: "plain",
            mediaKind: .image,
            pixelSize: CGSize(width: 1170, height: 2532),
            originalFileName: "IMG_1001.HEIC"
        )

        #expect(PhotosDeepHygieneScanner.isScreenshot(subtypeAsset, fileName: "IMG_9999.PNG"))
        #expect(PhotosDeepHygieneScanner.isScreenshot(plainAsset, fileName: "Screenshot 2026-01-15.png"))
        #expect(PhotosDeepHygieneScanner.isScreenshot(plainAsset, fileName: "Screen Shot 2026-01-15.png"))
        #expect(PhotosDeepHygieneScanner.isScreenshot(plainAsset, fileName: "Bildschirmfoto 2026-01-15.png"))
        #expect(PhotosDeepHygieneScanner.isScreenshot(plainAsset, fileName: "Capture d'ecran 2026-01-15.png"))
        #expect(!PhotosDeepHygieneScanner.isScreenshot(plainAsset, fileName: "IMG_1001.HEIC"))
    }

    @Test func scannerFlagsAllCategoriesAndProtectsFavoritesAndRecentScreenshots() async throws {
        let referenceDate = Date(timeIntervalSince1970: 1_790_000_000)
        let oldDate = referenceDate.addingTimeInterval(-60 * 86_400)
        let recentDate = referenceDate.addingTimeInterval(-5 * 86_400)

        let sharpThumb = try makeSharpCheckerboardImage()
        let blurryThumb = try makeBlurryGradientImage()
        let darkThumb = try makeSolidGrayImage(level: 5)
        let overexposedThumb = try makeSolidGrayImage(level: 252)

        let assets = [
            PhotoAsset(
                id: "blurry-1",
                mediaKind: .image,
                creationDate: recentDate,
                pixelSize: CGSize(width: 4032, height: 3024),
                originalFileName: "IMG_BLUR.HEIC",
                originalByteSize: 4_000_000
            ),
            PhotoAsset(
                id: "dark-1",
                mediaKind: .image,
                creationDate: recentDate,
                pixelSize: CGSize(width: 4032, height: 3024),
                originalFileName: "IMG_POCKET.HEIC",
                originalByteSize: 3_000_000
            ),
            PhotoAsset(
                id: "over-1",
                mediaKind: .image,
                creationDate: recentDate,
                pixelSize: CGSize(width: 4032, height: 3024),
                originalFileName: "IMG_BRIGHT.HEIC",
                originalByteSize: 5_000_000
            ),
            PhotoAsset(
                id: "old-shot-1",
                mediaKind: .image,
                creationDate: oldDate,
                pixelSize: CGSize(width: 1179, height: 2556),
                subtypes: [.screenshot],
                originalFileName: "IMG_SHOT_OLD.PNG",
                originalByteSize: 2_000_000
            ),
            PhotoAsset(
                id: "sharp-1",
                mediaKind: .image,
                creationDate: recentDate,
                pixelSize: CGSize(width: 4032, height: 3024),
                originalFileName: "IMG_SHARP.HEIC",
                originalByteSize: 6_000_000
            ),
            PhotoAsset(
                id: "recent-shot-1",
                mediaKind: .image,
                creationDate: recentDate,
                pixelSize: CGSize(width: 1179, height: 2556),
                subtypes: [.screenshot],
                originalFileName: "Screenshot 2026-12-26.png",
                originalByteSize: 2_200_000
            ),
            PhotoAsset(
                id: "fav-blurry-1",
                mediaKind: .image,
                creationDate: recentDate,
                pixelSize: CGSize(width: 4032, height: 3024),
                isFavorite: true,
                originalFileName: "IMG_FAV_BLUR.HEIC",
                originalByteSize: 8_000_000
            ),
            PhotoAsset(
                id: "hidden-dark-1",
                mediaKind: .image,
                creationDate: recentDate,
                pixelSize: CGSize(width: 4032, height: 3024),
                isHidden: true,
                originalFileName: "IMG_HIDDEN.HEIC",
                originalByteSize: 4_500_000
            ),
            PhotoAsset(
                id: "video-1",
                mediaKind: .video,
                creationDate: recentDate,
                pixelSize: CGSize(width: 3840, height: 2160),
                duration: 20,
                originalFileName: "IMG_CLIP.MOV",
                originalByteSize: 50_000_000
            ),
        ]

        let fakeStore = FakePhotoStore(assets: assets)
        fakeStore.thumbnails = [
            "blurry-1": blurryThumb,
            "dark-1": darkThumb,
            "over-1": overexposedThumb,
            "sharp-1": sharpThumb,
            "recent-shot-1": sharpThumb,
            "fav-blurry-1": blurryThumb,
            "hidden-dark-1": darkThumb,
        ]

        let recordedProgress = Mutex<[PhotosDeepScanProgress]>([])
        let report = try await PhotosDeepHygieneScanner.scan(
            store: fakeStore,
            options: PhotosDeepScanOptions(),
            referenceDate: referenceDate
        ) { update in
            recordedProgress.withLock { $0.append(update) }
        }

        #expect(report.totalAssetsInLibrary == 9)
        #expect(report.inspectedPhotoCount == 6)
        #expect(report.skippedFavoritesCount == 1)
        #expect(report.findings.count == 4)
        #expect(report.totalReclaimableBytes == 14_000_000)

        #expect(report.findings.map(\.id) == ["over-1", "blurry-1", "dark-1", "old-shot-1"])
        #expect(report.count(for: .overexposed) == 1)
        #expect(report.count(for: .blurry) == 1)
        #expect(report.count(for: .darkPocket) == 1)
        #expect(report.count(for: .oldScreenshot) == 1)
        #expect(report.bytes(for: .overexposed) == 5_000_000)
        #expect(report.bytes(for: .blurry) == 4_000_000)
        #expect(report.bytes(for: .darkPocket) == 3_000_000)
        #expect(report.bytes(for: .oldScreenshot) == 2_000_000)

        #expect(!report.findings.contains { $0.id == "sharp-1" })
        #expect(!report.findings.contains { $0.id == "recent-shot-1" })
        #expect(!report.findings.contains { $0.id == "fav-blurry-1" })
        #expect(!report.findings.contains { $0.id == "hidden-dark-1" })
        #expect(!report.findings.contains { $0.id == "video-1" })

        // Never downloads full-resolution originals from iCloud.
        #expect(fakeStore.inputRequests.isEmpty)
        let updates = recordedProgress.withLock { $0 }
        #expect(updates.last?.completed == 6)
        #expect(updates.last?.total == 6)

        // Turning off favorite protection includes the favorited blurry shot.
        let includeFavOptions = PhotosDeepScanOptions(excludeFavorites: false)
        let withFavorites = try await PhotosDeepHygieneScanner.scan(
            store: fakeStore,
            options: includeFavOptions,
            referenceDate: referenceDate
        )
        #expect(withFavorites.skippedFavoritesCount == 0)
        #expect(withFavorites.findings.contains { $0.id == "fav-blurry-1" && $0.kind == .blurry })
    }

    @MainActor
    @Test func viewModelScansMarksAndDeletesOnlyConfirmedIDsViaFakeStore() async throws {
        let referenceDate = Date(timeIntervalSince1970: 1_790_000_000)
        let recentDate = referenceDate.addingTimeInterval(-2 * 86_400)
        let blurryThumb = try makeBlurryGradientImage()
        let darkThumb = try makeSolidGrayImage(level: 4)
        let sharpThumb = try makeSharpCheckerboardImage()

        let fakeStore = FakePhotoStore(assets: [
            PhotoAsset(
                id: "blurry-1",
                mediaKind: .image,
                creationDate: recentDate,
                pixelSize: CGSize(width: 4032, height: 3024),
                originalFileName: "IMG_BLUR.HEIC",
                originalByteSize: 4_200_000
            ),
            PhotoAsset(
                id: "dark-1",
                mediaKind: .image,
                creationDate: recentDate,
                pixelSize: CGSize(width: 4032, height: 3024),
                originalFileName: "IMG_DARK.HEIC",
                originalByteSize: 3_100_000
            ),
            PhotoAsset(
                id: "sharp-1",
                mediaKind: .image,
                creationDate: recentDate,
                pixelSize: CGSize(width: 4032, height: 3024),
                originalFileName: "IMG_KEEP.HEIC",
                originalByteSize: 5_500_000
            ),
        ])
        fakeStore.thumbnails = [
            "blurry-1": blurryThumb,
            "dark-1": darkThumb,
            "sharp-1": sharpThumb,
        ]

        let model = PhotosDeepHygieneViewModel(photoStore: fakeStore)
        model.startScan(referenceDate: referenceDate)
        await model.waitForCurrentTask()

        #expect(model.error == nil)
        #expect(!model.photosAuthorizationNeeded)
        #expect(model.report?.findings.count == 2)
        #expect(model.markedIDs.isEmpty)

        // Category filter narrows visible items without losing report totals.
        model.selectedFilter = .darkPocket
        #expect(model.visibleFindings.map(\.id) == ["dark-1"])
        model.selectedFilter = nil
        #expect(model.visibleFindings.count == 2)

        // Mark only one confirmed item and delete it via FakePhotoStore.
        model.toggleMark(id: "blurry-1")
        #expect(model.markedIDs == ["blurry-1"])
        #expect(model.markedTotalBytes == 4_200_000)

        model.deleteMarkedToRecentlyDeleted()
        await model.waitForCurrentTask()

        #expect(fakeStore.deletedIDs == ["blurry-1"])
        #expect(fakeStore.assets.map(\.id) == ["dark-1", "sharp-1"])
        #expect(model.lastDeletedCount == 1)
        #expect(model.markedIDs.isEmpty)
        #expect(model.report?.findings.map(\.id) == ["dark-1"])
        #expect(fakeStore.inputRequests.isEmpty)
    }

    @MainActor
    @Test func viewModelReportsAuthorizationNeededWhenAccessDenied() async {
        let fakeStore = FakePhotoStore(assets: [], authorization: .denied)
        let model = PhotosDeepHygieneViewModel(photoStore: fakeStore)

        model.startScan()
        await model.waitForCurrentTask()

        #expect(model.photosAuthorizationNeeded)
        #expect(model.report == nil)
        #expect(!model.isWorking)
        #expect(model.error == nil)
    }
}
