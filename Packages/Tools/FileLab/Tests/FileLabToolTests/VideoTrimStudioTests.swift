import AVFoundation
import AppCore
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import Testing
import os

@testable import FileLabTool

private func makeTrimTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(
        path: "video-trim-studio-tests-\(UUID().uuidString)",
        directoryHint: .isDirectory
    )
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func writeSyntheticMP4(
    to url: URL,
    width: Int = 240,
    height: Int = 160,
    fps: Int = 10,
    frameCount: Int = 30
) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let videoSettings: [String: Any] = [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: width,
        AVVideoHeightKey: height,
        AVVideoCompressionPropertiesKey: [
            AVVideoMaxKeyFrameIntervalKey: 5
        ],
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
            let red = UInt8((30 + frameIndex * 7) % 255)
            let green = UInt8((80 + frameIndex * 5) % 255)
            let blue = UInt8((210 - frameIndex * 4 + 255) % 255)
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

@Suite struct VideoTrimStudioTests {
    @Test func trimRangeClampingCoversBoundsMinLengthReversedAndZeroDuration() {
        // Normal bounds clamping.
        let bounded = VideoTrimRange.clamped(start: -2.0, end: 15.0, totalDuration: 10.0)
        #expect(bounded.startSeconds == 0.0)
        #expect(bounded.endSeconds == 10.0)
        #expect(bounded.durationSeconds == 10.0)

        // Minimum duration enforcement in middle of clip.
        let tooShort = VideoTrimRange.clamped(start: 4.0, end: 4.05, totalDuration: 10.0, minLength: 0.25)
        #expect(abs(tooShort.startSeconds - 4.0) < 1e-9)
        #expect(abs(tooShort.endSeconds - 4.25) < 1e-9)
        #expect(abs(tooShort.durationSeconds - 0.25) < 1e-9)

        // Minimum duration near end shifts start backward cleanly.
        let nearEnd = VideoTrimRange.clamped(start: 9.9, end: 10.0, totalDuration: 10.0, minLength: 0.25)
        #expect(abs(nearEnd.startSeconds - 9.75) < 1e-9)
        #expect(abs(nearEnd.endSeconds - 10.0) < 1e-9)

        // Reversed inputs swap and clamp cleanly.
        let reversed = VideoTrimRange.clamped(start: 7.5, end: 2.5, totalDuration: 10.0)
        #expect(abs(reversed.startSeconds - 2.5) < 1e-9)
        #expect(abs(reversed.endSeconds - 7.5) < 1e-9)

        // Clip shorter than minLength uses full clip duration.
        let tinyClip = VideoTrimRange.clamped(start: 0.05, end: 0.06, totalDuration: 0.1, minLength: 0.25)
        #expect(abs(tinyClip.startSeconds - 0.0) < 1e-9)
        #expect(abs(tinyClip.endSeconds - 0.1) < 1e-9)

        // Zero, negative, and non-finite total durations yield empty 0..0 range.
        let empty = VideoTrimRange(startSeconds: 0, endSeconds: 0)
        #expect(VideoTrimRange.clamped(start: 1, end: 2, totalDuration: 0) == empty)
        #expect(VideoTrimRange.clamped(start: 1, end: 2, totalDuration: -3) == empty)
        #expect(VideoTrimRange.clamped(start: 1, end: 2, totalDuration: .nan) == empty)

        // Non-finite start/end fall back to 0..totalDuration.
        let nonFinite = VideoTrimRange.clamped(start: .nan, end: .infinity, totalDuration: 8.0)
        #expect(nonFinite == VideoTrimRange(startSeconds: 0, endSeconds: 8.0))
    }

    @Test func formatTimecodeAndEstimatedByteSize() {
        #expect(VideoTrimRange.formatTimecode(0) == "00:00.0")
        #expect(VideoTrimRange.formatTimecode(-4.2) == "00:00.0")
        #expect(VideoTrimRange.formatTimecode(.nan) == "00:00.0")
        #expect(VideoTrimRange.formatTimecode(83.4) == "01:23.4")
        #expect(VideoTrimRange.formatTimecode(59.96) == "01:00.0")
        #expect(VideoTrimRange.formatTimecode(3661.5) == "1:01:01.5")

        #expect(
            VideoTrimRange.estimatedByteSize(totalBytes: 10_000, totalDuration: 10.0, rangeDuration: 5.0) == 5_000
        )
        #expect(
            VideoTrimRange.estimatedByteSize(totalBytes: 10_000, totalDuration: 10.0, rangeDuration: 2.5) == 2_500
        )
        #expect(
            VideoTrimRange.estimatedByteSize(totalBytes: 10_000, totalDuration: 10.0, rangeDuration: 15.0) == 10_000
        )
        #expect(VideoTrimRange.estimatedByteSize(totalBytes: 10_000, totalDuration: 10.0, rangeDuration: 0) == 0)
        #expect(VideoTrimRange.estimatedByteSize(totalBytes: 0, totalDuration: 10.0, rangeDuration: 5.0) == 0)
        #expect(VideoTrimRange.estimatedByteSize(totalBytes: 10_000, totalDuration: 0, rangeDuration: 5.0) == 0)
    }

    @Test func probeFilmstripTrimCollisionFreeAndLeavesNoPartials() async throws {
        let dir = try makeTrimTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sourceURL = dir.appending(path: "clip.mp4")
        try await writeSyntheticMP4(to: sourceURL, width: 240, height: 160, fps: 10, frameCount: 30)

        let probe = try await VideoTrimStudioEngine.probe(url: sourceURL)
        #expect(probe.url == sourceURL)
        #expect(probe.fileName == "clip.mp4")
        #expect(probe.pixelSize == CGSize(width: 240, height: 160))
        #expect(probe.durationSeconds > 2.5 && probe.durationSeconds < 3.5)
        #expect(probe.byteSize > 0)
        #expect(probe.nominalFrameRate > 0)

        let strip = try await VideoTrimStudioEngine.generateFilmstrip(url: sourceURL, frameCount: 6, maxHeight: 90)
        #expect(strip.count == 6)
        for frame in strip {
            #expect(frame.width > 0)
            #expect(frame.height > 0)
            #expect(frame.height <= 90)
        }

        let outputDir = dir.appending(path: "exports", directoryHint: .isDirectory)
        let trimRange = VideoTrimRange(startSeconds: 0.5, endSeconds: 2.0)
        let progressLog = OSAllocatedUnfairLock(initialState: [Double]())

        let firstResult = try await VideoTrimStudioEngine.trim(
            url: sourceURL,
            range: trimRange,
            mode: .losslessPassthrough,
            outputDirectory: outputDir
        ) { value in
            progressLog.withLock { $0.append(value) }
        }

        #expect(firstResult.mode == .losslessPassthrough)
        #expect(firstResult.outputURLs.count == 1)
        #expect(firstResult.totalOutputBytes > 0)
        let firstURL = try #require(firstResult.outputURLs.first)
        #expect(firstURL.lastPathComponent == "clip-trimmed.mp4")
        #expect(FileManager.default.fileExists(atPath: firstURL.path))
        #expect(progressLog.withLock { $0.last } == 1.0)

        let trimmedProbe = try await VideoTrimStudioEngine.probe(url: firstURL)
        #expect(abs(trimmedProbe.durationSeconds - 1.5) < 0.5)

        // Second trim into same folder appends collision-free -2 suffix and preserves original output.
        let firstBytes = try Data(contentsOf: firstURL)
        let secondResult = try await VideoTrimStudioEngine.trim(
            url: sourceURL,
            range: trimRange,
            mode: .frameAccurateHEVC,
            outputDirectory: outputDir
        )
        let secondURL = try #require(secondResult.outputURLs.first)
        #expect(secondResult.mode == .frameAccurateHEVC)
        #expect(secondURL.lastPathComponent == "clip-trimmed-2.mp4")
        #expect(FileManager.default.fileExists(atPath: secondURL.path))
        #expect(try Data(contentsOf: firstURL) == firstBytes)

        let accurateProbe = try await VideoTrimStudioEngine.probe(url: secondURL)
        #expect(abs(accurateProbe.durationSeconds - 1.5) < 0.4)

        // Invalid range and missing source fail cleanly.
        await #expect(throws: VideoTrimStudioError.invalidTrimRange) {
            try await VideoTrimStudioEngine.trim(
                url: sourceURL,
                range: VideoTrimRange(startSeconds: 2.5, endSeconds: 1.0),
                mode: .losslessPassthrough,
                outputDirectory: outputDir
            )
        }

        let missingURL = dir.appending(path: "missing.mp4")
        await #expect(throws: VideoTrimStudioError.unreadableVideo) {
            try await VideoTrimStudioEngine.probe(url: missingURL)
        }

        // Zero .partial- leftovers.
        let exportedItems = try FileManager.default.contentsOfDirectory(
            at: outputDir,
            includingPropertiesForKeys: nil
        )
        #expect(!exportedItems.contains { $0.lastPathComponent.contains(".partial-") })
    }

    @Test func splitAtProducesTwoVerifiedClipsWithCollisionSafety() async throws {
        let dir = try makeTrimTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sourceURL = dir.appending(path: "interview.mp4")
        try await writeSyntheticMP4(to: sourceURL, width: 240, height: 160, fps: 10, frameCount: 30)

        let outputDir = dir.appending(path: "splits", directoryHint: .isDirectory)
        let progressLog = OSAllocatedUnfairLock(initialState: [Double]())

        let result = try await VideoTrimStudioEngine.splitAt(
            url: sourceURL,
            splitSeconds: 1.5,
            mode: .losslessPassthrough,
            outputDirectory: outputDir
        ) { value in
            progressLog.withLock { $0.append(value) }
        }

        #expect(result.outputURLs.count == 2)
        #expect(result.totalOutputBytes > 0)
        #expect(progressLog.withLock { $0.last } == 1.0)

        let part1URL = result.outputURLs[0]
        let part2URL = result.outputURLs[1]
        #expect(part1URL.lastPathComponent == "interview-part-1.mp4")
        #expect(part2URL.lastPathComponent == "interview-part-2.mp4")

        let part1Probe = try await VideoTrimStudioEngine.probe(url: part1URL)
        let part2Probe = try await VideoTrimStudioEngine.probe(url: part2URL)
        #expect(abs(part1Probe.durationSeconds - 1.5) < 0.5)
        #expect(abs(part2Probe.durationSeconds - 1.5) < 0.5)

        // Splitting again increments both parts without overwriting existing clips.
        let part1OriginalData = try Data(contentsOf: part1URL)
        let secondSplit = try await VideoTrimStudioEngine.splitAt(
            url: sourceURL,
            splitSeconds: 1.5,
            mode: .losslessPassthrough,
            outputDirectory: outputDir
        )
        #expect(secondSplit.outputURLs.count == 2)
        #expect(secondSplit.outputURLs[0].lastPathComponent == "interview-part-1-2.mp4")
        #expect(secondSplit.outputURLs[1].lastPathComponent == "interview-part-2-2.mp4")
        #expect(try Data(contentsOf: part1URL) == part1OriginalData)

        // Edge split points are rejected.
        await #expect(throws: VideoTrimStudioError.invalidTrimRange) {
            try await VideoTrimStudioEngine.splitAt(
                url: sourceURL,
                splitSeconds: 0.0,
                mode: .losslessPassthrough,
                outputDirectory: outputDir
            )
        }
        await #expect(throws: VideoTrimStudioError.invalidTrimRange) {
            try await VideoTrimStudioEngine.splitAt(
                url: sourceURL,
                splitSeconds: 3.0,
                mode: .losslessPassthrough,
                outputDirectory: outputDir
            )
        }

        let items = try FileManager.default.contentsOfDirectory(
            at: outputDir,
            includingPropertiesForKeys: nil
        )
        #expect(!items.contains { $0.lastPathComponent.contains(".partial-") })
    }

    @Test @MainActor func modelRangeSettersResetClearAndCancelAndWait() async throws {
        let dir = try makeTrimTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let gate = RelaunchGate()
        let model = VideoTrimStudioModel(relaunchGate: gate)
        let syntheticProbe = VideoTrimProbe(
            url: dir.appending(path: "sample.mp4"),
            fileName: "sample.mp4",
            durationSeconds: 10.0,
            byteSize: 20_000,
            pixelSize: CGSize(width: 1920, height: 1080),
            nominalFrameRate: 30.0
        )

        model.configureForTesting(probe: syntheticProbe)
        #expect(model.probe == syntheticProbe)
        #expect(model.trimRange == VideoTrimRange(startSeconds: 0, endSeconds: 10.0))
        #expect(model.canExport)
        #expect(!model.canSplitAtPlayhead)
        #expect(!model.isRangeModified)

        model.setStart(2.0)
        #expect(abs(model.trimRange.startSeconds - 2.0) < 1e-9)
        #expect(abs(model.playheadSeconds - 2.0) < 1e-9)
        #expect(model.isRangeModified)

        model.setEnd(7.0)
        #expect(abs(model.trimRange.endSeconds - 7.0) < 1e-9)
        #expect(model.estimatedOutputBytes == 10_000)

        // Setting start past end clamps to end - 0.25.
        model.setStart(9.5)
        #expect(abs(model.trimRange.startSeconds - 6.75) < 1e-9)

        // Playhead-based In/Out helpers.
        model.resetRange()
        #expect(model.trimRange == VideoTrimRange(startSeconds: 0, endSeconds: 10.0))
        #expect(model.playheadSeconds == 0)

        model.seekPlayhead(to: 3.5, fetchFrame: false)
        #expect(model.canSplitAtPlayhead)
        model.setStartToPlayhead()
        #expect(abs(model.trimRange.startSeconds - 3.5) < 1e-9)

        model.seekPlayhead(to: 8.2, fetchFrame: false)
        model.setEndToPlayhead()
        #expect(abs(model.trimRange.endSeconds - 8.2) < 1e-9)

        // Clear resets all clip state.
        model.clear()
        #expect(model.probe == nil)
        #expect(model.sourceURL == nil)
        #expect(model.filmstrip.isEmpty)
        #expect(model.trimRange == VideoTrimRange(startSeconds: 0, endSeconds: 0))
        #expect(model.playheadSeconds == 0)
        #expect(!model.canExport)

        // End-to-end load + export + cancelAndWait with a real clip.
        let videoURL = dir.appending(path: "model_clip.mp4")
        try await writeSyntheticMP4(to: videoURL, width: 240, height: 160, fps: 10, frameCount: 20)
        model.loadVideo(from: videoURL)
        await model.waitForPendingTasks()

        #expect(model.probe != nil)
        #expect(!model.filmstrip.isEmpty)
        #expect(model.canExport)

        let exportDir = dir.appending(path: "model-out", directoryHint: .isDirectory)
        model.setStart(0.4)
        model.setEnd(1.6)
        model.trimAndExport(to: exportDir)
        await model.waitForPendingTasks()

        #expect(!model.isExporting)
        #expect(!gate.isBusy)
        let result = try #require(model.lastResult)
        #expect(result.outputURLs.count == 1)
        #expect(FileManager.default.fileExists(atPath: result.outputURLs[0].path))

        await model.cancelAndWait()
        #expect(!model.isExporting)
        #expect(!model.isLoading)
        #expect(!gate.isBusy)
    }
}
