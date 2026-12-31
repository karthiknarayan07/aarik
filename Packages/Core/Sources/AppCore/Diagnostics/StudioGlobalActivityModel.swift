import Foundation
import Observation

/// Execution state of a task tracked by `StudioGlobalActivityModel`.
public enum StudioTaskState: String, Equatable, Hashable, Sendable {
    case running
    case paused
    case completed
    case failed

    /// Returns `true` while the task is actively running or paused.
    public var isActive: Bool {
        self == .running || self == .paused
    }

    /// Returns `true` once the task has finished with either completion or failure.
    public var isFinished: Bool {
        self == .completed || self == .failed
    }
}

/// Unified snapshot of a background or foreground studio task from any tool or queue.
public struct StudioGlobalTask: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let source: String
    public let title: String
    public let detail: String?
    public let progress: Double?
    public let state: StudioTaskState
    public let outputURLs: [URL]
    public let timestamp: Date

    public init(
        id: String = UUID().uuidString,
        source: String,
        title: String,
        detail: String? = nil,
        progress: Double? = nil,
        state: StudioTaskState = .running,
        outputURLs: [URL] = [],
        timestamp: Date = .now
    ) {
        self.id = id
        self.source = source
        self.title = title
        self.detail = detail
        self.progress = Self.clampProgress(progress)
        self.state = state
        self.outputURLs = outputURLs
        self.timestamp = timestamp
    }

    /// Clamps a progress fraction into `0...1`, returning `nil` for `nil` or `NaN`.
    public static func clampProgress(_ value: Double?) -> Double? {
        guard let value, !value.isNaN else { return nil }
        return min(max(value, 0), 1)
    }
}

/// Aggregated counts, progress, and pill headline computed across all studio tasks.
public struct StudioActivitySummary: Equatable, Sendable {
    public let activeCount: Int
    public let pausedCount: Int
    public let completedCount: Int
    public let failedCount: Int
    public let overallProgress: Double?
    public let headline: String

    public init(
        activeCount: Int = 0,
        pausedCount: Int = 0,
        completedCount: Int = 0,
        failedCount: Int = 0,
        overallProgress: Double? = nil,
        headline: String = "Studio Activity"
    ) {
        self.activeCount = activeCount
        self.pausedCount = pausedCount
        self.completedCount = completedCount
        self.failedCount = failedCount
        self.overallProgress = StudioGlobalTask.clampProgress(overallProgress)
        self.headline = headline
    }

    /// Returns `true` when at least one task is running or paused.
    public var hasActiveWork: Bool {
        activeCount > 0 || pausedCount > 0
    }
}

/// Unified observable activity model powering the floating studio pill and multi-tool drawer.
@MainActor
@Observable
public final class StudioGlobalActivityModel {
    public static let maxFinishedHistory = 20
    public static let defaultRecentLingerInterval: TimeInterval = 5
    public static let queueSource = "Queue"
    public static let studioLogSource = "Studio"

    public private(set) var tasks: [StudioGlobalTask] = []
    public var isDrawerPresented = false
    public var isQueuePaused = false
    public var hasRecentBadge = false
    public var linkedActivityLog: StudioActivityLog?

    @ObservationIgnored private let recentLingerInterval: TimeInterval

    public init(
        linkedActivityLog: StudioActivityLog? = nil,
        recentLingerInterval: TimeInterval = StudioGlobalActivityModel.defaultRecentLingerInterval
    ) {
        self.linkedActivityLog = linkedActivityLog
        self.recentLingerInterval = max(0, recentLingerInterval)
    }

    /// Computed summary combining direct tasks with any entries from `linkedActivityLog`.
    public var summary: StudioActivitySummary {
        Self.summarize(effectiveTasks)
    }

    /// Currently running or paused tasks across all studio sources.
    public var activeTasks: [StudioGlobalTask] {
        effectiveTasks.filter { $0.state.isActive }
    }

    /// Completed or failed tasks kept in recent history.
    public var recentCompletedTasks: [StudioGlobalTask] {
        effectiveTasks.filter { $0.state.isFinished }
    }

    /// Returns `true` when at least one running or paused task belongs to the media queue.
    public var hasQueueTasks: Bool {
        effectiveTasks.contains { $0.source == Self.queueSource && $0.state.isActive }
    }

    /// Controls visibility of the floating activity pill based on live work, recent completions, or badge state.
    public var shouldShowPill: Bool {
        shouldShowPill(at: .now)
    }

    /// Deterministic visibility check evaluated against `referenceDate` for testing and clock-driven updates.
    public func shouldShowPill(at referenceDate: Date) -> Bool {
        if isDrawerPresented || summary.hasActiveWork || hasRecentBadge {
            return true
        }
        if linkedActivityLog?.activeBannerEntry != nil {
            return true
        }
        guard recentLingerInterval > 0 else {
            return false
        }
        return recentCompletedTasks.contains { task in
            let elapsed = referenceDate.timeIntervalSince(task.timestamp)
            return elapsed >= -1 && elapsed <= recentLingerInterval
        }
    }

    /// Replaces tasks whose `source == "Queue"` without disturbing tasks from other studio tools.
    public func syncQueueTasks(_ queueTasks: [StudioGlobalTask], isPaused: Bool = false) {
        isQueuePaused = isPaused
        let preserved = tasks.filter { $0.source != Self.queueSource }

        var seenIDs: Set<String> = []
        var normalizedQueue: [StudioGlobalTask] = []
        normalizedQueue.reserveCapacity(queueTasks.count)
        for task in queueTasks {
            guard seenIDs.insert(task.id).inserted else { continue }
            if task.source == Self.queueSource {
                normalizedQueue.append(task)
            } else {
                normalizedQueue.append(
                    StudioGlobalTask(
                        id: task.id,
                        source: Self.queueSource,
                        title: task.title,
                        detail: task.detail,
                        progress: task.progress,
                        state: task.state,
                        outputURLs: task.outputURLs,
                        timestamp: task.timestamp
                    )
                )
            }
        }

        tasks = normalizedQueue + preserved
        trimFinishedHistory()
    }

    /// Updates an existing task in place by `id` or inserts a new task at the front, capping finished history at 20.
    public func upsertTask(_ task: StudioGlobalTask) {
        if let index = tasks.firstIndex(where: { $0.id == task.id }) {
            tasks[index] = task
        } else {
            tasks.insert(task, at: 0)
        }
        trimFinishedHistory()
    }

    /// Merges `StudioActivityLog` entries as `source: "Studio"` tasks without creating duplicate IDs.
    public func syncFromActivityLog(_ entries: [StudioActivityEntry]) {
        var seenIDs: Set<String> = []
        var uniqueEntries: [StudioActivityEntry] = []
        uniqueEntries.reserveCapacity(entries.count)
        for entry in entries {
            let id = entry.id.uuidString
            if seenIDs.insert(id).inserted {
                uniqueEntries.append(entry)
            }
        }

        for entry in uniqueEntries.reversed() {
            upsertTask(Self.task(from: entry))
        }
    }

    /// Removes completed and failed tasks while keeping running and paused work intact.
    public func removeFinishedTasks() {
        tasks.removeAll { $0.state.isFinished }
        hasRecentBadge = false
    }

    /// Removes all tracked tasks and resets queue pause and badge flags.
    public func clearAll() {
        tasks.removeAll()
        isQueuePaused = false
        hasRecentBadge = false
    }

    /// Converts a `StudioActivityEntry` into a `StudioGlobalTask` tagged with `source: "Studio"`.
    public static func task(from entry: StudioActivityEntry) -> StudioGlobalTask {
        let state: StudioTaskState =
            switch entry.status {
            case .running: .running
            case .completed: .completed
            case .failed: .failed
            }

        let summaryText = entry.summary?.trimmingCharacters(in: .whitespacesAndNewlines)
        let detailText = entry.detail?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedDetail: String? =
            if let summaryText, !summaryText.isEmpty {
                summaryText
            } else if let detailText, !detailText.isEmpty {
                detailText
            } else {
                nil
            }

        return StudioGlobalTask(
            id: entry.id.uuidString,
            source: studioLogSource,
            title: entry.title,
            detail: resolvedDetail,
            progress: state == .completed ? 1.0 : nil,
            state: state,
            outputURLs: [],
            timestamp: entry.finishedAt ?? entry.startedAt
        )
    }

    /// Computes counts, clamped average running progress, and a concise pill headline for `tasks`.
    public static func summarize(_ tasks: [StudioGlobalTask]) -> StudioActivitySummary {
        var runningTasks: [StudioGlobalTask] = []
        var pausedCount = 0
        var completedCount = 0
        var failedCount = 0

        for task in tasks {
            switch task.state {
            case .running:
                runningTasks.append(task)
            case .paused:
                pausedCount += 1
            case .completed:
                completedCount += 1
            case .failed:
                failedCount += 1
            }
        }

        let activeCount = runningTasks.count
        let progressValues = runningTasks.compactMap { StudioGlobalTask.clampProgress($0.progress) }
        let overallProgress: Double? =
            if progressValues.isEmpty {
                nil
            } else {
                StudioGlobalTask.clampProgress(
                    progressValues.reduce(0, +) / Double(progressValues.count)
                )
            }

        let headline = makeHeadline(
            runningTasks: runningTasks,
            pausedCount: pausedCount,
            completedCount: completedCount,
            failedCount: failedCount
        )

        return StudioActivitySummary(
            activeCount: activeCount,
            pausedCount: pausedCount,
            completedCount: completedCount,
            failedCount: failedCount,
            overallProgress: overallProgress,
            headline: headline
        )
    }

    private var effectiveTasks: [StudioGlobalTask] {
        guard let linkedActivityLog else { return tasks }
        let logEntries = linkedActivityLog.entries
        guard !logEntries.isEmpty else { return tasks }

        var knownIDs = Set(tasks.map(\.id))
        var merged = tasks
        var finishedCount = tasks.reduce(into: 0) { count, task in
            if task.state.isFinished { count += 1 }
        }

        for entry in logEntries {
            let mapped = Self.task(from: entry)
            guard knownIDs.insert(mapped.id).inserted else { continue }
            if mapped.state.isFinished {
                guard finishedCount < Self.maxFinishedHistory else { continue }
                finishedCount += 1
            }
            merged.append(mapped)
        }
        return merged
    }

    private func trimFinishedHistory() {
        let finishedIndices = tasks.indices.filter { tasks[$0].state.isFinished }
        guard finishedIndices.count > Self.maxFinishedHistory else { return }

        let sortedToKeep = finishedIndices.sorted { lhs, rhs in
            let leftDate = tasks[lhs].timestamp
            let rightDate = tasks[rhs].timestamp
            if leftDate != rightDate {
                return leftDate > rightDate
            }
            return lhs < rhs
        }
        let dropIndices = Set(sortedToKeep.dropFirst(Self.maxFinishedHistory))
        tasks = tasks.enumerated().compactMap { index, task in
            dropIndices.contains(index) ? nil : task
        }
    }

    private static func makeHeadline(
        runningTasks: [StudioGlobalTask],
        pausedCount: Int,
        completedCount: Int,
        failedCount: Int
    ) -> String {
        if runningTasks.count == 1 {
            let title = runningTasks[0].title.trimmingCharacters(in: .whitespacesAndNewlines)
            return title.isEmpty ? "1 Task Running" : title
        }
        if runningTasks.count > 1 {
            return "\(runningTasks.count) Tasks Running"
        }
        if pausedCount == 1 {
            return "1 Task Paused"
        }
        if pausedCount > 1 {
            return "\(pausedCount) Tasks Paused"
        }
        let finishedCount = completedCount + failedCount
        if completedCount > 0 {
            return "Finished · \(finishedCount) Recent"
        }
        if failedCount == 1 {
            return "1 Task Failed"
        }
        if failedCount > 1 {
            return "\(failedCount) Tasks Failed"
        }
        return "Studio Activity"
    }
}
