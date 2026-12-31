import AppCore
import CoreGraphics
import Foundation
import Testing

@Suite("LiquidGlassPreference")
struct LiquidGlassPreferenceTests {
    private func makeDefaults() throws -> (defaults: UserDefaults, suite: String) {
        let suite = "LiquidGlassPreferenceTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    @Test func defaultsToEnabledWhenUnsetAndRespectsExplicitChoice() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(LiquidGlassPreference.defaultsKey == "ui.liquidGlassEnabled")
        #expect(LiquidGlassPreference.isEnabled(in: defaults))

        LiquidGlassPreference.setEnabled(false, in: defaults)
        #expect(!LiquidGlassPreference.isEnabled(in: defaults))

        LiquidGlassPreference.setEnabled(true, in: defaults)
        #expect(LiquidGlassPreference.isEnabled(in: defaults))
    }

    @Test func reduceTransparencyAlwaysOverridesPreference() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(!LiquidGlassPreference.isEnabled(in: defaults, reduceTransparency: true))

        LiquidGlassPreference.setEnabled(true, in: defaults)
        #expect(LiquidGlassPreference.isEnabled(in: defaults, reduceTransparency: false))
        #expect(!LiquidGlassPreference.isEnabled(in: defaults, reduceTransparency: true))

        LiquidGlassPreference.setEnabled(false, in: defaults)
        #expect(!LiquidGlassPreference.isEnabled(in: defaults, reduceTransparency: true))
    }

    @Test func designTokensExposeExpectedConstants() {
        #expect(AppDesignTokens.cardCornerRadius == 14)
        #expect(AppDesignTokens.panelCornerRadius == 16)
        #expect(AppDesignTokens.tileCornerRadius == 10)
        #expect(AppDesignTokens.compactSpacing == 8)
        #expect(AppDesignTokens.sectionSpacing == 16)
        #expect(AppDesignTokens.hairlineOpacity == 0.14)
    }
}
