#if os(iOS)
    import AppCore
    import AppUI
    import Convert
    import SwiftUI

    /// Compact Liquid Glass live queue status banner shown on iOS library and overview surfaces whenever items are
    /// being prepared or queued/converting, offering 1-tap navigation straight to the Queue.
    struct IOSActiveQueueBanner: View {
        let model: ConvertModel
        var showsOuterPadding = true

        @Environment(\.openToolRoute) private var openRoute
        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        private var isVisible: Bool {
            model.isPreparingToQueue || !model.queuedJobs.isEmpty
        }

        private var bannerTint: Color {
            if model.isPreparingToQueue {
                return .blue
            }
            if model.activeRunningProgress != nil {
                return .accentColor
            }
            if model.queuePause.isPaused && !model.waitsForStart {
                return .orange
            }
            return .blue
        }

        private var headlineText: String {
            if model.isPreparingToQueue {
                return "Preparing items for Queue…"
            }
            if let summary = model.activeQueueSummaryText {
                return summary
            }
            let count = model.queuedJobs.count
            return count == 1 ? "1 item in Queue" : "\(count) items in Queue"
        }

        private var accessibilitySummary: String {
            if model.isPreparingToQueue {
                return "Preparing items for Queue"
            }
            if model.activity.completed > 0 {
                return "\(headlineText), \(model.activity.completed) completed"
            }
            return headlineText
        }

        var body: some View {
            if isVisible {
                HStack(spacing: density == .compact ? 8 : 10) {
                    leadingIndicator

                    VStack(alignment: .leading, spacing: 1) {
                        Text(headlineText)
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if !model.isPreparingToQueue, model.activity.completed > 0 {
                            Text(
                                model.activity.completed == 1
                                    ? "1 item completed"
                                    : "\(model.activity.completed) items completed"
                            )
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 6)

                    if !model.queuedJobs.isEmpty {
                        Button {
                            StudioHaptics.selection()
                            openRoute(model.route(to: .queue))
                        } label: {
                            Text("View Queue")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(bannerTint)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    bannerTint.opacity(reduceTransparency ? 0.24 : 0.15),
                                    in: Capsule()
                                )
                                .overlay {
                                    Capsule()
                                        .strokeBorder(bannerTint.opacity(0.32), lineWidth: 0.75)
                                }
                        }
                        .buttonStyle(.plain)
                        .contentShape(Capsule())
                        .accessibilityIdentifier("activeQueueBanner.viewQueue")
                    }
                }
                .padding(.horizontal, density.cardPadding)
                .padding(.vertical, density == .compact ? 8 : 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: bannerTint)
                .shadow(color: .black.opacity(reduceTransparency ? 0.05 : 0.1), radius: 10, y: 3)
                .padding(.horizontal, showsOuterPadding ? 16 : 0)
                .padding(.bottom, showsOuterPadding ? 4 : 0)
                .transition(
                    reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity)
                )
                .accessibilityElement(children: .contain)
                .accessibilityLabel(accessibilitySummary)
                .accessibilityIdentifier("activeQueueBanner")
            }
        }

        @ViewBuilder private var leadingIndicator: some View {
            if model.isPreparingToQueue {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
            } else if let progress = model.activeRunningProgress {
                ProgressView(value: progress)
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                    .tint(.accentColor)
                    .accessibilityHidden(true)
            } else if model.queuePause.isPaused && !model.waitsForStart {
                Image(systemName: "pause.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
            } else if model.waitsForStart {
                Image(systemName: "clock.fill")
                    .font(.callout)
                    .foregroundStyle(.blue)
                    .accessibilityHidden(true)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
            }
        }
    }

    /// Compact live queue status pill for individual library list rows and detail docks.
    struct IOSItemJobStatusBadge: View {
        let status: LibraryItemJobStatus
        var compact = true

        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        private var tint: Color {
            switch status {
            case .queued: .blue
            case .running: .accentColor
            case .completed: .green
            case .keptAsIs: .secondary
            case .failed: .orange
            }
        }

        private var labelText: String {
            switch status {
            case .queued:
                return compact ? "Queued" : "Waiting in Queue"
            case .running(let progress, let phase):
                let pct = Int((max(0, min(1, progress)) * 100).rounded())
                if compact {
                    return "\(pct)%"
                }
                return "\(phase ?? "Converting") · \(pct)%"
            case .completed(let savedBytes):
                if !compact && savedBytes > 0 {
                    return "Saved \(ByteFormat.string(savedBytes))"
                }
                return "Done"
            case .keptAsIs:
                return compact ? "Kept" : "Kept as is"
            case .failed:
                return "Failed"
            }
        }

        var body: some View {
            HStack(spacing: 4) {
                indicator
                Text(labelText)
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                tint.opacity(reduceTransparency ? 0.24 : 0.14),
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .strokeBorder(tint.opacity(0.28), lineWidth: 0.5)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(labelText)
        }

        @ViewBuilder private var indicator: some View {
            switch status {
            case .queued:
                Image(systemName: "clock.fill")
                    .font(.caption2)
                    .accessibilityHidden(true)
            case .running(let progress, _):
                ProgressView(value: max(0, min(1, progress)))
                    .progressViewStyle(.circular)
                    .controlSize(.mini)
                    .accessibilityHidden(true)
            case .completed:
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption2)
                    .accessibilityHidden(true)
            case .keptAsIs:
                Image(systemName: "equal.circle.fill")
                    .font(.caption2)
                    .accessibilityHidden(true)
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .accessibilityHidden(true)
            }
        }
    }
#endif
