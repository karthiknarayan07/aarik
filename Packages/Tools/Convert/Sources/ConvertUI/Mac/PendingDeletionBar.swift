import AppCore
import AppUI
import Convert
import SwiftUI

/// Floating Liquid Glass action capsule bar announcing originals waiting to move to Recently Deleted, with one button
/// that asks Photos to confirm before moving them. The words come from `PendingDeletionBarContent`.
struct PendingDeletionBar: View {
    let content: PendingDeletionBarContent
    let perform: () -> Void
    var removeKept: () -> Void = {}
    var openSettings: () -> Void = {}

    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var barTint: Color {
        switch content.status {
        case .moved: .green
        case .failed: .orange
        case .working: .accentColor
        case .ready, .declined:
            content.lowStorageWarning ? .orange : .accentColor
        }
    }

    private var statusSymbol: String {
        switch content.status {
        case .moved: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .working: "trash.circle.fill"
        case .ready, .declined:
            content.lowStorageWarning ? "exclamationmark.triangle.fill" : "trash.circle.fill"
        }
    }

    private var cornerRadius: CGFloat {
        content.heldMessages.isEmpty && !content.lowStorageWarning ? 28 : density.cardCornerRadius + 4
    }

    var body: some View {
        HStack(spacing: 12) {
            statusIcon

            VStack(alignment: .leading, spacing: 2) {
                Text(content.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                if !content.detail.isEmpty {
                    Text(content.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 10)

            HStack(spacing: 8) {
                if content.offersSettings {
                    Button(PendingDeletionBarContent.settingsTitle) {
                        StudioHaptics.selection()
                        openSettings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Open System Settings to adjust Photos library access")
                    .accessibilityLabel(PendingDeletionBarContent.settingsTitle)
                }

                if content.offersRemove {
                    Button(PendingDeletionBarContent.removeTitle) {
                        StudioHaptics.selection()
                        removeKept()
                        studioToast?.show(
                            "Removed kept originals from list",
                            systemImage: "checkmark.circle",
                            tint: .secondary
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Dismiss kept originals from this bar without deleting any files")
                    .accessibilityLabel(PendingDeletionBarContent.removeTitle)
                    .accessibilityHint("Takes the kept originals off this list. Nothing is deleted.")
                }

                if let title = content.buttonTitle {
                    actionButton(title: title)
                }
            }
        }
        .padding(.horizontal, density.cardPadding + 2)
        .padding(.vertical, density.rowVerticalPadding + 4)
        .studioGlassSurface(cornerRadius: cornerRadius, tint: barTint)
        .shadow(color: .black.opacity(reduceTransparency ? 0.06 : 0.14), radius: 12, y: 4)
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding)
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84), value: content)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pending originals for Recently Deleted")
    }

    @ViewBuilder
    private var statusIcon: some View {
        if content.isWorking {
            ProgressView()
                .controlSize(.small)
                .frame(width: 28, height: 28)
                .accessibilityLabel("Waiting for Photos confirmation")
        } else {
            Image(systemName: statusSymbol)
                .font(.title3)
                .foregroundStyle(barTint)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func actionButton(title: String) -> some View {
        if content.isDestructiveAction {
            Button(title, role: .destructive) {
                StudioHaptics.lightImpact()
                perform()
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(density == .compact ? .small : .regular)
            .help("Photos asks you to confirm before moving verified originals to Recently Deleted")
            .accessibilityLabel(title)
            .accessibilityHint("Photos asks you to confirm before anything is moved to Recently Deleted.")
        } else {
            Button(title) {
                StudioHaptics.selection()
                perform()
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .controlSize(density == .compact ? .small : .regular)
            .help("Dismiss the Recently Deleted summary")
            .accessibilityLabel(title)
            .accessibilityHint("Dismisses this summary bar.")
        }
    }
}

#Preview("Ready") {
    PendingDeletionBar(content: PendingDeletionBarContent(count: 12, status: .ready), perform: {})
        .frame(width: 900)
}
