import AVFoundation
import AppCore
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import Testing
import os

@testable import FileLabTool

private func makeStoryboardTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(
        path: "video-storyboard-tests-\(UUID().uuidString)",
        directoryHint: .isDirectory
    )
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func makeSolidFrame(
    width: Int,
    height: Int,
    r: UInt8,
    g: UInt8,
    b: UInt8
) throws -> CGImage {
    let bytesPerRow = width * 4
    var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
    for idx in stride(from: 0, to: pixels.count, by: 4) {
        pixels[idx] = r
        pixels[idx + 1] = g
        pixels[idx + 2] = b
        pixels[idx + 3] = 255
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

private func writeSyntheticVideo(
    to url: URL,
    width: Int = 160,
    height: Int = 90,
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
            let red = UInt8((frameIndex * 20) % 255)
            let green = UInt8((80 + frameIndex * 15) % 255)
            let blue = UInt8((200 - frameIndex * 10 + 255) % 255)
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

@Suite struct VideoStoryboardGeneratorTests {
    @Test func sampleTimestampsSpacingAndBounds() {
        let samples = VideoStoryboardGenerator.sampleTimestamps(durationSeconds: 10.0, count: 4)
        #expect(samples.count == 4)
        #expect(abs(samples[0] - 1.25) < 1e-9)
        #expect(abs(samples[1] - 3.75) < 1e-9)
        #expect(abs(samples[2] - 6.25) < 1e-9)
        #expect(abs(samples[3] - 8.75) < 1e-9)

        for value in samples {
            #expect(value > 0.0)
            #expect(value < 10.0)
        }
        for idx in 1..<samples.count {
            #expect(abs((samples[idx] - samples[idx - 1]) - 2.5) < 1e-9)
        }

        let single = VideoStoryboardGenerator.sampleTimestamps(durationSeconds: 60.0, count: 1)
        #expect(single.count == 1)
        #expect(abs(single[0] - 30.0) < 1e-9)

        #expect(VideoStoryboardGenerator.sampleTimestamps(durationSeconds: 0.0, count: 4).isEmpty)
        #expect(VideoStoryboardGenerator.sampleTimestamps(durationSeconds: -5.0, count: 4).isEmpty)
        #expect(VideoStoryboardGenerator.sampleTimestamps(durationSeconds: 10.0, count: 0).isEmpty)
        #expect(VideoStoryboardGenerator.sampleTimestamps(durationSeconds: .nan, count: 4).isEmpty)
        #expect(VideoStoryboardGenerator.sampleTimestamps(durationSeconds: .infinity, count: 4).isEmpty)
    }

    @Test func formatTimestampCoversSecondsMinutesAndHours() {
        #expect(VideoStoryboardGenerator.formatTimestamp(0) == "00:00")
        #expect(VideoStoryboardGenerator.formatTimestamp(5) == "00:05")
        #expect(VideoStoryboardGenerator.formatTimestamp(5.9) == "00:05")
        #expect(VideoStoryboardGenerator.formatTimestamp(83) == "01:23")
        #expect(VideoStoryboardGenerator.formatTimestamp(3723) == "1:02:03")
        #expect(VideoStoryboardGenerator.formatTimestamp(36_000) == "10:00:00")
        #expect(VideoStoryboardGenerator.formatTimestamp(-12) == "00:00")
        #expect(VideoStoryboardGenerator.formatTimestamp(.nan) == "00:00")
        #expect(VideoStoryboardGenerator.formatTimestamp(.infinity) == "00:00")
    }

    @Test func optionsClampingAndPresetMetadata() {
        var options = StoryboardOptions(columns: 0, rows: 99, tileWidth: 40, spacing: -10)
        #expect(options.columns == 1)
        #expect(options.rows == 10)
        #expect(options.tileWidth == 160)
        #expect(options.spacing == 0)

        options.columns = 50
        options.rows = 0
        options.tileWidth = 4000
        options.spacing = 200
        #expect(options.columns == 8)
        #expect(options.rows == 1)
        #expect(options.tileWidth == 960)
        #expect(options.spacing == 48)

        #expect(StoryboardGridPreset.grid3x3.columns == 3)
        #expect(StoryboardGridPreset.grid3x3.rows == 3)
        #expect(StoryboardGridPreset.grid3x3.title == "3×3")
        #expect(StoryboardGridPreset.grid4x4.frameCount == 16)
        #expect(StoryboardGridPreset.grid5x4.frameCount == 20)
        #expect(StoryboardGridPreset.strip4x1.columns == 4)
        #expect(StoryboardGridPreset.strip4x1.rows == 1)
        #expect(StoryboardGridPreset.matching(columns: 4, rows: 1) == .strip4x1)
        #expect(StoryboardGridPreset.matching(columns: 2, rows: 3) == .custom)
    }

    @Test func renderContactSheetGeometryThemeAndHeaderVariants() throws {
        let info = StoryboardVideoInfo(
            fileName: "DemoClip_4K.mov",
            durationSeconds: 83,
            pixelWidth: 1920,
            pixelHeight: 1080,
            frameRate: 60,
            codecName: "HEVC",
            isHDR: true,
            byteSize: 42_000_000
        )
        let frames = [
            StoryboardFrameSample(
                timestampSeconds: 10,
                image: try makeSolidFrame(width: 160, height: 90, r: 220, g: 30, b: 30)
            ),
            StoryboardFrameSample(
                timestampSeconds: 30,
                image: try makeSolidFrame(width: 160, height: 90, r: 30, g: 200, b: 40)
            ),
            StoryboardFrameSample(
                timestampSeconds: 50,
                image: try makeSolidFrame(width: 160, height: 90, r: 35, g: 70, b: 225)
            ),
            StoryboardFrameSample(
                timestampSeconds: 70,
                image: try makeSolidFrame(width: 160, height: 90, r: 230, g: 190, b: 25)
            ),
        ]

        let darkHeaderOptions = StoryboardOptions(
            columns: 2,
            rows: 2,
            tileWidth: 240,
            spacing: 12,
            showHeader: true,
            showTimestamps: true,
            theme: .dark,
            format: .png
        )
        let darkNoHeaderOptions = StoryboardOptions(
            columns: 2,
            rows: 2,
            tileWidth: 240,
            spacing: 12,
            showHeader: false,
            showTimestamps: false,
            theme: .dark,
            format: .png
        )
        let lightHeaderOptions = StoryboardOptions(
            columns: 2,
            rows: 2,
            tileWidth: 240,
            spacing: 12,
            showHeader: true,
            showTimestamps: true,
            theme: .light,
            format: .png
        )

        let darkWithHeader = try VideoStoryboardGenerator.renderContactSheet(
            frames: frames,
            info: info,
            options: darkHeaderOptions
        )
        let darkWithoutHeader = try VideoStoryboardGenerator.renderContactSheet(
            frames: frames,
            info: info,
            options: darkNoHeaderOptions
        )
        let lightWithHeader = try VideoStoryboardGenerator.renderContactSheet(
            frames: frames,
            info: info,
            options: lightHeaderOptions
        )

        let predictedWithHeader = VideoStoryboardGenerator.canvasSize(for: info, options: darkHeaderOptions)
        let predictedWithoutHeader = VideoStoryboardGenerator.canvasSize(for: info, options: darkNoHeaderOptions)

        #expect(darkWithHeader.width == predictedWithHeader.width)
        #expect(darkWithHeader.height == predictedWithHeader.height)
        #expect(darkWithoutHeader.width == predictedWithoutHeader.width)
        #expect(darkWithoutHeader.height == predictedWithoutHeader.height)
        #expect(darkWithHeader.width == darkWithoutHeader.width)
        #expect(darkWithHeader.height > darkWithoutHeader.height)
        #expect(lightWithHeader.width == darkWithHeader.width)
        #expect(lightWithHeader.height == darkWithHeader.height)

        let darkPixels = try readRGBAPixels(from: darkWithHeader)
        let lightPixels = try readRGBAPixels(from: lightWithHeader)
        let darkCorner = pixelAt(x: 2, y: 2, width: darkWithHeader.width, in: darkPixels)
        let lightCorner = pixelAt(x: 2, y: 2, width: lightWithHeader.width, in: lightPixels)

        #expect(darkCorner.r < 40 && darkCorner.g < 40 && darkCorner.b < 40)
        #expect(lightCorner.r > 220 && lightCorner.g > 220 && lightCorner.b > 220)

        // Verify top-left tile (index 0: red) and bottom-right tile (index 3: yellow) inside no-header layout.
        let noHeaderPixels = try readRGBAPixels(from: darkWithoutHeader)
        let topLeftTileCenter = pixelAt(
            x: 24 + 120,
            y: 24 + 67,
            width: darkWithoutHeader.width,
            in: noHeaderPixels
        )
        #expect(topLeftTileCenter.r > 190 && topLeftTileCenter.g < 60 && topLeftTileCenter.b < 60)

        let bottomRightTileCenter = pixelAt(
            x: 24 + 240 + 12 + 120,
            y: 24 + 135 + 12 + 67,
            width: darkWithoutHeader.width,
            in: noHeaderPixels
        )
        #expect(bottomRightTileCenter.r > 200 && bottomRightTileCenter.g > 160 && bottomRightTileCenter.b < 60)

        // Empty frames must fail cleanly.
        #expect(throws: VideoStoryboardError.renderFailed) {
            try VideoStoryboardGenerator.renderContactSheet(
                frames: [],
                info: info,
                options: darkHeaderOptions
            )
        }
    }

    @Test func writeContactSheetExportsPNGJPEGPDFAndEnforcesNonOverwriteGuard() throws {
        let dir = try makeStoryboardTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let info = StoryboardVideoInfo(
            fileName: "Sample.mp4",
            durationSeconds: 30,
            pixelWidth: 1280,
            pixelHeight: 720,
            frameRate: 30,
            codecName: "H.264",
            isHDR: false,
            byteSize: 5_000_000
        )
        let frames = [
            StoryboardFrameSample(
                timestampSeconds: 7.5,
                image: try makeSolidFrame(width: 160, height: 90, r: 40, g: 140, b: 220)
            ),
            StoryboardFrameSample(
                timestampSeconds: 22.5,
                image: try makeSolidFrame(width: 160, height: 90, r: 60, g: 180, b: 120)
            ),
        ]
        let options = StoryboardOptions(
            columns: 2,
            rows: 1,
            tileWidth: 200,
            spacing: 10,
            showHeader: true,
            showTimestamps: true,
            theme: .dark,
            format: .png
        )
        let sheet = try VideoStoryboardGenerator.renderContactSheet(
            frames: frames,
            info: info,
            options: options
        )

        let pngURL = dir.appending(path: "sheet.png")
        try VideoStoryboardGenerator.writeContactSheet(sheet, to: pngURL, format: .png)
        let pngData = try Data(contentsOf: pngURL)
        #expect(Array(pngData.prefix(8)) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let pngSource = try #require(CGImageSourceCreateWithURL(pngURL as CFURL, nil))
        let reloadedPNG = try #require(CGImageSourceCreateImageAtIndex(pngSource, 0, nil))
        #expect(reloadedPNG.width == sheet.width)
        #expect(reloadedPNG.height == sheet.height)

        let jpegURL = dir.appending(path: "sheet.jpg")
        try VideoStoryboardGenerator.writeContactSheet(sheet, to: jpegURL, format: .jpeg)
        let jpegData = try Data(contentsOf: jpegURL)
        #expect(Array(jpegData.prefix(2)) == [0xFF, 0xD8])

        let pdfURL = dir.appending(path: "sheet.pdf")
        try VideoStoryboardGenerator.writeContactSheet(sheet, to: pdfURL, format: .pdf)
        let pdfData = try Data(contentsOf: pdfURL)
        #expect(String(decoding: pdfData.prefix(5), as: UTF8.self) == "%PDF-")
        let pdfDoc = try #require(CGPDFDocument(pdfURL as CFURL))
        #expect(pdfDoc.numberOfPages == 1)

        // Non-overwrite guard: existing file must not be overwritten and must throw `.outputExists`.
        let existingURL = dir.appending(path: "existing.png")
        let sentinel = Data("do-not-overwrite".utf8)
        try sentinel.write(to: existingURL)
        #expect(throws: VideoStoryboardError.outputExists("existing.png")) {
            try VideoStoryboardGenerator.writeContactSheet(sheet, to: existingURL, format: .png)
        }
        #expect(try Data(contentsOf: existingURL) == sentinel)

        let contents = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        #expect(!contents.contains { $0.lastPathComponent.contains(".partial-") })
    }

    @Test func generateEndToEndFromSyntheticVideoProducesPNGPDFAndGuardsOverwrite() async throws {
        let dir = try makeStoryboardTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let videoURL = dir.appending(path: "synthetic.mov")
        try await writeSyntheticVideo(to: videoURL, width: 160, height: 90, fps: 10, frameCount: 12)

        let pngOutput = dir.appending(path: "contact_sheet.png")
        let progressValues = OSAllocatedUnfairLock(initialState: [Double]())
        let options = StoryboardOptions(
            columns: 2,
            rows: 2,
            tileWidth: 200,
            spacing: 12,
            showHeader: true,
            showTimestamps: true,
            theme: .dark,
            format: .png
        )
        let result = try await VideoStoryboardGenerator.generate(
            from: videoURL,
            outputURL: pngOutput,
            options: options
        ) { value in
            progressValues.withLock { $0.append(value) }
        }

        #expect(result.outputURL == pngOutput)
        #expect(result.frameCount == 4)
        #expect(result.info.pixelWidth == 160)
        #expect(result.info.pixelHeight == 90)
        #expect(result.info.fileName == "synthetic.mov")
        #expect(result.canvasWidth > 400)
        #expect(result.canvasHeight > 200)

        let recordedProgress = progressValues.withLock { $0 }
        #expect(!recordedProgress.isEmpty)
        #expect(recordedProgress.last == 1.0)

        // Attempting to generate again at the same output URL must throw `.outputExists`.
        await #expect(throws: VideoStoryboardError.outputExists("contact_sheet.png")) {
            try await VideoStoryboardGenerator.generate(
                from: videoURL,
                outputURL: pngOutput,
                options: options
            )
        }

        // PDF generation end-to-end.
        let pdfOutput = dir.appending(path: "contact_sheet.pdf")
        var pdfOptions = options
        pdfOptions.format = .pdf
        pdfOptions.theme = .light
        let pdfResult = try await VideoStoryboardGenerator.generate(
            from: videoURL,
            outputURL: pdfOutput,
            options: pdfOptions
        )
        #expect(pdfResult.outputURL == pdfOutput)
        let pdfDoc = try #require(CGPDFDocument(pdfOutput as CFURL))
        #expect(pdfDoc.numberOfPages == 1)

        // Missing video must throw `.unreadableVideo`.
        let missingURL = dir.appending(path: "does-not-exist.mov")
        await #expect(throws: VideoStoryboardError.unreadableVideo) {
            try await VideoStoryboardGenerator.generate(
                from: missingURL,
                outputURL: dir.appending(path: "never.png"),
                options: options
            )
        }
    }
}
