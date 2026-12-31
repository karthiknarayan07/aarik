import SwiftUI

/// The Settings window hosting the searchable sidebar `StudioSettingsView`.
struct SettingsView: View {
    let shell: MacShell
    let updater: Updater

    var body: some View {
        StudioSettingsView(shell: shell, updater: updater)
            .preferredColorScheme(shell.appearance.preferredColorScheme)
    }
}
