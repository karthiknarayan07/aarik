import Testing

@testable import AppCore

@Suite(.serialized) struct BrowseMetricsTests {
    @Test func medianOfOddAndEvenCounts() {
        #expect(BrowseMetrics.median([]) == nil)
        #expect(BrowseMetrics.median([3, 1, 2]) == 2)
        #expect(BrowseMetrics.median([4, 1, 3, 2]) == 2.5)
    }

    @Test func listAndThumbnailTimesAreRecorded() {
        BrowseMetrics.reset()
        BrowseMetrics.endList(BrowseMetrics.beginList())
        for _ in 0..<3 { BrowseMetrics.endThumbnail(BrowseMetrics.beginThumbnail()) }
        let snapshot = BrowseMetrics.snapshot
        #expect(snapshot.listSeconds != nil)
        #expect(snapshot.thumbnailCount == 3)
        #expect(snapshot.medianThumbnailSeconds != nil)
        BrowseMetrics.reset()
    }
}
