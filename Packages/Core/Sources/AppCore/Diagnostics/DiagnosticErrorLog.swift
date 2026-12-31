import Foundation
import os

/// A single diagnostic error recorded by a tool or core subsystem.
public struct DiagnosticErrorEntry: Codable, Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let source: String
    public let message: String
    public let fileID: String
    public let function: String
    public let line: Int

    public init(
        id: UUID = UUID(),
        timestamp: Date = .now,
        source: String,
        message: String,
        fileID: String = #fileID,
        function: String = #function,
        line: Int = #line
    ) {
        self.id = id
        self.timestamp = timestamp
        self.source = source
        self.message = message
        self.fileID = fileID
        self.function = function
        self.line = line
    }

    /// Single-line human-readable representation including timestamp, source, message, and call site.
    public var formattedLine: String {
        let stamp = timestamp.formatted(.iso8601)
        return "[\(stamp)] [\(source)] \(message) (\(fileID):\(line) \(function))"
    }
}

extension Notification.Name {
    /// Posted whenever `DiagnosticErrorLog` records a new `DiagnosticErrorEntry`.
    public static let studioDidEncounterError = Notification.Name("AppCore.studioDidEncounterError")
}

/// Bounded, optionally persisted log of diagnostic errors recorded across tools and core services.
public actor DiagnosticErrorLog {
    public static let maxEntries = 200
    public static let entryUserInfoKey = "entry"

    private let fileURL: URL?
    private var storedEntries: [DiagnosticErrorEntry]

    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL
        if let fileURL {
            self.storedEntries = Self.loadEntries(from: fileURL)
        } else {
            self.storedEntries = []
        }
    }

    /// Records a diagnostic error, trims oldest entries beyond `maxEntries`, persists, logs, and notifies observers.
    @discardableResult
    public func record(
        source: String,
        message: String,
        fileID: String = #fileID,
        function: String = #function,
        line: Int = #line,
        now: Date = .now
    ) -> DiagnosticErrorEntry {
        let entry = DiagnosticErrorEntry(
            timestamp: now,
            source: source,
            message: message,
            fileID: fileID,
            function: function,
            line: line
        )
        storedEntries.insert(entry, at: 0)
        if storedEntries.count > Self.maxEntries {
            storedEntries.removeLast(storedEntries.count - Self.maxEntries)
        }
        persist()

        let location = "\(fileID):\(line) \(function)"
        AppLog.diagnostics.error(
            "[\(source, privacy: .public)] \(message, privacy: .private) (\(location, privacy: .public))"
        )
        NotificationCenter.default.post(
            name: .studioDidEncounterError,
            object: entry,
            userInfo: [Self.entryUserInfoKey: entry]
        )
        return entry
    }

    /// Returns recorded error entries ordered newest first.
    public func entries() -> [DiagnosticErrorEntry] {
        storedEntries
    }

    /// Removes all recorded entries and updates the backing file if persistence is enabled.
    public func clear() {
        storedEntries.removeAll()
        persist()
    }

    /// Formats all recorded entries as newline-delimited text, redacting user paths by default.
    public func formattedText(redactUserPaths: Bool = true) -> String {
        guard !storedEntries.isEmpty else { return "" }
        let raw = storedEntries.map(\.formattedLine).joined(separator: "\n")
        return redactUserPaths ? DiagnosticsExporter.redactPaths(in: raw) : raw
    }

    private func persist() {
        guard let fileURL else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(storedEntries) else { return }
        try? PrivateFileStore.write(data, to: fileURL)
    }

    private static func loadEntries(from url: URL) -> [DiagnosticErrorEntry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        guard let decoded = try? JSONDecoder().decode([DiagnosticErrorEntry].self, from: data) else {
            return []
        }
        if decoded.count > maxEntries {
            return Array(decoded.prefix(maxEntries))
        }
        return decoded
    }
}
