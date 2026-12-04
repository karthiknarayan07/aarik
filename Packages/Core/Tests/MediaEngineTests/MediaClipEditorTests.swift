import AVFoundation
import AppCore
import Foundation
import MediaEngine
import MediaTestSupport
import Testing

@Suite struct MediaClipEditorTests {
    @Test(.timeLimit(.minutes(5))) func trimsWithoutChangingTheVideoCodecOrMetadata() async throws {
        var options = ClipOptions()
        options.width = 1280
        options.height = 720
        options.seconds = 2
        #if targetEnvironment(simulator)
            options.fps = 10
        #endif
        options.quickTimeMetadata = ["com.apple.quicktime.make": "Fixture"]
        let source = try await FixtureFactory.makeClip(options)
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        let output = source.deletingLastPathComponent().appending(path: "trim.mov")

        try await MediaClipEditor().trim(source: source, output: output, startSeconds: 0.5, endSeconds: 1.5)

        let before = try await MediaInspector().inventory(of: source)
        let after = try await MediaInspector().inventory(of: output)
        #expect(before["video.codec"]?.value == after["video.codec"]?.value)
        #expect(before["hdr.dolbyVision"] != nil)
        #expect(before["hdr.dolbyVision"]?.value == after["hdr.dolbyVision"]?.value)
        #expect(after["qt.com.apple.quicktime.make"]?.value == "Fixture")
        let duration = try await AVURLAsset(url: output).load(.duration).seconds
        #expect(abs(duration - 1) < 0.1)
        #expect(FileManager.default.fileExists(atPath: source.path))
    }

    @Test func invalidRangeDoesNotWriteAnOutput() async throws {
        var options = ClipOptions()
        options.width = 640
        options.height = 360
        options.hdr = .sdr
        let source = try await FixtureFactory.makeClip(options)
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        let output = source.deletingLastPathComponent().appending(path: "trim.mov")
        await #expect(throws: MediaClipEditError.invalidRange) {
            try await MediaClipEditor().trim(source: source, output: output, startSeconds: 2, endSeconds: 1)
        }
        #expect(!FileManager.default.fileExists(atPath: output.path))
        let names = try FileManager.default.contentsOfDirectory(atPath: source.deletingLastPathComponent().path)
        #expect(!names.contains { $0.contains(".partial-") })
    }

    @Test func existingOutputIsNeverOverwritten() async throws {
        var options = ClipOptions()
        options.width = 640
        options.height = 360
        options.hdr = .sdr
        let source = try await FixtureFactory.makeClip(options)
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        let output = source.deletingLastPathComponent().appending(path: "trim.mov")
        let existing = Data("existing".utf8)
        try existing.write(to: output)
        await #expect(throws: DownscaleError.outputExists) {
            try await MediaClipEditor().trim(source: source, output: output, startSeconds: 0, endSeconds: 0.5)
        }
        #expect(try Data(contentsOf: output) == existing)
    }

    @Test(.timeLimit(.minutes(5))) func muteRemovesAudioWithoutReencodingVideo() async throws {
        var options = ClipOptions()
        options.width = 1280
        options.height = 720
        #if targetEnvironment(simulator)
            options.fps = 10
        #endif
        options.quickTimeMetadata = ["com.apple.quicktime.make": "Fixture"]
        let source = try await FixtureFactory.makeClip(options)
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        let output = source.deletingLastPathComponent().appending(path: "muted.mov")
        try await MediaClipEditor().mute(source: source, output: output)
        let result = AVURLAsset(url: output)
        #expect(try await result.loadTracks(withMediaType: .audio).isEmpty)
        let before = try await MediaInspector().inventory(of: source)
        let after = try await MediaInspector().inventory(of: output)
        #expect(before["video.codec"]?.value == after["video.codec"]?.value)
        #expect(before["hdr.dolbyVision"]?.value == after["hdr.dolbyVision"]?.value)
        #expect(after["qt.com.apple.quicktime.make"]?.value == "Fixture")
        #expect(FileManager.default.fileExists(atPath: source.path))
    }

    @Test(.timeLimit(.minutes(5))) func muteKeepsTheVideoWhenAudioHasALongerTail() async throws {
        var options = ClipOptions()
        options.width = 640
        options.height = 360
        options.hdr = .sdr
        options.audioTailSeconds = 0.5
        let source = try await FixtureFactory.makeClip(options)
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        let output = source.deletingLastPathComponent().appending(path: "muted.mov")
        try await MediaClipEditor().mute(source: source, output: output)
        let result = AVURLAsset(url: output)
        #expect(try await result.loadTracks(withMediaType: .audio).isEmpty)
        let video = try #require(try await result.loadTracks(withMediaType: .video).first)
        #expect(abs((try await video.load(.timeRange)).duration.seconds - options.seconds) < 0.1)
    }

    @Test(.timeLimit(.minutes(5))) func speedEditorScalesDurationAndPreservesVideo() async throws {
        var options = ClipOptions()
        options.width = 640
        options.height = 360
        options.seconds = 2
        options.hdr = .sdr
        let source = try await FixtureFactory.makeClip(options)
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        let output = source.deletingLastPathComponent().appending(path: "timelapse.mov")
        try await MediaSpeedEditor().changeSpeed(source: source, output: output, rate: 2.0)
        let asset = AVURLAsset(url: output)
        let duration = try await asset.load(.duration).seconds
        #expect(abs(duration - 1.0) < 0.3)
        #expect(!(try await asset.loadTracks(withMediaType: .video).isEmpty))
    }

    @Test(.timeLimit(.minutes(5))) func frameExtractorWritesRequestedNumberOfVerifiedImages() async throws {
        var options = ClipOptions()
        options.width = 480
        options.height = 270
        options.seconds = 1
        options.hdr = .sdr
        let source = try await FixtureFactory.makeClip(options)
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        let framesDir = source.deletingLastPathComponent().appending(path: "frames", directoryHint: .isDirectory)
        let urls = try await MediaFrameExtractor().extract(
            source: source, outputDirectory: framesDir, frameCount: 3, format: .png)
        #expect(urls.count == 3)
        for url in urls {
            #expect(FileManager.default.fileExists(atPath: url.path))
            #expect(url.pathExtension == "png")
        }
    }
}
