#if os(iOS)
    import AppCore
    import AppServices
    import AppUI
    import Assistant
    import Convert
    import LocalLibrary
    import MediaEngine
    import PhotosLibrary
    import SwiftUI

    /// iOS Queue screen: shows waiting and converting jobs, pause/heat status, low-battery warning, swipe actions for
    /// quick share/open/edit/cancel, and Start / Cancel All controls.
    struct IOSQueueView: View {
        let model: ConvertModel
        @Environment(\.studioDensity) private var density
        @Environment(\.studioToast) private var toast
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
        @State private var isConfirmingCancelAll = false
        @State private var editingJob: Job?

        var body: some View {
            let jobs = model.queuedJobs
            let waitsForStart = model.waitsForStart
            // Before Start the waiting videos say so; "Paused" is for a run the user paused.
            let waitingText = waitsForStart ? "Ready to Start" : model.queuePause.statusText
            Group {
                if jobs.isEmpty {
                    queueEmptyState
                } else {
                    List {
                        Section {
                            queueStatusHeaderCard(jobs: jobs, waitsForStart: waitsForStart)
                        }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)

                        if model.services.wasPausedForBackgroundExpiration {
                            Section {
                                Label(
                                    "iOS stopped the background run. Interrupted items return to the queue; "
                                        + "use the button below to try again.",
                                    systemImage: "info.circle")
                            }
                        }
                        ForEach(jobs) { job in
                            row(for: job, waitingText: waitingText)
                                .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                    leadingSwipeActions(for: job)
                                }
                                .swipeActions(edge: .trailing) {
                                    Button(
                                        job.state == .queued ? "Remove" : "Cancel",
                                        systemImage: job.state == .queued ? "trash" : "xmark.circle",
                                        role: .destructive
                                    ) {
                                        let wasQueued = job.state == .queued
                                        StudioHaptics.selection()
                                        model.cancel(job)
                                        toast?.show(
                                            wasQueued ? "Removed from Queue" : "Cancelled Conversion",
                                            systemImage: "minus.circle.fill",
                                            tint: .orange
                                        )
                                    }
                                }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                LowBatteryBanner(pause: model.queuePause)
            }
            .safeAreaInset(edge: .bottom) {
                if !jobs.isEmpty && model.isQueuePaused {
                    startButton(waitsForStart: waitsForStart)
                }
            }
            .sheet(item: $editingJob) { job in
                IOSQueueJobEditor(model: model, job: job)
            }
            .navigationTitle("Queue")
            .navigationSubtitle(
                JobListActions.subtitle(
                    kind: .queue, count: jobs.count, savedBytes: 0, pauseText: waitingText)
            )
            .toolbar {
                // While paused with videos waiting, the bottom button starts or resumes; the toolbar pauses a run.
                if !(model.isQueuePaused && !jobs.isEmpty) {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            let wasPaused = model.isQueuePaused
                            StudioHaptics.lightImpact()
                            model.toggleQueuePaused()
                            toast?.show(
                                wasPaused ? "Queue Resumed" : "Queue Paused",
                                systemImage: wasPaused ? "play.circle.fill" : "pause.circle.fill",
                                tint: .orange
                            )
                        } label: {
                            Label(
                                model.isQueuePaused ? "Resume" : "Pause",
                                systemImage: model.isQueuePaused ? "play.fill" : "pause.fill")
                        }
                        .contentTransition(.symbolEffect(.replace))
                        .accessibilityIdentifier("pauseResume")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Cancel All…", systemImage: "xmark.circle") {
                        StudioHaptics.selection()
                        isConfirmingCancelAll = true
                    }
                    .disabled(jobs.isEmpty)
                }
            }
            .sensoryFeedback(.impact, trigger: model.isQueuePaused)
            .confirmationDialog("Cancel All Conversions?", isPresented: $isConfirmingCancelAll) {
                Button("Cancel All Conversions", role: .destructive) {
                    StudioHaptics.selection()
                    model.cancelAll()
                    toast?.show("Queue Cleared", systemImage: "xmark.circle.fill", tint: .orange)
                }
                Button("Keep Converting", role: .cancel) {}
            } message: {
                Text("Waiting videos leave the queue and the current conversion stops. Originals aren't touched.")
            }
        }

        private var queueEmptyState: some View {
            ScrollView {
                VStack(spacing: density.sectionSpacing) {
                    VStack(spacing: density == .compact ? 10 : 14) {
                        Image(systemName: "list.bullet.rectangle")
                            .font(.system(size: density == .compact ? 26 : 32, weight: .semibold))
                            .foregroundStyle(.orange)
                            .accessibilityHidden(true)
                        Text("Queue Is Empty")
                            .font(density == .compact ? .headline : .title3.weight(.semibold))
                        Text("Videos and photos you add wait here until they convert.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        HStack(spacing: 10) {
                            NavigationLink("Browse Photos", value: model.route(to: .photos))
                                .buttonStyle(.borderedProminent)
                            NavigationLink("Browse Files", value: model.route(to: .files))
                                .buttonStyle(.bordered)
                        }
                        .padding(.top, 4)
                    }
                    .padding(density.cardPadding + 8)
                    .frame(maxWidth: .infinity)
                    .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .orange)
                }
                .padding(density.cardPadding)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
        }
    }

    extension IOSQueueView {
        fileprivate func queueStatusHeaderCard(jobs: [Job], waitsForStart: Bool) -> some View {
            let runningProgress = model.activeRunningProgress
            let completedCount = model.activity.completed
            let totalCount = jobs.count + completedCount
            let overallProgress: Double =
                totalCount > 0
                ? min(1, max(0, (Double(completedCount) + (runningProgress ?? 0)) / Double(totalCount)))
                : 0
            let isPaused = model.queuePause.isPaused && !waitsForStart
            let cardTint: Color =
                if isPaused {
                    .orange
                } else if runningProgress != nil {
                    .accentColor
                } else {
                    .blue
                }
            let summaryText =
                model.activeQueueSummaryText
                ?? (jobs.count == 1 ? "1 item in Queue" : "\(jobs.count) items in Queue")
            let estimatedSaving = model.queuedSavingEstimate

            return VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
                HStack(spacing: 8) {
                    if let runningProgress {
                        ProgressView(value: runningProgress)
                            .progressViewStyle(.circular)
                            .controlSize(.small)
                            .tint(.accentColor)
                            .accessibilityHidden(true)
                    } else if isPaused {
                        Image(systemName: "pause.circle.fill")
                            .font(.callout)
                            .foregroundStyle(.orange)
                            .accessibilityHidden(true)
                    } else if waitsForStart {
                        Image(systemName: "clock.fill")
                            .font(.callout)
                            .foregroundStyle(.blue)
                            .accessibilityHidden(true)
                    } else {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityHidden(true)
                    }

                    Text(summaryText)
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 6)

                    if completedCount > 0 {
                        Text("\(completedCount) completed")
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.green)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                Color.green.opacity(reduceTransparency ? 0.24 : 0.14),
                                in: Capsule()
                            )
                    }
                }

                if runningProgress != nil || completedCount > 0 {
                    ProgressView(value: overallProgress)
                        .progressViewStyle(.linear)
                        .tint(isPaused ? .orange : .accentColor)
                        .accessibilityLabel("Overall queue progress")
                }

                if estimatedSaving > 0 || model.activity.savedBytes > 0 {
                    HStack(spacing: 6) {
                        if estimatedSaving > 0 {
                            Text("Est. ~\(ByteFormat.string(estimatedSaving)) to save")
                        }
                        if estimatedSaving > 0 && model.activity.savedBytes > 0 {
                            Text("·")
                        }
                        if model.activity.savedBytes > 0 {
                            Text("Saved \(ByteFormat.string(model.activity.savedBytes))")
                                .foregroundStyle(.green)
                        }
                    }
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
            }
            .padding(density.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: cardTint)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("queue.summaryCard")
        }

        @ViewBuilder
        fileprivate func leadingSwipeActions(for job: Job) -> some View {
            if job.source.isFileURL {
                ShareLink(item: job.source) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .tint(.blue)
                Button("Open", systemImage: "arrow.up.forward.square") {
                    StudioHaptics.selection()
                    model.host.open([job.source])
                }
                .tint(.indigo)
            }
            if job.state == .queued {
                Button("Edit", systemImage: "slider.horizontal.3") {
                    StudioHaptics.selection()
                    editingJob = job
                }
                .tint(.orange)
            }
        }

        @ViewBuilder
        fileprivate func row(for job: Job, waitingText: String?) -> some View {
            if job.state == .queued {
                HStack(spacing: 10) {
                    Button {
                        StudioHaptics.selection()
                        editingJob = job
                    } label: {
                        IOSQueueRowSummary(job: job, pauseText: waitingText, thumbnails: model.thumbnailSource)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Edits selected video and conversion settings")
                    if let lost = job.predictedLost { PredictedLossBadge(lost: lost) }
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            } else {
                IOSQueueRow(job: job, pauseText: waitingText, thumbnails: model.thumbnailSource) {
                    StudioHaptics.selection()
                    model.cancel(job)
                    toast?.show("Cancelled Conversion", systemImage: "minus.circle.fill", tint: .orange)
                }
            }
        }

        /// Start (or Resume, after a pause) with what the waiting videos would save together.
        fileprivate func startButton(waitsForStart: Bool) -> some View {
            let saving = model.queuedSavingEstimate
            return Button {
                StudioHaptics.lightImpact()
                model.startQueue()
                toast?.show(
                    waitsForStart ? "Conversion Started" : "Queue Resumed",
                    systemImage: "play.circle.fill",
                    tint: .green
                )
            } label: {
                Text(
                    waitsForStart
                        ? QueueButtonTitle.startTitle(saved: saving > 0 ? ByteFormat.string(saving) : nil)
                        : "Resume"
                )
                .monospacedDigit()
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .padding(.horizontal)
            .padding(.bottom, 4)
            .accessibilityIdentifier("startQueue")
        }
    }

    private struct IOSQueueRowSummary: View {
        let job: Job
        let pauseText: String?
        let thumbnails: ThumbnailSource
        @Environment(\.studioDensity) private var density

        var progress: Double? {
            if case .running(let progress) = job.state { return progress }
            return nil
        }

        var stateText: String {
            if let progress { return "\(job.phase ?? "Converting") · \(Int((progress * 100).rounded()))%" }
            return pauseText ?? "Waiting"
        }

        var subtitle: String {
            [job.presetLabel, stateText].compactMap { $0 }.joined(separator: " · ")
        }

        var body: some View {
            HStack(spacing: 12) {
                JobThumbnail(
                    url: job.source, thumbnails: thumbnails.cache, thumbnailSource: thumbnails)
                VStack(alignment: .leading, spacing: 4) {
                    Text(job.displayName)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(subtitle)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    if let progress {
                        ProgressView(value: progress)
                            .progressViewStyle(.linear)
                            .accessibilityLabel("Progress")
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
            .padding(.vertical, density == .compact ? 1 : 3)
        }
    }

    private struct IOSQueueRow: View {
        let job: Job
        let pauseText: String?
        let thumbnails: ThumbnailSource
        let cancel: () -> Void

        private var isRunning: Bool {
            if case .running = job.state { return true }
            return false
        }

        var body: some View {
            let summary = IOSQueueRowSummary(job: job, pauseText: pauseText, thumbnails: thumbnails)
            HStack(spacing: 12) {
                summary
                if let lost = job.predictedLost { PredictedLossBadge(lost: lost) }
                if isRunning {
                    Button("Cancel Conversion", systemImage: "xmark.circle.fill", action: cancel)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Cancel conversion: \(job.displayName)")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(job.displayName), \(summary.stateText)")
        }
    }

    /// Everything that has finished, in one list: failed items first, then completed conversions with interactive
    /// before/after comparison and quick share swipe actions, then items kept as they were.
    struct IOSCompletedView: View {
        let model: ConvertModel
        @Environment(\.studioDensity) private var density
        @Environment(\.studioToast) private var toast
        @State private var compareTarget: IOSCompareTarget?

        var body: some View {
            let done = model.completedJobs
            let failed = model.failedJobs
            let kept = model.keptAsIsJobs
            Group {
                if done.isEmpty && failed.isEmpty && kept.isEmpty {
                    ScrollView {
                        VStack(spacing: density == .compact ? 10 : 14) {
                            Image(systemName: "checkmark.circle")
                                .font(.system(size: density == .compact ? 26 : 32, weight: .semibold))
                                .foregroundStyle(.green)
                                .accessibilityHidden(true)
                            Text("Nothing Finished Yet")
                                .font(density == .compact ? .headline : .title3.weight(.semibold))
                            Text(
                                "Converted videos and photos, plus items kept as they were, show up here with "
                                    + "what they saved."
                            )
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        }
                        .padding(density.cardPadding + 8)
                        .frame(maxWidth: .infinity)
                        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .green)
                        .padding(density.cardPadding)
                        .frame(maxWidth: 640)
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    List {
                        if !failed.isEmpty {
                            Section {
                                ForEach(failed, id: \.job.id) { row in
                                    IOSReasonRow(
                                        job: row.job, reason: row.reason, thumbnails: model.thumbnailSource,
                                        assistant: model.assistant
                                    ) {
                                        Button("Retry") {
                                            StudioHaptics.lightImpact()
                                            model.retry(row.job)
                                            toast?.show(
                                                "Retrying Conversion", systemImage: "arrow.clockwise", tint: .blue)
                                        }
                                        .buttonStyle(.bordered)
                                        .accessibilityLabel("Retry \(row.job.displayName)")
                                    }
                                    .swipeActions(edge: .leading) {
                                        Button("Retry", systemImage: "arrow.clockwise") {
                                            StudioHaptics.lightImpact()
                                            model.retry(row.job)
                                            toast?.show(
                                                "Retrying Conversion", systemImage: "arrow.clockwise", tint: .blue)
                                        }
                                        .tint(.blue)
                                    }
                                    .swipeActions(edge: .trailing) {
                                        Button("Remove", systemImage: "minus.circle", role: .destructive) {
                                            StudioHaptics.selection()
                                            model.remove(row.job)
                                        }
                                    }
                                }
                            } header: {
                                Label("Failed", systemImage: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.red)
                            }
                        }
                        if !done.isEmpty {
                            Section {
                                ForEach(done, id: \.job.id) { row in
                                    let target = IOSCompareTarget(job: row.job, outcome: row.outcome)
                                    IOSCompletedRow(
                                        job: row.job, outcome: row.outcome, thumbnails: model.thumbnailSource,
                                        assistant: model.assistant,
                                        reveal: {
                                            StudioHaptics.selection()
                                            model.host.reveal([row.outcome.output])
                                            toast?.show("Opened in Files", systemImage: "folder.fill", tint: .blue)
                                        },
                                        compare: row.outcome.output.isFileURL
                                            ? {
                                                StudioHaptics.selection()
                                                compareTarget = target
                                            } : nil
                                    )
                                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                        if row.outcome.output.isFileURL {
                                            Button("Compare", systemImage: "rectangle.split.2x1") {
                                                StudioHaptics.selection()
                                                compareTarget = target
                                            }
                                            .tint(.purple)
                                            ShareLink(item: row.outcome.output) {
                                                Label("Share", systemImage: "square.and.arrow.up")
                                            }
                                            .tint(.blue)
                                            Button("Files", systemImage: "folder") {
                                                StudioHaptics.selection()
                                                model.host.reveal([row.outcome.output])
                                                toast?.show(
                                                    "Opened in Files", systemImage: "folder.fill", tint: .blue)
                                            }
                                            .tint(.indigo)
                                        }
                                    }
                                    .swipeActions(edge: .trailing) {
                                        Button("Remove", systemImage: "minus.circle", role: .destructive) {
                                            StudioHaptics.selection()
                                            model.remove(row.job)
                                        }
                                    }
                                }
                            } header: {
                                Label("Completed", systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            } footer: {
                                Text(
                                    JobListActions.subtitle(
                                        kind: .completed, count: done.count, savedBytes: model.activity.savedBytes,
                                        pauseText: nil))
                            }
                        }
                        if !kept.isEmpty {
                            Section {
                                ForEach(kept, id: \.job.id) { row in
                                    IOSReasonRow(
                                        job: row.job, reason: row.reason, thumbnails: model.thumbnailSource,
                                        assistant: model.assistant
                                    )
                                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                        if row.job.source.isFileURL {
                                            ShareLink(item: row.job.source) {
                                                Label("Share", systemImage: "square.and.arrow.up")
                                            }
                                            .tint(.blue)
                                        }
                                    }
                                    .swipeActions(edge: .trailing) {
                                        Button("Remove", systemImage: "minus.circle", role: .destructive) {
                                            StudioHaptics.selection()
                                            model.remove(row.job)
                                        }
                                    }
                                }
                            } header: {
                                Label("Kept as Is", systemImage: "equal.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle(IOSPage.completed.title)
            .toolbar {
                if !failed.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Retry All", systemImage: "arrow.clockwise") {
                            StudioHaptics.lightImpact()
                            model.retryAllFailed()
                            toast?.show("Retrying All Failed Items", systemImage: "arrow.clockwise", tint: .blue)
                        }
                    }
                }
            }
            .sheet(item: $compareTarget) { target in
                IOSCompareResultSheet(target: target) {
                    model.host.reveal([target.outcome.output])
                }
            }
            .sensoryFeedback(.success, trigger: done.count)
            .sensoryFeedback(.error, trigger: failed.count)
        }
    }

    private struct IOSCompletedRow: View {
        let job: Job
        let outcome: JobOutcome
        let thumbnails: ThumbnailSource
        let assistant: AssistantServices
        let reveal: () -> Void
        var compare: (() -> Void)? = nil
        @Environment(\.studioDensity) private var density

        var body: some View {
            HStack(spacing: 12) {
                JobThumbnail(url: outcome.output, thumbnails: thumbnails.cache, thumbnailSource: thumbnails)
                VStack(alignment: .leading, spacing: 4) {
                    Text(outcome.output.isFileURL ? outcome.output.lastPathComponent : job.displayName)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(
                        [
                            ActivityText.sizeChange(outcome),
                            ActivityText.saved(outcome),
                            outcome.replacedOriginal ? "Original in Recently Deleted" : nil,
                        ]
                        .compactMap { $0 }
                        .joined(separator: " · ")
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    ForEach(outcome.notes, id: \.self) { note in
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 4)
                if let compare {
                    Button {
                        compare()
                    } label: {
                        Image(systemName: "rectangle.split.2x1")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.purple)
                            .padding(6)
                            .studioGlassSurface(cornerRadius: 10, tint: .purple, interactive: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Compare before and after for \(job.displayName)")
                }
                if !outcome.isVerified { WhyButton(assistant: assistant, job: job, outcome: outcome) }
                ReportBadge(outcome: outcome) {
                    if !outcome.isVerified { WhyInline(assistant: assistant, job: job, outcome: outcome) }
                }
            }
            .padding(.vertical, density == .compact ? 1 : 3)
            .contextMenu {
                if let compare {
                    Button("Compare Before & After…", systemImage: "rectangle.split.2x1", action: compare)
                }
                if outcome.output.isFileURL {
                    Button("Show in Files", systemImage: "folder", action: reveal)
                    ShareLink(items: [outcome.output]) {
                        Label("Share…", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
    }

    private struct IOSReasonRow<Actions: View>: View {
        let job: Job
        let reason: String
        let thumbnails: ThumbnailSource
        let assistant: AssistantServices
        @ViewBuilder var actions: Actions
        @Environment(\.studioDensity) private var density

        var body: some View {
            HStack(spacing: 12) {
                JobThumbnail(url: job.source, thumbnails: thumbnails.cache, thumbnailSource: thumbnails)
                VStack(alignment: .leading, spacing: 4) {
                    Text(job.displayName)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                WhyButton(assistant: assistant, job: job, outcome: nil)
                actions
            }
            .padding(.vertical, density == .compact ? 1 : 3)
        }
    }

    extension IOSReasonRow where Actions == EmptyView {
        init(job: Job, reason: String, thumbnails: ThumbnailSource, assistant: AssistantServices) {
            self.init(job: job, reason: reason, thumbnails: thumbnails, assistant: assistant) { EmptyView() }
        }
    }
#endif
