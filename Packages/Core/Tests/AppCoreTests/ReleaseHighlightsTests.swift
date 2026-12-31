import AppCore
import Foundation
import Testing

@MainActor
@Suite struct ReleaseHighlightsTests {
    private func makeDefaults() throws -> (defaults: UserDefaults, suite: String) {
        let suite = "ReleaseHighlightsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    @Test func catalogExposesSixUniqueBrandNeutralHighlights() {
        let highlights = ReleaseHighlightsCatalog.currentHighlights
        #expect(highlights.count == 6)
        #expect(Set(highlights.map(\.id)).count == highlights.count)

        let threeDots = String(repeating: ".", count: 3)
        for item in highlights {
            #expect(!item.id.isEmpty)
            #expect(!item.title.isEmpty)
            #expect(!item.summary.isEmpty)
            #expect(!item.systemImage.isEmpty)
            #expect(!item.title.contains(threeDots))
            #expect(!item.summary.contains(threeDots))
        }

        let custom = ReleaseHighlightItem(
            id: "sample",
            title: "Sample Feature",
            summary: "Does something offline.",
            systemImage: "sparkles",
            tint: .blue
        )
        #expect(custom.id == "sample")
        #expect(custom.tint == .blue)
    }

    @Test func freshInstallRecordsCurrentVersionSilentlyWithoutPresenting() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let tracker = ReleaseHighlightsTracker(defaults: defaults)
        #expect(tracker.lastSeenVersion == nil)
        #expect(tracker.shouldPresentOnLaunch(currentVersion: "1.2.0") == false)
        #expect(tracker.lastSeenVersion == "1.2.0")
        #expect(defaults.string(forKey: ReleaseHighlightsTracker.seenVersionKey) == "1.2.0")

        let relaunched = ReleaseHighlightsTracker(defaults: defaults)
        #expect(relaunched.shouldPresentOnLaunch(currentVersion: "1.2.0") == false)
    }

    @Test func updatingFromPreviousVersionPresentsOnceUntilMarkedSeen() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let tracker = ReleaseHighlightsTracker(defaults: defaults)
        tracker.markSeen(version: "1.2.0")
        #expect(tracker.shouldPresentOnLaunch(currentVersion: "1.2.0") == false)

        #expect(tracker.shouldPresentOnLaunch(currentVersion: "1.3.0") == true)
        #expect(tracker.shouldPresentOnLaunch(currentVersion: "1.3.0") == true)

        tracker.markSeen(version: "1.3.0")
        #expect(tracker.lastSeenVersion == "1.3.0")
        #expect(tracker.shouldPresentOnLaunch(currentVersion: "1.3.0") == false)

        let reloaded = ReleaseHighlightsTracker(defaults: defaults)
        #expect(reloaded.lastSeenVersion == "1.3.0")
        #expect(reloaded.shouldPresentOnLaunch(currentVersion: "1.3.0") == false)
        #expect(reloaded.shouldPresentOnLaunch(currentVersion: "1.4.0") == true)
    }

    @Test func blankVersionsAndClearingLastSeenVersionAreHandledSafely() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let tracker = ReleaseHighlightsTracker(defaults: defaults)
        #expect(tracker.shouldPresentOnLaunch(currentVersion: "") == false)
        #expect(tracker.shouldPresentOnLaunch(currentVersion: "   ") == false)
        #expect(tracker.lastSeenVersion == nil)

        tracker.markSeen(version: "1.2.0")
        tracker.markSeen(version: "   ")
        #expect(tracker.lastSeenVersion == "1.2.0")

        tracker.lastSeenVersion = nil
        #expect(defaults.object(forKey: ReleaseHighlightsTracker.seenVersionKey) == nil)
        #expect(tracker.shouldPresentOnLaunch(currentVersion: "1.3.0") == false)
        #expect(tracker.lastSeenVersion == "1.3.0")
    }
}
