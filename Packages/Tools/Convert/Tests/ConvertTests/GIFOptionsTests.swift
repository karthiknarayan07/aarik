import Convert
import Testing

@Suite struct GIFOptionsTests {
    @Test func presetsResolveToFrameRateAndWidth() {
        var options = GIFOptions()
        #expect(options.framesPerSecond == 10)
        #expect(options.maxWidth == 480)
        options.frameRate = .smooth
        options.width = .large
        #expect(options.framesPerSecond == 20)
        #expect(options.maxWidth == 960)
    }

    @Test func estimatesScaleWithDurationFrameRateAndImageArea() throws {
        var options = GIFOptions()
        let baseline = try #require(options.estimatedBytes(duration: 2, sourceWidth: 1920, sourceHeight: 1080))
        #expect(options.estimatedBytes(duration: 4, sourceWidth: 1920, sourceHeight: 1080) == baseline * 2)
        options.frameRate = .smooth
        #expect(options.estimatedBytes(duration: 2, sourceWidth: 1920, sourceHeight: 1080) == baseline * 2)
        #expect(options.estimatedBytes(duration: .nan, sourceWidth: 1920, sourceHeight: 1080) == nil)
        #expect(options.estimatedBytes(duration: 2, sourceWidth: 0, sourceHeight: 1080) == nil)
    }
}
