import AppCore
import AppUI
import Foundation
import Testing

@Suite("StudioWelcomeState")
struct StudioWelcomeStateTests {
    private func makeDefaults() -> (UserDefaults, String) {
        let suite = "StudioWelcomeStateTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    @Test func shouldPresentOnMacLaunchReturnsTrueForFreshEmptyDefaults() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(StudioWelcomeState.shouldPresentOnMacLaunch(defaults: defaults))
    }

    @Test func shouldPresentOnMacLaunchReturnsFalseAfterMarkCompleted() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        StudioWelcomeState.markCompleted(in: defaults)

        #expect(defaults.bool(forKey: StudioWelcomeState.completedKey))
        #expect(!StudioWelcomeState.shouldPresentOnMacLaunch(defaults: defaults))
    }

    @Test func shouldPresentOnMacLaunchReturnsFalseWhenAnyReturningUserKeyExists() {
        #expect(!StudioWelcomeState.returningUserKeys.isEmpty)
        #expect(StudioWelcomeState.returningUserKeys.contains(ReleaseHighlightsTracker.seenVersionKey))
        #expect(StudioWelcomeState.returningUserKeys.contains(AppAppearance.defaultsKey))

        for key in StudioWelcomeState.returningUserKeys {
            let (defaults, suite) = makeDefaults()
            defer { defaults.removePersistentDomain(forName: suite) }

            defaults.set("existing", forKey: key)

            #expect(
                !StudioWelcomeState.shouldPresentOnMacLaunch(defaults: defaults),
                "Expected returning-user key \(key) to suppress first-launch welcome"
            )
        }
    }

    @Test func stepsPreserveOrderMetadataAndFinishLabel() {
        let steps = StudioWelcomeStep.allCases
        #expect(steps == [.workspace, .appearance, .privacy])
        #expect(steps.map(\.rawValue) == [0, 1, 2])
        #expect(steps.map(\.id) == [0, 1, 2])

        for step in steps {
            #expect(!step.title.isEmpty)
            #expect(!step.subtitle.isEmpty)
            #expect(!step.systemImage.isEmpty)
            #expect(!step.primaryActionTitle.isEmpty)
        }

        #expect(StudioWelcomeStep.workspace.primaryActionTitle == "Continue")
        #expect(StudioWelcomeStep.appearance.primaryActionTitle == "Continue")
        #expect(StudioWelcomeStep.privacy.primaryActionTitle == "Get Started")

        #expect(StudioWelcomeStep.workspace.previous == nil)
        #expect(StudioWelcomeStep.workspace.next == .appearance)
        #expect(StudioWelcomeStep.appearance.previous == .workspace)
        #expect(StudioWelcomeStep.appearance.next == .privacy)
        #expect(StudioWelcomeStep.privacy.previous == .appearance)
        #expect(StudioWelcomeStep.privacy.next == nil)
    }
}
