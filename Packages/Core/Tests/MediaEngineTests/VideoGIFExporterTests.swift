import Foundation
import ImageIO
import MediaEngine
import MediaTestSupport
import Testing

@Suite struct VideoGIFExporterTests {
    @Test(.timeLimit(.minutes(5))) func exportsAnimatedFramesAtRequestedSize() async throws {
        var options = ClipOptions()
        options.width = 640
        options.height = 360
        options.seconds = 1
        options.hdr = .sdr
        let source = try await FixtureFactory.makeClip(options)
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        let output = source.deletingLastPathComponent().appending(path: "animation.gif")
        try await VideoGIFExporter().export(source: source, output: output, framesPerSecond: 5, maxWidth: 320) { _ in }
        let image = try #require(CGImageSourceCreateWithURL(output as CFURL, nil))
        #expect(CGImageSourceGetCount(image) == 5)
        let frame = try #require(CGImageSourceCreateImageAtIndex(image, 0, nil))
        #expect(frame.width == 320)
        #expect(frame.height == 180)
        let last = try #require(CGImageSourceCreateImageAtIndex(image, 4, nil))
        let firstPixels = try #require(frame.dataProvider?.data) as Data
        let lastPixels = try #require(last.dataProvider?.data) as Data
        #expect(firstPixels != lastPixels)
        #expect(FileManager.default.fileExists(atPath: source.path))
    }

    @Test func invalidOptionsAndExistingFilesAreRefused() async throws {
        var options = ClipOptions()
        options.width = 640
        options.height = 360
        let source = try await FixtureFactory.makeClip(options)
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        let output = source.deletingLastPathComponent().appending(path: "animation.gif")
        await #expect(throws: VideoGIFError.invalidOptions) {
            try await VideoGIFExporter().export(source: source, output: output, framesPerSecond: 0, maxWidth: 320) {
                _ in
            }
        }
        #expect(!FileManager.default.fileExists(atPath: output.path))
        let data = Data("existing".utf8)
        try data.write(to: output)
        await #expect(throws: DownscaleError.outputExists) {
            try await VideoGIFExporter().export(source: source, output: output, framesPerSecond: 5, maxWidth: 320) {
                _ in
            }
        }
        #expect(try Data(contentsOf: output) == data)
    }

    @Test(.timeLimit(.minutes(5))) func portraitWidthUsesTheDisplayedOrientation() async throws {
        var options = ClipOptions()
        options.width = 640
        options.height = 360
        options.rotationDegrees = 90
        options.hdr = .sdr
        let source = try await FixtureFactory.makeClip(options)
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        let output = source.deletingLastPathComponent().appending(path: "portrait.gif")
        try await VideoGIFExporter().export(source: source, output: output, framesPerSecond: 5, maxWidth: 180) { _ in }
        let image = try #require(CGImageSourceCreateWithURL(output as CFURL, nil))
        let frame = try #require(CGImageSourceCreateImageAtIndex(image, 0, nil))
        #expect(frame.width == 180)
        #expect(frame.height == 320)
    }

    @Test(.timeLimit(.minutes(5))) func exportsAPNGFramesWhenRequested() async throws {
        var options = ClipOptions()
        options.width = 480
        options.height = 270
        options.seconds = 1
        options.hdr = .sdr
        let source = try await FixtureFactory.makeClip(options)
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        let output = source.deletingLastPathComponent().appending(path: "animation.png")
        try await VideoGIFExporter().export(
            source: source, output: output, framesPerSecond: 5, maxWidth: 320, format: .apng
        ) { _ in }
        let image = try #require(CGImageSourceCreateWithURL(output as CFURL, nil))
        #expect(CGImageSourceGetCount(image) == 5)
        let frame = try #require(CGImageSourceCreateImageAtIndex(image, 0, nil))
        #expect(frame.width == 320)
        #expect(frame.height == 180)
    }
}
