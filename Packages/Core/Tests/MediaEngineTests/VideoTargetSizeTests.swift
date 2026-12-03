import MediaEngine
import Testing

@Suite struct VideoTargetSizeTests {
    @Test func reservesPassthroughBytesAndContainerOverhead() {
        let rate = VideoTargetSize.videoBitRate(targetBytes: 10_000_000, duration: 100, passthroughBytes: 1_000_000)
        #expect(rate == 702_000)
    }

    @Test func rejectsImpossibleOrInvalidBudgets() {
        #expect(VideoTargetSize.videoBitRate(targetBytes: 1_000, duration: 10, passthroughBytes: 2_000) == nil)
        #expect(VideoTargetSize.videoBitRate(targetBytes: 10_000, duration: 0, passthroughBytes: 0) == nil)
        #expect(VideoTargetSize.videoBitRate(targetBytes: 10_000, duration: .infinity, passthroughBytes: 0) == nil)
    }
}
