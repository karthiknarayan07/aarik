import AppCore
import Foundation
import SwiftUI

#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

/// Filter scope for entries displayed in `DiagnosticsConsoleView`.
public enum DiagnosticsFilterScope: String, CaseIterable, Identifiable, Sendable {
    case all
    case errors
    case activity

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: "All"
        case .errors: "Errors"
        case .activity: "Activity"
        }
    }
}

/// Live, cross-platform console displaying recorded errors and studio activities with search and path redaction.
public struct DiagnosticsConsoleView: View {
    private let errorLog: DiagnosticErrorLog
    private let activityLog: StudioActivityLog
    private let buildReport: @MainActor (Bool) async -> String
    private let onDismiss: (() -> Void)?

    @State private var scope: DiagnosticsFilterScope = .all
    @State private var searchText = ""
    @State private var redactPaths = true
    @State private var errorEntries: [DiagnosticErrorEntry] = []
    @State private var isCopyingReport = false
    @State private var statusBanner: String?
    @State private var copiedEntryID: String?
    @State private var statusDismissTask: Task<Void, Never>?

    public init(
        errorLog: DiagnosticErrorLog,
        activityLog: StudioActivityLog,
        buildReport: @escaping @MainActor (Bool) async -> String,
        onDismiss: (() -> Void)? = nil
    ) {
        self.errorLog = errorLog
        self.activityLog = activityLog
        self.buildReport = buildReport
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            controlsBar
            Divider()
            entryList
            Divider()
            footerBar
        }
        #if os(macOS)
            .frame(minWidth: 620, minHeight: 460)
        #endif
        .task {
            await refreshErrors()
            for await _ in NotificationCenter.default.notifications(named: .studioDidEncounterError) {
                guard !Task.isCancelled else { break }
                await refreshErrors()
            }
        }
        .onDisappear {
            statusDismissTask?.cancel()
            statusDismissTask = nil
        }
    }

    // MARK: - Header & Controls

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 10) {
            #if os(macOS)
                Label("Diagnostics Console", systemImage: "waveform.path.ecg.rectangle")
                    .font(.headline)
                    .lineLimit(1)
                countsBadge
            #else
                VStack(alignment: .leading, spacing: 4) {
                    Label("Diagnostics Console", systemImage: "waveform.path.ecg.rectangle")
                        .font(.headline)
                        .lineLimit(1)
                    countsBadge
                }
            #endif

            Spacer(minLength: 8)

            if let onDismiss {
                Button("Done", action: onDismiss)
                    .buttonStyle(.borderedProminent)
                    #if os(macOS)
                        .controlSize(.small)
                        .keyboardShortcut(.cancelAction)
                    #endif
                    .accessibilityIdentifier("diagnostics.done")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var countsBadge: some View {
        Text(countsBadgeText)
            .font(.caption.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.quaternary.opacity(0.75), in: .capsule)
            .accessibilityIdentifier("diagnostics.countsBadge")
    }

    private var countsBadgeText: String {
        let errorCount = errorEntries.count
        let activityCount = activityLog.entries.count
        let errorWord = errorCount == 1 ? "error" : "errors"
        let activityWord = activityCount == 1 ? "activity" : "activities"
        return "\(errorCount) \(errorWord) · \(activityCount) \(activityWord)"
    }

    private var controlsBar: some View {
        Group {
            #if os(macOS)
                HStack(spacing: 12) {
                    scopePicker
                        .frame(width: 210)
                    searchField
                    redactToggle
                        .fixedSize()
                }
            #else
                VStack(alignment: .leading, spacing: 10) {
                    scopePicker
                    searchField
                    redactToggle
                }
            #endif
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var scopePicker: some View {
        Picker("Filter", selection: $scope) {
            ForEach(DiagnosticsFilterScope.allCases) { item in
                Text(item.title).tag(item)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityIdentifier("diagnostics.scopePicker")
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .font(.callout)

            TextField("Search messages, sources, owners…", text: $searchText)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                #if os(iOS)
                    .textInputAutocapitalization(.never)
                #endif
                .accessibilityIdentifier("diagnostics.searchField")

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 8))
    }

    private var redactToggle: some View {
        Toggle("Redact Paths", isOn: $redactPaths)
            .toggleStyle(.switch)
            #if os(macOS)
                .controlSize(.small)
            #endif
            .font(.callout)
            .accessibilityIdentifier("diagnostics.redactPaths")
    }

    // MARK: - Entry List

    private var entryList: some View {
        Group {
            if filteredItems.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(filteredItems) { item in
                            switch item {
                            case .error(let entry):
                                errorRow(entry, itemID: item.id)
                            case .activity(let entry):
                                activityRow(entry, itemID: item.id)
                            }
                        }
                    }
                    .padding(16)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var emptyState: some View {
        if errorEntries.isEmpty, activityLog.entries.isEmpty {
            ContentUnavailableView(
                "No Diagnostic Entries",
                systemImage: "checkmark.shield",
                description: Text("Recorded errors and studio activities will appear here live.")
            )
        } else {
            ContentUnavailableView {
                Label("No Matching Entries", systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text("Adjust the filter or clear your search query to view recorded entries.")
            } actions: {
                if !searchText.isEmpty || scope != .all {
                    Button("Reset Filters") {
                        searchText = ""
                        scope = .all
                    }
                }
            }
        }
    }

    private func errorRow(_ entry: DiagnosticErrorEntry, itemID: String) -> some View {
        let message = displayText(entry.message)
        let copyText = displayText(entry.formattedLine)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "exclamationmark.octagon.fill")
                    .foregroundStyle(.red)
                    .font(.callout)

                tagPill(entry.source, tint: .red)

                Text(entry.timestamp.formatted(date: .omitted, time: .standard))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)

                Spacer(minLength: 4)

                copyEntryButton(text: copyText, itemID: itemID, label: "Copy error entry")
            }

            Text(message)
                .font(.callout)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                #if os(macOS)
                    .textSelection(.enabled)
                #endif

            Text("\(entry.fileID):\(entry.line)")
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                #if os(macOS)
                    .textSelection(.enabled)
                #endif
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.red.opacity(0.2), lineWidth: 0.75)
        }
    }

    private func activityRow(_ entry: StudioActivityEntry, itemID: String) -> some View {
        let title = displayText(entry.title)
        let detail = entry.detail.map(displayText)
        let summary = entry.summary.map(displayText)
        let copyText = displayText(entry.formattedLine)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                activityStatusIcon(for: entry.status)

                tagPill(entry.owner, tint: activityTagTint(for: entry.status))

                Text(entry.startedAt.formatted(date: .omitted, time: .standard))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)

                if let duration = entry.durationSeconds {
                    Text(Self.formattedDuration(duration))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary.opacity(0.7), in: .capsule)
                }

                Spacer(minLength: 4)

                copyEntryButton(text: copyText, itemID: itemID, label: "Copy activity entry")
            }

            Text(title)
                .font(.callout.weight(.medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                #if os(macOS)
                    .textSelection(.enabled)
                #endif

            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    #if os(macOS)
                        .textSelection(.enabled)
                    #endif
            }

            if let summary, !summary.isEmpty {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(entry.status == .failed ? Color.orange : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    #if os(macOS)
                        .textSelection(.enabled)
                    #endif
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(
                    entry.status == .failed ? Color.orange.opacity(0.25) : Color.primary.opacity(0.08),
                    lineWidth: 0.75
                )
        }
    }

    @ViewBuilder
    private func activityStatusIcon(for status: StudioActivityStatus) -> some View {
        switch status {
        case .running:
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel("Running")
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.callout)
                .accessibilityLabel("Completed")
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.callout)
                .accessibilityLabel("Failed")
        }
    }

    private func activityTagTint(for status: StudioActivityStatus) -> Color {
        switch status {
        case .running: .accentColor
        case .completed: .green
        case .failed: .orange
        }
    }

    private func tagPill(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: .capsule)
            .lineLimit(1)
    }

    private func copyEntryButton(text: String, itemID: String, label: String) -> some View {
        let isCopied = copiedEntryID == itemID
        return Button {
            Self.copyToPasteboard(text)
            copiedEntryID = itemID
            showStatus("Copied entry to clipboard.")
        } label: {
            Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                .font(.caption)
                .foregroundStyle(isCopied ? Color.green : Color.secondary)
        }
        .buttonStyle(.borderless)
        .help("Copy entry")
        .accessibilityLabel(label)
    }

    // MARK: - Footer

    private var footerBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let statusBanner {
                StatusLabel(statusBanner, systemImage: "checkmark.circle.fill", tint: .green)
                    .font(.caption)
                    .accessibilityIdentifier("diagnostics.statusBanner")
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    refreshButton
                    copyReportButton
                    Spacer(minLength: 8)
                    clearLogsButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        refreshButton
                        copyReportButton
                    }
                    clearLogsButton
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var refreshButton: some View {
        Button {
            Task {
                await refreshErrors()
                showStatus("Diagnostics refreshed.")
            }
        } label: {
            Label("Refresh", systemImage: "arrow.clockwise")
        }
        .buttonStyle(.bordered)
        #if os(macOS)
            .controlSize(.small)
        #endif
        .accessibilityIdentifier("diagnostics.refresh")
    }

    private var copyReportButton: some View {
        Button {
            copyFullReport()
        } label: {
            HStack(spacing: 6) {
                if isCopyingReport {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "doc.on.doc")
                }
                Text("Copy Full Report")
            }
        }
        .buttonStyle(.borderedProminent)
        #if os(macOS)
            .controlSize(.small)
        #endif
        .disabled(isCopyingReport)
        .accessibilityIdentifier("diagnostics.copyReport")
    }

    private var clearLogsButton: some View {
        Button(role: .destructive) {
            clearLogs()
        } label: {
            Label("Clear Logs", systemImage: "trash")
        }
        .buttonStyle(.bordered)
        #if os(macOS)
            .controlSize(.small)
        #endif
        .disabled(errorEntries.isEmpty && activityLog.entries.isEmpty)
        .accessibilityIdentifier("diagnostics.clearLogs")
    }

    // MARK: - Data & Actions

    private var filteredItems: [ConsoleItem] {
        var items: [ConsoleItem] = []

        if scope == .all || scope == .errors {
            items.append(contentsOf: errorEntries.map(ConsoleItem.error))
        }
        if scope == .all || scope == .activity {
            items.append(contentsOf: activityLog.entries.map(ConsoleItem.activity))
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            items = items.filter { matches($0, query: query) }
        }

        items.sort { lhs, rhs in
            if lhs.sortDate != rhs.sortDate {
                return lhs.sortDate > rhs.sortDate
            }
            return lhs.id > rhs.id
        }
        return items
    }

    private func matches(_ item: ConsoleItem, query: String) -> Bool {
        switch item {
        case .error(let entry):
            return displayText(entry.message).localizedCaseInsensitiveContains(query)
                || entry.source.localizedCaseInsensitiveContains(query)
                || entry.fileID.localizedCaseInsensitiveContains(query)
                || entry.function.localizedCaseInsensitiveContains(query)
        case .activity(let entry):
            return displayText(entry.title).localizedCaseInsensitiveContains(query)
                || entry.owner.localizedCaseInsensitiveContains(query)
                || displayText(entry.detail ?? "").localizedCaseInsensitiveContains(query)
                || displayText(entry.summary ?? "").localizedCaseInsensitiveContains(query)
        }
    }

    private func displayText(_ raw: String) -> String {
        redactPaths ? DiagnosticsExporter.redactPaths(in: raw) : raw
    }

    private func refreshErrors() async {
        errorEntries = await errorLog.entries()
    }

    private func copyFullReport() {
        isCopyingReport = true
        let shouldRedact = redactPaths
        Task {
            let report = await buildReport(shouldRedact)
            await refreshErrors()
            Self.copyToPasteboard(report)
            isCopyingReport = false
            copiedEntryID = nil
            let label = shouldRedact ? "Copied redacted diagnostics report." : "Copied full diagnostics report."
            showStatus(label)
        }
    }

    private func clearLogs() {
        Task {
            await errorLog.clear()
            activityLog.clear()
            errorEntries = []
            copiedEntryID = nil
            showStatus("Cleared recorded errors and activity history.")
        }
    }

    private func showStatus(_ message: String) {
        statusDismissTask?.cancel()
        statusBanner = message
        statusDismissTask = Task {
            do {
                try await Task.sleep(for: .seconds(3))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            statusBanner = nil
            copiedEntryID = nil
            statusDismissTask = nil
        }
    }

    private static func formattedDuration(_ seconds: TimeInterval) -> String {
        String(format: "%.2fs", locale: Locale(identifier: "en_US_POSIX"), max(0, seconds))
    }

    private static func copyToPasteboard(_ text: String) {
        #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        #else
            UIPasteboard.general.string = text
        #endif
    }
}

private enum ConsoleItem: Identifiable {
    case error(DiagnosticErrorEntry)
    case activity(StudioActivityEntry)

    var id: String {
        switch self {
        case .error(let entry): "error-\(entry.id.uuidString)"
        case .activity(let entry): "activity-\(entry.id.uuidString)"
        }
    }

    var sortDate: Date {
        switch self {
        case .error(let entry): entry.timestamp
        case .activity(let entry): entry.startedAt
        }
    }
}
