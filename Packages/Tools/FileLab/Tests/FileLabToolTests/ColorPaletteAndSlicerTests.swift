import AppCore
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import FileLabTool

private func makePaletteTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(
        path: "color-palette-slicer-tests-\(UUID().uuidString)",
        directoryHint: .isDirectory
    )
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func makeSplitColorImage(
    width: Int,
    height: Int,
    splitColumn: Int,
    leftRGB: (UInt8, UInt8, UInt8),
    rightRGB: (UInt8, UInt8, UInt8)
) throws -> CGImage {
    let bytesPerRow = width * 4
    var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
    for y in 0..<height {
        for x in 0..<width {
            let color = x < splitColumn ? leftRGB : rightRGB
            let offset = y * bytesPerRow + x * 4
            pixels[offset] = color.0
            pixels[offset + 1] = color.1
            pixels[offset + 2] = color.2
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

private func makeMultiColorNoisyImage(width: Int, height: Int) throws -> CGImage {
    let basePalette: [(UInt8, UInt8, UInt8)] = [
        (220, 40, 40),
        (30, 140, 220),
        (40, 185, 95),
        (240, 190, 40),
        (145, 70, 210),
        (235, 110, 45),
        (45, 60, 80),
        (230, 230, 235),
    ]
    let bytesPerRow = width * 4
    var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
    for y in 0..<height {
        for x in 0..<width {
            let band = (x * basePalette.count) / width
            let base = basePalette[min(band, basePalette.count - 1)]
            let delta = (x + y) % 5
            let offset = y * bytesPerRow + x * 4
            pixels[offset] = UInt8(min(255, Int(base.0) + delta))
            pixels[offset + 1] = UInt8(min(255, Int(base.1) + delta))
            pixels[offset + 2] = UInt8(min(255, Int(base.2) + delta))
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

private func writePNG(_ image: CGImage, to url: URL) throws {
    let destination = try #require(
        CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    )
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
}

private func readImageDimensions(at url: URL) throws -> (width: Int, height: Int) {
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    return (image.width, image.height)
}

@Suite struct ColorPaletteAndSlicerTests {
    @Test func extractPaletteDeterministicSplitColorImage() throws {
        let image = try makeSplitColorImage(
            width: 128,
            height: 128,
            splitColumn: 96,
            leftRGB: (255, 0, 0),
            rightRGB: (0, 0, 255)
        )

        let first = ColorPaletteAnalyzer.extractPalette(from: image, count: 6)
        let second = ColorPaletteAnalyzer.extractPalette(from: image, count: 6)

        #expect(first == second)
        #expect(first.count == 2)

        #expect(first[0].id == "#FF0000")
        #expect(first[0].hexString == "#FF0000")
        #expect(first[0].rgbString == "rgb(255, 0, 0)")
        #expect(first[0].swiftUICode == "Color(red: 1.00, green: 0.00, blue: 0.00)")
        #expect(abs(first[0].coveragePercent - 75.0) < 0.01)

        #expect(first[1].id == "#0000FF")
        #expect(first[1].hexString == "#0000FF")
        #expect(first[1].rgbString == "rgb(0, 0, 255)")
        #expect(first[1].swiftUICode == "Color(red: 0.00, green: 0.00, blue: 1.00)")
        #expect(abs(first[1].coveragePercent - 25.0) < 0.01)
    }

    @Test func extractPaletteDeterministicKMeansOnMultiColorImage() throws {
        let image = try makeMultiColorNoisyImage(width: 64, height: 64)

        let run1 = ColorPaletteAnalyzer.extractPalette(from: image, count: 4)
        let run2 = ColorPaletteAnalyzer.extractPalette(from: image, count: 4)

        #expect(run1 == run2)
        #expect(run1.count == 4)
        #expect(Set(run1.map(\.id)).count == run1.count)

        for idx in 1..<run1.count {
            #expect(run1[idx - 1].coveragePercent >= run1[idx].coveragePercent)
        }
        let totalCoverage = run1.reduce(0.0) { $0 + $1.coveragePercent }
        #expect(abs(totalCoverage - 100.0) < 0.01)
    }

    @Test func extractPaletteFromFileURLAndMissingFileError() throws {
        let dir = try makePaletteTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let image = try makeSplitColorImage(
            width: 80,
            height: 80,
            splitColumn: 60,
            leftRGB: (255, 0, 0),
            rightRGB: (0, 0, 255)
        )
        let url = dir.appending(path: "split.png")
        try writePNG(image, to: url)

        let swatches = try ColorPaletteAnalyzer.extractPalette(from: url, count: 4)
        #expect(swatches.count == 2)
        #expect(swatches[0].hexString == "#FF0000")
        #expect(abs(swatches[0].coveragePercent - 75.0) < 0.01)
        #expect(swatches[1].hexString == "#0000FF")
        #expect(abs(swatches[1].coveragePercent - 25.0) < 0.01)

        let missing = dir.appending(path: "missing.png")
        #expect(throws: ColorPaletteSlicerError.unreadableImage("missing.png")) {
            _ = try ColorPaletteAnalyzer.extractPalette(from: missing)
        }
    }

    @Test func wcagContrastRatiosAndComplianceThresholds() {
        let black = ExtractedColorSwatch(red: 0, green: 0, blue: 0)
        let white = ExtractedColorSwatch(red: 1, green: 1, blue: 1)

        #expect(abs(black.relativeLuminance - 0.0) < 1e-9)
        #expect(abs(white.relativeLuminance - 1.0) < 1e-9)

        let blackOnWhite = ColorPaletteAnalyzer.contrastReport(foreground: black, background: white)
        let whiteOnBlack = ColorPaletteAnalyzer.contrastReport(foreground: white, background: black)
        #expect(blackOnWhite == whiteOnBlack)
        #expect(abs(blackOnWhite.ratio - 21.0) < 1e-9)
        #expect(blackOnWhite.formattedRatio == "21.00:1")
        #expect(blackOnWhite.passesAALarge)
        #expect(blackOnWhite.passesAA)
        #expect(blackOnWhite.passesAAALarge)
        #expect(blackOnWhite.passesAAA)

        let steel = ExtractedColorSwatch(red: 0.2, green: 0.4, blue: 0.6)
        let sameReport = ColorPaletteAnalyzer.contrastReport(foreground: steel, background: steel)
        #expect(abs(sameReport.ratio - 1.0) < 1e-9)
        #expect(sameReport.formattedRatio == "1.00:1")
        #expect(!sameReport.passesAALarge)
        #expect(!sameReport.passesAA)
        #expect(!sameReport.passesAAALarge)
        #expect(!sameReport.passesAAA)

        // WCAG 2.1 linear segment check for channel <= 0.04045.
        let lowChannel = 10.0 / 255.0
        let nearBlack = ExtractedColorSwatch(red: lowChannel, green: lowChannel, blue: lowChannel)
        #expect(abs(nearBlack.relativeLuminance - (lowChannel / 12.92)) < 1e-9)

        // #949494 on #FFFFFF -> ~3.03:1 (passes AA Large only).
        let aaLargeGray = ExtractedColorSwatch(red: 148.0 / 255.0, green: 148.0 / 255.0, blue: 148.0 / 255.0)
        let aaLargeReport = ColorPaletteAnalyzer.contrastReport(foreground: aaLargeGray, background: white)
        #expect(aaLargeReport.ratio >= 3.0 && aaLargeReport.ratio < 4.5)
        #expect(aaLargeReport.passesAALarge)
        #expect(!aaLargeReport.passesAA)
        #expect(!aaLargeReport.passesAAALarge)
        #expect(!aaLargeReport.passesAAA)

        // #767676 on #FFFFFF -> ~4.54:1 (passes AA Normal & AAA Large, fails AAA Normal).
        let aaGray = ExtractedColorSwatch(red: 118.0 / 255.0, green: 118.0 / 255.0, blue: 118.0 / 255.0)
        let aaReport = ColorPaletteAnalyzer.contrastReport(foreground: aaGray, background: white)
        #expect(aaReport.ratio >= 4.5 && aaReport.ratio < 7.0)
        #expect(aaReport.passesAALarge)
        #expect(aaReport.passesAA)
        #expect(aaReport.passesAAALarge)
        #expect(!aaReport.passesAAA)

        // #595959 on #FFFFFF -> ~7.00:1 (passes AAA Normal).
        let aaaGray = ExtractedColorSwatch(red: 89.0 / 255.0, green: 89.0 / 255.0, blue: 89.0 / 255.0)
        let aaaReport = ColorPaletteAnalyzer.contrastReport(foreground: aaaGray, background: white)
        #expect(aaaReport.ratio >= 7.0)
        #expect(aaaReport.passesAALarge)
        #expect(aaaReport.passesAA)
        #expect(aaaReport.passesAAALarge)
        #expect(aaaReport.passesAAA)
    }

    @Test func exportPaletteTokensCSSSwiftUIAndJSON() throws {
        let swatches = [
            ExtractedColorSwatch(red: 1, green: 0, blue: 0, coveragePercent: 75.0),
            ExtractedColorSwatch(red: 0, green: 0, blue: 1, coveragePercent: 25.0),
        ]

        let css = ColorPaletteAnalyzer.exportPaletteTokens(swatches, format: .cssVariables)
        #expect(css.contains(":root {"))
        #expect(css.contains("--palette-color-1: #FF0000;"))
        #expect(css.contains("--palette-color-2: #0000FF;"))

        let swiftUI = ColorPaletteAnalyzer.exportPaletteTokens(swatches, format: .swiftUI)
        #expect(swiftUI.contains("import SwiftUI"))
        #expect(swiftUI.contains("extension Color {"))
        #expect(swiftUI.contains("paletteColor1 = Color(red: 1.00, green: 0.00, blue: 0.00)"))
        #expect(swiftUI.contains("paletteColor2 = Color(red: 0.00, green: 0.00, blue: 1.00)"))

        let json = ColorPaletteAnalyzer.exportPaletteTokens(swatches, format: .json)
        let parsed = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]]
        let items = try #require(parsed)
        #expect(items.count == 2)
        #expect(items[0]["hex"] as? String == "#FF0000")
        #expect(items[0]["rgb"] as? String == "rgb(255, 0, 0)")
        #expect(items[0]["coveragePercent"] as? Double == 75.0)
        #expect(items[1]["hex"] as? String == "#0000FF")

        #expect(ColorPaletteAnalyzer.exportPaletteTokens([], format: .json) == "[]")
    }

    @Test func assetSlicerSpecsCoverAllPresets() {
        let iconSpecs = AssetSlicerService.specs(for: .appleAppIcon, baseName: "Logo")
        #expect(iconSpecs.map(\.width) == [16, 32, 64, 128, 256, 512, 1024])
        #expect(iconSpecs.map(\.height) == [16, 32, 64, 128, 256, 512, 1024])

        let faviconSpecs = AssetSlicerService.specs(for: .webFavicon, baseName: "Site")
        #expect(faviconSpecs.map(\.width) == [16, 32, 48, 180, 192, 512])
        #expect(faviconSpecs.map(\.height) == [16, 32, 48, 180, 192, 512])

        let retinaSpecs = AssetSlicerService.specs(for: .retinaScaleSet, baseName: "Badge")
        #expect(retinaSpecs.map(\.fileName) == ["Badge@1x.png", "Badge@2x.png", "Badge@3x.png"])
        #expect(retinaSpecs.map(\.width) == [128, 256, 384])
        #expect(retinaSpecs.map(\.height) == [128, 256, 384])

        let socialSpecs = AssetSlicerService.specs(for: .socialCards, baseName: "Hero")
        #expect(socialSpecs.count == 3)
        #expect(socialSpecs[0].width == 1200 && socialSpecs[0].height == 630)
        #expect(socialSpecs[1].width == 1080 && socialSpecs[1].height == 1080)
        #expect(socialSpecs[2].width == 1080 && socialSpecs[2].height == 1920)
    }

    @Test func assetSlicerCreatesExactPNGDimensionsWithoutOverwriting() throws {
        let dir = try makePaletteTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sourceImage = try makeSplitColorImage(
            width: 1600,
            height: 900,
            splitColumn: 800,
            leftRGB: (20, 120, 220),
            rightRGB: (240, 160, 40)
        )
        let sourceURL = dir.appending(path: "brand-hero.png")
        try writePNG(sourceImage, to: sourceURL)

        let destinationDir = dir.appending(path: "exports", directoryHint: .isDirectory)
        let pngMagic = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

        let firstSocial = try AssetSlicerService.slice(
            sourceURL: sourceURL,
            preset: .socialCards,
            destinationDirectory: destinationDir
        )
        let expectedSpecs = AssetSlicerService.specs(for: .socialCards, baseName: "brand-hero")
        #expect(firstSocial.outputDirectory.lastPathComponent == "brand-hero-social-cards")
        #expect(firstSocial.producedURLs.count == expectedSpecs.count)

        for (url, spec) in zip(firstSocial.producedURLs, expectedSpecs) {
            #expect(url.lastPathComponent == spec.fileName)
            let data = try Data(contentsOf: url)
            #expect(data.prefix(8) == pngMagic)
            let dims = try readImageDimensions(at: url)
            #expect(dims.width == spec.width)
            #expect(dims.height == spec.height)
        }

        let folderItems = try FileManager.default.contentsOfDirectory(
            at: firstSocial.outputDirectory,
            includingPropertiesForKeys: nil
        )
        #expect(!folderItems.contains { $0.lastPathComponent.contains(".partial-") })

        // Slicing a second time into the same destination must create a collision-free subfolder.
        let secondSocial = try AssetSlicerService.slice(
            sourceURL: sourceURL,
            preset: .socialCards,
            destinationDirectory: destinationDir
        )
        #expect(secondSocial.outputDirectory != firstSocial.outputDirectory)
        #expect(secondSocial.outputDirectory.lastPathComponent == "brand-hero-social-cards-2")
        #expect(secondSocial.producedURLs.count == expectedSpecs.count)

        for url in firstSocial.producedURLs + secondSocial.producedURLs {
            #expect(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
        }

        let iconResult = try AssetSlicerService.slice(
            sourceURL: sourceURL,
            preset: .appleAppIcon,
            destinationDirectory: destinationDir
        )
        let iconSpecs = AssetSlicerService.specs(for: .appleAppIcon, baseName: "brand-hero")
        #expect(iconResult.producedURLs.count == 7)
        for (url, spec) in zip(iconResult.producedURLs, iconSpecs) {
            let dims = try readImageDimensions(at: url)
            #expect(dims.width == spec.width)
            #expect(dims.height == spec.height)
        }
    }

    @MainActor
    @Test func modelLoadsPaletteAndSlicesWithRelaunchGateAndRecentOutputs() async throws {
        let dir = try makePaletteTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let suite = "ColorPaletteAndSlicerTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let gate = RelaunchGate()
        let recentOutputs = RecentOutputsStore(defaults: defaults)
        let model = ColorPaletteAndSlicerModel(relaunchGate: gate, recentOutputs: recentOutputs)

        let sourceImage = try makeSplitColorImage(
            width: 128,
            height: 128,
            splitColumn: 96,
            leftRGB: (255, 0, 0),
            rightRGB: (0, 0, 255)
        )
        let sourceURL = dir.appending(path: "swatch.png")
        try writePNG(sourceImage, to: sourceURL)

        model.loadImage(from: sourceURL)
        await model.waitForCurrentTask()

        #expect(model.error == nil)
        #expect(!model.isWorking)
        #expect(model.swatches.count == 2)
        #expect(model.contrastReport != nil)

        let initialFG = model.foregroundSwatch?.id
        let initialBG = model.backgroundSwatch?.id
        model.swapContrastSwatches()
        #expect(model.foregroundSwatch?.id == initialBG)
        #expect(model.backgroundSwatch?.id == initialFG)

        model.selectedPreset = .retinaScaleSet
        let outDir = dir.appending(path: "sliced", directoryHint: .isDirectory)
        model.sliceAssets(to: outDir)
        await model.waitForCurrentTask()

        #expect(model.error == nil)
        #expect(!model.isWorking)
        #expect(!gate.isBusy)
        let result = try #require(model.sliceResult)
        #expect(result.producedURLs.count == 3)
        #expect(recentOutputs.entries.count == 1)
        #expect(recentOutputs.entries[0].toolID == FileLabTool().id)
        #expect(recentOutputs.entries[0].inputCount == 1)
        #expect(
            recentOutputs.entries[0].outputPaths
                == result.producedURLs.map { $0.path(percentEncoded: false) }
        )
    }
}
