import CoreMedia
import Testing

@testable import MediaEngine

@Suite struct TrimTrackCoverageTests {
    @Test func detectsTruncatedAudioAndAllowsExpectedClipping() {
        let selected = CMTimeRange(
            start: CMTime(seconds: 1, preferredTimescale: 600), duration: CMTime(seconds: 2, preferredTimescale: 600))
        let original = CMTimeRange(start: .zero, duration: CMTime(seconds: 4, preferredTimescale: 600))
        #expect(TrimTrackCoverage.matches(original: original, selected: selected, outputDuration: 2))
        #expect(!TrimTrackCoverage.matches(original: original, selected: selected, outputDuration: 0.3))
        let shortTrack = CMTimeRange(
            start: CMTime(seconds: 2, preferredTimescale: 600), duration: CMTime(seconds: 1, preferredTimescale: 600))
        #expect(TrimTrackCoverage.matches(original: shortTrack, selected: selected, outputDuration: 1))
    }
}
