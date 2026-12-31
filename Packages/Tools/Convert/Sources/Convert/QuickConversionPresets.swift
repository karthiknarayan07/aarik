import AppCore
import AppUI
import Foundation
import MediaEngine

extension Preset {
    /// SF Symbol representing this preset in quick-pick pill cards.
    public var systemImage: String {
        switch self {
        case .high: "sparkles"
        case .balanced: "dial.medium"
        case .smaller: "arrow.down.circle"
        }
    }

    /// Short fallback subtitle shown under the preset title when no live savings estimate is available.
    public var quickSubtitle: String {
        switch self {
        case .high: "Max detail"
        case .balanced: "1080p"
        case .smaller: "Max savings"
        }
    }
}

/// Concise savings hints shown inside `QuickPresetPillsView` cards.
public enum PresetQuickHint {
    /// Short savings hint for a single video's precomputed preset estimate (e.g., "−62%" or "Kept as is").
    public static func subtitle(for estimate: PresetEstimate) -> String {
        subtitle(for: estimate.preset, decision: estimate.decision, byteSize: estimate.byteSize)
    }

    /// Short savings hint for one video decision, falling back to `preset.quickSubtitle` when size/length is unknown.
    public static func subtitle(for preset: Preset, decision: PlanDecision, byteSize: Int64) -> String {
        guard byteSize > 0 else { return preset.quickSubtitle }
        switch decision {
        case .convert(_, let estimatedBytes, _):
            if let saved = ByteFormat.savedPercent(before: byteSize, after: estimatedBytes) {
                return saved
            }
            return estimatedBytes > 0 ? "≈ \(ByteFormat.string(estimatedBytes))" : preset.quickSubtitle
        case .keptAsIs(_, let code):
            return code == .lengthUnreadable ? preset.quickSubtitle : "Kept as is"
        }
    }

    /// Short aggregate savings hint for a multi-video selection (e.g., "−1.2 GB"), or `preset.quickSubtitle` when
    /// no available source has a known byte size.
    public static func bulkSubtitle(
        for preset: Preset, sources: [InspectorSource], custom: DownscaleSpec? = nil
    ) -> String {
        let available = sources.filter(\.isAvailable)
        let total = available.reduce(Int64(0)) { $0 + $1.byteSize }
        guard !available.isEmpty, total > 0 else { return preset.quickSubtitle }
        let freed = SavingsCalculator.couldFreeBytes(for: available.map(\.savings), preset: preset, custom: custom)
        guard freed > 0 else { return "Kept as is" }
        return "\u{2212}\(ByteFormat.string(freed))"
    }
}

extension AdvancedOptions {
    /// Resolution paired with a 1-tap quick preset on custom-backed screens (such as iOS).
    public static func quickResolution(for preset: Preset) -> Resolution {
        switch preset {
        case .high: .keep
        case .balanced: .p1080
        case .smaller: .p720
        }
    }

    /// Suggested bit rate (Mbps) paired with a 1-tap quick preset for the active `codec`.
    public static func quickBitRateMbps(for preset: Preset, codec: VideoCodec) -> Double {
        suggestedMbps(for: quickResolution(for: preset), codec: codec)
    }

    /// The quick preset matching the current resolution, bit rate, and untouched overrides, or nil when customized.
    public var matchingQuickPreset: Preset? {
        guard !keepOriginalBitRate, shareTarget == .none, frameRate == .keep else { return nil }
        return Preset.allCases.first { preset in
            resolution == Self.quickResolution(for: preset)
                && abs(bitRateMbps - Self.quickBitRateMbps(for: preset, codec: codec)) < 0.05
        }
    }

    /// Applies a 1-tap quick preset while preserving `isEnabled` and `codec`.
    public mutating func apply(quickPreset preset: Preset) {
        let targetResolution = Self.quickResolution(for: preset)
        keepOriginalBitRate = false
        shareTarget = .none
        frameRate = .keep
        resolution = targetResolution
        bitRateMbps = Self.quickBitRateMbps(for: preset, codec: codec)
    }
}

/// One-tap image quality presets shown alongside the fine quality slider.
public enum QuickImageQualityPreset: String, CaseIterable, Sendable, Identifiable {
    case high
    case balanced
    case compact

    public var id: Self { self }

    public var title: String {
        switch self {
        case .high: "High"
        case .balanced: "Balanced"
        case .compact: "Compact"
        }
    }

    /// Concise pill label combining the preset name and percentage (e.g., "High 90%").
    public var pillLabel: String {
        "\(title) \(Int(qualityPercent.rounded()))%"
    }

    public var qualityPercent: Double {
        switch self {
        case .high: 90
        case .balanced: 80
        case .compact: 65
        }
    }

    /// Matches a slider percentage back to a preset within `tolerance`, or nil for custom percentages.
    public static func matching(percent: Double, tolerance: Double = 0.5) -> QuickImageQualityPreset? {
        guard percent.isFinite else { return nil }
        return allCases.first { abs($0.qualityPercent - percent) <= tolerance }
    }
}

extension ImageAdvancedOptions {
    /// The quick quality preset matching `qualityPercent`, or nil when lossless or set to a custom percentage.
    public var matchingQuickQuality: QuickImageQualityPreset? {
        guard !isLossless else { return nil }
        return QuickImageQualityPreset.matching(percent: qualityPercent)
    }

    /// Applies a 1-tap quality preset, turning off lossless compression so the quality takes effect immediately.
    public mutating func apply(quickQuality preset: QuickImageQualityPreset) {
        isLossless = false
        qualityPercent = preset.qualityPercent
    }
}

extension ImageOutputFormat {
    /// Concise label for horizontal quick-format capsule pills (`Keep` instead of `Keep Original`).
    public var quickPillTitle: String {
        self == .keepOriginal ? "Keep" : title
    }
}
