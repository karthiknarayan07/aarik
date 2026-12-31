import AVFoundation
import AppCore
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import Testing
import os

@testable import FileLabTool

private func makeCropTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(
        path: "video-crop-watermark-tests-\(UUID().uuidString)",
        directoryHint: .isDirectory
    )
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func makeFourQuadrantImage(width: Int = 160, height: Int = 160) throws -> CGImage {
    let bytesPerRow = width * 4
    var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
    let halfW = width / 2
    let halfH = height / 2

    for row in 0..<height {
        for col in 0..<width {
            let offset = (row * width + col) * 4
            switch (row < halfH, col < halfW) {
            case (true, true):
                // Top-left: Red
                pixels[offset] = 230
                pixels[offset + 1] = 30
                pixels[offset + 2] = 30
            case (true, false):
                // Top-right: Green
                pixels[offset] = 30
                pixels[offset + 1] = 210
                pixels[offset + 2] = 40
            case (false, true):
                // Bottom-left: Blue
                pixels[offset] = 30
                pixels[offset + 1] = 60
                pixels[offset + 2] = 230
            case (false, false):
                // Bottom-right: Yellow
                pixels[offset] = 235
                pixels[offset + 1] = 210
                pixels[offset + 2] = 25
            }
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

private func readRGBAPixels(from image: CGImage) throws -> [UInt8] {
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

private func pixelAt(
    x: Int,
    y: Int,
    width: Int,
    in bytes: [UInt8]
) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
    let offset = (y * width + x) * 4
    return (bytes[offset], bytes[offset + 1], bytes[offset + 2], bytes[offset + 3])
}

private func countOpaquePixels(
    in bytes: [UInt8],
    imageWidth: Int,
    xRange: Range<Int>,
    yRange: Range<Int>
) -> Int {
    var count = 0
    for y in yRange {
        for x in xRange {
            let offset = (y * imageWidth + x) * 4
            if bytes[offset + 3] > 20 {
                count += 1
            }
        }
    }
    return count
}

private func writeSyntheticVideo(
    to url: URL,
    width: Int = 240,
    height: Int = 160,
    fps: Int = 10,
    frameCount: Int = 12
) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let videoSettings: [String: Any] = [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: width,
        AVVideoHeightKey: height,
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    input.expectsMediaDataInRealTime = false
    let bufferAttributes: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height,
    ]
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: input,
        sourcePixelBufferAttributes: bufferAttributes
    )
    writer.add(input)
    #expect(writer.startWriting())
    writer.startSession(atSourceTime: .zero)

    for frameIndex in 0..<frameCount {
        while !input.isReadyForMoreMediaData {
            try await Task.sleep(for: .milliseconds(2))
        }
        let pool = try #require(adaptor.pixelBufferPool)
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
        #expect(status == kCVReturnSuccess)
        let buffer = try #require(pixelBuffer)

        CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
            let ptr = base.assumingMemoryBound(to: UInt8.self)
            let red = UInt8((40 + frameIndex * 16) % 255)
            let green = UInt8((90 + frameIndex * 12) % 255)
            let blue = UInt8((180 - frameIndex * 8 + 255) % 255)
            for row in 0..<height {
                let rowOffset = row * bytesPerRow
                for col in 0..<width {
                    let px = rowOffset + col * 4
                    ptr[px] = blue
                    ptr[px + 1] = green
                    ptr[px + 2] = red
                    ptr[px + 3] = 255
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])

        let pts = CMTime(value: CMTimeValue(frameIndex), timescale: CMTimeScale(fps))
        #expect(adaptor.append(buffer, withPresentationTime: pts))
    }

    input.markAsFinished()
    await writer.finishWriting()
    #expect(writer.status == .completed)
}

@Suite struct VideoCropWatermarkTests {
    @Test func normalizedCropRectClampingAndInvariants() {
        let tiny = NormalizedCropRect(x: -0.5, y: -0.3, width: 0.01, height: 0.02)
        #expect(tiny.x == 0.0)
        #expect(tiny.y == 0.0)
        #expect(tiny.width == 0.1)
        #expect(tiny.height == 0.1)

        let overflow = NormalizedCropRect(x: 0.9, y: 0.85, width: 0.4, height: 0.5)
        #expect(abs(overflow.width - 0.4) < 1e-9)
        #expect(abs(overflow.height - 0.5) < 1e-9)
        #expect(abs(overflow.x - 0.6) < 1e-9)
        #expect(abs(overflow.y - 0.5) < 1e-9)
        #expect(overflow.x + overflow.width <= 1.0 + 1e-9)
        #expect(overflow.y + overflow.height <= 1.0 + 1e-9)

        let nonFinite = NormalizedCropRect(x: .nan, y: .infinity, width: -.infinity, height: .nan)
        #expect(nonFinite == .full)

        var mutable = NormalizedCropRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5)
        mutable.x = 0.9
        #expect(abs(mutable.x - 0.5) < 1e-9)
        mutable.width = 0.8
        #expect(abs(mutable.width - 0.8) < 1e-9)
        #expect(abs(mutable.x - 0.2) < 1e-9)
    }

    @Test func pixelRectAndCICropRectEvenAlignmentAndYFlip() {
        // Odd source dimensions and fractional crop must produce even integer dimensions >= 16.
        let fractional = NormalizedCropRect(x: 0.1, y: 0.2, width: 0.333, height: 0.277)
        let px = fractional.pixelRect(sourceWidth: 1921, sourceHeight: 1081)
        #expect(Int(px.width) >= 16)
        #expect(Int(px.height) >= 16)
        #expect(Int(px.width) % 2 == 0)
        #expect(Int(px.height) % 2 == 0)
        #expect(px.minX >= 0 && px.maxX <= 1921)
        #expect(px.minY >= 0 && px.maxY <= 1081)

        // Small crop clamps up to 16 even.
        let tinyPx = NormalizedCropRect(x: 0, y: 0, width: 0.1, height: 0.1).pixelRect(
            sourceWidth: 100,
            sourceHeight: 100
        )
        #expect(Int(tinyPx.width) == 16)
        #expect(Int(tinyPx.height) == 16)

        // CoreImage Y-axis flip on 100 x 100 extent.
        let extent = CGRect(x: 0, y: 0, width: 100, height: 100)
        let topLeftCI = NormalizedCropRect(x: 0, y: 0, width: 0.5, height: 0.5).ciCropRect(extent: extent)
        #expect(topLeftCI == CGRect(x: 0, y: 50, width: 50, height: 50))

        let bottomRightCI = NormalizedCropRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5).ciCropRect(extent: extent)
        #expect(bottomRightCI == CGRect(x: 50, y: 0, width: 50, height: 50))

        let asymmetricCI = NormalizedCropRect(x: 0.1, y: 0.2, width: 0.4, height: 0.3).ciCropRect(extent: extent)
        #expect(asymmetricCI == CGRect(x: 10, y: 50, width: 40, height: 30))

        // Non-zero extent origin shifts properly.
        let shiftedExtent = CGRect(x: 20, y: 40, width: 100, height: 100)
        let shiftedCI = NormalizedCropRect(x: 0, y: 0, width: 0.5, height: 0.5).ciCropRect(extent: shiftedExtent)
        #expect(shiftedCI == CGRect(x: 20, y: 90, width: 50, height: 50))
    }

    @Test func fittedAspectRatioPresetsForLandscapeAndPortrait() throws {
        // Landscape 1920 x 1080 source.
        let ratio9x16 = try #require(VideoAspectPreset.ratio9x16.aspectRatio)
        let portraitFromLandscape = NormalizedCropRect.full.fitted(
            toAspectRatio: ratio9x16,
            sourceWidth: 1920,
            sourceHeight: 1080
        )
        #expect(abs(portraitFromLandscape.height - 1.0) < 1e-6)
        #expect(abs(portraitFromLandscape.y) < 1e-6)
        #expect(abs((portraitFromLandscape.x + portraitFromLandscape.width / 2.0) - 0.5) < 1e-6)
        let px9x16 = portraitFromLandscape.pixelRect(sourceWidth: 1920, sourceHeight: 1080)
        #expect(Int(px9x16.width) == 608)
        #expect(Int(px9x16.height) == 1080)

        let ratio1x1 = try #require(VideoAspectPreset.ratio1x1.aspectRatio)
        let square = NormalizedCropRect.full.fitted(
            toAspectRatio: ratio1x1,
            sourceWidth: 1920,
            sourceHeight: 1080
        )
        let px1x1 = square.pixelRect(sourceWidth: 1920, sourceHeight: 1080)
        #expect(Int(px1x1.width) == 1080)
        #expect(Int(px1x1.height) == 1080)
        #expect(abs((square.x + square.width / 2.0) - 0.5) < 1e-6)

        let ratio4x5 = try #require(VideoAspectPreset.ratio4x5.aspectRatio)
        let social4x5 = NormalizedCropRect.full.fitted(
            toAspectRatio: ratio4x5,
            sourceWidth: 1920,
            sourceHeight: 1080
        )
        let px4x5 = social4x5.pixelRect(sourceWidth: 1920, sourceHeight: 1080)
        #expect(Int(px4x5.width) == 864)
        #expect(Int(px4x5.height) == 1080)

        // Portrait 1080 x 1920 source cropped to 16:9.
        let ratio16x9 = try #require(VideoAspectPreset.ratio16x9.aspectRatio)
        let widescreenFromPortrait = NormalizedCropRect.full.fitted(
            toAspectRatio: ratio16x9,
            sourceWidth: 1080,
            sourceHeight: 1920
        )
        #expect(abs(widescreenFromPortrait.width - 1.0) < 1e-6)
        #expect(abs(widescreenFromPortrait.x) < 1e-6)
        #expect(abs((widescreenFromPortrait.y + widescreenFromPortrait.height / 2.0) - 0.5) < 1e-6)
        let px16x9 = widescreenFromPortrait.pixelRect(sourceWidth: 1080, sourceHeight: 1920)
        #expect(Int(px16x9.width) == 1080)
        #expect(Int(px16x9.height) == 608)

        #expect(VideoAspectPreset.free.aspectRatio == nil)
    }

    @Test func renderWatermarkOverlayCoversAllPositionsAndRejectsBlankText() throws {
        let size = CGSize(width: 320, height: 180)
        #expect(
            VideoCropWatermarkEngine.renderWatermarkOverlay(
                text: "   ",
                size: size,
                position: .bottomRight,
                opacity: 0.72,
                fontScale: 0.04
            ) == nil
        )

        for position in VideoWatermarkPosition.allCases {
            let overlay = try #require(
                VideoCropWatermarkEngine.renderWatermarkOverlay(
                    text: "Studio Cut",
                    size: size,
                    position: position,
                    opacity: 0.85,
                    fontScale: 0.045
                )
            )
            #expect(overlay.width == 320)
            #expect(overlay.height == 180)

            let pixels = try readRGBAPixels(from: overlay)
            let regionX: Range<Int>
            let regionY: Range<Int>
            switch position {
            case .topLeft:
                regionX = 0..<160
                regionY = 0..<90
            case .topRight:
                regionX = 160..<320
                regionY = 0..<90
            case .bottomLeft:
                regionX = 0..<160
                regionY = 90..<180
            case .bottomRight:
                regionX = 160..<320
                regionY = 90..<180
            case .center:
                regionX = 80..<240
                regionY = 45..<135
            }
            let drawnPixels = countOpaquePixels(
                in: pixels,
                imageWidth: overlay.width,
                xRange: regionX,
                yRange: regionY
            )
            #expect(drawnPixels > 100)
        }

        let sampleDate = Date(timeIntervalSince1970: 1_735_689_600)
        let textOnly = VideoWatermarkOptions(isEnabled: true, text: "Proof", includeCreationDate: false)
        #expect(textOnly.resolvedText(creationDate: sampleDate) == "Proof")

        let combined = VideoWatermarkOptions(isEnabled: true, text: "Proof", includeCreationDate: true)
        let combinedResolved = combined.resolvedText(creationDate: sampleDate)
        #expect(combinedResolved.hasPrefix("Proof • "))
        #expect(combinedResolved.count > "Proof • ".count)

        let dateOnly = VideoWatermarkOptions(isEnabled: true, text: "  ", includeCreationDate: true)
        #expect(!dateOnly.resolvedText(creationDate: sampleDate).isEmpty)
        #expect(dateOnly.resolvedText(creationDate: nil).isEmpty)
    }

    @Test func applyCropAndWatermarkSelectsExactQuadrantColorsAndDimensions() throws {
        let fourQuad = try makeFourQuadrantImage(width: 160, height: 160)
        let sourceCI = CIImage(cgImage: fourQuad)
        let ciContext = CIContext()

        let cases: [(NormalizedCropRect, (UInt8, UInt8, UInt8))] = [
            (NormalizedCropRect(x: 0, y: 0, width: 0.5, height: 0.5), (230, 30, 30)),
            (NormalizedCropRect(x: 0.5, y: 0, width: 0.5, height: 0.5), (30, 210, 40)),
            (NormalizedCropRect(x: 0, y: 0.5, width: 0.5, height: 0.5), (30, 60, 230)),
            (NormalizedCropRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5), (235, 210, 25)),
        ]

        for (cropRect, expectedRGB) in cases {
            let options = VideoCropWatermarkOptions(cropRect: cropRect)
            let croppedCI = VideoCropWatermarkEngine.applyCropAndWatermark(
                to: sourceCI,
                options: options,
                watermarkCI: nil
            )
            #expect(croppedCI.extent == CGRect(x: 0, y: 0, width: 80, height: 80))

            let rendered = try #require(ciContext.createCGImage(croppedCI, from: croppedCI.extent))
            #expect(rendered.width == 80)
            #expect(rendered.height == 80)

            let pixels = try readRGBAPixels(from: rendered)
            let center = pixelAt(x: 40, y: 40, width: rendered.width, in: pixels)
            #expect(abs(Int(center.r) - Int(expectedRGB.0)) < 25)
            #expect(abs(Int(center.g) - Int(expectedRGB.1)) < 25)
            #expect(abs(Int(center.b) - Int(expectedRGB.2)) < 25)
        }

        // Verify compositing watermark keeps exact cropped extent.
        let watermarkCG = try #require(
            VideoCropWatermarkEngine.renderWatermarkOverlay(
                text: "Preview",
                size: CGSize(width: 80, height: 80),
                position: .center,
                opacity: 0.9,
                fontScale: 0.08
            )
        )
        let topLeftOptions = VideoCropWatermarkOptions(
            cropRect: NormalizedCropRect(x: 0, y: 0, width: 0.5, height: 0.5)
        )
        let watermarkedCI = VideoCropWatermarkEngine.applyCropAndWatermark(
            to: sourceCI,
            options: topLeftOptions,
            watermarkCI: CIImage(cgImage: watermarkCG)
        )
        #expect(watermarkedCI.extent == CGRect(x: 0, y: 0, width: 80, height: 80))
    }

    @Test func exportEndToEndProducesCroppedVideoGuardsOverwriteAndLeavesNoPartials() async throws {
        let dir = try makeCropTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let videoURL = dir.appending(path: "source_clip.mov")
        try await writeSyntheticVideo(to: videoURL, width: 240, height: 160, fps: 10, frameCount: 12)

        // Inspect & preview frame.
        let (info, preview) = try await VideoCropWatermarkEngine.loadSourceInfoAndPreview(from: videoURL)
        #expect(info.fileName == "source_clip.mov")
        #expect(info.naturalWidth == 240)
        #expect(info.naturalHeight == 160)
        #expect(info.durationSeconds > 0.5)
        #expect(preview.width > 0 && preview.height > 0)

        // Suggested output URL collision avoidance.
        let suggested1 = VideoCropWatermarkEngine.suggestedOutputURL(for: videoURL, in: dir, codec: .h264)
        #expect(suggested1.lastPathComponent == "source_clip-reframed.mp4")

        let cropRect = NormalizedCropRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        let expectedPixelRect = cropRect.pixelRect(sourceWidth: 240, sourceHeight: 160)
        #expect(Int(expectedPixelRect.width) == 120)
        #expect(Int(expectedPixelRect.height) == 80)

        let options = VideoCropWatermarkOptions(
            cropRect: cropRect,
            aspectPreset: .free,
            watermark: VideoWatermarkOptions(
                isEnabled: true,
                text: "Draft",
                includeCreationDate: false,
                position: .bottomRight,
                opacity: 0.8,
                fontScale: 0.05
            ),
            codec: .h264,
            preserveMetadata: true,
            muteAudio: true
        )

        let progressLog = OSAllocatedUnfairLock(initialState: [Double]())
        let result = try await VideoCropWatermarkEngine.export(
            from: videoURL,
            outputURL: suggested1,
            options: options
        ) { value in
            progressLog.withLock { $0.append(value) }
        }

        #expect(result.outputURL == suggested1)
        #expect(result.outputWidth == 120)
        #expect(result.outputHeight == 80)
        #expect(result.outputBytes > 0)
        #expect(result.durationSeconds > 0.5)

        let recorded = progressLog.withLock { $0 }
        #expect(recorded.last == 1.0)

        // Verify exported file opens cleanly with matching cropped dimensions.
        let exportedAsset = AVURLAsset(url: suggested1)
        let exportedTracks = try await exportedAsset.loadTracks(withMediaType: .video)
        let exportedVideoTrack = try #require(exportedTracks.first)
        let exportedSize = try await exportedVideoTrack.load(.naturalSize)
        let exportedTransform = try await exportedVideoTrack.load(.preferredTransform)
        let oriented = exportedSize.applying(exportedTransform)
        #expect(Int(abs(oriented.width).rounded()) == 120)
        #expect(Int(abs(oriented.height).rounded()) == 80)

        // Next suggested filename increments cleanly.
        let suggested2 = VideoCropWatermarkEngine.suggestedOutputURL(for: videoURL, in: dir, codec: .h264)
        #expect(suggested2.lastPathComponent == "source_clip-reframed-2.mp4")

        // Non-overwrite guard: exporting to an existing file throws `.outputExists` and preserves content.
        let originalBytes = try Data(contentsOf: suggested1)
        await #expect(throws: VideoCropWatermarkError.outputExists("source_clip-reframed.mp4")) {
            try await VideoCropWatermarkEngine.export(
                from: videoURL,
                outputURL: suggested1,
                options: options
            )
        }
        #expect(try Data(contentsOf: suggested1) == originalBytes)

        // Missing video throws `.unreadableVideo`.
        let missingURL = dir.appending(path: "missing.mov")
        await #expect(throws: VideoCropWatermarkError.unreadableVideo) {
            try await VideoCropWatermarkEngine.export(
                from: missingURL,
                outputURL: suggested2,
                options: options
            )
        }

        // Zero leftover `.partial-` files.
        let contents = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        #expect(!contents.contains { $0.lastPathComponent.contains(".partial-") })
    }
}
