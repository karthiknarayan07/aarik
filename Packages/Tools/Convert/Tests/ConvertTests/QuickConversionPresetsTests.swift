import AppCore
import Foundation
import MediaEngine
import Testing

@testable import Convert

/// Tests for 1-click preset pills, quick image quality presets, format labels, and savings hints.
@Suite struct QuickConversionPresetsTests {
    private func inventory(
        size: String, fps: String = "30.00", durationMs: Int = 60_000
    ) -> MetadataInventory {
        func item(_ key: String, _ value: String) -> MetadataItem {
            MetadataItem(key: key, category: .video, displayName: key, value: value)
        }
        return MetadataInventory(items: [
            item("video.dimensions", size),
            item("video.frameRate", fps),
            item("video.duration", String(durationMs)),
            item("audio.0.format", "aac "),
        ])
    }

    private func bytes(mbps: Double) -> Int64 { Int64(mbps * 1_000_000 * 60 / 8) }

    // MARK: - QuickImageQualityPreset

    @Test func quickImageQualityPresetsMapPercentagesAndLabels() {
        #expect(QuickImageQualityPreset.allCases == [.high, .balanced, .compact])
        #expect(QuickImageQualityPreset.high.qualityPercent == 90)
        #expect(QuickImageQualityPreset.balanced.qualityPercent == 80)
        #expect(QuickImageQualityPreset.compact.qualityPercent == 65)

        #expect(QuickImageQualityPreset.high.pillLabel == "High 90%")
        #expect(QuickImageQualityPreset.balanced.pillLabel == "Balanced 80%")
        #expect(QuickImageQualityPreset.compact.pillLabel == "Compact 65%")
    }

    @Test func quickImageQualityMatchingRespectsToleranceAndRejectsCustomValues() {
        #expect(QuickImageQualityPreset.matching(percent: 90) == .high)
        #expect(QuickImageQualityPreset.matching(percent: 80.4) == .balanced)
        #expect(QuickImageQualityPreset.matching(percent: 64.6) == .compact)
        #expect(QuickImageQualityPreset.matching(percent: 75) == nil)
        #expect(QuickImageQualityPreset.matching(percent: 95) == nil)
        #expect(QuickImageQualityPreset.matching(percent: .nan) == nil)
        #expect(QuickImageQualityPreset.matching(percent: .infinity) == nil)
    }

    @Test func imageAdvancedOptionsRoundTripsQuickQualityThroughImageSpec() {
        var options = ImageAdvancedOptions()
        #expect(options.matchingQuickQuality == .balanced)

        for preset in QuickImageQualityPreset.allCases {
            options.isLossless = true
            #expect(options.matchingQuickQuality == nil)

            options.apply(quickQuality: preset)
            #expect(!options.isLossless)
            #expect(options.matchingQuickQuality == preset)

            let roundTripped = ImageAdvancedOptions(from: options.spec)
            #expect(roundTripped.matchingQuickQuality == preset)
            #expect(roundTripped.qualityPercent == preset.qualityPercent)
        }

        options.qualityPercent = 75
        #expect(options.matchingQuickQuality == nil)
    }

    @Test func imageOutputFormatQuickPillTitleShortensKeepOriginal() {
        #expect(ImageOutputFormat.keepOriginal.quickPillTitle == "Keep")
        for format in ImageOutputFormat.concreteFormats {
            #expect(format.quickPillTitle == format.title)
        }
    }

    // MARK: - Preset quick metadata & AdvancedOptions mapping

    @Test func videoPresetsProvideDistinctIconsAndFallbackSubtitles() {
        let icons = Set(Preset.allCases.map(\.systemImage))
        let subtitles = Set(Preset.allCases.map(\.quickSubtitle))
        #expect(icons.count == Preset.allCases.count)
        #expect(subtitles.count == Preset.allCases.count)
        for preset in Preset.allCases {
            #expect(!preset.systemImage.isEmpty)
            #expect(!preset.quickSubtitle.isEmpty)
        }
    }

    @Test func advancedOptionsQuickPresetRoundTripsForBothCodecs() {
        var options = AdvancedOptions()
        #expect(options.matchingQuickPreset == .balanced)

        for codec in VideoCodec.allCases {
            options.codec = codec
            for preset in Preset.allCases {
                options.apply(quickPreset: preset)
                #expect(options.matchingQuickPreset == preset)
                #expect(options.codec == codec)
                #expect(options.resolution == AdvancedOptions.quickResolution(for: preset))
                #expect(options.bitRateMbps == AdvancedOptions.quickBitRateMbps(for: preset, codec: codec))
            }
        }
    }

    @Test func advancedOptionsQuickPresetClearsWhenCustomizedAndResetsOverridesWhenReapplied() {
        var options = AdvancedOptions(for: .iOS)
        #expect(options.isEnabled)
        #expect(options.matchingQuickPreset == .balanced)

        options.bitRateMbps = 12
        #expect(options.matchingQuickPreset == nil)

        options.apply(quickPreset: .high)
        #expect(options.matchingQuickPreset == .high)
        #expect(options.isEnabled)

        // Switching codec while untouched keeps the quick preset matched via suggestedMbps sync.
        options.codec = .h264Compatible
        #expect(options.matchingQuickPreset == .high)

        options.shareTarget = .whatsApp
        #expect(options.matchingQuickPreset == nil)

        options.apply(quickPreset: .smaller)
        #expect(options.matchingQuickPreset == .smaller)
        #expect(options.shareTarget == .none)
        #expect(options.codec == .h264Compatible)

        options.keepOriginalBitRate = true
        #expect(options.matchingQuickPreset == nil)

        options.apply(quickPreset: .balanced)
        options.frameRate = .fps30
        #expect(options.matchingQuickPreset == nil)

        options.apply(quickPreset: .balanced)
        options.resolution = .p1440
        #expect(options.matchingQuickPreset == nil)
    }

    // MARK: - PresetQuickHint

    @Test func presetQuickHintFormatsSavingsAndFallbacks() {
        let uhd = inventory(size: "3840x2160")
        let estimates = SavingsCalculator.estimates(byteSize: bytes(mbps: 50), inventory: uhd)
        let balanced = estimates.first { $0.preset == .balanced }
        #expect(balanced != nil)
        if let balanced {
            let hint = PresetQuickHint.subtitle(for: balanced)
            #expect(hint.hasPrefix("\u{2212}"))
            #expect(hint.hasSuffix("%"))
        }

        // Unknown byte size falls back to preset.quickSubtitle.
        let unknownDecision = SavingsCalculator.decision(
            byteSize: 0, inventory: MetadataInventory(items: []), preset: .high)
        #expect(
            PresetQuickHint.subtitle(for: .high, decision: unknownDecision, byteSize: 0)
                == Preset.high.quickSubtitle
        )

        // Unreadable length falls back to preset.quickSubtitle rather than claiming "Kept as is".
        let unreadableDecision = SavingsCalculator.decision(
            byteSize: 50_000_000, inventory: MetadataInventory(items: []), preset: .smaller)
        #expect(
            PresetQuickHint.subtitle(for: .smaller, decision: unreadableDecision, byteSize: 50_000_000)
                == Preset.smaller.quickSubtitle
        )

        // Already small video reports "Kept as is".
        let tinyDecision = SavingsCalculator.decision(
            byteSize: bytes(mbps: 2), inventory: inventory(size: "1280x720"), preset: .high)
        #expect(
            PresetQuickHint.subtitle(for: .high, decision: tinyDecision, byteSize: bytes(mbps: 2))
                == "Kept as is"
        )
    }

    @Test func presetQuickHintFormatsBulkSavingsAndMissingSources() {
        let uhd = inventory(size: "3840x2160")
        let missingOnly = [
            InspectorSource(byteSize: bytes(mbps: 50), inventory: uhd, isAvailable: false, preset: .balanced)
        ]
        #expect(PresetQuickHint.bulkSubtitle(for: .balanced, sources: missingOnly) == Preset.balanced.quickSubtitle)

        let available = [
            InspectorSource(byteSize: bytes(mbps: 50), inventory: uhd, isAvailable: true, preset: .high),
            InspectorSource(byteSize: bytes(mbps: 50), inventory: uhd, isAvailable: true, preset: .smaller),
        ]
        let bulkHint = PresetQuickHint.bulkSubtitle(for: .balanced, sources: available)
        #expect(bulkHint.hasPrefix("\u{2212}"))
    }
}
