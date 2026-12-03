import Convert
import Testing

@Suite struct VideoActionOptionsTests {
    @Test func buildsChosenActionAndRejectsInvalidTrim() {
        var options = VideoActionOptions()
        #expect(options.action == nil)
        #expect(options.isValid)
        options.mode = .trim
        options.startSeconds = 2
        options.endSeconds = 1
        #expect(!options.isValid)
        #expect(options.action == nil)
        options.endSeconds = 5
        #expect(options.action == .trim(start: 2, end: 5))
        options.mode = .mute
        #expect(options.action == .mute)
        options.mode = .extractAudio
        #expect(options.action == .extractAudio)
        options.mode = .gif
        #expect(options.action == .gif(GIFOptions()))
    }

    @Test func copyOnlyActionsExplainWhatIsRemoved() {
        var options = VideoActionOptions()
        options.mode = .gif
        #expect(options.lossDescriptions.contains("Audio and video metadata"))
        options.mode = .extractAudio
        #expect(options.lossDescriptions.contains("Video and incompatible metadata"))
        options.mode = .trim
        #expect(!options.lossDescriptions.isEmpty)
    }
}
