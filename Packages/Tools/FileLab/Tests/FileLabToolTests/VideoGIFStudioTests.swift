import AVFoundation
import AppCore
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import os

@testable import FileLabTool

private func makeVideoGIFTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(
        path: "video-gif-studio-tests-\(UUID().uuidString)",
        directoryHint: .isDirectory
    )
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func writeSyntheticMP4(
    to url: URL,
    width: Int = 160,
    height: Int = 90,
    fps: Int = 10,
    frameCount: Int = 12
) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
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
            let red = UInt8((30 + frameIndex * 18) % 255)
            let green = UInt8((90 + frameIndex * 12) % 255)
            let blue = UInt8((220 - frameIndex * 14 + 255) % 255)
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

@Suite struct VideoGIFStudioTests {
    @Test func frameTimestampsCountSpeedMultiplierMaxCapAndInvalidRanges() {
        let standard = VideoGIFStudioEngine.frameTimestamps(
            startSeconds: 0,
            endSeconds: 5,
            fps: 12,
            speedMultiplier: 1.0
        )
        #expect(standard.count == 60)
        #expect(abs((standard.first ?? -1) - 0.0) < 1e-9)
        #expect((standard.last ?? 10) < 5.0)
        for index in 1..<standard.count {
            #expect(standard[index] > standard[index - 1])
        }

        let doubleSpeed = VideoGIFStudioEngine.frameTimestamps(
            startSeconds: 1,
            endSeconds: 5,
            fps: 10,
            speedMultiplier: 2.0
        )
        #expect(doubleSpeed.count == 20)
        #expect(abs((doubleSpeed.first ?? -1) - 1.0) < 1e-9)
        #expect((doubleSpeed.last ?? 10) < 5.0)

        let halfSpeed = VideoGIFStudioEngine.frameTimestamps(
            startSeconds: 0,
            endSeconds: 2,
            fps: 10,
            speedMultiplier: 0.5
        )
        #expect(halfSpeed.count == 40)

        let cappedDefault = VideoGIFStudioEngine.frameTimestamps(
            startSeconds: 0,
            endSeconds: 60,
            fps: 12,
            speedMultiplier: 1.0
        )
        #expect(cappedDefault.count == 240)

        let cappedCustom = VideoGIFStudioEngine.frameTimestamps(
            startSeconds: 2,
            endSeconds: 12,
            fps: 24,
            speedMultiplier: 1.0,
            maxFrames: 15
        )
        #expect(cappedCustom.count == 15)
        #expect(abs((cappedCustom.first ?? -1) - 2.0) < 1e-9)
        #expect((cappedCustom.last ?? 20) < 12.0)

        // Invalid and zero ranges return empty.
        #expect(
            VideoGIFStudioEngine.frameTimestamps(
                startSeconds: 3, endSeconds: 3, fps: 12, speedMultiplier: 1.0
            ).isEmpty
        )
        #expect(
            VideoGIFStudioEngine.frameTimestamps(
                startSeconds: 5, endSeconds: 2, fps: 12, speedMultiplier: 1.0
            ).isEmpty
        )
        #expect(
            VideoGIFStudioEngine.frameTimestamps(
                startSeconds: -1, endSeconds: 5, fps: 12, speedMultiplier: 1.0
            ).isEmpty
        )
        #expect(
            VideoGIFStudioEngine.frameTimestamps(
                startSeconds: 0, endSeconds: 5, fps: 0, speedMultiplier: 1.0
            ).isEmpty
        )
        #expect(
            VideoGIFStudioEngine.frameTimestamps(
                startSeconds: 0, endSeconds: 5, fps: 12, speedMultiplier: 0
            ).isEmpty
        )
        #expect(
            VideoGIFStudioEngine.frameTimestamps(
                startSeconds: 0, endSeconds: 5, fps: 12, speedMultiplier: 1.0, maxFrames: 0
            ).isEmpty
        )
        #expect(
            VideoGIFStudioEngine.frameTimestamps(
                startSeconds: .nan, endSeconds: 5, fps: 12, speedMultiplier: 1.0
            ).isEmpty
        )
    }

    @Test func estimateScalesAspectHandlesBoomerangDensityAndGitHub5MBTarget() {
        let hdSize = CGSize(width: 1920, height: 1080)

        let compactOptions = VideoGIFOptions(
            format: .gif,
            widthPreset: .compact,
            fps: 10,
            startSeconds: 0,
            endSeconds: 2,
            boomerang: false,
            sizeTarget: .github5MB
        )
        let compactEstimate = VideoGIFStudioEngine.estimate(videoSize: hdSize, options: compactOptions)
        #expect(compactEstimate.outputWidth == 480)
        #expect(compactEstimate.outputHeight == 270)
        #expect(compactEstimate.frameCount == 20)
        #expect(compactEstimate.estimatedBytes > 0)
        #expect(!compactEstimate.exceedsTarget)

        // Portrait video preserves aspect ratio when clamped to width preset.
        let portraitSize = CGSize(width: 1080, height: 1920)
        let portraitEstimate = VideoGIFStudioEngine.estimate(
            videoSize: portraitSize,
            options: VideoGIFOptions(widthPreset: .standard, fps: 10, startSeconds: 0, endSeconds: 1)
        )
        #expect(portraitEstimate.outputWidth == 720)
        #expect(portraitEstimate.outputHeight == 1280)

        // Smaller source does not upscale past native width.
        let smallSize = CGSize(width: 320, height: 180)
        let smallEstimate = VideoGIFStudioEngine.estimate(
            videoSize: smallSize,
            options: VideoGIFOptions(widthPreset: .standard, fps: 10, startSeconds: 0, endSeconds: 1)
        )
        #expect(smallEstimate.outputWidth == 320)
        #expect(smallEstimate.outputHeight == 180)

        // Boomerang appends reversed inner frames (2x - 2).
        var boomerangOptions = compactOptions
        boomerangOptions.boomerang = true
        let boomerangEstimate = VideoGIFStudioEngine.estimate(videoSize: hdSize, options: boomerangOptions)
        #expect(boomerangEstimate.frameCount == 20 * 2 - 2)
        #expect(boomerangEstimate.estimatedBytes > compactEstimate.estimatedBytes)

        // APNG density exceeds GIF density for identical parameters.
        var apngOptions = compactOptions
        apngOptions.format = .apng
        let apngEstimate = VideoGIFStudioEngine.estimate(videoSize: hdSize, options: apngOptions)
        #expect(apngEstimate.estimatedBytes > compactEstimate.estimatedBytes)

        // Large high-FPS HD clip exceeds the GitHub 5 MB target.
        let heavyOptions = VideoGIFOptions(
            format: .gif,
            widthPreset: .full,
            fps: 20,
            startSeconds: 0,
            endSeconds: 6,
            boomerang: false,
            sizeTarget: .github5MB
        )
        let heavyEstimate = VideoGIFStudioEngine.estimate(videoSize: hdSize, options: heavyOptions)
        #expect(heavyEstimate.outputWidth == 1280)
        #expect(heavyEstimate.outputHeight == 720)
        #expect(heavyEstimate.estimatedBytes > (AnimatedSizeTarget.github5MB.maxBytes ?? 0))
        #expect(heavyEstimate.exceedsTarget)

        // Same clip with .none size target never exceeds target.
        var uncappedOptions = heavyOptions
        uncappedOptions.sizeTarget = .none
        let uncappedEstimate = VideoGIFStudioEngine.estimate(videoSize: hdSize, options: uncappedOptions)
        #expect(!uncappedEstimate.exceedsTarget)

        // Options clamping enforces fps 4...24.
        let clampedLow = VideoGIFOptions(fps: 1)
        let clampedHigh = VideoGIFOptions(fps: 99)
        #expect(clampedLow.fps == 4)
        #expect(clampedHigh.fps == 24)
    }

    @Test func exportAnimatedProducesGIFAPNGBoomerangCollisionFreeSuffixAndNoPartials() async throws {
        let dir = try makeVideoGIFTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let videoURL = dir.appending(path: "demo_clip.mp4")
        try await writeSyntheticMP4(to: videoURL, width: 160, height: 90, fps: 10, frameCount: 12)

        let probed = try await VideoGIFStudioEngine.probe(url: videoURL)
        #expect(probed.duration > 0.8)
        #expect(Int(probed.size.width) == 160)
        #expect(Int(probed.size.height) == 90)
        #expect(probed.byteSize > 0)
        #expect(probed.previewFrame != nil)

        let outputDir = dir.appending(path: "outputs", directoryHint: .isDirectory)

        // 1. Export Animated GIF.
        let gifOptions = VideoGIFOptions(
            format: .gif,
            widthPreset: .compact,
            fps: 8,
            startSeconds: 0,
            endSeconds: 1.0,
            boomerang: false,
            loopForever: true,
            speedMultiplier: 1.0
        )
        let progressLog = OSAllocatedUnfairLock(initialState: [Double]())
        let gifResult = try await VideoGIFStudioEngine.exportAnimated(
            from: videoURL,
            options: gifOptions,
            outputDirectory: outputDir
        ) { value in
            progressLog.withLock { $0.append(value) }
        }

        #expect(gifResult.format == .gif)
        #expect(gifResult.outputURL.lastPathComponent == "demo_clip-loop.gif")
        #expect(gifResult.frameCount == 8)
        #expect(gifResult.byteSize > 0)
        #expect(gifResult.pixelSize.width > 0)
        #expect(gifResult.pixelSize.height > 0)
        #expect(progressLog.withLock { $0.last } == 1.0)

        let gifSource = try #require(CGImageSourceCreateWithURL(gifResult.outputURL as CFURL, nil))
        #expect(CGImageSourceGetCount(gifSource) > 1)
        #expect(CGImageSourceGetCount(gifSource) == gifResult.frameCount)
        let gifTypeIdentifier = try #require(CGImageSourceGetType(gifSource) as String?)
        let gifUTType = try #require(UTType(gifTypeIdentifier))
        #expect(gifUTType.conforms(to: .gif))

        // 2. Collision-free -2 naming preserves first GIF bytes untouched.
        let firstGIFBytes = try Data(contentsOf: gifResult.outputURL)
        let secondGIFResult = try await VideoGIFStudioEngine.exportAnimated(
            from: videoURL,
            options: gifOptions,
            outputDirectory: outputDir
        )
        #expect(secondGIFResult.outputURL.lastPathComponent == "demo_clip-loop-2.gif")
        #expect(try Data(contentsOf: gifResult.outputURL) == firstGIFBytes)

        // 3. Export Animated PNG (APNG).
        var apngOptions = gifOptions
        apngOptions.format = .apng
        let apngResult = try await VideoGIFStudioEngine.exportAnimated(
            from: videoURL,
            options: apngOptions,
            outputDirectory: outputDir
        )
        #expect(apngResult.format == .apng)
        #expect(apngResult.outputURL.lastPathComponent == "demo_clip-loop.png")
        #expect(apngResult.frameCount == 8)
        #expect(apngResult.byteSize > 0)

        let apngSource = try #require(CGImageSourceCreateWithURL(apngResult.outputURL as CFURL, nil))
        #expect(CGImageSourceGetCount(apngSource) > 1)
        #expect(CGImageSourceGetCount(apngSource) == apngResult.frameCount)
        let apngTypeIdentifier = try #require(CGImageSourceGetType(apngSource) as String?)
        let apngUTType = try #require(UTType(apngTypeIdentifier))
        #expect(apngUTType.conforms(to: .png))

        // 4. Boomerang loop exports 2x - 2 frames.
        var boomerangOptions = gifOptions
        boomerangOptions.boomerang = true
        let boomerangResult = try await VideoGIFStudioEngine.exportAnimated(
            from: videoURL,
            options: boomerangOptions,
            outputDirectory: outputDir
        )
        #expect(boomerangResult.frameCount == 8 * 2 - 2)
        let boomerangSource = try #require(CGImageSourceCreateWithURL(boomerangResult.outputURL as CFURL, nil))
        #expect(CGImageSourceGetCount(boomerangSource) == 14)

        // 5. Error paths: invalid range & missing file.
        var invalidRangeOptions = gifOptions
        invalidRangeOptions.startSeconds = 1.0
        invalidRangeOptions.endSeconds = 0.5
        await #expect(throws: VideoGIFStudioError.invalidClipRange) {
            try await VideoGIFStudioEngine.exportAnimated(
                from: videoURL,
                options: invalidRangeOptions,
                outputDirectory: outputDir
            )
        }

        let missingURL = dir.appending(path: "missing.mp4")
        await #expect(throws: VideoGIFStudioError.unreadableVideo) {
            try await VideoGIFStudioEngine.exportAnimated(
                from: missingURL,
                options: gifOptions,
                outputDirectory: outputDir
            )
        }

        // 6. Zero leftover `.partial-` files in output directory.
        let outputItems = try FileManager.default.contentsOfDirectory(
            at: outputDir,
            includingPropertiesForKeys: nil
        )
        #expect(!outputItems.contains { $0.lastPathComponent.contains(".partial-") })
    }

    @Test @MainActor func modelLoadEstimateAndExportRoundTripWithRelaunchGateAndRecentOutputs() async throws {
        let dir = try makeVideoGIFTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let videoURL = dir.appending(path: "model_clip.mp4")
        try await writeSyntheticMP4(to: videoURL, width: 160, height: 90, fps: 10, frameCount: 12)

        let exportDir = dir.appending(path: "exports", directoryHint: .isDirectory)
        let suiteName = "video-gif-model-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let gate = RelaunchGate()
        let recentOutputs = RecentOutputsStore(defaults: defaults)
        let model = VideoGIFStudioModel(relaunchGate: gate, recentOutputs: recentOutputs)

        #expect(!model.canExport)
        model.loadVideo(from: videoURL)
        await model.waitForPendingTasks()

        #expect(model.error == nil)
        #expect(model.sourceURL == videoURL)
        #expect(model.videoDuration > 0.8)
        #expect(Int(model.videoSize.width) == 160)
        #expect(Int(model.videoSize.height) == 90)
        #expect(model.sourceByteSize > 0)
        #expect(model.previewFrame != nil)
        #expect(model.canExport)

        model.options.format = .gif
        model.options.fps = 8
        model.options.sizeTarget = .github5MB
        let estimate = model.estimate
        #expect(estimate.frameCount > 0)
        #expect(estimate.outputWidth == 160)
        #expect(estimate.outputHeight == 90)
        #expect(!estimate.exceedsTarget)

        model.export(to: exportDir)
        await model.waitForPendingTasks()

        #expect(model.error == nil)
        #expect(!model.isExporting)
        #expect(!gate.isBusy)
        let result = try #require(model.lastResult)
        #expect(result.format == .gif)
        #expect(result.frameCount > 1)
        #expect(FileManager.default.fileExists(atPath: result.outputURL.path))

        #expect(recentOutputs.entries.count == 1)
        #expect(recentOutputs.entries.first?.outputURLs == [result.outputURL])

        model.clear()
        #expect(model.sourceURL == nil)
        #expect(model.lastResult == nil)
        #expect(model.previewFrame == nil)
        #expect(model.videoDuration == 0)
        #expect(!model.canExport)
    }
}
