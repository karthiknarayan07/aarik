import Foundation
import Synchronization
import os

/// How long browsing Photos takes to show something: the list, and the first image of a tile. Both are signpost
/// intervals (Points of Interest) and, in Debug builds, one log line with the list time and the median first-image
/// time. The names are stable so traces stay comparable.
public enum BrowseMetrics {
    /// A running measurement: its signpost interval and when it began.
    public struct Interval: Sendable {
        fileprivate let state: OSSignpostIntervalState
        fileprivate let start: ContinuousClock.Instant
    }

    private struct State {
        var listSeconds: Double?
        var thumbnailSeconds: [Double] = []
    }

    private static let state = Mutex(State())
    private static let logger = Logger(subsystem: Signposts.subsystem, category: "BrowseMetrics")

    /// "PhotosList.firstItems": from asking Photos for the list to the first items being ready to show.
    public static func beginList() -> Interval {
        let signposter = Signposts.signposter
        return Interval(
            state: signposter.beginInterval("PhotosList.firstItems", id: signposter.makeSignpostID()),
            start: .now)
    }

    public static func endList(_ interval: Interval) {
        Signposts.signposter.endInterval("PhotosList.firstItems", interval.state)
        let seconds = interval.start.duration(to: .now).seconds
        state.withLock { $0.listSeconds = $0.listSeconds ?? seconds }
        log()
    }

    /// "Thumbnail.firstImage": from asking for a tile's image to the first image (blurry or sharp) arriving.
    public static func beginThumbnail() -> Interval {
        let signposter = Signposts.signposter
        return Interval(
            state: signposter.beginInterval("Thumbnail.firstImage", id: signposter.makeSignpostID()),
            start: .now)
    }

    public static func endThumbnail(_ interval: Interval) {
        Signposts.signposter.endInterval("Thumbnail.firstImage", interval.state)
        let seconds = interval.start.duration(to: .now).seconds
        let count = state.withLock { state -> Int in
            state.thumbnailSeconds.append(seconds)
            return state.thumbnailSeconds.count
        }
        // The first, then every 50th: a line per tile would flood the log.
        if count == 1 || count.isMultiple(of: 50) { log() }
    }

    /// The middle value (the mean of the two middle ones for an even count); nil when empty.
    public static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    /// Time to the first list, and the median time to a first thumbnail, so far.
    public static var snapshot: (listSeconds: Double?, medianThumbnailSeconds: Double?, thumbnailCount: Int) {
        state.withLock { ($0.listSeconds, median($0.thumbnailSeconds), $0.thumbnailSeconds.count) }
    }

    public static func reset() {
        state.withLock { $0 = State() }
    }

    private static func log() {
        #if DEBUG
            let now = snapshot
            let list = now.listSeconds.map { String(format: "%.0f ms", $0 * 1000) } ?? "n/a"
            let median = now.medianThumbnailSeconds.map { String(format: "%.0f ms", $0 * 1000) } ?? "n/a"
            let count = now.thumbnailCount
            logger.debug(
                "time-to-first-list \(list, privacy: .public), median time-to-first-thumbnail \(median, privacy: .public) over \(count) tiles"
            )
        #endif
    }
}

extension Duration {
    fileprivate var seconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
