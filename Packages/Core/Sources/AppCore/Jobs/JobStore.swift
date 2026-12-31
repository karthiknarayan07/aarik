import Foundation

/// Persists the job list as `jobs.json` inside a directory, written atomically.
public struct JobStore: Sendable {
    public let directory: URL
    /// Moves an unreadable file aside; a seam so tests can make that fail.
    var moveItem: @Sendable (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) }
    /// Writes a non-destructive `.corrupt` backup copy when only some entries fail to decode; a test seam.
    var writeBackup: @Sendable (Data, URL, URL) throws -> Void = { data, url, container in
        try PrivateFileStore.write(data, to: url, container: container)
    }

    public init(directory: URL) {
        self.directory = directory
    }

    var fileURL: URL { directory.appendingPathComponent("jobs.json") }

    /// What `loadReportingProblems` found.
    public struct Loaded: Sendable {
        public var jobs: [Job]
        /// Where an unreadable or partially corrupt `jobs.json` was moved or copied; nil if none was.
        public var setAside: URL?
        /// `jobs.json` exists but couldn't be read, or couldn't be moved or backed up: saving would overwrite jobs
        /// that may still be readable later, so nothing must be saved over it.
        public var mustNotSave = false
        /// Number of malformed entries skipped during fault-isolated decoding.
        public var droppedCount = 0
    }

    /// Returns the saved jobs, or an empty list if nothing readable is stored (an unreadable file is set aside).
    public func load() -> [Job] {
        loadReportingProblems().jobs
    }

    /// Loads the saved jobs with fault isolation per entry.
    ///
    /// A `jobs.json` that isn't a valid JSON array is moved to `jobs.json.corrupt-<timestamp>` rather than being
    /// overwritten by the next save, and the list starts empty. When only individual entries fail to decode, a
    /// non-destructive `jobs.json.corrupt-<timestamp>` copy of the raw data is preserved and all valid entries are
    /// returned. One that exists but can't be read (or can't be moved or backed up) is left alone and marked
    /// `mustNotSave`.
    public func loadReportingProblems() -> Loaded {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            let missing = !FileManager.default.fileExists(atPath: fileURL.path)
            return Loaded(jobs: [], setAside: nil, mustNotSave: !missing)
        }
        if let decoded = try? JSONDecoder().decode(LossyCodableArray<Job>.self, from: data) {
            guard decoded.droppedCount > 0 else {
                return Loaded(jobs: decoded.elements, setAside: nil)
            }
            if let aside = preserveCorruptCopy(of: data) {
                return Loaded(jobs: decoded.elements, setAside: aside, droppedCount: decoded.droppedCount)
            }
            return Loaded(jobs: decoded.elements, setAside: nil, mustNotSave: true, droppedCount: decoded.droppedCount)
        }
        let stamp = Self.corruptTimestamp()
        for suffix in [stamp, "\(stamp)-\(UUID().uuidString)"] {
            let aside = directory.appendingPathComponent("jobs.json.corrupt-\(suffix)")
            if (try? moveItem(fileURL, aside)) != nil {
                return Loaded(jobs: [], setAside: aside)
            }
        }
        return Loaded(jobs: [], setAside: nil, mustNotSave: true)
    }

    public func save(_ jobs: [Job]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try PrivateFileStore.write(encoder.encode(jobs), to: fileURL, container: directory)
    }

    private func preserveCorruptCopy(of data: Data) -> URL? {
        let stamp = Self.corruptTimestamp()
        for suffix in [stamp, "\(stamp)-\(UUID().uuidString)"] {
            let aside = directory.appendingPathComponent("jobs.json.corrupt-\(suffix)")
            guard !FileManager.default.fileExists(atPath: aside.path) else { continue }
            if (try? writeBackup(data, aside, directory)) != nil {
                return aside
            }
        }
        return nil
    }

    private static func corruptTimestamp() -> String {
        Date().formatted(.iso8601.dateSeparator(.omitted).timeSeparator(.omitted))
    }
}
