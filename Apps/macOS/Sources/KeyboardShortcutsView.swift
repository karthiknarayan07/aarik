import AppCore
import AppUI
import SwiftUI

/// Clean keyboard shortcut reference sheet (`⌘/`) backed by the shared `StudioShortcutRegistry`.
struct KeyboardShortcutsView: View {
    let shell: MacShell
    let onDismiss: () -> Void

    private var globalShortcutLabel: String {
        shell.globalHotkey.isEnabled ? shell.globalHotkey.activeShortcutTitle : "Off (Settings)"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Keyboard Shortcuts", systemImage: "keyboard")
                    .font(.headline)
                Spacer()
                Button("Done", action: onDismiss)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    shortcutSection(
                        "Anywhere on Mac",
                        items: [
                            (
                                "Global Quick Launcher HUD",
                                globalShortcutLabel,
                                "Opens from any app, even with window closed"
                            )
                        ]
                    )

                    ForEach(StudioShortcutRegistry.grouped(for: .macOS), id: \.category) { group in
                        shortcutSection(
                            group.category.title,
                            items: group.items.map { ($0.title, $0.keyDisplay, $0.detail) }
                        )
                    }

                    shortcutSection(
                        "Quick Launcher Navigation",
                        items: [
                            ("Move Selection", "↑ / ↓", "Highlight matching tools or recipes"),
                            ("Run Selected Item", "↩", "Open tool or execute action immediately"),
                            ("Dismiss Launcher", "Esc", "Close floating HUD"),
                        ]
                    )
                }
                .padding(16)
            }
        }
        .frame(width: 480, height: 480)
    }

    private func shortcutSection(
        _ title: String,
        items: [(label: String, keys: String, note: String)]
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.label)
                                .font(.callout.weight(.medium))
                            Text(item.note)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Text(item.keys)
                            .font(.caption.monospaced().weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.quaternary.opacity(0.8), in: .rect(cornerRadius: 6))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    if index < items.count - 1 {
                        Divider().padding(.leading, 12)
                    }
                }
            }
            .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 10))
        }
    }
}
