import Foundation
import Observation

/// Lifecycle status of a tracked studio activity.
public enum StudioActivityStatus: String, Codable, Equatable, Hashable, Sendable {
    case running
    case completed
    case failed
}

/// Snapshot of a single studio activity from start through completion or failure.
public struct StudioActivityEntry: Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let owner: String
    public let title: String
    public let detail: String?
    public let startedAt: Date
    public var finishedAt: Date?
    public var status: StudioActivityStatus
    public var summary: String?

    public init(
        id: UUID = UUID(),
        owner: String,
        title: String,
        detail: String? = nil,
        startedAt: Date = .now,
        finishedAt: Date? = nil,
        status: StudioActivityStatus = .running,
        summary: String? = nil
    ) {
        self.id = id
        self.owner = owner
        self.title = title
        self.detail = detail
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.status = status
        self.summary = summary
    }

    /// Elapsed duration in seconds once the activity finishes, or `nil` while still running.
    public var durationSeconds: TimeInterval? {
        guard let finishedAt else { return nil }
        return max(0, finishedAt.timeIntervalSince(startedAt))
    }

    /// Single-line human-readable representation for diagnostics output.
    public var formattedLine: String {
        let stamp = startedAt.formatted(.iso8601)
        var parts: [String] = ["[\(stamp)]", "[\(status.rawValue)]", "[\(owner)]", title]
        if let detail, !detail.isEmpty {
            parts.append("(\(detail))")
        }
        if let summary, !summary.isEmpty {
            parts.append("— \(summary)")
        }
        if let durationSeconds {
            let formatted = String(
                format: "%.2fs",
                locale: Locale(identifier: "en_US_POSIX"),
                durationSeconds
            )
            parts.append("[\(formatted)]")
        }
        return parts.joined(separator: " ")
    }
}

/// Observable activity feed that keeps completed banner items visible for `lingerDuration`.
@MainActor
@Observable
public final class StudioActivityLog {
    public static let maxEntries = 500
    public static let defaultLingerDuration: Duration = .seconds(2)

    public private(set) var entries: [StudioActivityEntry] = []
    public private(set) var activeBannerEntry: StudioActivityEntry?

    @ObservationIgnored private let lingerDuration: Duration
    @ObservationIgnored private var lingerTask: Task<Void, Never>?

    public init(lingerDuration: Duration = StudioActivityLog.defaultLingerDuration) {
        self.lingerDuration = lingerDuration
    }

    /// Starts tracking a new running activity and displays it in `activeBannerEntry`.
    @discardableResult
    public func begin(
        owner: String,
        title: String,
        detail: String? = nil,
        now: Date = .now
    ) -> UUID {
        let entry = StudioActivityEntry(
            owner: owner,
            title: title,
            detail: detail,
            startedAt: now,
            status: .running
        )
        entries.insert(entry, at: 0)
        if entries.count > Self.maxEntries {
            entries.removeLast(entries.count - Self.maxEntries)
        }
        cancelLinger()
        activeBannerEntry = entry
        return entry.id
    }

    /// Marks the activity identified by `id` as completed and updates the banner linger state.
    public func complete(id: UUID, summary: String? = nil, now: Date = .now) {
        finish(id: id, status: .completed, summary: summary, now: now)
    }

    /// Marks the activity identified by `id` as failed and updates the banner linger state.
    public func fail(id: UUID, errorMessage: String, now: Date = .now) {
        finish(id: id, status: .failed, summary: errorMessage, now: now)
    }

    /// Wraps an asynchronous operation in `begin` and `complete` or `fail`, rethrowing any error.
    public func logActivity<T>(
        owner: String,
        title: String,
        detail: String? = nil,
        operation: () async throws -> T
    ) async rethrows -> T {
        let id = begin(owner: owner, title: title, detail: detail)
        do {
            let result = try await operation()
            complete(id: id)
            return result
        } catch {
            fail(id: id, errorMessage: error.localizedDescription)
            throw error
        }
    }

    /// Clears all recorded activities and dismisses any active or lingering banner entry.
    public func clear() {
        cancelLinger()
        entries.removeAll()
        activeBannerEntry = nil
    }

    /// Formats all recorded activities as newline-delimited text, redacting user paths by default.
    public func formattedText(redactUserPaths: Bool = true) -> String {
        guard !entries.isEmpty else { return "" }
        let raw = entries.map(\.formattedLine).joined(separator: "\n")
        return redactUserPaths ? DiagnosticsExporter.redactPaths(in: raw) : raw
    }

    private func finish(id: UUID, status: StudioActivityStatus, summary: String?, now: Date) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].finishedAt = now
        entries[index].status = status
        entries[index].summary = summary
        let updated = entries[index]

        if let running = entries.first(where: { $0.status == .running }) {
            cancelLinger()
            activeBannerEntry = running
            return
        }

        activeBannerEntry = updated
        scheduleLingerDismissal(for: updated.id)
    }

    private func cancelLinger() {
        lingerTask?.cancel()
        lingerTask = nil
    }

    private func scheduleLingerDismissal(for finishedID: UUID) {
        cancelLinger()
        guard lingerDuration > .zero else {
            activeBannerEntry = nil
            return
        }
        let delay = lingerDuration
        lingerTask = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            if self.activeBannerEntry?.id == finishedID, self.activeBannerEntry?.status != .running {
                self.activeBannerEntry = nil
            }
            self.lingerTask = nil
        }
    }
}
