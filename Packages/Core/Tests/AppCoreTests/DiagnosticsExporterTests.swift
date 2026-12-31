import AppCore
import Foundation
import Testing

@Suite("DiagnosticsExporter")
struct DiagnosticsExporterTests {
    @Test func redactPathsReplacesMacOSHomeDirectoriesAndIOSAppContainers() {
        let macPath = "Failed reading \"/Users/alice/Movies/clip.mov\" and (/Users/jane.doe/Documents/report.pdf)"
        let redactedMac = DiagnosticsExporter.redactPaths(in: macPath)
        #expect(redactedMac == "Failed reading \"~/Movies/clip.mov\" and (~/Documents/report.pdf)")

        #expect(DiagnosticsExporter.redactPaths(in: "/Users/bob") == "~")

        let uuid = "A1B2C3D4-E5F6-7890-ABCD-EF1234567890"
        let iosPath = "/var/mobile/Containers/Data/Application/\(uuid)/Documents/export.mov"
        #expect(
            DiagnosticsExporter.redactPaths(in: iosPath)
                == "<app-container>/Documents/export.mov"
        )

        let privateIOSPath = "/private/var/mobile/Containers/Data/Application/\(uuid.lowercased())/tmp/stage.mov"
        #expect(
            DiagnosticsExporter.redactPaths(in: privateIOSPath)
                == "<app-container>/tmp/stage.mov"
        )

        let plain = "No user paths in this line"
        #expect(DiagnosticsExporter.redactPaths(in: plain) == plain)
    }

    @Test func renderReportIncludesAllSectionsAndRedactsUserPathsByDefault() {
        let generatedAt = Date(timeIntervalSince1970: 1_700_002_000)
        let uuid = "11112222-3333-4444-5555-666677778888"
        let errorEntry = DiagnosticErrorEntry(
            timestamp: generatedAt.addingTimeInterval(-30),
            source: "convert",
            message: "Unable to open /Users/alice/Movies/source.mov",
            fileID: "Convert/Runner.swift",
            function: "open()",
            line: 77
        )
        let activityEntry = StudioActivityEntry(
            owner: "pdf",
            title: "Export PDF",
            detail: "/var/mobile/Containers/Data/Application/\(uuid)/Documents/in.pdf",
            startedAt: generatedAt.addingTimeInterval(-10),
            finishedAt: generatedAt.addingTimeInterval(-8),
            status: .completed,
            summary: "Saved 2 MB"
        )
        let snapshot = DiagnosticsSnapshot(
            generatedAt: generatedAt,
            appName: "Offline Studio",
            appVersion: "2.1.0",
            osVersion: "macOS 26.0",
            enabledToolIDs: ["convert", "pdf"],
            disabledToolIDs: ["audio"],
            recentErrors: [errorEntry],
            recentActivities: [activityEntry],
            osLogLines: ["[2023-11-14T22:46:40Z] [error] [queue] Failed at /Users/bob/Desktop/clip.mov"]
        )

        let redactedReport = DiagnosticsExporter.renderReport(snapshot)
        #expect(redactedReport.contains("# Diagnostics Report"))
        #expect(redactedReport.contains("- App: Offline Studio 2.1.0"))
        #expect(redactedReport.contains("- OS: macOS 26.0"))
        #expect(redactedReport.contains("- Generated: \(generatedAt.formatted(.iso8601))"))
        #expect(redactedReport.contains("- Enabled Tools: convert, pdf"))
        #expect(redactedReport.contains("- Disabled Tools: audio"))
        #expect(redactedReport.contains("## Recent Errors (1)"))
        #expect(redactedReport.contains("~/Movies/source.mov"))
        #expect(redactedReport.contains("## Recent Activities (1)"))
        #expect(redactedReport.contains("<app-container>/Documents/in.pdf"))
        #expect(redactedReport.contains("## Recent OSLog Entries (1)"))
        #expect(redactedReport.contains("~/Desktop/clip.mov"))
        #expect(!redactedReport.contains("alice"))
        #expect(!redactedReport.contains("bob"))
        #expect(!redactedReport.contains(uuid))

        let rawReport = DiagnosticsExporter.renderReport(snapshot, redactUserPaths: false)
        #expect(rawReport.contains("/Users/alice/Movies/source.mov"))
        #expect(rawReport.contains("/var/mobile/Containers/Data/Application/\(uuid)/Documents/in.pdf"))
        #expect(rawReport.contains("/Users/bob/Desktop/clip.mov"))
    }

    @Test func renderReportHandlesEmptyCollectionsGracefully() {
        let snapshot = DiagnosticsSnapshot(
            generatedAt: Date(timeIntervalSince1970: 1_700_003_000),
            appName: "Offline Studio",
            appVersion: "1.0",
            osVersion: "iOS 26.0"
        )

        let report = DiagnosticsExporter.renderReport(snapshot)
        #expect(report.contains("- Enabled Tools: None"))
        #expect(report.contains("- Disabled Tools: None"))
        #expect(report.contains("## Recent Errors (0)\n\nNone"))
        #expect(report.contains("## Recent Activities (0)\n\nNone"))
        #expect(report.contains("## Recent OSLog Entries (0)\n\nNone"))
    }

    @Test func collectRecentOSLogLinesRespectsMaxLinesAndAppLogExposesCategories() {
        #expect(!AppLog.subsystem.isEmpty)
        let loggers = [
            AppLog.queue,
            AppLog.settings,
            AppLog.hotkey,
            AppLog.updater,
            AppLog.permissions,
            AppLog.migration,
            AppLog.overlay,
            AppLog.diagnostics,
            AppLog.scripting,
            AppLog.logger(category: "custom"),
        ]
        #expect(loggers.count == 10)

        let empty = DiagnosticsExporter.collectRecentOSLogLines(subsystem: AppLog.subsystem, maxLines: 0)
        #expect(empty.isEmpty)

        let capped = DiagnosticsExporter.collectRecentOSLogLines(
            subsystem: AppLog.subsystem,
            maxLines: 5,
            lookbackSeconds: 60
        )
        #expect(capped.count <= 5)
    }
}
