import AppCore
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import os

@testable import FileLabTool

private func makeResizeTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(
        path: "batch-resize-tests-\(UUID().uuidString)",
        directoryHint: .isDirectory
    )
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func writeTestImage(
    to url: URL,
    width: Int,
    height: Int,
    utType: UTType = .png,
    metadata: [String: Any]? = nil
) throws {
    let bytesPerRow = width * 4
    var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
    for y in 0..<height {
        for x in 0..<width {
            let offset = y * bytesPerRow + x * 4
            pixels[offset] = UInt8((x * 255) / max(1, width - 1))
            pixels[offset + 1] = UInt8((y * 255) / max(1, height - 1))
            pixels[offset + 2] = 180
            pixels[offset + 3] = 255
        }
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
    let image = try #require(context.makeImage())
    let destination = try #require(
        CGImageDestinationCreateWithURL(url as CFURL, utType.identifier as CFString, 1, nil)
    )
    CGImageDestinationAddImage(destination, image, metadata as CFDictionary?)
    #expect(CGImageDestinationFinalize(destination))
}

@Suite struct BatchImageResizerTests {
    @Test func targetDimensionsFitLandscapePortraitAndUpscaleClamping() {
        let landscapeFit = BatchImageResizer.targetDimensions(
            sourceWidth: 4000,
            sourceHeight: 3000,
            targetWidth: 1920,
            targetHeight: 1080,
            mode: .fit,
            allowUpscale: false
        )
        #expect(landscapeFit.canvasWidth == 1440)
        #expect(landscapeFit.canvasHeight == 1080)
        #expect(landscapeFit.cropRect == CGRect(x: 0, y: 0, width: 4000, height: 3000))

        let portraitFit = BatchImageResizer.targetDimensions(
            sourceWidth: 3000,
            sourceHeight: 4000,
            targetWidth: 1920,
            targetHeight: 1080,
            mode: .fit,
            allowUpscale: false
        )
        #expect(portraitFit.canvasWidth == 810)
        #expect(portraitFit.canvasHeight == 1080)
        #expect(portraitFit.cropRect == CGRect(x: 0, y: 0, width: 3000, height: 4000))

        let noUpscale = BatchImageResizer.targetDimensions(
            sourceWidth: 600,
            sourceHeight: 400,
            targetWidth: 1920,
            targetHeight: 1080,
            mode: .fit,
            allowUpscale: false
        )
        #expect(noUpscale.canvasWidth == 600)
        #expect(noUpscale.canvasHeight == 400)

        let withUpscale = BatchImageResizer.targetDimensions(
            sourceWidth: 600,
            sourceHeight: 400,
            targetWidth: 1920,
            targetHeight: 1080,
            mode: .fit,
            allowUpscale: true
        )
        #expect(withUpscale.canvasWidth == 1620)
        #expect(withUpscale.canvasHeight == 1080)
    }

    @Test func targetDimensionsFillCropCenterCropsAndClampsUpscale() {
        let landscapeToSquare = BatchImageResizer.targetDimensions(
            sourceWidth: 4000,
            sourceHeight: 3000,
            targetWidth: 1080,
            targetHeight: 1080,
            mode: .fillCrop,
            allowUpscale: false
        )
        #expect(landscapeToSquare.canvasWidth == 1080)
        #expect(landscapeToSquare.canvasHeight == 1080)
        #expect(landscapeToSquare.cropRect == CGRect(x: 500, y: 0, width: 3000, height: 3000))

        let portraitToOpenGraph = BatchImageResizer.targetDimensions(
            sourceWidth: 1500,
            sourceHeight: 3000,
            targetWidth: 1200,
            targetHeight: 630,
            mode: .fillCrop,
            allowUpscale: false
        )
        #expect(portraitToOpenGraph.canvasWidth == 1200)
        #expect(portraitToOpenGraph.canvasHeight == 630)
        #expect(portraitToOpenGraph.cropRect == CGRect(x: 0, y: 1106, width: 1500, height: 788))

        let landscapeToStory = BatchImageResizer.targetDimensions(
            sourceWidth: 4000,
            sourceHeight: 3000,
            targetWidth: 1080,
            targetHeight: 1920,
            mode: .fillCrop,
            allowUpscale: false
        )
        #expect(landscapeToStory.canvasWidth == 1080)
        #expect(landscapeToStory.canvasHeight == 1920)
        #expect(landscapeToStory.cropRect == CGRect(x: 1156, y: 0, width: 1688, height: 3000))

        let smallNoUpscale = BatchImageResizer.targetDimensions(
            sourceWidth: 800,
            sourceHeight: 600,
            targetWidth: 1080,
            targetHeight: 1080,
            mode: .fillCrop,
            allowUpscale: false
        )
        #expect(smallNoUpscale.canvasWidth == 600)
        #expect(smallNoUpscale.canvasHeight == 600)
        #expect(smallNoUpscale.cropRect == CGRect(x: 100, y: 0, width: 600, height: 600))

        let smallWithUpscale = BatchImageResizer.targetDimensions(
            sourceWidth: 800,
            sourceHeight: 600,
            targetWidth: 1080,
            targetHeight: 1080,
            mode: .fillCrop,
            allowUpscale: true
        )
        #expect(smallWithUpscale.canvasWidth == 1080)
        #expect(smallWithUpscale.canvasHeight == 1080)
        #expect(smallWithUpscale.cropRect == CGRect(x: 100, y: 0, width: 600, height: 600))
    }

    @Test func resizeBatchCreatesExactPNGAndJPEGOutputsAndStripsMetadata() throws {
        let dir = try makeResizeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let inputDir = dir.appending(path: "inputs", directoryHint: .isDirectory)
        let outputDir = dir.appending(path: "outputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: inputDir, withIntermediateDirectories: true)

        let landscapeURL = inputDir.appending(path: "banner.jpg")
        let exifMetadata: [String: Any] = [
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifUserComment as String: "Secret comment"
            ],
            kCGImagePropertyGPSDictionary as String: [
                kCGImagePropertyGPSLatitude as String: 37.3349,
                kCGImagePropertyGPSLatitudeRef as String: "N",
                kCGImagePropertyGPSLongitude as String: 122.0090,
                kCGImagePropertyGPSLongitudeRef as String: "W",
            ],
        ]
        try writeTestImage(to: landscapeURL, width: 1600, height: 1200, utType: .jpeg, metadata: exifMetadata)

        let portraitURL = inputDir.appending(path: "poster.png")
        try writeTestImage(to: portraitURL, width: 900, height: 1500, utType: .png)

        let progressUpdates = OSAllocatedUnfairLock(initialState: [(Int, Int)]())
        let jpegOptions = BatchResizeOptions(
            preset: .thumbnail800,
            mode: .fillCrop,
            format: .jpeg,
            quality: 0.85,
            stripMetadata: true,
            allowUpscale: false
        )
        let jpegResults = try BatchImageResizer.resizeBatch(
            urls: [landscapeURL, portraitURL],
            options: jpegOptions,
            outputDirectory: outputDir,
            progress: { completed, total in
                progressUpdates.withLock { $0.append((completed, total)) }
            }
        )

        #expect(jpegResults.count == 2)
        let recordedProgress = progressUpdates.withLock { $0 }
        #expect(recordedProgress.count == 2)
        #expect(recordedProgress[0].0 == 1 && recordedProgress[0].1 == 2)
        #expect(recordedProgress[1].0 == 2 && recordedProgress[1].1 == 2)

        #expect(jpegResults[0].outputURL.lastPathComponent == "banner_thumbnail-800.jpg")
        #expect(jpegResults[0].outputWidth == 800)
        #expect(jpegResults[0].outputHeight == 600)
        #expect(jpegResults[0].outputBytes > 0)

        let jpegData = try Data(contentsOf: jpegResults[0].outputURL)
        #expect(jpegData.prefix(2) == Data([0xFF, 0xD8]))

        let reloadedBanner = try ImageStudioProcessor.loadCGImage(from: jpegResults[0].outputURL)
        #expect(reloadedBanner.width == 800)
        #expect(reloadedBanner.height == 600)

        let jpegSource = try #require(CGImageSourceCreateWithURL(jpegResults[0].outputURL as CFURL, nil))
        let props = (CGImageSourceCopyPropertiesAtIndex(jpegSource, 0, nil) as? [String: Any]) ?? [:]
        #expect(props[kCGImagePropertyGPSDictionary as String] == nil)
        let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any]
        #expect(exif?[kCGImagePropertyExifUserComment as String] == nil)

        #expect(jpegResults[1].outputURL.lastPathComponent == "poster_thumbnail-800.jpg")
        #expect(jpegResults[1].outputWidth == 800)
        #expect(jpegResults[1].outputHeight == 600)

        let pngOptions = BatchResizeOptions(
            preset: .custom,
            customWidth: 400,
            customHeight: 400,
            mode: .fit,
            format: .png,
            stripMetadata: true,
            allowUpscale: false
        )
        let pngResults = try BatchImageResizer.resizeBatch(
            urls: [landscapeURL],
            options: pngOptions,
            outputDirectory: outputDir
        )
        #expect(pngResults.count == 1)
        #expect(pngResults[0].outputURL.lastPathComponent == "banner_custom.png")
        #expect(pngResults[0].outputWidth == 400)
        #expect(pngResults[0].outputHeight == 300)

        let pngData = try Data(contentsOf: pngResults[0].outputURL)
        #expect(pngData.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))

        let contents = try FileManager.default.contentsOfDirectory(at: outputDir, includingPropertiesForKeys: nil)
        #expect(!contents.contains { $0.lastPathComponent.contains(".partial-") })
    }

    @Test func resizeBatchUsesNonOverwritingCollisionNames() throws {
        let dir = try makeResizeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sourceURL = dir.appending(path: "hero.png")
        try writeTestImage(to: sourceURL, width: 1200, height: 1200, utType: .png)

        let outputDir = dir.appending(path: "out", directoryHint: .isDirectory)
        let options = BatchResizeOptions(
            preset: .square1080,
            mode: .fillCrop,
            format: .jpeg,
            quality: 0.85,
            stripMetadata: true,
            allowUpscale: false
        )

        let first = try BatchImageResizer.resizeBatch(urls: [sourceURL], options: options, outputDirectory: outputDir)
        let second = try BatchImageResizer.resizeBatch(urls: [sourceURL], options: options, outputDirectory: outputDir)
        let third = try BatchImageResizer.resizeBatch(urls: [sourceURL], options: options, outputDirectory: outputDir)

        #expect(first[0].outputURL.lastPathComponent == "hero_square-1080.jpg")
        #expect(second[0].outputURL.lastPathComponent == "hero_square-1080-2.jpg")
        #expect(third[0].outputURL.lastPathComponent == "hero_square-1080-3.jpg")

        for result in [first[0], second[0], third[0]] {
            #expect(FileManager.default.fileExists(atPath: result.outputURL.path))
            #expect(result.outputWidth == 1080)
            #expect(result.outputHeight == 1080)
        }
    }

    @Test func resizeBatchRejectsEmptyInputAndInvalidCustomDimensions() throws {
        let dir = try makeResizeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        #expect(throws: BatchResizeError.emptyInput) {
            try BatchImageResizer.resizeBatch(urls: [], options: BatchResizeOptions(), outputDirectory: dir)
        }

        let sourceURL = dir.appending(path: "sample.png")
        try writeTestImage(to: sourceURL, width: 100, height: 100, utType: .png)

        let badOptions = BatchResizeOptions(preset: .custom, customWidth: 0, customHeight: 500)
        #expect(throws: BatchResizeError.invalidTargetDimensions) {
            try BatchImageResizer.resizeBatch(urls: [sourceURL], options: badOptions, outputDirectory: dir)
        }
    }

    @MainActor
    @Test func workspaceBatchResizerExportsAndRecordsRecentOutputs() async throws {
        let dir = try makeResizeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let suite = "BatchImageResizerTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let recentOutputs = RecentOutputsStore(defaults: defaults)
        let workspace = FileLabWorkspace(recentOutputs: recentOutputs)

        let img1 = dir.appending(path: "one.png")
        let img2 = dir.appending(path: "two.png")
        try writeTestImage(to: img1, width: 1400, height: 900, utType: .png)
        try writeTestImage(to: img2, width: 900, height: 1400, utType: .png)

        workspace.receive(urls: [img1, img2], action: .batchResize)
        #expect(workspace.batchResize.inputURLs.count == 2)

        workspace.batchResize.options = BatchResizeOptions(
            preset: .openGraph,
            mode: .fillCrop,
            format: .png,
            stripMetadata: true,
            allowUpscale: false
        )

        let outDir = dir.appending(path: "exported", directoryHint: .isDirectory)
        workspace.batchResize.exportBatch(to: outDir)
        await workspace.batchResize.waitForCurrentTask()

        #expect(workspace.batchResize.error == nil)
        #expect(!workspace.hasWork)
        #expect(workspace.batchResize.results.count == 2)
        #expect(workspace.batchResize.results[0].outputWidth == 1200)
        #expect(workspace.batchResize.results[0].outputHeight == 630)
        #expect(workspace.batchResize.results[1].outputWidth == 900)
        #expect(workspace.batchResize.results[1].outputHeight == 473)

        #expect(recentOutputs.entries.count == 1)
        #expect(recentOutputs.entries[0].toolID == FileLabTool().id)
        #expect(recentOutputs.entries[0].actionTitle == FileLabAction.batchResize.title)
        #expect(recentOutputs.entries[0].inputCount == 2)
        #expect(
            recentOutputs.entries[0].outputPaths
                == workspace.batchResize.results.map { $0.outputURL.path(percentEncoded: false) }
        )
    }
}
