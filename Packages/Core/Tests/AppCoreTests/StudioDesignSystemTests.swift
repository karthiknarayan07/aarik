import AppCore
import CoreGraphics
import Foundation
import SwiftUI
import Testing

@Suite("StudioDesignSystem")
struct StudioDesignSystemTests {
    private func makeDefaults() throws -> (defaults: UserDefaults, suite: String) {
        let suite = "StudioDesignSystemTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    @Test func densitySanitizedNormalizesValidValuesAndFallsBack() {
        #expect(StudioDensity.sanitized("comfortable") == .comfortable)
        #expect(StudioDensity.sanitized("compact") == .compact)
        #expect(StudioDensity.sanitized("  COMPACT \n") == .compact)
        #expect(StudioDensity.sanitized("Comfortable") == .comfortable)

        #expect(StudioDensity.sanitized(nil) == .comfortable)
        #expect(StudioDensity.sanitized("") == .comfortable)
        #expect(StudioDensity.sanitized("   ") == .comfortable)
        #expect(StudioDensity.sanitized("dense") == .comfortable)
    }

    @Test func densitySaveAndCurrentRoundTripInIsolatedDefaults() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(StudioDensity.defaultsKey == "ui.studioDensity")
        #expect(StudioDensity.current(in: defaults) == .comfortable)

        StudioDensity.save(.compact, in: defaults)
        #expect(StudioDensity.current(in: defaults) == .compact)

        StudioDensity.save(.comfortable, in: defaults)
        #expect(StudioDensity.current(in: defaults) == .comfortable)
    }

    @Test func densityMetadataAndCodableRoundTrip() throws {
        #expect(StudioDensity.allCases == [.comfortable, .compact])
        #expect(StudioDensity.comfortable.id == "comfortable")
        #expect(StudioDensity.comfortable.title == "Comfortable")
        #expect(!StudioDensity.comfortable.summary.isEmpty)

        #expect(StudioDensity.compact.id == "compact")
        #expect(StudioDensity.compact.title == "Compact")
        #expect(!StudioDensity.compact.summary.isEmpty)

        for density in StudioDensity.allCases {
            let encoded = try JSONEncoder().encode(density)
            let decoded = try JSONDecoder().decode(StudioDensity.self, from: encoded)
            #expect(decoded == density)
        }
    }

    @Test func compactMetricsAreStrictlyTighterThanComfortable() {
        let comfortable = StudioDensity.comfortable
        let compact = StudioDensity.compact

        #expect(comfortable.cardPadding == 16)
        #expect(compact.cardPadding == 11)
        #expect(compact.cardPadding < comfortable.cardPadding)

        #expect(comfortable.sectionSpacing == 18)
        #expect(compact.sectionSpacing == 12)
        #expect(compact.sectionSpacing < comfortable.sectionSpacing)

        #expect(comfortable.gridSpacing == 14)
        #expect(compact.gridSpacing == 10)
        #expect(compact.gridSpacing < comfortable.gridSpacing)

        #expect(comfortable.rowVerticalPadding == 8)
        #expect(compact.rowVerticalPadding == 4)
        #expect(compact.rowVerticalPadding < comfortable.rowVerticalPadding)

        #expect(comfortable.cardCornerRadius == 16)
        #expect(compact.cardCornerRadius == 12)
        #expect(compact.cardCornerRadius < comfortable.cardCornerRadius)

        #expect(comfortable.heroMinHeight == 140)
        #expect(compact.heroMinHeight == 106)
        #expect(compact.heroMinHeight < comfortable.heroMinHeight)
    }

    @Test func subToolItemIdentityAndEquality() {
        let first = StudioSubToolItem(
            id: "merge",
            title: "Merge",
            systemImage: "doc.on.doc",
            tint: .orange
        )
        let matching = StudioSubToolItem(
            id: "merge",
            title: "Merge",
            systemImage: "doc.on.doc",
            tint: .orange
        )
        let differentID = StudioSubToolItem(
            id: "split",
            title: "Merge",
            systemImage: "doc.on.doc",
            tint: .orange
        )
        let differentTitle = StudioSubToolItem(
            id: "merge",
            title: "Split",
            systemImage: "doc.on.doc",
            tint: .orange
        )

        #expect(first.id == "merge")
        #expect(first == matching)
        #expect(first != differentID)
        #expect(first != differentTitle)

        let unique: Set<StudioSubToolItem> = [first, matching, differentID]
        #expect(unique.count == 2)
    }
}
