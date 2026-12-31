import AppCore
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import FileLabTool

private func makeCollageTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(
        path: "photo-collage-tests-\(UUID().uuidString)",
        directoryHint: .isDirectory
    )
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func makeSolidCollageImage(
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

private func writeTempPNG(
    to url: URL,
    width: Int,
    height: Int,
    r: UInt8,
    g: UInt8,
    b: UInt8,
    metadata: [String: Any]? = nil
) throws {
    let image = try makeSolidCollageImage(width: width, height: height, r: r, g: g, b: b)
    let destination = try #require(
        CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    )
    CGImageDestinationAddImage(destination, image, metadata as CFDictionary?)
    #expect(CGImageDestinationFinalize(destination))
}

private func writeTempJPEGWithMetadata(
    to url: URL,
    width: Int,
    height: Int,
    r: UInt8,
    g: UInt8,
    b: UInt8,
    metadata: [String: Any]
) throws {
    let image = try makeSolidCollageImage(width: width, height: height, r: r, g: g, b: b)
    let destination = try #require(
        CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
    )
    CGImageDestinationAddImage(destination, image, metadata as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))
}

private func rgbaPixelAt(x: Int, y: Int, in image: CGImage) throws -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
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
    let offset = (y * width + x) * 4
    return (pixels[offset], pixels[offset + 1], pixels[offset + 2], pixels[offset + 3])
}

@Suite struct PhotoCollageRendererTests {
    @Test func computeLayoutSatisfiesGeometryInvariantsForAllStylesAndCounts() {
        let testCanvases: [CGSize] = CollageAspectPreset.allCases.map(\.pixelSize)
        let paddingSpacingPairs: [(CGFloat, CGFloat)] = [
            (0, 0),
            (36, 24),
            (120, 80),
        ]

        for style in CollageLayoutStyle.allCases {
            for canvasSize in testCanvases {
                for (padding, spacing) in paddingSpacingPairs {
                    for count in 2...PhotoCollageRenderer.maxImages {
                        let frames = PhotoCollageRenderer.computeLayout(
                            imageCount: count,
                            canvasSize: canvasSize,
                            style: style,
                            padding: padding,
                            spacing: spacing
                        )

                        #expect(frames.count == count)
                        let indices = Set(frames.map(\.imageIndex))
                        #expect(indices == Set(0..<count))

                        for frame in frames {
                            #expect(frame.rect.width > 0)
                            #expect(frame.rect.height > 0)
                            #expect(frame.rect.minX >= 0)
                            #expect(frame.rect.minY >= 0)
                            #expect(frame.rect.maxX <= canvasSize.width)
                            #expect(frame.rect.maxY <= canvasSize.height)
                        }

                        for i in 0..<frames.count {
                            for j in (i + 1)..<frames.count {
                                let intersection = frames[i].rect.intersection(frames[j].rect)
                                let overlapArea =
                                    intersection.isNull ? 0 : max(0, intersection.width) * max(0, intersection.height)
                                #expect(overlapArea == 0)
                                #expect(!frames[i].rect.intersects(frames[j].rect))
                            }
                        }
                    }
                }
            }
        }
    }

    @Test func computeLayoutHandlesEdgeCasesAndCapsAtMaxImages() {
        let square = CollageAspectPreset.square1x1.pixelSize
        #expect(
            PhotoCollageRenderer.computeLayout(
                imageCount: 0,
                canvasSize: square,
                style: .autoGrid,
                padding: 20,
                spacing: 12
            ).isEmpty
        )
        #expect(
            PhotoCollageRenderer.computeLayout(
                imageCount: 4,
                canvasSize: .zero,
                style: .grid2x2,
                padding: 20,
                spacing: 12
            ).isEmpty
        )

        let capped = PhotoCollageRenderer.computeLayout(
            imageCount: 25,
            canvasSize: square,
            style: .autoGrid,
            padding: 24,
            spacing: 16
        )
        #expect(capped.count == PhotoCollageRenderer.maxImages)
    }

    @Test func renderMatchesExactDimensionsForEveryAspectPreset() throws {
        let red = try makeSolidCollageImage(width: 160, height: 120, r: 220, g: 50, b: 60)
        let blue = try makeSolidCollageImage(width: 120, height: 160, r: 40, g: 110, b: 230)
        let inputs = [
            (image: red, caption: "Red Photo"),
            (image: blue, caption: "Blue Photo"),
        ]

        let expectedDimensions: [(CollageAspectPreset, Int, Int)] = [
            (.square1x1, 2048, 2048),
            (.landscape16x9, 2400, 1350),
            (.classic4x3, 2400, 1800),
            (.portrait9x16, 1350, 2400),
            (.print4x5, 1920, 2400),
        ]

        for (preset, expectedWidth, expectedHeight) in expectedDimensions {
            let options = CollageOptions(
                layout: .sideBySide,
                aspect: preset,
                background: .oceanGradient,
                outerPadding: 40,
                spacing: 24,
                cornerRadius: 20,
                showCaptions: true
            )
            let rendered = try PhotoCollageRenderer.render(images: inputs, options: options, scaleFactor: 1.0)
            #expect(rendered.width == expectedWidth)
            #expect(rendered.height == expectedHeight)
        }

        let scaledOptions = CollageOptions(layout: .sideBySide, aspect: .square1x1, background: .black)
        let preview = try PhotoCollageRenderer.render(images: inputs, options: scaledOptions, scaleFactor: 0.25)
        #expect(preview.width == 512)
        #expect(preview.height == 512)

        let borderPixel = try rgbaPixelAt(x: 2, y: 2, in: preview)
        #expect(borderPixel.r < 30 && borderPixel.g < 30 && borderPixel.b < 30)

        #expect(throws: PhotoCollageError.insufficientImages) {
            _ = try PhotoCollageRenderer.render(
                images: [(image: red, caption: "Solo")],
                options: scaledOptions
            )
        }
    }

    @Test func exportWritesValidPNGStripsMetadataAndNeverOverwritesExistingFile() async throws {
        let dir = try makeCollageTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let photo1 = dir.appending(path: "sunset_beach.jpg")
        let photo2 = dir.appending(path: "mountain_view.png")
        let sensitiveMetadata: [String: Any] = [
            kCGImagePropertyGPSDictionary as String: [
                kCGImagePropertyGPSLatitude as String: 37.3349,
                kCGImagePropertyGPSLatitudeRef as String: "N",
                kCGImagePropertyGPSLongitude as String: 122.0090,
                kCGImagePropertyGPSLongitudeRef as String: "W",
            ],
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifUserComment as String: "Private GPS test comment",
            ],
        ]
        try writeTempJPEGWithMetadata(
            to: photo1,
            width: 120,
            height: 90,
            r: 230,
            g: 90,
            b: 40,
            metadata: sensitiveMetadata
        )
        try writeTempPNG(to: photo2, width: 90, height: 120, r: 40, g: 140, b: 220)

        let outputURL = dir.appending(path: "vacation_collage.png")
        let options = CollageOptions(
            layout: .featuredPlusStrip,
            aspect: .classic4x3,
            background: .warmPaper,
            outerPadding: 32,
            spacing: 20,
            cornerRadius: 16,
            showCaptions: true,
            format: .png
        )

        let exported = try await PhotoCollageRenderer.export(
            urls: [photo1, photo2],
            outputURL: outputURL,
            options: options
        )
        #expect(exported == outputURL)

        let data = try Data(contentsOf: exported)
        let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        #expect(Array(data.prefix(8)) == pngSignature)

        let source = try #require(CGImageSourceCreateWithURL(exported as CFURL, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        #expect(properties[kCGImagePropertyPixelWidth as String] as? Int == 2400)
        #expect(properties[kCGImagePropertyPixelHeight as String] as? Int == 1800)
        #expect(properties[kCGImagePropertyGPSDictionary as String] == nil)
        #expect(properties[kCGImagePropertyExifDictionary as String] == nil)

        // Attempting to export to an existing file must fail with .outputExists and keep existing bytes intact.
        let sentinel = Data("do-not-overwrite".utf8)
        let occupiedURL = dir.appending(path: "existing.png")
        try sentinel.write(to: occupiedURL)

        await #expect(throws: PhotoCollageError.outputExists("existing.png")) {
            _ = try await PhotoCollageRenderer.export(
                urls: [photo1, photo2],
                outputURL: occupiedURL,
                options: options
            )
        }
        #expect(try Data(contentsOf: occupiedURL) == sentinel)

        let contents = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        #expect(!contents.contains { $0.lastPathComponent.contains(".partial-") })
    }

    @Test func exportToDirectoryUsesCollisionSafeFilenamesAndSupportsJPEG() async throws {
        let dir = try makeCollageTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let photo1 = dir.appending(path: "one.png")
        let photo2 = dir.appending(path: "two.png")
        try writeTempPNG(to: photo1, width: 100, height: 100, r: 200, g: 40, b: 40)
        try writeTempPNG(to: photo2, width: 100, height: 100, r: 40, g: 200, b: 80)

        let outDir = dir.appending(path: "out", directoryHint: .isDirectory)
        let options = CollageOptions(
            layout: .sideBySide,
            aspect: .square1x1,
            background: .white,
            format: .jpeg,
            jpegQuality: 0.85
        )

        let first = try await PhotoCollageRenderer.exportToDirectory(
            urls: [photo1, photo2],
            directory: outDir,
            baseName: "Sheet",
            options: options
        )
        let second = try await PhotoCollageRenderer.exportToDirectory(
            urls: [photo1, photo2],
            directory: outDir,
            baseName: "Sheet",
            options: options
        )

        #expect(first.lastPathComponent == "Sheet.jpg")
        #expect(second.lastPathComponent == "Sheet-2.jpg")

        let jpegBytes = try Data(contentsOf: first)
        #expect(Array(jpegBytes.prefix(2)) == [0xFF, 0xD8])
    }

    @MainActor
    @Test func modelAddsReordersExportsAndRecordsRecentOutput() async throws {
        let dir = try makeCollageTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let photo1 = dir.appending(path: "alpha.png")
        let photo2 = dir.appending(path: "beta.png")
        try writeTempPNG(to: photo1, width: 100, height: 80, r: 210, g: 60, b: 60)
        try writeTempPNG(to: photo2, width: 80, height: 100, r: 50, g: 120, b: 220)

        let suite = "PhotoCollageModelTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let recentOutputs = RecentOutputsStore(defaults: defaults)
        let model = PhotoCollageModel(recentOutputs: recentOutputs)
        defer { model.clear() }

        model.addFiles([photo1, photo2])
        await model.waitForPendingTasks()

        #expect(model.items.count == 2)
        #expect(model.previewImage != nil)

        let firstID = model.items[0].id
        model.moveItemRight(id: firstID)
        await model.waitForPendingTasks()
        #expect(model.items[1].id == firstID)

        let exportDir = dir.appending(path: "exported", directoryHint: .isDirectory)
        model.exportCollage(to: exportDir)
        await model.waitForPendingTasks()

        let savedURL = try #require(model.lastExportedURL)
        #expect(FileManager.default.fileExists(atPath: savedURL.path))
        #expect(recentOutputs.entries.count == 1)
        #expect(recentOutputs.entries[0].toolID == FileLabTool().id)
        #expect(recentOutputs.entries[0].actionTitle == "Photo Collage")
        #expect(recentOutputs.entries[0].inputCount == 2)
    }
}
