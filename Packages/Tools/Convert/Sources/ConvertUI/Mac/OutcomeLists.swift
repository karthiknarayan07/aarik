#if os(macOS)
    import AppCore
    import AppServices
    import AppUI
    import Assistant
    import Charts
    import Convert
    import LocalLibrary
    import SwiftUI

    /// Finished conversions as a ledger: a summary with the week's savings, then one section per day with a
    /// savings badge on each row. Select rows for the context menu (Show in Finder, Remove from List);
    /// double-click or Return shows the file in Finder.
    struct CompletedView: View {
        let model: ConvertModel
        @Environment(\.studioDensity) private var density
        @State private var selection = Set<UUID>()
        @State private var compareTarget: CompareTarget?

        var body: some View {
            let rows = model.completedJobs
            let days = ResultsLedger.days(rows, date: \.job.createdAt, saved: \.outcome.savedBytes)
            Group {
                if rows.isEmpty {
                    VideoPage.completed.emptyState
                } else {
                    VStack(spacing: 0) {
                        LedgerSummary(days: days, savedBytes: model.activity.savedBytes, count: rows.count)
                            .padding(.horizontal, density.cardPadding)
                            .padding(.top, density.rowVerticalPadding + 2)
                            .padding(.bottom, density.rowVerticalPadding)

                        List(selection: $selection) {
                            ForEach(days, id: \.day) { day in
                                Section {
                                    ForEach(day.rows, id: \.job.id) { row in
                                        let isSelected = selection.contains(row.job.id)
                                        CompletedRow(
                                            job: row.job,
                                            outcome: row.outcome,
                                            thumbnails: model.thumbnailSource.cache,
                                            thumbnailSource: model.thumbnailSource,
                                            assistant: model.assistant
                                        ) {
                                            compareTarget = CompareTarget(job: row.job, outcome: row.outcome)
                                        }
                                        .overlay {
                                            if isSelected {
                                                RoundedRectangle(
                                                    cornerRadius: density.cardCornerRadius,
                                                    style: .continuous
                                                )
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
                                } header: {
                                    LedgerDayHeader(
                                        title: day.title,
                                        detail: day.savedBytes > 0 ? "Saved \(ByteFormat.string(day.savedBytes))" : nil
                                    )
                                    .padding(.horizontal, density.cardPadding)
                                    .padding(.top, density.rowVerticalPadding)
                                }
                            }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                        .jobListActions(model: model, kind: .completed, selection: selection)
                        // Space compares the selected video, as it previews one in Finder.
                        .onKeyPress(.space) {
                            guard selection.count == 1, let row = rows.first(where: { selection.contains($0.job.id) })
                            else { return .ignored }
                            compareTarget = CompareTarget(job: row.job, outcome: row.outcome)
                            return .handled
                        }
                    }
                }
            }
            .sheet(item: $compareTarget) { CompareSheet(target: $0) }
            .navigationSubtitle(
                JobListActions.subtitle(
                    kind: .completed, count: rows.count, savedBytes: model.activity.savedBytes, pauseText: nil
                )
            )
        }
    }

    /// A day's title with what it saved, as a section header.
    struct LedgerDayHeader: View {
        let title: String
        let detail: String?

        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        var body: some View {
            HStack {
                Text(title)
                    .font(.headline)
                Spacer()
                if let detail {
                    Text(detail)
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(
                            Color.primary.opacity(reduceTransparency ? 0.12 : 0.06),
                            in: Capsule()
                        )
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }
    }

    /// The ledger's headline: the total saved, how many videos, and a bar for each of the last seven days.
    struct LedgerSummary: View {
        let days: [LedgerDay<(job: Job, outcome: JobOutcome)>]
        let savedBytes: Int64
        let count: Int

        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private struct Bar: Identifiable {
            let day: Date
            let bytes: Int64
            var id: Date { day }
        }

        private var bars: [Bar] {
            ResultsLedger.lastDays(days).map { Bar(day: $0.day, bytes: $0.savedBytes) }
        }

        var body: some View {
            HStack(spacing: density == .compact ? 18 : 24) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Saved in total")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(ByteFormat.string(savedBytes))
                        .font(
                            .system(
                                density == .compact ? .title : .largeTitle,
                                design: .rounded,
                                weight: .semibold
                            )
                        )
                        .monospacedDigit()
                        .foregroundStyle(.green)
                        .contentTransition(.numericText())
                        .animation(Motion.animation(reduceMotion: reduceMotion), value: savedBytes)
                    Text("from \(ActivityText.videos(count))")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)

                Spacer(minLength: 12)

                Chart(bars) { bar in
                    BarMark(x: .value("Day", bar.day, unit: .day), y: .value("Saved", bar.bytes))
                        .foregroundStyle(Color.green.gradient)
                        .cornerRadius(3)
                }
                // Labels sit under the plot, so they never cover a bar.
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day)) { _ in
                        AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true, anchor: .top)
                    }
                }
                .chartYAxis(.hidden)
                .chartPlotStyle { $0.padding(.bottom, 4) }
                .frame(width: 260, height: density == .compact ? 64 : 76)
                .accessibilityLabel("Saved in the last seven days")
                .accessibilityValue(
                    bars.map { "\($0.day.formatted(.dateTime.weekday(.wide))) \(ByteFormat.string($0.bytes))" }
                        .joined(separator: ", ")
                )
            }
            .padding(.horizontal, density.cardPadding)
            .padding(.vertical, density.rowVerticalPadding + 4)
            .studioGlassSurface(
                cornerRadius: density.cardCornerRadius,
                tint: savedBytes > 0 ? .green : nil
            )
        }
    }

    struct CompletedRow: View {
        let job: Job
        let outcome: JobOutcome
        let thumbnails: ThumbnailCache
        var thumbnailSource: ThumbnailSource? = nil
        let assistant: AssistantServices
        /// Opens the before/after compare; nil leaves the button out.
        var onCompare: (() -> Void)?
        @State private var isWhyShown = false
        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        init(
            job: Job, outcome: JobOutcome, thumbnails: ThumbnailCache,
            thumbnailSource: ThumbnailSource? = nil, assistant: AssistantServices,
            onCompare: (() -> Void)? = nil
        ) {
            self.job = job
            self.outcome = outcome
            self.thumbnails = thumbnails
            self.thumbnailSource = thumbnailSource
            self.assistant = assistant
            self.onCompare = onCompare
        }

        private var displayTitle: String {
            outcome.output.isFileURL ? outcome.output.lastPathComponent : job.displayName
        }

        var body: some View {
            Group {
                if outcome.output.isFileURL {
                    rowSurface
                        .draggable(outcome.output) {
                            dragPreview(for: outcome.output)
                        }
                } else {
                    rowSurface
                }
            }
        }

        private var rowSurface: some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    JobThumbnail(
                        url: outcome.output,
                        thumbnails: thumbnails,
                        thumbnailSource: thumbnailSource,
                        size: CGSize(width: 64, height: 44)
                    )

                    VStack(alignment: .leading, spacing: 4) {
                        Text(displayTitle)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        HStack(spacing: 6) {
                            Text(ActivityText.sizeChange(outcome))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            if outcome.replacedOriginal {
                                Text("Original in the Trash")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(
                                        Color.primary.opacity(reduceTransparency ? 0.12 : 0.06),
                                        in: Capsule()
                                    )
                            }
                        }

                        ForEach(outcome.notes, id: \.self) { note in
                            Text(note)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .truncationMode(.middle)
                        }
                    }

                    Spacer(minLength: 8)

                    SavingsBadge(before: outcome.bytesBefore, after: outcome.bytesAfter)

                    if let onCompare, outcome.output.isFileURL {
                        Button("Compare", systemImage: "square.split.2x1") {
                            StudioHaptics.selection()
                            onCompare()
                        }
                        .buttonStyle(.borderless)
                        .help("Compare original and converted frames with the split slider (Space)")
                        .accessibilityLabel("Compare \(outcome.output.lastPathComponent) with the original")
                    }

                    InlineWhyToggle(assistant: assistant, isShown: $isWhyShown)
                    ReportBadge(outcome: outcome)
                }

                if isWhyShown {
                    WhyText(assistant: assistant, job: job, outcome: outcome)
                        .padding(.leading, 76)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, density.cardPadding)
            .padding(.vertical, density.rowVerticalPadding + 2)
            .studioGlassSurface(
                cornerRadius: density.cardCornerRadius,
                tint: outcome.isVerified ? nil : .orange
            )
            .animation(Motion.animation(reduceMotion: reduceMotion), value: isWhyShown)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(accessibilitySummary)
        }

        private func dragPreview(for url: URL) -> some View {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.forward.square")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
                Text(url.lastPathComponent)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .studioGlassSurface(cornerRadius: 999, tint: .green)
        }

        private var accessibilitySummary: String {
            var parts = [displayTitle, ActivityText.sizeChange(outcome)]
            if let badge = SavingsBadge.text(before: outcome.bytesBefore, after: outcome.bytesAfter) {
                parts.append(badge)
            }
            if outcome.replacedOriginal {
                parts.append("Original in the Trash")
            }
            return parts.joined(separator: ", ")
        }
    }

    /// "Why?" on a row: opens the explanation under the row instead of in a popover. Not there at all while Apple
    /// Intelligence is unavailable.
    struct InlineWhyToggle: View {
        let assistant: AssistantServices
        @Binding var isShown: Bool

        var body: some View {
            if assistant.isAvailable {
                Button("Why?", systemImage: "sparkles") {
                    StudioHaptics.selection()
                    isShown.toggle()
                }
                .buttonStyle(.borderless)
                .help("Explain this result in plain words, on \(DeviceCopy.thisDevice)")
                .accessibilityLabel("Why? Explain this result")
                .accessibilityValue(isShown ? "Shown" : "Hidden")
            }
        }
    }

    /// Videos left untouched, with the reason, grouped by day.
    struct KeptAsIsView: View {
        let model: ConvertModel
        @Environment(\.studioDensity) private var density
        @State private var selection = Set<UUID>()

        var body: some View {
            let rows = model.keptAsIsJobs
            let days = ResultsLedger.days(rows, date: \.job.createdAt, saved: { _ in 0 })
            Group {
                if rows.isEmpty {
                    VideoPage.keptAsIs.emptyState
                } else {
                    List(selection: $selection) {
                        ForEach(days, id: \.day) { day in
                            Section {
                                ForEach(day.rows, id: \.job.id) { row in
                                    let isSelected = selection.contains(row.job.id)
                                    ReasonRow(
                                        job: row.job,
                                        reason: row.reason,
                                        thumbnails: model.thumbnailSource.cache,
                                        thumbnailSource: model.thumbnailSource,
                                        assistant: model.assistant,
                                        badge: "Kept as Is"
                                    )
                                    .overlay {
                                        if isSelected {
                                            RoundedRectangle(
                                                cornerRadius: density.cardCornerRadius,
                                                style: .continuous
                                            )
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
                            } header: {
                                LedgerDayHeader(title: day.title, detail: ActivityText.videos(day.rows.count))
                                    .padding(.horizontal, density.cardPadding)
                                    .padding(.top, density.rowVerticalPadding)
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .jobListActions(model: model, kind: .keptAsIs, selection: selection)
                }
            }
            .navigationSubtitle(
                JobListActions.subtitle(kind: .keptAsIs, count: rows.count, savedBytes: 0, pauseText: nil)
            )
        }
    }

    /// Conversions that couldn't finish, with Retry and Retry all.
    struct FailedView: View {
        let model: ConvertModel
        @Environment(\.studioDensity) private var density
        @Environment(\.studioToast) private var studioToast
        @State private var selection = Set<UUID>()

        var body: some View {
            let rows = model.failedJobs
            Group {
                if rows.isEmpty {
                    VideoPage.failed.emptyState
                } else {
                    List(selection: $selection) {
                        ForEach(rows, id: \.job.id) { row in
                            let isSelected = selection.contains(row.job.id)
                            ReasonRow(
                                job: row.job,
                                reason: row.reason,
                                thumbnails: model.thumbnailSource.cache,
                                thumbnailSource: model.thumbnailSource,
                                assistant: model.assistant
                            ) {
                                Button("Retry") {
                                    StudioHaptics.selection()
                                    model.retry(row.job)
                                    studioToast?.show(
                                        "Re-queued \(row.job.displayName)",
                                        systemImage: "arrow.clockwise.circle.fill",
                                        tint: .accentColor
                                    )
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help("Add \(row.job.displayName) back to the queue")
                                .accessibilityLabel("Retry \(row.job.displayName)")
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
                    .jobListActions(model: model, kind: .failed, selection: selection)
                }
            }
            .navigationSubtitle(
                JobListActions.subtitle(kind: .failed, count: rows.count, savedBytes: 0, pauseText: nil)
            )
        }
    }

    struct ReasonRow<Actions: View>: View {
        let job: Job
        let reason: String
        let thumbnails: ThumbnailCache
        var thumbnailSource: ThumbnailSource? = nil
        let assistant: AssistantServices
        /// A capsule at the trailing edge naming the outcome, when the list wants one.
        var badge: String?
        let actions: Actions
        @State private var isWhyShown = false
        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        init(
            job: Job,
            reason: String,
            thumbnails: ThumbnailCache,
            thumbnailSource: ThumbnailSource? = nil,
            assistant: AssistantServices,
            badge: String? = nil,
            @ViewBuilder actions: () -> Actions
        ) {
            self.job = job
            self.reason = reason
            self.thumbnails = thumbnails
            self.thumbnailSource = thumbnailSource
            self.assistant = assistant
            self.badge = badge
            self.actions = actions()
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    JobThumbnail(
                        url: job.source,
                        thumbnails: thumbnails,
                        thumbnailSource: thumbnailSource,
                        size: CGSize(width: 64, height: 44)
                    )

                    VStack(alignment: .leading, spacing: 3) {
                        Text(job.displayName)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(reason)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    if let badge {
                        Text(badge)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                Color.primary.opacity(reduceTransparency ? 0.14 : 0.08),
                                in: Capsule()
                            )
                    }

                    InlineWhyToggle(assistant: assistant, isShown: $isWhyShown)
                    actions
                }

                if isWhyShown {
                    WhyText(assistant: assistant, job: job, outcome: nil)
                        .padding(.leading, 76)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, density.cardPadding)
            .padding(.vertical, density.rowVerticalPadding + 2)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius)
            .animation(Motion.animation(reduceMotion: reduceMotion), value: isWhyShown)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(job.displayName), \(reason)")
        }
    }

    extension ReasonRow where Actions == EmptyView {
        init(
            job: Job, reason: String, thumbnails: ThumbnailCache, thumbnailSource: ThumbnailSource? = nil,
            assistant: AssistantServices, badge: String? = nil
        ) {
            self.init(
                job: job, reason: reason, thumbnails: thumbnails, thumbnailSource: thumbnailSource,
                assistant: assistant, badge: badge
            ) { EmptyView() }
        }
    }
#endif
