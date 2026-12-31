import Foundation

/// Byte-size comparison metrics and viewport clamps for interactive before/after image comparison.
public struct ImageCompareMetrics: Equatable, Sendable {
    /// Allowed horizontal split fraction range so the divider handle always remains reachable.
    public static let splitRange: ClosedRange<Double> = 0.05...0.95

    /// Allowed zoom loupe magnification range (`1×` to `4×`).
    public static let zoomRange: ClosedRange<Double> = 1.0...4.0

    public let originalBytes: Int64
    public let compressedBytes: Int64

    public init(originalBytes: Int64, compressedBytes: Int64) {
        self.originalBytes = originalBytes
        self.compressedBytes = compressedBytes
    }

    /// Bytes saved by converting, clamped at zero when the converted image is equal or larger.
    public var savedBytes: Int64 {
        max(0, originalBytes - compressedBytes)
    }

    /// Signed integer percentage saved (positive when smaller, negative when larger, zero if original size is zero).
    public var savingsPercent: Int {
        guard originalBytes > 0 else { return 0 }
        let ratio = Double(originalBytes - compressedBytes) / Double(originalBytes)
        return Int((ratio * 100.0).rounded())
    }

    /// True when the converted output is strictly smaller than a positive-sized original.
    public var isSmaller: Bool {
        originalBytes > 0 && compressedBytes < originalBytes
    }

    /// Formatted percentage delta for overlay badges (e.g. `−72%`, `+5%`, or `0%`).
    public var formattedDeltaPercent: String {
        let percent = savingsPercent
        if percent > 0 { return "\u{2212}\(percent)%" }
        if percent < 0 { return "+\(-percent)%" }
        return "0%"
    }

    /// Clamps a split divider position into `0.05...0.95`, defaulting non-finite `NaN` values to the center.
    public static func clampSplit(_ value: Double) -> Double {
        guard !value.isNaN else { return 0.5 }
        return min(splitRange.upperBound, max(splitRange.lowerBound, value))
    }

    /// Clamps a zoom magnification level into `1.0...4.0`, defaulting non-finite `NaN` values to `1.0`.
    public static func clampZoom(_ value: Double) -> Double {
        guard !value.isNaN else { return zoomRange.lowerBound }
        return min(zoomRange.upperBound, max(zoomRange.lowerBound, value))
    }
}
