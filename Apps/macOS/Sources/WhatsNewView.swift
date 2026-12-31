import AppCore
import Foundation
import SwiftUI

/// Release highlights sheet presented after an update or from Help → What’s New.
struct WhatsNewView: View {
    let onDismiss: () -> Void

    private var versionLabel: String {
        let raw =
            (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? "Current Release" : "Version \(raw)"
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            highlightsList
            Divider()
            footer
        }
        .frame(width: 520, height: 540)
        .onExitCommand(perform: onDismiss)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(AppInfo.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(versionLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.14), in: .capsule)
                }
                Text("What’s New")
                    .font(.title2.weight(.bold))
            }
            Spacer(minLength: 8)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(.quaternary.opacity(0.6), in: .circle)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    private var highlightsList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(ReleaseHighlightsCatalog.currentHighlights) { item in
                    highlightCard(for: item)
                }
            }
            .padding(20)
        }
    }

    private func highlightCard(for item: ReleaseHighlightItem) -> some View {
        let tintColor = badgeColor(for: item.tint)
        return HStack(alignment: .top, spacing: 14) {
            Image(systemName: item.systemImage)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tintColor)
                .frame(width: 38, height: 38)
                .background(tintColor.opacity(0.14), in: .rect(cornerRadius: 10))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.headline)
                Text(item.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 12))
    }

    private var footer: some View {
        HStack {
            Spacer()
            Button("Continue", action: onDismiss)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func badgeColor(for tint: SidebarTint) -> Color {
        switch tint {
        case .blue: .blue
        case .green: .green
        case .orange: .orange
        case .red: .red
        case .purple: .purple
        case .pink: .pink
        case .teal: .teal
        case .indigo: .indigo
        case .yellow: .yellow
        case .gray: .gray
        }
    }
}
