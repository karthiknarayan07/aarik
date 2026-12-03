import AVFoundation
import Foundation
import MediaEngine
import MediaTestSupport
import Testing

@Suite struct VideoAudioExtractorTests {
    @Test(.timeLimit(.minutes(5))) func extractsPlayableAudioWithoutChangingSource() async throws {
        var options = ClipOptions()
        options.width = 640
        options.height = 360
        options.hdr = .sdr
        let source = try await FixtureFactory.makeClip(options)
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        let output = source.deletingLastPathComponent().appending(path: "audio.m4a")
        try await VideoAudioExtractor().extract(source: source, output: output)
        let asset = AVURLAsset(url: output)
        #expect(try await !asset.loadTracks(withMediaType: .audio).isEmpty)
        #expect(try await asset.loadTracks(withMediaType: .video).isEmpty)
        #expect(abs((try await asset.load(.duration)).seconds - options.seconds) < 0.1)
        #expect(FileManager.default.fileExists(atPath: source.path))
    }

    @Test func refusesAClipWithoutAudio() async throws {
        var options = ClipOptions()
        options.width = 640
        options.height = 360
        options.includeAudio = false
        let source = try await FixtureFactory.makeClip(options)
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        let output = source.deletingLastPathComponent().appending(path: "audio.m4a")
        await #expect(throws: VideoAudioExtractionError.noAudio) {
            try await VideoAudioExtractor().extract(source: source, output: output)
        }
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }
}
