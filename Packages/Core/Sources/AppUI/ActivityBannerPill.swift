import AppCore
import Foundation
import SwiftUI

/// Compact, unobtrusive floating pill displaying a running or recently finished studio activity.
public struct ActivityBannerPill: View {
    public let entry: StudioActivityEntry?
    public var onTap: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(entry: StudioActivityEntry?, onTap: (() -> Void)? = nil) {
        self.entry = entry
        self.onTap = onTap
    }

    public var body: some View {
        Group {
            if let entry {
                pillContainer(for: entry)
                    .transition(pillTransition)
            }
        }
        .animation(Motion.animation(.snappy(duration: 0.28), reduceMotion: reduceMotion), value: entry)
    }

    @ViewBuilder
    private func pillContainer(for entry: StudioActivityEntry) -> some View {
        if let onTap {
            Button(action: onTap) {
                pillContent(for: entry)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityText(for: entry))
            .accessibilityHint("Opens the Diagnostics Console")
            .accessibilityIdentifier("activityBannerPill")
        } else {
            pillContent(for: entry)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(accessibilityText(for: entry))
                .accessibilityIdentifier("activityBannerPill")
        }
    }

    private func pillContent(for entry: StudioActivityEntry) -> some View {
        HStack(spacing: 8) {
            statusIcon(for: entry.status)

            Text(entry.title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)

            if let secondary = secondaryText(for: entry) {
                Text(secondary)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(entry.status == .failed ? Color.orange : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: .capsule)
        .overlay {
            Capsule()
                .strokeBorder(strokeColor(for: entry.status), lineWidth: 0.75)
        }
        .contentShape(.capsule)
        .shadow(color: .black.opacity(0.12), radius: 10, x: 0, y: 4)
    }

    @ViewBuilder
    private func statusIcon(for status: StudioActivityStatus) -> some View {
        switch status {
        case .running:
            ProgressView()
                .controlSize(.small)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.callout)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.callout)
        }
    }

    private func strokeColor(for status: StudioActivityStatus) -> Color {
        switch status {
        case .running: .primary.opacity(0.12)
        case .completed: .green.opacity(0.3)
        case .failed: .orange.opacity(0.35)
        }
    }

    private var pillTransition: AnyTransition {
        if reduceMotion {
            return .identity
        }
        return .asymmetric(
            insertion: .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.94)),
            removal: .opacity.combined(with: .scale(scale: 0.96))
        )
    }

    private func secondaryText(for entry: StudioActivityEntry) -> String? {
        let summary = entry.summary?.trimmingCharacters(in: .whitespacesAndNewlines)
        let duration = entry.durationSeconds.map(Self.formattedDuration)

        switch (summary, duration) {
        case (let summary?, let duration?) where !summary.isEmpty:
            return "\(summary) · \(duration)"
        case (let summary?, _) where !summary.isEmpty:
            return summary
        case (_, let duration?):
            return duration
        default:
            return nil
        }
    }

    private func accessibilityText(for entry: StudioActivityEntry) -> String {
        let stateWord: String =
            switch entry.status {
            case .running: "In progress"
            case .completed: "Completed"
            case .failed: "Failed"
            }
        if let secondary = secondaryText(for: entry) {
            return "\(stateWord): \(entry.title), \(secondary)"
        }
        return "\(stateWord): \(entry.title)"
    }

    private static func formattedDuration(_ seconds: TimeInterval) -> String {
        String(format: "%.2fs", locale: Locale(identifier: "en_US_POSIX"), max(0, seconds))
    }
}
