import Foundation
import Observation

/// One recorded tool output batch for quick access and re-opening across app surfaces.
public struct RecentOutputRecord: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let toolID: String
    public let actionTitle: String
    public let outputPaths: [String]
    public let inputCount: Int
    public let bytesSaved: Int64
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        toolID: String,
        actionTitle: String,
        outputPaths: [String],
        inputCount: Int = 1,
        bytesSaved: Int64 = 0,
        timestamp: Date = .now
    ) {
        self.id = id
        self.toolID = toolID
        self.actionTitle = actionTitle
        self.outputPaths = outputPaths
        self.inputCount = inputCount
        self.bytesSaved = bytesSaved
        self.timestamp = timestamp
    }

    public var outputURLs: [URL] {
        outputPaths.map { URL(filePath: $0) }
    }
}

/// Persists recent tool output batches newest-first so users can inspect or reveal outputs later.
@MainActor
@Observable
public final class RecentOutputsStore {
    private enum Keys {
        static let entries = "recentOutputs.entries"
    }

    public static let maxEntries = 40

    @ObservationIgnored private let defaults: UserDefaults

    public private(set) var entries: [RecentOutputRecord]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Keys.entries),
            let decoded = try? JSONDecoder().decode([RecentOutputRecord].self, from: data)
        {
            self.entries = Array(decoded.prefix(Self.maxEntries))
        } else {
            self.entries = []
        }
    }

    public func record(
        toolID: String,
        actionTitle: String,
        outputs: [URL],
        inputCount: Int = 1,
        bytesSaved: Int64 = 0,
        at date: Date = .now
    ) {
        let record = RecentOutputRecord(
            toolID: toolID,
            actionTitle: actionTitle,
            outputPaths: outputs.map { $0.path(percentEncoded: false) },
            inputCount: inputCount,
            bytesSaved: bytesSaved,
            timestamp: date
        )
        entries.insert(record, at: 0)
        if entries.count > Self.maxEntries {
            entries = Array(entries.prefix(Self.maxEntries))
        }
        persist()
    }

    public func remove(id: UUID) {
        let before = entries.count
        entries.removeAll { $0.id == id }
        if entries.count != before {
            persist()
        }
    }

    public func clear() {
        entries = []
        defaults.removeObject(forKey: Keys.entries)
    }

    public func existingURLs(for record: RecentOutputRecord, fileManager: FileManager = .default) -> [URL] {
        record.outputURLs.filter { fileManager.fileExists(atPath: $0.path(percentEncoded: false)) }
    }

    public func allExistingURLs(fileManager: FileManager = .default) -> [URL] {
        var seen: Set<String> = []
        var result: [URL] = []
        for record in entries {
            for url in existingURLs(for: record, fileManager: fileManager) {
                let path = url.standardizedFileURL.path(percentEncoded: false)
                if seen.insert(path).inserted {
                    result.append(url)
                }
            }
        }
        return result
    }

    public func contains(url: URL) -> Bool {
        let target = url.standardizedFileURL.path(percentEncoded: false)
        return entries.contains { record in
            record.outputURLs.contains { $0.standardizedFileURL.path(percentEncoded: false) == target }
        }
    }

    public func containsAnyFile(in directory: URL) -> Bool {
        let base = directory.standardizedFileURL.path(percentEncoded: false)
        let prefix = base.hasSuffix("/") ? base : base + "/"
        return entries.contains { record in
            record.outputURLs.contains {
                let path = $0.standardizedFileURL.path(percentEncoded: false)
                return path == base || path.hasPrefix(prefix)
            }
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: Keys.entries)
        }
    }
}
