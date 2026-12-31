#if os(macOS)
    import AppCore
    import AppServices
    import AppUI
    import Convert
    import LocalLibrary
    import SwiftUI

    extension View {
        /// What every Activity list does with its selection, from `JobListActions`: a context menu on the selected
        /// rows, double-click and Return for the primary action, and Delete.
        func jobListActions(
            model: ConvertModel, kind: JobListKind, selection: Set<UUID>,
            onDelete: ((Set<UUID>) -> Void)? = nil
        ) -> some View {
            contextMenu(forSelectionType: UUID.self) { ids in
                ForEach(model.contextMenu(for: ids, in: kind), id: \.action) { command in
                    Button(command.title) { model.perform(command.action, on: ids, in: kind) }
                }
            } primaryAction: { ids in
                model.performPrimaryAction(on: ids, in: kind)
            }
            .onDeleteCommand {
                if let onDelete { onDelete(selection) } else { model.performDelete(on: selection, in: kind) }
            }
        }
    }

    /// Videos waiting or converting, in order: a header with the time left and the speed, then a row per video.
    struct QueueView: View {
        let model: ConvertModel
        @Environment(\.studioDensity) private var density
        @Environment(\.studioToast) private var studioToast
        @State private var pendingRunningRemoval: Set<UUID>?
        @State private var selection = Set<UUID>()
        @State private var timeline = ProgressTimeline()
        @State private var lastCompletedCount: Int?

        private var isConfirmingRunningRemoval: Binding<Bool> {
            Binding {
                pendingRunningRemoval != nil
            } set: { shown in
                if !shown { pendingRunningRemoval = nil }
            }
        }

        private func deleteSelection(_ ids: Set<UUID>) {
            let includesRunning = model.jobs(withIDs: ids).contains {
                if case .running = $0.state { true } else { false }
            }
            if includesRunning {
                pendingRunningRemoval = ids
            } else {
                model.performDelete(on: ids, in: .queue)
                if !ids.isEmpty {
                    StudioHaptics.selection()
                    studioToast?.show(
                        ids.count == 1 ? "Removed 1 item from queue" : "Removed \(ids.count) items from queue",
                        systemImage: "minus.circle",
                        tint: .secondary
                    )
                }
            }
        }

        var body: some View {
            let jobs = model.queuedJobs
            Group {
                if jobs.isEmpty {
                    VideoPage.queue.emptyState
                        .action("Go to Local Files") { model.selection = .localFiles }
                } else {
                    VStack(spacing: 0) {
                        LowBatteryBanner(pause: model.queuePause)
                        QueueHeader(
                            jobs: jobs,
                            timeline: timeline,
                            pauseText: model.queuePause.statusText,
                            speed: Bindable(model.services).speed
                        )
                        .padding(.horizontal, density.cardPadding)
                        .padding(.top, density.rowVerticalPadding + 2)
                        .padding(.bottom, density.rowVerticalPadding)

                        List(selection: $selection) {
                            ForEach(jobs) { job in
                                let item = model.libraryItem(for: job)
                                let isSelected = selection.contains(job.id)
                                QueueRow(
                                    job: job,
                                    pauseText: model.queuePause.statusText,
                                    thumbnails: model.thumbnailSource.cache,
                                    thumbnailSource: model.thumbnailSource,
                                    sizes: item.flatMap { QueueSizes.sizes(for: job, in: [$0]) },
                                    remaining: timeline.remaining(for: job.id)
                                ) {
                                    StudioHaptics.selection()
                                    model.cancel(job)
                                    studioToast?.show(
                                        "Cancelled \(job.displayName)",
                                        systemImage: "xmark.circle",
                                        tint: .secondary
                                    )
                                }
                                .overlay {
                                    if isSelected {
                                        RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)
                                            .strokeBorder(Color.accentColor, lineWidth: 1.5)
                                            .allowsHitTesting(false)
                                    }
                                }
                                .listRowSeparator(.hidden)
                                .listRowBackground(Color.clear)
                                .listRowInsets(
                                    EdgeInsets(
                                        top: density.rowVerticalPadding / 2,
                                        leading: density.cardPadding,
                                        bottom: density.rowVerticalPadding / 2,
                                        trailing: density.cardPadding
                                    )
                                )
                            }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                        .jobListActions(model: model, kind: .queue, selection: selection, onDelete: deleteSelection)
                    }
                }
            }
            .onAppear {
                timeline.observe(jobs)
                lastCompletedCount = model.activity.completed
            }
            .onChange(of: jobs) { _, updated in
                timeline.observe(updated)
            }
            .onChange(of: model.activity.completed) { _, newCount in
                if let previous = lastCompletedCount, newCount > previous {
                    let delta = newCount - previous
                    StudioHaptics.success()
                    studioToast?.show(
                        delta == 1 ? "Finished 1 conversion" : "Finished \(delta) conversions",
                        systemImage: "checkmark.circle.fill",
                        tint: .green
                    )
                }
                lastCompletedCount = newCount
            }
            // Kept while empty too: videos added later wait until Resume.
            .navigationSubtitle(
                JobListActions.subtitle(
                    kind: .queue, count: jobs.count, savedBytes: 0, pauseText: model.queuePause.statusText
                )
            )
            .confirmationDialog("Cancel Running Conversion?", isPresented: isConfirmingRunningRemoval) {
                Button("Cancel Conversion", role: .destructive) {
                    if let ids = pendingRunningRemoval {
                        StudioHaptics.selection()
                        model.performDelete(on: ids, in: .queue)
                        studioToast?.show(
                            ids.count == 1 ? "Cancelled conversion" : "Cancelled \(ids.count) conversions",
                            systemImage: "xmark.circle",
                            tint: .secondary
                        )
                    }
                    pendingRunningRemoval = nil
                }
                Button("Keep Converting", role: .cancel) { pendingRunningRemoval = nil }
            } message: {
                Text("Stopping a running conversion removes it from the queue. Originals aren't touched.")
            }
        }
    }

    /// The queue's summary: a ring for the whole queue, the time left, and the speed setting.
    struct QueueHeader: View {
        let jobs: [Job]
        let timeline: ProgressTimeline
        let pauseText: String?
        @Binding var speed: SpeedSetting

        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        private var running: [Job] {
            jobs.filter {
                if case .running = $0.state { true } else { false }
            }
        }

        private var waitingCount: Int {
            max(0, jobs.count - running.count)
        }

        /// How much of the queue's work is done: the running jobs' progress over every job in it.
        private var overall: Double {
            let total = Double(jobs.count)
            guard total > 0 else { return 0 }
            let done = running.reduce(0.0) { sum, job in
                if case .running(let progress) = job.state { sum + progress } else { sum }
            }
            return done / total
        }

        private var timeLeft: String {
            if let pauseText { return pauseText }
            guard
                let seconds = timeline.totalRemaining(running: running, waitingCount: waitingCount)
            else { return running.isEmpty ? "Waiting to start" : "Estimating time left…" }
            return "\(TimeLeftText.string(seconds)) left"
        }

        private var statusPillText: String {
            if let pauseText { return pauseText }
            if running.isEmpty { return "\(waitingCount) waiting" }
            if waitingCount == 0 { return "\(running.count) active" }
            return "\(running.count) active · \(waitingCount) waiting"
        }

        var body: some View {
            HStack(spacing: density == .compact ? 12 : 16) {
                ProgressRing(value: overall, lineWidth: 6) {
                    Text(overall, format: .percent.precision(.fractionLength(0)))
                        .font(.system(.callout, design: .rounded, weight: .semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
                .frame(width: density == .compact ? 48 : 54, height: density == .compact ? 48 : 54)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text(timeLeft)
                        .font(density == .compact ? .headline : .title3.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .contentTransition(.numericText())
                        .animation(Motion.animation(reduceMotion: reduceMotion), value: timeLeft)

                    HStack(spacing: 8) {
                        Text("\(ActivityText.videos(jobs.count)) in the queue")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()

                        Text(statusPillText)
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(pauseText != nil ? Color.orange : Color.accentColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(
                                (pauseText != nil ? Color.orange : Color.accentColor)
                                    .opacity(reduceTransparency ? 0.2 : 0.13),
                                in: Capsule()
                            )
                    }
                }

                Spacer(minLength: 12)

                HStack(spacing: 6) {
                    Image(systemName: "gauge.with.dots.needle.67percent")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Picker("Speed", selection: $speed) {
                        ForEach(SpeedSetting.allCases) { setting in
                            Text(setting.title).tag(setting)
                        }
                    }
                    .pickerStyle(.menu)
                    .fixedSize()
                    .onChange(of: speed) { _, _ in
                        StudioHaptics.selection()
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .studioGlassSurface(cornerRadius: 999)
                .help("How hard conversion works; Settings explains each option")
            }
            .padding(.horizontal, density.cardPadding)
            .padding(.vertical, density.rowVerticalPadding + 4)
            .studioGlassSurface(
                cornerRadius: density.cardCornerRadius,
                tint: pauseText != nil ? .orange : .accentColor
            )
            .accessibilityElement(children: .contain)
        }
    }

    struct QueueRow: View {
        let job: Job
        /// "Paused", or why the queue stopped itself; nil while it runs.
        let pauseText: String?
        let thumbnails: ThumbnailCache
        var thumbnailSource: ThumbnailSource? = nil
        var sizes: QueueSizes?
        /// Seconds this video has left, once there is enough to estimate.
        var remaining: TimeInterval?
        /// Stops the one converting. A waiting video is removed with Delete or the context menu.
        let cancel: () -> Void

        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        init(
            job: Job, pauseText: String?, thumbnails: ThumbnailCache, thumbnailSource: ThumbnailSource? = nil,
            sizes: QueueSizes? = nil, remaining: TimeInterval? = nil, cancel: @escaping () -> Void
        ) {
            self.job = job
            self.pauseText = pauseText
            self.thumbnails = thumbnails
            self.thumbnailSource = thumbnailSource
            self.sizes = sizes
            self.remaining = remaining
            self.cancel = cancel
        }

        private var progress: Double? {
            if case .running(let progress) = job.state { return progress }
            return nil
        }

        private var stateText: String {
            // A phase of its own (a download from iCloud) names itself and counts its own progress.
            if progress != nil {
                guard let remaining else { return job.phase ?? "Converting" }
                return "\(job.phase ?? "Converting") · \(TimeLeftText.string(remaining).lowercased()) left"
            }
            return pauseText ?? "Waiting"
        }

        private var isRunning: Bool { progress != nil }

        var body: some View {
            HStack(spacing: 12) {
                JobThumbnail(
                    url: job.source,
                    thumbnails: thumbnails,
                    thumbnailSource: thumbnailSource,
                    size: CGSize(width: 64, height: 44)
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text(job.displayName)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    HStack(spacing: 6) {
                        if let preset = job.presetLabel {
                            Text(preset)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(
                                    Color.primary.opacity(reduceTransparency ? 0.12 : 0.07),
                                    in: Capsule()
                                )
                        }

                        Text(stateText)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(isRunning ? Color.accentColor : Color.secondary)
                            .lineLimit(1)
                    }

                    if let sizes {
                        Text(sizes.text)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                if let lost = job.predictedLost {
                    PredictedLossBadge(lost: lost)
                }

                if let progress {
                    ProgressRing(value: progress, lineWidth: 4) {
                        Text(Int((progress * 100).rounded()), format: .number)
                            .font(.system(.caption2, design: .rounded, weight: .semibold))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                    .frame(width: 38, height: 38)
                    .accessibilityHidden(true)

                    // Only the running video has a button, like Safari's stop button on a download.
                    Button("Cancel Conversion", systemImage: "xmark.circle.fill", action: cancel)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("Cancel this conversion without touching the original")
                        .accessibilityLabel("Cancel conversion: \(job.displayName)")
                } else {
                    Image(systemName: pauseText != nil ? "pause.circle" : "clock")
                        .foregroundStyle(pauseText != nil ? Color.orange : Color.secondary.opacity(0.6))
                        .frame(width: 38, height: 38)
                        .help(pauseText ?? "Waiting in queue")
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, density.cardPadding)
            .padding(.vertical, density.rowVerticalPadding + 2)
            .studioGlassSurface(
                cornerRadius: density.cardCornerRadius,
                tint: isRunning ? .accentColor : nil
            )
            .accessibilityElement(children: .contain)
            .accessibilityLabel(accessibilityText)
        }

        private var accessibilityText: String {
            var parts = [job.displayName]
            if let preset = job.presetLabel { parts.append(preset) }
            parts.append(stateText)
            if let progress { parts.append("\(Int((progress * 100).rounded())) percent") }
            if let sizes { parts.append(sizes.text) }
            return parts.joined(separator: ", ")
        }
    }
#endif
