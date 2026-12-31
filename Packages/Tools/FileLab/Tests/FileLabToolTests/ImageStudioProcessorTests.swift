import AppCore
import CoreGraphics
import Foundation
import Testing

@testable import FileLabTool

private func makeStudioTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(
        path: "image-studio-tests-\(UUID().uuidString)",
        directoryHint: .isDirectory
    )
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func makeSolidImage(width: Int, height: Int, r: UInt8, g: UInt8, b: UInt8, a: UInt8 = 255) throws -> CGImage {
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

private func makeStripedImage(width: Int, height: Int, stripeWidth: Int = 2) throws -> CGImage {
    let bytesPerRow = width * 4
    var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
    for y in 0..<height {
        for x in 0..<width {
            let value: UInt8 = (x / stripeWidth).isMultiple(of: 2) ? 0 : 255
            let offset = y * bytesPerRow + x * 4
            pixels[offset] = value
            pixels[offset + 1] = value
            pixels[offset + 2] = value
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
    return try #require(context.makeImage())
}

private func rgbaBytes(of image: CGImage) throws -> [UInt8] {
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

private func pixelAt(x: Int, y: Int, width: Int, in bytes: [UInt8]) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
    let offset = (y * width + x) * 4
    return (bytes[offset], bytes[offset + 1], bytes[offset + 2], bytes[offset + 3])
}

@Suite struct ImageStudioProcessorTests {
    @Test func aspectRatioPresetCanvasSizes() {
        #expect(ImageAspectRatioPreset.auto.canvasSize(for: CGSize(width: 800, height: 500))
            == CGSize(width: 800, height: 500))
        #expect(ImageAspectRatioPreset.square.canvasSize(for: CGSize(width: 1000, height: 500))
            == CGSize(width: 1000, height: 1000))
        #expect(ImageAspectRatioPreset.square.canvasSize(for: CGSize(width: 400, height: 800))
            == CGSize(width: 800, height: 800))
        #expect(ImageAspectRatioPreset.landscape16x9.canvasSize(for: CGSize(width: 1600, height: 900))
            == CGSize(width: 1600, height: 900))
        #expect(ImageAspectRatioPreset.classic4x3.canvasSize(for: CGSize(width: 1200, height: 600))
            == CGSize(width: 1200, height: 900))
        #expect(ImageAspectRatioPreset.portrait4x5.canvasSize(for: CGSize(width: 800, height: 800))
            == CGSize(width: 800, height: 1000))

        let expandedWide = ImageAspectRatioPreset.landscape16x9.canvasSize(for: CGSize(width: 900, height: 900))
        #expect(expandedWide.width == 1600)
        #expect(expandedWide.height == 900)
        #expect(ImageAspectRatioPreset.square.canvasSize(for: .zero) == .zero)
    }

    @Test func beautifyOutputDimensionsAndTransparentVsOpaqueBackdrop() throws {
        let source = try makeSolidImage(width: 100, height: 60, r: 220, g: 30, b: 40)

        let transparentOptions = ScreenshotBeautifyOptions(
            backdrop: .transparent,
            paddingRatio: 0.20,
            cornerRadiusRatio: 0.05,
            shadowOpacity: 0,
            aspectRatio: .square
        )
        let transparentResult = ImageStudioProcessor.beautify(source, options: transparentOptions)
        #expect(transparentResult.width == 140)
        #expect(transparentResult.height == 140)

        let transparentBytes = try rgbaBytes(of: transparentResult)
        let transparentCorner = pixelAt(x: 2, y: 2, width: transparentResult.width, in: transparentBytes)
        let transparentCenter = pixelAt(x: 70, y: 70, width: transparentResult.width, in: transparentBytes)
        #expect(transparentCorner.a == 0)
        #expect(transparentCenter.a == 255)
        #expect(transparentCenter.r > 200)

        let opaqueOptions = ScreenshotBeautifyOptions(
            backdrop: .ocean,
            paddingRatio: 0.20,
            cornerRadiusRatio: 0.05,
            shadowOpacity: 0.45,
            aspectRatio: .square
        )
        let opaqueResult = ImageStudioProcessor.beautify(source, options: opaqueOptions)
        #expect(opaqueResult.width == 140)
        #expect(opaqueResult.height == 140)

        let opaqueBytes = try rgbaBytes(of: opaqueResult)
        let opaqueCorner = pixelAt(x: 2, y: 2, width: opaqueResult.width, in: opaqueBytes)
        let opaqueCenter = pixelAt(x: 70, y: 70, width: opaqueResult.width, in: opaqueBytes)
        #expect(opaqueCorner.a == 255)
        #expect(opaqueCorner.b > opaqueCorner.r)
        #expect(opaqueCenter.a == 255)
        #expect(opaqueCenter.r > 200)
    }

    @Test func applyRedactionsMutatesInsideTargetRegionAndPreservesOutside() throws {
        let source = try makeStripedImage(width: 120, height: 120, stripeWidth: 2)
        let originalBytes = try rgbaBytes(of: source)

        let blurRect = BlurRedactionRect(minX: 0.0, minY: 0.0, width: 0.5, height: 0.5, style: .blur)
        let blurred = ImageStudioProcessor.applyRedactions([blurRect], to: source)
        let blurredBytes = try rgbaBytes(of: blurred)

        var insideBlurredDiffCount = 0
        for x in 10..<50 {
            let before = pixelAt(x: x, y: 30, width: 120, in: originalBytes)
            let after = pixelAt(x: x, y: 30, width: 120, in: blurredBytes)
            if abs(Int(before.r) - Int(after.r)) > 20 {
                insideBlurredDiffCount += 1
            }
        }
        #expect(insideBlurredDiffCount > 10)

        for x in 70..<110 {
            let before = pixelAt(x: x, y: 90, width: 120, in: originalBytes)
            let after = pixelAt(x: x, y: 90, width: 120, in: blurredBytes)
            #expect(before.r == after.r && before.g == after.g && before.b == after.b && before.a == after.a)
        }

        let pixelateRect = BlurRedactionRect(minX: 0.5, minY: 0.5, width: 0.5, height: 0.5, style: .pixelate)
        let pixelated = ImageStudioProcessor.applyRedactions([pixelateRect], to: source)
        let pixelatedBytes = try rgbaBytes(of: pixelated)

        var insidePixelatedDiffCount = 0
        for x in 70..<110 {
            let before = pixelAt(x: x, y: 90, width: 120, in: originalBytes)
            let after = pixelAt(x: x, y: 90, width: 120, in: pixelatedBytes)
            if before.r != after.r {
                insidePixelatedDiffCount += 1
            }
        }
        #expect(insidePixelatedDiffCount > 5)

        for x in 10..<50 {
            let before = pixelAt(x: x, y: 30, width: 120, in: originalBytes)
            let after = pixelAt(x: x, y: 30, width: 120, in: pixelatedBytes)
            #expect(before.r == after.r && before.g == after.g && before.b == after.b && before.a == after.a)
        }
    }

    @Test func savePNGUsesNonOverwritingCollisionNamesAndWritesValidPNGHeader() throws {
        let dir = try makeStudioTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let image = try makeSolidImage(width: 32, height: 24, r: 40, g: 160, b: 220)
        let first = try ImageStudioProcessor.savePNG(image, to: dir, baseName: "capture")
        let second = try ImageStudioProcessor.savePNG(image, to: dir, baseName: "capture")
        let third = try ImageStudioProcessor.savePNG(image, to: dir, baseName: "capture")

        #expect(first.lastPathComponent == "capture_studio.png")
        #expect(second.lastPathComponent == "capture_studio-2.png")
        #expect(third.lastPathComponent == "capture_studio-3.png")

        let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        for url in [first, second, third] {
            let data = try Data(contentsOf: url)
            #expect(data.count >= pngSignature.count)
            #expect(Array(data.prefix(8)) == pngSignature)
        }

        let reloaded = try ImageStudioProcessor.loadCGImage(from: first)
        #expect(reloaded.width == 32)
        #expect(reloaded.height == 24)

        let dirContents = try FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil
        )
        #expect(!dirContents.contains { $0.lastPathComponent.contains(".partial-") })
    }

    @MainActor
    @Test func workspaceImageStudioSavesAndRecordsRecentOutput() async throws {
        let dir = try makeStudioTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let suite = "ImageStudioTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let recentOutputs = RecentOutputsStore(defaults: defaults)
        let workspace = FileLabWorkspace(recentOutputs: recentOutputs)
        let model = workspace.imageStudio
        defer { model.clear() }

        let source = try makeSolidImage(width: 80, height: 60, r: 50, g: 120, b: 240)
        let pngData = try ImageStudioProcessor.encodePNG(source)
        model.loadImage(from: pngData, suggestedName: "demo")
        await model.waitForPendingTasks()

        #expect(model.previewImage != nil)
        model.addRedaction(BlurRedactionRect(minX: 0.1, minY: 0.1, width: 0.3, height: 0.3))
        #expect(model.options.redactions.count == 1)
        model.undoLastRedaction()
        #expect(model.options.redactions.isEmpty)

        model.savePNG(to: dir)
        await model.waitForPendingTasks()

        let savedURL = try #require(model.lastSavedURL)
        #expect(savedURL.lastPathComponent == "demo_studio.png")
        #expect(recentOutputs.entries.count == 1)
        #expect(recentOutputs.entries[0].toolID == FileLabTool().id)
        #expect(recentOutputs.entries[0].actionTitle == FileLabAction.imageStudio.title)
        #expect(recentOutputs.entries[0].outputPaths == [savedURL.path(percentEncoded: false)])
    }
}
