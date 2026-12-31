import AppCore
import Foundation
import SwiftUI

#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

/// Floating Liquid Glass capsule pill that expands into a unified multi-tool Studio Activity drawer.
public struct StudioActivityDrawerPill: View {
    private let model: StudioGlobalActivityModel
    private let fallbackEntry: StudioActivityEntry?
    private let onTogglePause: (() -> Void)?
    private let onOpenQueue: (() -> Void)?
    private let onOpenDiagnostics: (() -> Void)?
    private let onRevealURL: ((URL) -> Void)?

    @AppStorage(LiquidGlassPreference.defaultsKey) private var liquidGlassEnabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(
        model: StudioGlobalActivityModel,
        fallbackEntry: StudioActivityEntry? = nil,
        onTogglePause: (() -> Void)? = nil,
        onOpenQueue: (() -> Void)? = nil,
        onOpenDiagnostics: (() -> Void)? = nil,
        onRevealURL: ((URL) -> Void)? = nil
    ) {
        self.model = model
        self.fallbackEntry = fallbackEntry
        self.onTogglePause = onTogglePause
        self.onOpenQueue = onOpenQueue
        self.onOpenDiagnostics = onOpenDiagnostics
        self.onRevealURL = onRevealURL
    }

    public var body: some View {
        let showModelPill = model.shouldShowPill
        let fallback = showModelPill ? nil : fallbackEntry
        let isVisible = showModelPill || fallback != nil

        Group {
            if showModelPill {
                drawerPillButton
                    .transition(pillTransition)
            } else if let fallback {
                fallbackPillView(for: fallback)
                    .transition(pillTransition)
            }
        }
        .animation(
            Motion.animation(.snappy(duration: 0.28), reduceMotion: reduceMotion),
            value: isVisible
        )
    }

    // MARK: - Collapsed Pill

    private var drawerPillButton: some View {
        let summary = model.summary

        return Button {
            model.isDrawerPresented.toggle()
        } label: {
            applyCapsuleSurface(strokeColor: strokeColor(for: summary), interactive: true) {
                HStack(spacing: 8) {
                    collapsedStatusIndicator(for: summary)

                    Text(summary.headline)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if let metricText = collapsedMetricText(for: summary) {
                        Text(metricText)
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary.opacity(0.75), in: .capsule)
                    }

                    Image(systemName: model.isDrawerPresented ? "chevron.down" : "chevron.up")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .contentShape(.capsule)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(collapsedAccessibilityLabel(for: summary))
        .accessibilityHint(
            model.isDrawerPresented
                ? "Closes the Studio Activity drawer"
                : "Expands the Studio Activity drawer"
        )
        .accessibilityIdentifier("studioActivityDrawerPill")
        #if os(macOS)
            .popover(isPresented: drawerPresentedBinding, arrowEdge: .bottom) {
                drawerContent
                    .frame(width: 360, height: 340)
            }
        #else
            .sheet(isPresented: drawerPresentedBinding) {
                drawerContent
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        #endif
    }

    @ViewBuilder
    private func fallbackPillView(for entry: StudioActivityEntry) -> some View {
        if let onOpenDiagnostics {
            Button(action: onOpenDiagnostics) {
                fallbackPillContent(for: entry, interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(fallbackAccessibilityText(for: entry))
            .accessibilityHint("Opens the Diagnostics Console")
            .accessibilityIdentifier("studioActivityDrawerPill.fallback")
        } else {
            fallbackPillContent(for: entry, interactive: false)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(fallbackAccessibilityText(for: entry))
                .accessibilityIdentifier("studioActivityDrawerPill.fallback")
        }
    }

    private func fallbackPillContent(for entry: StudioActivityEntry, interactive: Bool) -> some View {
        applyCapsuleSurface(strokeColor: fallbackStrokeColor(for: entry.status), interactive: interactive) {
            HStack(spacing: 8) {
                fallbackStatusIcon(for: entry.status)

                Text(entry.title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if let secondary = fallbackSecondaryText(for: entry) {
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
            .contentShape(.capsule)
        }
    }

    // MARK: - Expanded Drawer

    private var drawerContent: some View {
        VStack(spacing: 0) {
            drawerHeader
            Divider()
            drawerBody
            if onOpenQueue != nil || onOpenDiagnostics != nil {
                Divider()
                drawerFooter
            }
        }
        .accessibilityIdentifier("studioActivityDrawer")
    }

    private var drawerHeader: some View {
        HStack(spacing: 8) {
            Label("Studio Activity", systemImage: "gauge.with.dots.needle.67percent")
                .font(.headline)
                .lineLimit(1)

            Spacer(minLength: 4)

            if let onTogglePause, model.hasQueueTasks {
                Button(action: onTogglePause) {
                    Label(
                        model.isQueuePaused ? "Resume Queue" : "Pause Queue",
                        systemImage: model.isQueuePaused ? "play.fill" : "pause.fill"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("studioActivityDrawer.togglePause")
            }

            if !model.recentCompletedTasks.isEmpty {
                Button("Clear") {
                    model.removeFinishedTasks()
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .accessibilityIdentifier("studioActivityDrawer.clearFinished")
            }

            #if os(iOS)
                Button("Done") {
                    model.isDrawerPresented = false
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityIdentifier("studioActivityDrawer.done")
            #endif
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var drawerBody: some View {
        let active = model.activeTasks
        let recent = model.recentCompletedTasks

        return Group {
            if active.isEmpty && recent.isEmpty {
                ContentUnavailableView(
                    "No Active Tasks",
                    systemImage: "checkmark.circle",
                    description: Text("Tasks from across the studio appear here while running.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if !active.isEmpty {
                            inProgressSection(tasks: active)
                        }
                        if !recent.isEmpty {
                            recentSection(tasks: recent)
                        }
                    }
                    .padding(14)
                }
            }
        }
    }

    private func inProgressSection(tasks: [StudioGlobalTask]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader(title: "In Progress", count: tasks.count)
            ForEach(tasks) { task in
                inProgressRow(for: task)
            }
        }
    }

    private func recentSection(tasks: [StudioGlobalTask]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader(title: "Recent", count: tasks.count)
            ForEach(tasks) { task in
                recentRow(for: task)
            }
        }
    }

    private func sectionHeader(title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            Text("\(count)")
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(.quaternary.opacity(0.75), in: .capsule)
        }
    }

    private func inProgressRow(for task: StudioGlobalTask) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 6) {
                Text(task.title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                sourceBadge(task.source)
                stateBadge(for: task.state)
            }

            if let detail = task.detail, !detail.isEmpty {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            if let progress = task.progress {
                HStack(spacing: 8) {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                        .tint(task.state == .paused ? Color.orange : Color.accentColor)

                    Text("\(Int((progress * 100).rounded()))%")
                        .font(.caption2.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 32, alignment: .trailing)
                }
            } else if task.state == .running {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Working…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: AppDesignTokens.tileCornerRadius))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("studioActivityDrawer.active.\(task.id)")
    }

    private func recentRow(for task: StudioGlobalTask) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(
                systemName: task.state == .failed
                    ? "exclamationmark.triangle.fill"
                    : "checkmark.circle.fill"
            )
            .foregroundStyle(task.state == .failed ? Color.orange : Color.green)
            .font(.callout)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(task.title)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    sourceBadge(task.source)
                }

                if let detail = task.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(task.state == .failed ? Color.orange : Color.secondary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 4)

            if let outputURL = task.outputURLs.first {
                outputActionControl(for: outputURL, taskID: task.id)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.28), in: .rect(cornerRadius: AppDesignTokens.tileCornerRadius))
        .accessibilityIdentifier("studioActivityDrawer.recent.\(task.id)")
    }

    @ViewBuilder
    private func outputActionControl(for url: URL, taskID: String) -> some View {
        #if os(macOS)
            if let onRevealURL {
                Button {
                    onRevealURL(url)
                } label: {
                    Label("Reveal", systemImage: "folder")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .accessibilityIdentifier("studioActivityDrawer.reveal.\(taskID)")
            }
        #else
            ShareLink(item: url) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityIdentifier("studioActivityDrawer.share.\(taskID)")
        #endif
    }

    private var drawerFooter: some View {
        HStack(spacing: 8) {
            if let onOpenQueue {
                Button {
                    model.isDrawerPresented = false
                    onOpenQueue()
                } label: {
                    Label("Open Queue", systemImage: "list.bullet.rectangle")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("studioActivityDrawer.openQueue")
            }

            Spacer(minLength: 4)

            if let onOpenDiagnostics {
                Button {
                    model.isDrawerPresented = false
                    onOpenDiagnostics()
                } label: {
                    Label("Diagnostics Console…", systemImage: "waveform.path.ecg")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .accessibilityIdentifier("studioActivityDrawer.openDiagnostics")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Badges & Status Helpers

    private func sourceBadge(_ source: String) -> some View {
        Text(source)
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.quaternary.opacity(0.8), in: .capsule)
    }

    private func stateBadge(for state: StudioTaskState) -> some View {
        let label: String =
            switch state {
            case .running: "Running"
            case .paused: "Paused"
            case .completed: "Done"
            case .failed: "Failed"
            }
        let tint: Color =
            switch state {
            case .running: .accentColor
            case .paused: .orange
            case .completed: .green
            case .failed: .orange
            }

        return Text(label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: .capsule)
    }

    @ViewBuilder
    private func collapsedStatusIndicator(for summary: StudioActivitySummary) -> some View {
        if summary.activeCount > 0 {
            if let progress = summary.overallProgress {
                ProgressView(value: progress)
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                    .accessibilityHidden(true)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
            }
        } else if summary.pausedCount > 0 {
            Image(systemName: "pause.circle.fill")
                .foregroundStyle(.orange)
                .font(.callout)
                .accessibilityHidden(true)
        } else if summary.failedCount > 0 {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.callout)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.callout)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func fallbackStatusIcon(for status: StudioActivityStatus) -> some View {
        switch status {
        case .running:
            ProgressView()
                .controlSize(.small)
                .accessibilityHidden(true)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.callout)
                .accessibilityHidden(true)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.callout)
                .accessibilityHidden(true)
        }
    }

    // MARK: - Surface & Styling

    private var usesLiquidGlass: Bool {
        liquidGlassEnabled && !reduceTransparency
    }

    private var opaqueSurfaceColor: Color {
        #if os(macOS)
            Color(nsColor: .windowBackgroundColor)
        #else
            Color(uiColor: .secondarySystemBackground)
        #endif
    }

    @ViewBuilder
    private func applyCapsuleSurface<Content: View>(
        strokeColor: Color,
        interactive: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        if usesLiquidGlass {
            applyGlassCapsule(interactive: interactive, content: content)
                .overlay {
                    Capsule()
                        .strokeBorder(strokeColor, lineWidth: 0.75)
                }
                .shadow(color: .black.opacity(0.14), radius: 12, x: 0, y: 4)
        } else {
            content()
                .background(opaqueSurfaceColor, in: .capsule)
                .overlay {
                    Capsule()
                        .strokeBorder(.primary.opacity(0.22), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.12), radius: 8, x: 0, y: 3)
        }
    }

    @ViewBuilder
    private func applyGlassCapsule<Content: View>(
        interactive: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        if interactive {
            content()
                .glassEffect(.regular.interactive(), in: .capsule)
        } else {
            content()
                .glassEffect(.regular, in: .capsule)
        }
    }

    private func strokeColor(for summary: StudioActivitySummary) -> Color {
        if summary.activeCount > 0 {
            return .primary.opacity(AppDesignTokens.hairlineOpacity)
        }
        if summary.pausedCount > 0 || summary.failedCount > 0 {
            return .orange.opacity(0.35)
        }
        if summary.completedCount > 0 {
            return .green.opacity(0.3)
        }
        return .primary.opacity(AppDesignTokens.hairlineOpacity)
    }

    private func fallbackStrokeColor(for status: StudioActivityStatus) -> Color {
        switch status {
        case .running: .primary.opacity(AppDesignTokens.hairlineOpacity)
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

    private var drawerPresentedBinding: Binding<Bool> {
        Binding(
            get: { model.isDrawerPresented },
            set: { model.isDrawerPresented = $0 }
        )
    }

    // MARK: - Formatting & Accessibility

    private func collapsedMetricText(for summary: StudioActivitySummary) -> String? {
        if summary.activeCount > 0 {
            if let progress = summary.overallProgress {
                let percent = "\(Int((progress * 100).rounded()))%"
                return summary.activeCount > 1 ? "\(summary.activeCount) · \(percent)" : percent
            }
            return "\(summary.activeCount)"
        }
        if summary.pausedCount > 0 {
            return "\(summary.pausedCount)"
        }
        let finishedCount = summary.completedCount + summary.failedCount
        return finishedCount > 0 ? "\(finishedCount)" : nil
    }

    private func collapsedAccessibilityLabel(for summary: StudioActivitySummary) -> String {
        if let metric = collapsedMetricText(for: summary) {
            return "\(summary.headline), \(metric)"
        }
        return summary.headline
    }

    private func fallbackSecondaryText(for entry: StudioActivityEntry) -> String? {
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

    private func fallbackAccessibilityText(for entry: StudioActivityEntry) -> String {
        let stateWord: String =
            switch entry.status {
            case .running: "In progress"
            case .completed: "Completed"
            case .failed: "Failed"
            }
        if let secondary = fallbackSecondaryText(for: entry) {
            return "\(stateWord): \(entry.title), \(secondary)"
        }
        return "\(stateWord): \(entry.title)"
    }

    private static func formattedDuration(_ seconds: TimeInterval) -> String {
        String(format: "%.2fs", locale: Locale(identifier: "en_US_POSIX"), max(0, seconds))
    }
}
