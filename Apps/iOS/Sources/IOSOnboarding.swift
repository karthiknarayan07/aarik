import AppUI
import SwiftUI

/// The first-launch welcome and 3-step studio setup flow, shown once.
enum IOSOnboarding {
    /// The `AppStorage` key; UI tests launch with `-onboarding.completed <true/>` to skip it.
    static let completedKey = StudioWelcomeState.completedKey
}

struct IOSOnboardingView: View {
    @Bindable var shell: IOSShell
    let finish: () -> Void

    var body: some View {
        StudioWelcomeSetupView(
            selectedPreset: $shell.selectedWelcomePreset,
            appearance: $shell.appearance,
            density: $shell.density,
            onRequestPhotosAccess: { await shell.requestPhotosAccess() },
            onFinish: finish
        )
    }
}
