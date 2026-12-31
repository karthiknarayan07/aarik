import AppCore
import Foundation
import SwiftUI

/// Release highlights sheet presented after an update or from Settings → What’s New.
struct IOSWhatsNewView: View {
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
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("whatsNew.root")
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
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.14), in: .capsule)
                }
                Text("What’s New")
                    .font(.largeTitle.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 8)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(.secondary.opacity(0.14), in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .accessibilityIdentifier("whatsNew.close")
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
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
        .scrollBounceBehavior(.basedOnSize)
    }

    private func highlightCard(for item: ReleaseHighlightItem) -> some View {
        let tintColor = badgeColor(for: item.tint)
        return HStack(alignment: .top, spacing: 14) {
            Image(systemName: item.systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tintColor)
                .frame(width: 42, height: 42)
                .background(tintColor.opacity(0.14), in: .rect(cornerRadius: 12))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.headline)
                Text(item.summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.secondary.opacity(0.1), in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        Button(action: onDismiss) {
            Text("Continue")
                .font(.headline)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .accessibilityIdentifier("whatsNew.continue")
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
