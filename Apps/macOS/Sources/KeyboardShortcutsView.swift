import AppCore
import SwiftUI

/// Clean keyboard shortcut reference sheet (`⌘/`) showing every global and window shortcut in one glance.
struct KeyboardShortcutsView: View {
    let shell: MacShell
    let onDismiss: () -> Void

    private var globalShortcutLabel: String {
        shell.globalHotkey.preset == .off ? "Off (Settings)" : shell.globalHotkey.preset.title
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
                    shortcutSection("Quick Access & Floating Tools", items: [
                        ("Quick Launcher / Command Palette", "⌘K", "Search every tool, action, and workflow recipe"),
                        ("Instant Action HUD", "⇧⌘E", "Convert, compress, or scrub without opening the window"),
                        ("Toggle Floating Drop Shelf", "⇧⌘D", "Collect files across Finder windows and run actions"),
                        ("Workflow Recipes Studio", "⇧⌘R", "Create, edit, and run multi-step pipelines"),
                    ])
                    shortcutSection("Window & Navigation", items: [
                        ("Show / Hide Sidebar", "⌃⌘S", "Toggle the tool navigation sidebar"),
                        ("Show / Hide Inspector", "⌥⌘I", "Toggle conversion presets and details"),
                        ("Settings", "⌘,", "Configure presets, global shortcut, and Autopilot"),
                        ("Keyboard Shortcuts", "⌘/", "Show this shortcut reference"),
                    ])
                    shortcutSection("Quick Launcher Navigation", items: [
                        ("Move Selection", "↑ / ↓", "Highlight matching tools or recipes"),
                        ("Run Selected Item", "↩", "Open tool or execute action immediately"),
                        ("Dismiss Launcher", "Esc", "Close floating HUD"),
                    ])
                }
                .padding(16)
            }
        }
        .frame(width: 480, height: 460)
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
