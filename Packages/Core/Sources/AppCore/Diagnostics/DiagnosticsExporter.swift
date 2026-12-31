import Foundation
import OSLog

/// Immutable point-in-time snapshot rendered into an offline diagnostics report.
public struct DiagnosticsSnapshot: Equatable, Sendable {
    public let generatedAt: Date
    public let appName: String
    public let appVersion: String
    public let osVersion: String
    public let enabledToolIDs: [String]
    public let disabledToolIDs: [String]
    public let recentErrors: [DiagnosticErrorEntry]
    public let recentActivities: [StudioActivityEntry]
    public let osLogLines: [String]

    public init(
        generatedAt: Date = .now,
        appName: String = AppInfo.displayName,
        appVersion: String = AppInfo.version,
        osVersion: String = ProcessInfo.processInfo.operatingSystemVersionString,
        enabledToolIDs: [String] = [],
        disabledToolIDs: [String] = [],
        recentErrors: [DiagnosticErrorEntry] = [],
        recentActivities: [StudioActivityEntry] = [],
        osLogLines: [String] = []
    ) {
        self.generatedAt = generatedAt
        self.appName = appName
        self.appVersion = appVersion
        self.osVersion = osVersion
        self.enabledToolIDs = enabledToolIDs
        self.disabledToolIDs = disabledToolIDs
        self.recentErrors = recentErrors
        self.recentActivities = recentActivities
        self.osLogLines = osLogLines
    }
}

/// Offline diagnostics collection, path redaction, and Markdown report rendering.
public enum DiagnosticsExporter: Sendable {
    /// Redacts macOS user home directories and iOS app container UUIDs from diagnostic text.
    public static func redactPaths(in text: String) -> String {
        let afterUsers = text.replacingOccurrences(
            of: #"/Users/[^/\s"'(),;:\[\]<>]+"#,
            with: "~",
            options: .regularExpression
        )
        return afterUsers.replacingOccurrences(
            of: #"(?:/private)?/var/mobile/Containers/Data/Application/[0-9A-Fa-f-]+"#,
            with: "<app-container>",
            options: .regularExpression
        )
    }

    /// Collects recent OSLog lines for the current process matching `subsystem`, returning `[]` on error.
    public static func collectRecentOSLogLines(
        subsystem: String = AppLog.subsystem,
        maxLines: Int = 150,
        lookbackSeconds: TimeInterval = 3600
    ) -> [String] {
        guard maxLines > 0 else { return [] }
        do {
            let store = try OSLogStore(scope: .currentProcessIdentifier)
            let since = Date().addingTimeInterval(-max(0, lookbackSeconds))
            let position = store.position(date: since)
            let predicate = NSPredicate(format: "subsystem == %@", argumentArray: [subsystem])
            let entries = try store.getEntries(at: position, matching: predicate)
            var lines: [String] = []
            for entry in entries {
                guard let logEntry = entry as? OSLogEntryLog else { continue }
                let stamp = logEntry.date.formatted(.iso8601)
                let level = levelLabel(for: logEntry.level)
                lines.append("[\(stamp)] [\(level)] [\(logEntry.category)] \(logEntry.composedMessage)")
            }
            if lines.count > maxLines {
                return Array(lines.suffix(maxLines))
            }
            return lines
        } catch {
            return []
        }
    }

    /// Renders `snapshot` as a human-readable Markdown diagnostics report, redacting user paths by default.
    public static func renderReport(
        _ snapshot: DiagnosticsSnapshot,
        redactUserPaths: Bool = true
    ) -> String {
        var lines: [String] = [
            "# Diagnostics Report",
            "",
            "- App: \(snapshot.appName) \(snapshot.appVersion)",
            "- OS: \(snapshot.osVersion)",
            "- Generated: \(snapshot.generatedAt.formatted(.iso8601))",
            "- Enabled Tools: \(formatToolList(snapshot.enabledToolIDs))",
            "- Disabled Tools: \(formatToolList(snapshot.disabledToolIDs))",
            "",
            "## Recent Errors (\(snapshot.recentErrors.count))",
            "",
        ]

        if snapshot.recentErrors.isEmpty {
            lines.append("None")
        } else {
            for entry in snapshot.recentErrors {
                lines.append("- \(entry.formattedLine)")
            }
        }

        lines.append("")
        lines.append("## Recent Activities (\(snapshot.recentActivities.count))")
        lines.append("")

        if snapshot.recentActivities.isEmpty {
            lines.append("None")
        } else {
            for entry in snapshot.recentActivities {
                lines.append("- \(entry.formattedLine)")
            }
        }

        lines.append("")
        lines.append("## Recent OSLog Entries (\(snapshot.osLogLines.count))")
        lines.append("")

        if snapshot.osLogLines.isEmpty {
            lines.append("None")
        } else {
            for logLine in snapshot.osLogLines {
                lines.append(logLine)
            }
        }

        let report = lines.joined(separator: "\n")
        return redactUserPaths ? redactPaths(in: report) : report
    }

    private static func formatToolList(_ ids: [String]) -> String {
        ids.isEmpty ? "None" : ids.joined(separator: ", ")
    }

    private static func levelLabel(for level: OSLogEntryLog.Level) -> String {
        switch level {
        case .undefined: "undefined"
        case .debug: "debug"
        case .info: "info"
        case .notice: "notice"
        case .error: "error"
        case .fault: "fault"
        @unknown default: "unknown"
        }
    }
}
