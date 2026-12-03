import Foundation

/// Calculates an initial video rate while reserving space for tracks copied without re-encoding.
public enum VideoTargetSize {
    public static func videoBitRate(targetBytes: Int64, duration: Double, passthroughBytes: Int64) -> Int? {
        guard targetBytes > 0, passthroughBytes >= 0, duration.isFinite, duration > 0,
            passthroughBytes < targetBytes
        else { return nil }
        let rate = Double(targetBytes - passthroughBytes) * 0.975 * 8 / duration
        guard rate.isFinite, rate >= 1, rate < Double(Int.max) else { return nil }
        return Int(rate.rounded(.down))
    }
}
