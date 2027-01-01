#if os(macOS)
    import AppCore
    import AppUI
    import Convert
    import SwiftUI

    /// Sleek Liquid Glass live activity bar rendered while items are preparing or active in the Queue.
    struct MacActiveQueueBanner: View {
        let model: ConvertModel

        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        private var isVisible: Bool {
            model.isPreparingToQueue || !model.queuedJobs.isEmpty
        }

        private var bannerTint: Color {
            if model.isPreparingToQueue { return .indigo }
            if model.activeRunningProgress != nil { return .blue }
            if model.isQueuePaused || model.queuePause.isPaused { return .orange }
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

        private var bannerTransition: AnyTransition {
            reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity)
        }

        var body: some View {
            if isVisible {
                HStack(spacing: density == .compact ? 10 : 12) {
                    statusIndicator

                    VStack(alignment: .leading, spacing: 3) {
                        Text(headlineText)
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if let progress = model.activeRunningProgress {
                            ProgressView(value: progress)
                                .progressViewStyle(.linear)
                                .tint(bannerTint)
                                .frame(maxWidth: 220)
                                .accessibilityHidden(true)
                        }
                    }

                    Spacer(minLength: 8)

                    if !model.queuedJobs.isEmpty {
                        if model.waitsForStart {
                            Button("Start", systemImage: "play.fill") {
                                StudioHaptics.lightImpact()
                                model.startQueue()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("Start converting the waiting items in the queue")
                        } else {
                            PauseResumeButton(model: model)
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }

                    Button {
                        StudioHaptics.selection()
                        model.showQueue()
                    } label: {
                        Label("View Queue", systemImage: "list.bullet.rectangle.portrait")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(bannerTint)
                    .controlSize(.small)
                    .help("Open the Queue to watch live progress or manage jobs")
                    .accessibilityHint("Navigates to the Queue screen")
                }
                .padding(.horizontal, density.cardPadding)
                .padding(.vertical, density.rowVerticalPadding + 2)
                .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: bannerTint)
                .shadow(
                    color: .black.opacity(reduceTransparency ? 0.08 : 0.12),
                    radius: 10,
                    y: 3
                )
                .padding(.horizontal, density.cardPadding)
                .padding(.bottom, density.rowVerticalPadding)
                .transition(bannerTransition)
                .animation(
                    Motion.animation(.snappy(duration: 0.24), reduceMotion: reduceMotion),
                    value: isVisible
                )
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Queue Activity: \(headlineText)")
            }
        }

        @ViewBuilder
        private var statusIndicator: some View {
            if model.isPreparingToQueue {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
            } else if let progress = model.activeRunningProgress {
                ProgressView(value: progress)
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                    .tint(bannerTint)
                    .accessibilityHidden(true)
            } else if model.isQueuePaused || model.queuePause.isPaused {
                Image(systemName: "pause.circle.fill")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "clock.fill")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.blue)
                    .accessibilityHidden(true)
            }
        }
    }
#endif
