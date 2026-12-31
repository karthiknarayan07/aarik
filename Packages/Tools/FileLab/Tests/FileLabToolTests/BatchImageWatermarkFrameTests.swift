import AppCore
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import os

@testable import FileLabTool

private func makeWatermarkTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(
        path: "batch-watermark-frame-tests-\(UUID().uuidString)",
        directoryHint: .isDirectory
    )
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func makeSolidTestImage(
    width: Int,
    height: Int,
    r: UInt8,
    g: UInt8,
    b: UInt8,
    a: UInt8 = 255
) throws -> CGImage {
    let bytesPerRow = width * 4
    var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
    for idx in stride(from: 0, to: pixels.count, by: 4) {
        pixels[idx] = r
        pixels[idx + 1] = g
        pixels[idx + 2] = b
        pixels[idx + 3] = a
    }
    let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(
        CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    )
    return try #require(context.makeImage())
}

private func writeTempImage(
    to url: URL,
    width: Int,
    height: Int,
    r: UInt8,
    g: UInt8,
    b: UInt8,
    utType: UTType,
    metadata: [String: Any]? = nil
) throws {
    let image = try makeSolidTestImage(width: width, height: height, r: r, g: g, b: b)
    let destination = try #require(
        CGImageDestinationCreateWithURL(url as CFURL, utType.identifier as CFString, 1, nil)
    )
    CGImageDestinationAddImage(destination, image, metadata as CFDictionary?)
    #expect(CGImageDestinationFinalize(destination))
}

private func rgbaBuffer(from image: CGImage) throws -> [UInt8] {
    let width = image.width
    let height = image.height
    let bytesPerRow = width * 4
    var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
    let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(
        CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    )
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return pixels
}

private func pixelColor(atX x: Int, y: Int, width: Int, in buffer: [UInt8]) -> (r: UInt8, g: UInt8, b: UInt8) {
    let offset = (y * width + x) * 4
    return (buffer[offset], buffer[offset + 1], buffer[offset + 2])
}

@Suite struct BatchImageWatermarkFrameTests {
    @Test func exifStampInfoFormatsPrimaryAndTechnicalLines() {
        let full = PhotoEXIFStampInfo(
            cameraModel: "iPhone 16 Pro",
            lensModel: "24mm f/1.78",
            focalLengthMM: "24mm",
            aperture: "f/1.8",
            shutterSpeed: "1/120s",
            iso: "ISO 64",
            captureDateText: "2026-10-21"
        )
        #expect(full.primaryLine == "iPhone 16 Pro · 24mm")
        #expect(full.technicalLine == "f/1.8 · 1/120s · ISO 64")
        #expect(full.hasMetadata)

        let bareValues = PhotoEXIFStampInfo(
            cameraModel: "Fujifilm X100VI",
            focalLengthMM: "35",
            aperture: "2.0",
            shutterSpeed: "1/500",
            iso: "125"
        )
        #expect(bareValues.primaryLine == "Fujifilm X100VI · 35mm")
        #expect(bareValues.technicalLine == "f/2.0 · 1/500s · ISO 125")

        let modelOnly = PhotoEXIFStampInfo(cameraModel: "Leica Q3")
        #expect(modelOnly.primaryLine == "Leica Q3")
        #expect(modelOnly.technicalLine.isEmpty)

        let empty = PhotoEXIFStampInfo()
        #expect(empty.primaryLine.isEmpty)
        #expect(empty.technicalLine.isEmpty)
        #expect(!empty.hasMetadata)
    }

    @Test func exifStampInfoReadsHeaderPropertiesWithoutFullDecode() throws {
        let dir = try makeWatermarkTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let jpegURL = dir.appending(path: "camera-sample.jpg")
        let metadata: [String: Any] = [
            kCGImagePropertyTIFFDictionary as String: [
                kCGImagePropertyTIFFMake as String: "Apple",
                kCGImagePropertyTIFFModel as String: "iPhone 16 Pro",
            ],
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifLensModel as String: "iPhone 16 Pro back camera 6.765mm f/1.78",
                kCGImagePropertyExifFocalLenIn35mmFilm as String: 24,
                kCGImagePropertyExifFNumber as String: 1.8,
                kCGImagePropertyExifExposureTime as String: 1.0 / 120.0,
                kCGImagePropertyExifISOSpeedRatings as String: [64],
                kCGImagePropertyExifDateTimeOriginal as String: "2026:10:21 14:30:00",
            ],
        ]
        try writeTempImage(
            to: jpegURL,
            width: 120,
            height: 80,
            r: 90,
            g: 130,
            b: 180,
            utType: .jpeg,
            metadata: metadata
        )

        let info = PhotoEXIFStampInfo.read(from: jpegURL)
        #expect(info.cameraModel == "iPhone 16 Pro")
        #expect(info.primaryLine == "iPhone 16 Pro · 24mm")
        #expect(info.technicalLine == "f/1.8 · 1/120s · ISO 64")
        #expect(info.captureDateText == "2026-10-21")

        let missing = PhotoEXIFStampInfo.read(from: dir.appending(path: "does-not-exist.jpg"))
        #expect(missing == PhotoEXIFStampInfo())
    }

    @Test func optionsClampNumericRanges() {
        let low = BatchWatermarkFrameOptions(
            watermarkOpacity: -1.0,
            borderThicknessRatio: 0.0,
            quality: 0.1
        )
        #expect(low.watermarkOpacity == 0.1)
        #expect(low.borderThicknessRatio == 0.02)
        #expect(low.quality == 0.5)

        let high = BatchWatermarkFrameOptions(
            watermarkOpacity: 3.5,
            borderThicknessRatio: 0.9,
            quality: 2.0
        )
        #expect(high.watermarkOpacity == 1.0)
        #expect(high.borderThicknessRatio == 0.14)
        #expect(high.quality == 1.0)
    }

    @Test func renderAdjustsCanvasDimensionsByFrameStyle() throws {
        let source = try makeSolidTestImage(width: 300, height: 200, r: 40, g: 110, b: 200)
        let exif = PhotoEXIFStampInfo(
            cameraModel: "iPhone 16 Pro",
            focalLengthMM: "24mm",
            aperture: "f/1.8",
            shutterSpeed: "1/120s",
            iso: "ISO 64"
        )

        let unframed = try BatchImageWatermarkEngine.render(
            source,
            exif: exif,
            options: BatchWatermarkFrameOptions(frameStyle: .none, watermarkPlacement: .none)
        )
        #expect(unframed.width == 300)
        #expect(unframed.height == 200)

        let galleryWhite = try BatchImageWatermarkEngine.render(
            source,
            exif: exif,
            options: BatchWatermarkFrameOptions(frameStyle: .galleryWhite, watermarkPlacement: .none)
        )
        #expect(galleryWhite.width > 300)
        #expect(galleryWhite.height > 200)
        let whitePixels = try rgbaBuffer(from: galleryWhite)
        let whiteCorner = pixelColor(atX: 2, y: 2, width: galleryWhite.width, in: whitePixels)
        #expect(whiteCorner.r > 240 && whiteCorner.g > 240 && whiteCorner.b > 240)

        let galleryDark = try BatchImageWatermarkEngine.render(
            source,
            exif: exif,
            options: BatchWatermarkFrameOptions(frameStyle: .galleryDark, watermarkPlacement: .none)
        )
        #expect(galleryDark.width == galleryWhite.width)
        #expect(galleryDark.height == galleryWhite.height)
        let darkPixels = try rgbaBuffer(from: galleryDark)
        let darkCorner = pixelColor(atX: 2, y: 2, width: galleryDark.width, in: darkPixels)
        #expect(darkCorner.r < 35 && darkCorner.g < 35 && darkCorner.b < 35)

        let polaroid = try BatchImageWatermarkEngine.render(
            source,
            exif: exif,
            options: BatchWatermarkFrameOptions(
                frameStyle: .polaroid,
                customCaption: "Kyoto Autumn",
                watermarkPlacement: .none
            )
        )
        #expect(polaroid.width > 300)
        #expect(polaroid.height > galleryWhite.height)
    }

    @Test func renderTiledDiagonalWatermarkModifiesPixelsAcrossQuadrants() throws {
        let source = try makeSolidTestImage(width: 320, height: 240, r: 95, g: 105, b: 120)
        let exif = PhotoEXIFStampInfo()

        let baseline = try BatchImageWatermarkEngine.render(
            source,
            exif: exif,
            options: BatchWatermarkFrameOptions(frameStyle: .none, watermarkPlacement: .none)
        )
        let watermarked = try BatchImageWatermarkEngine.render(
            source,
            exif: exif,
            options: BatchWatermarkFrameOptions(
                frameStyle: .none,
                watermarkPlacement: .tiledDiagonal,
                watermarkText: "PROOF COPY",
                watermarkOpacity: 0.75
            )
        )

        #expect(watermarked.width == baseline.width)
        #expect(watermarked.height == baseline.height)

        let baseBuf = try rgbaBuffer(from: baseline)
        let markBuf = try rgbaBuffer(from: watermarked)
        let width = watermarked.width
        let height = watermarked.height
        let halfW = width / 2
        let halfH = height / 2

        var quadrantDiffs = [0, 0, 0, 0]
        var totalDiffs = 0
        for y in 0..<height {
            for x in 0..<width {
                let a = pixelColor(atX: x, y: y, width: width, in: baseBuf)
                let b = pixelColor(atX: x, y: y, width: width, in: markBuf)
                let delta =
                    abs(Int(a.r) - Int(b.r))
                    + abs(Int(a.g) - Int(b.g))
                    + abs(Int(a.b) - Int(b.b))
                if delta > 12 {
                    totalDiffs += 1
                    let qIndex = (y < halfH ? 0 : 2) + (x < halfW ? 0 : 1)
                    quadrantDiffs[qIndex] += 1
                }
            }
        }

        #expect(totalDiffs > 200)
        let touchedQuadrants = quadrantDiffs.filter { $0 > 10 }.count
        #expect(touchedQuadrants >= 3)
    }

    @Test func processBatchWritesVerifiedCollisionFreeOutputsAndLeavesNoPartials() async throws {
        let dir = try makeWatermarkTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let inputDir = dir.appending(path: "inputs", directoryHint: .isDirectory)
        let outputDir = dir.appending(path: "outputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: inputDir, withIntermediateDirectories: true)

        let photoA = inputDir.appending(path: "sunset.jpg")
        let photoB = inputDir.appending(path: "portrait.png")

        let gpsAndEXIF: [String: Any] = [
            kCGImagePropertyTIFFDictionary as String: [
                kCGImagePropertyTIFFModel as String: "iPhone 16 Pro"
            ],
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifFocalLenIn35mmFilm as String: 24,
                kCGImagePropertyExifFNumber as String: 1.8,
                kCGImagePropertyExifExposureTime as String: 1.0 / 250.0,
                kCGImagePropertyExifISOSpeedRatings as String: [80],
            ],
            kCGImagePropertyGPSDictionary as String: [
                kCGImagePropertyGPSLatitude as String: 37.3349,
                kCGImagePropertyGPSLatitudeRef as String: "N",
                kCGImagePropertyGPSLongitude as String: 122.0090,
                kCGImagePropertyGPSLongitudeRef as String: "W",
            ],
        ]
        try writeTempImage(
            to: photoA,
            width: 240,
            height: 180,
            r: 210,
            g: 120,
            b: 70,
            utType: .jpeg,
            metadata: gpsAndEXIF
        )
        try writeTempImage(
            to: photoB,
            width: 180,
            height: 240,
            r: 50,
            g: 140,
            b: 170,
            utType: .png
        )

        let options = BatchWatermarkFrameOptions(
            frameStyle: .galleryWhite,
            showCameraEXIF: true,
            customCaption: "Coastal Walk",
            watermarkPlacement: .bottomRight,
            watermarkText: "© Studio",
            watermarkOpacity: 0.65,
            borderThicknessRatio: 0.06,
            outputFormat: .jpeg,
            quality: 0.90,
            stripGPSMetadata: true
        )

        let progressUpdates = OSAllocatedUnfairLock(initialState: [WatermarkBatchProgress]())
        let firstRun = try await BatchImageWatermarkEngine.processBatch(
            urls: [photoA, photoB],
            options: options,
            into: outputDir
        ) { update in
            progressUpdates.withLock { $0.append(update) }
        }

        #expect(firstRun.outputURLs.count == 2)
        #expect(firstRun.totalBytes > 0)

        let recordedProgress = progressUpdates.withLock { $0 }
        #expect(!recordedProgress.isEmpty)
        #expect(recordedProgress.last?.completed == 2)
        #expect(recordedProgress.last?.total == 2)
        #expect(recordedProgress.last?.fraction == 1.0)

        for outputURL in firstRun.outputURLs {
            #expect(FileManager.default.fileExists(atPath: outputURL.path))
            let source = try #require(CGImageSourceCreateWithURL(outputURL as CFURL, nil))
            #expect(CGImageSourceGetCount(source) == 1)
            let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
            #expect(props[kCGImagePropertyGPSDictionary as String] == nil)
        }

        let firstRunBytes = try firstRun.outputURLs.map { try Data(contentsOf: $0) }

        let secondRun = try await BatchImageWatermarkEngine.processBatch(
            urls: [photoA, photoB],
            options: options,
            into: outputDir
        )
        #expect(secondRun.outputURLs.count == 2)
        #expect(Set(secondRun.outputURLs).isDisjoint(with: Set(firstRun.outputURLs)))
        for url in secondRun.outputURLs {
            #expect(url.deletingPathExtension().lastPathComponent.hasSuffix("-2"))
            #expect(FileManager.default.fileExists(atPath: url.path))
        }

        for (index, originalURL) in firstRun.outputURLs.enumerated() {
            let currentBytes = try Data(contentsOf: originalURL)
            #expect(currentBytes == firstRunBytes[index])
        }

        let allEntries = try FileManager.default.contentsOfDirectory(
            at: outputDir,
            includingPropertiesForKeys: nil
        )
        let partialLeftovers = allEntries.filter { $0.lastPathComponent.contains(".partial-") }
        #expect(partialLeftovers.isEmpty)
        #expect(allEntries.count == 4)
    }

    @Test func processBatchThrowsOnEmptyAndUnreadableInputs() async throws {
        let dir = try makeWatermarkTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        await #expect(throws: BatchImageWatermarkError.noImages) {
            _ = try await BatchImageWatermarkEngine.processBatch(
                urls: [],
                options: BatchWatermarkFrameOptions(),
                into: dir
            )
        }

        let corruptURL = dir.appending(path: "corrupt.jpg")
        try Data("not-an-image".utf8).write(to: corruptURL)
        let outputDir = dir.appending(path: "out", directoryHint: .isDirectory)

        await #expect(throws: BatchImageWatermarkError.unreadableImage("corrupt.jpg")) {
            _ = try await BatchImageWatermarkEngine.processBatch(
                urls: [corruptURL],
                options: BatchWatermarkFrameOptions(),
                into: outputDir
            )
        }

        let leftovers =
            (try? FileManager.default.contentsOfDirectory(at: outputDir, includingPropertiesForKeys: nil)) ?? []
        #expect(leftovers.filter { $0.lastPathComponent.contains(".partial-") }.isEmpty)
    }

    @Test @MainActor func modelManagesBatchSelectionRemovalAndExport() async throws {
        let dir = try makeWatermarkTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let img1 = dir.appending(path: "one.png")
        let img2 = dir.appending(path: "two.png")
        let outDir = dir.appending(path: "exported", directoryHint: .isDirectory)
        try writeTempImage(to: img1, width: 140, height: 100, r: 200, g: 80, b: 80, utType: .png)
        try writeTempImage(to: img2, width: 100, height: 140, r: 80, g: 180, b: 90, utType: .png)

        let model = BatchImageWatermarkFrameModel()
        model.addFiles([img1, img2, img1])
        await model.waitForPendingTasks()

        #expect(model.inputURLs.count == 2)
        #expect(model.selectedIndex == 0)
        #expect(model.previewImage != nil)

        model.selectIndex(1)
        await model.waitForPendingTasks()
        #expect(model.selectedIndex == 1)
        #expect(model.previewImage != nil)

        model.exportBatch(to: outDir)
        await model.waitForPendingTasks()
        #expect(model.lastResult?.outputURLs.count == 2)
        #expect(model.error == nil)

        model.removeFile(at: 0)
        await model.waitForPendingTasks()
        #expect(model.inputURLs.count == 1)
        #expect(model.selectedIndex == 0)

        model.clear()
        await model.cancelAndWait()
        #expect(model.inputURLs.isEmpty)
        #expect(model.previewImage == nil)
        #expect(model.lastResult == nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func processBatchParallelPreservesOrderAndHandlesDuplicateBasenamesSafely() async throws {
        let dir = try makeWatermarkTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let roll1 = dir.appending(path: "roll-1", directoryHint: .isDirectory)
        let roll2 = dir.appending(path: "roll-2", directoryHint: .isDirectory)
        let roll3 = dir.appending(path: "roll-3", directoryHint: .isDirectory)
        let outputDir = dir.appending(path: "outputs", directoryHint: .isDirectory)
        for folder in [roll1, roll2, roll3] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        let shot1 = roll1.appending(path: "frame.png")
        let shot2 = roll2.appending(path: "frame.png")
        let shot3 = roll3.appending(path: "frame.png")
        let extra = roll3.appending(path: "extra.png")

        try writeTempImage(to: shot1, width: 220, height: 120, r: 210, g: 70, b: 60, utType: .png)
        try writeTempImage(to: shot2, width: 120, height: 220, r: 60, g: 180, b: 90, utType: .png)
        try writeTempImage(to: shot3, width: 160, height: 160, r: 60, g: 110, b: 220, utType: .png)
        try writeTempImage(to: extra, width: 200, height: 140, r: 180, g: 150, b: 60, utType: .png)

        let options = BatchWatermarkFrameOptions(
            frameStyle: .none,
            showCameraEXIF: false,
            watermarkPlacement: .bottomRight,
            watermarkText: "PROOF",
            outputFormat: .png
        )

        let progressUpdates = OSAllocatedUnfairLock(initialState: [WatermarkBatchProgress]())
        let result = try await BatchImageWatermarkEngine.processBatch(
            urls: [shot1, shot2, shot3, extra],
            options: options,
            into: outputDir,
            policy: StudioBatchPolicy(maxConcurrency: 3)
        ) { update in
            progressUpdates.withLock { $0.append(update) }
        }

        #expect(result.outputURLs.count == 4)
        #expect(result.totalBytes > 0)
        #expect(
            result.outputURLs.map(\.lastPathComponent)
                == ["frame-framed.png", "frame-framed-2.png", "frame-framed-3.png", "extra-framed.png"]
        )
        #expect(Set(result.outputURLs).count == 4)

        let dims = try result.outputURLs.map { url -> (width: Int, height: Int) in
            let image = try BatchImageWatermarkEngine.loadOrientedImage(from: url)
            return (image.width, image.height)
        }
        #expect(dims[0].width == 220 && dims[0].height == 120)
        #expect(dims[1].width == 120 && dims[1].height == 220)
        #expect(dims[2].width == 160 && dims[2].height == 160)
        #expect(dims[3].width == 200 && dims[3].height == 140)

        let updates = progressUpdates.withLock { $0 }
        #expect(updates.map(\.completed) == [0, 1, 2, 3, 4])
        #expect(updates.last?.fraction == 1.0)

        let entries = try FileManager.default.contentsOfDirectory(at: outputDir, includingPropertiesForKeys: nil)
        #expect(entries.count == 4)
        #expect(!entries.contains { $0.lastPathComponent.contains(".partial-") })
    }

    @Test(.timeLimit(.minutes(1)))
    func processBatchParallelRespectsCancellationAndLeavesNoPartials() async throws {
        let dir = try makeWatermarkTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let inputDir = dir.appending(path: "inputs", directoryHint: .isDirectory)
        let outputDir = dir.appending(path: "outputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: inputDir, withIntermediateDirectories: true)

        var inputs: [URL] = []
        for idx in 1...3 {
            let file = inputDir.appending(path: "photo-\(idx).png")
            try writeTempImage(to: file, width: 160, height: 120, r: 90, g: 130, b: 190, utType: .png)
            inputs.append(file)
        }

        let batchTask = Task {
            while !Task.isCancelled {
                await Task.yield()
            }
            return try await BatchImageWatermarkEngine.processBatch(
                urls: inputs,
                options: BatchWatermarkFrameOptions(frameStyle: .galleryWhite, outputFormat: .png),
                into: outputDir,
                policy: StudioBatchPolicy(maxConcurrency: 3)
            )
        }
        batchTask.cancel()

        await #expect(throws: CancellationError.self) {
            _ = try await batchTask.value
        }

        let leftovers =
            (try? FileManager.default.contentsOfDirectory(at: outputDir, includingPropertiesForKeys: nil)) ?? []
        #expect(leftovers.isEmpty)
    }
}
