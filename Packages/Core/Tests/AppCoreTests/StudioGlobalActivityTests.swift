import AppCore
import Foundation
import Testing

@MainActor
@Suite("StudioGlobalActivity")
struct StudioGlobalActivityTests {
    @Test func summarizeComputesCountsRunningAverageClampedProgressAndHeadlines() {
        let empty = StudioGlobalActivityModel.summarize([])
        #expect(empty.activeCount == 0)
        #expect(empty.pausedCount == 0)
        #expect(empty.completedCount == 0)
        #expect(empty.failedCount == 0)
        #expect(empty.overallProgress == nil)
        #expect(empty.headline == "Studio Activity")
        #expect(!empty.hasActiveWork)

        let singleRunning = StudioGlobalActivityModel.summarize([
            StudioGlobalTask(
                id: "pdf-1",
                source: "PDF",
                title: "Merge Quarterly Packet",
                progress: 1.4,
                state: .running
            ),
            StudioGlobalTask(
                id: "done-1",
                source: "File Lab",
                title: "Archive Logs",
                progress: 0.1,
                state: .completed
            ),
        ])
        #expect(singleRunning.activeCount == 1)
        #expect(singleRunning.completedCount == 1)
        #expect(singleRunning.overallProgress == 1.0)
        #expect(singleRunning.headline == "Merge Quarterly Packet")
        #expect(singleRunning.hasActiveWork)

        let mixed = StudioGlobalActivityModel.summarize([
            StudioGlobalTask(id: "r1", source: "Queue", title: "Clip A", progress: -0.25, state: .running),
            StudioGlobalTask(id: "r2", source: "PDF", title: "OCR Batch", progress: 0.5, state: .running),
            StudioGlobalTask(id: "r3", source: "Continuity", title: "Air Transfer", progress: nil, state: .running),
            StudioGlobalTask(id: "p1", source: "Queue", title: "Clip B", progress: 0.9, state: .paused),
            StudioGlobalTask(id: "c1", source: "Recipes", title: "Step 1", progress: 1.0, state: .completed),
            StudioGlobalTask(id: "f1", source: "File Lab", title: "Checksum", progress: 0.2, state: .failed),
        ])
        #expect(mixed.activeCount == 3)
        #expect(mixed.pausedCount == 1)
        #expect(mixed.completedCount == 1)
        #expect(mixed.failedCount == 1)
        // Only running tasks with non-nil progress contribute: clamped(-0.25) = 0.0 and 0.5 -> average 0.25.
        #expect(mixed.overallProgress == 0.25)
        #expect(mixed.headline == "3 Tasks Running")
        #expect(mixed.hasActiveWork)

        let pausedOnly = StudioGlobalActivityModel.summarize([
            StudioGlobalTask(id: "p1", source: "Queue", title: "Clip B", progress: 0.6, state: .paused)
        ])
        #expect(pausedOnly.activeCount == 0)
        #expect(pausedOnly.pausedCount == 1)
        #expect(pausedOnly.overallProgress == nil)
        #expect(pausedOnly.headline == "1 Task Paused")
        #expect(pausedOnly.hasActiveWork)

        let finishedOnly = StudioGlobalActivityModel.summarize([
            StudioGlobalTask(id: "c1", source: "PDF", title: "Export A", state: .completed),
            StudioGlobalTask(id: "c2", source: "File Lab", title: "Rename B", state: .completed),
            StudioGlobalTask(id: "f1", source: "Continuity", title: "Send C", state: .failed),
        ])
        #expect(finishedOnly.activeCount == 0)
        #expect(finishedOnly.pausedCount == 0)
        #expect(finishedOnly.completedCount == 2)
        #expect(finishedOnly.failedCount == 1)
        #expect(finishedOnly.overallProgress == nil)
        #expect(finishedOnly.headline == "Finished · 3 Recent")
        #expect(!finishedOnly.hasActiveWork)

        let nanTask = StudioGlobalTask(id: "nan", source: "Queue", title: "Verify", progress: .nan, state: .running)
        #expect(nanTask.progress == nil)
    }

    @Test func syncQueueTasksReplacesOnlyQueueSourceAndPreservesOtherTools() {
        let model = StudioGlobalActivityModel()
        let pdfTask = StudioGlobalTask(id: "pdf-1", source: "PDF", title: "OCR Invoice", progress: 0.4, state: .running)
        let continuityTask = StudioGlobalTask(
            id: "drop-1",
            source: "Continuity",
            title: "Receive Clips",
            progress: 0.8,
            state: .running
        )
        let initialQueueTask = StudioGlobalTask(
            id: "queue-old",
            source: "Queue",
            title: "Old Queue Item",
            progress: 0.2,
            state: .running
        )

        model.upsertTask(pdfTask)
        model.upsertTask(continuityTask)
        model.upsertTask(initialQueueTask)
        #expect(model.tasks.count == 3)

        let replacementQueueTasks = [
            StudioGlobalTask(
                id: "queue-new-1",
                source: "Queue",
                title: "Queue Item 1",
                progress: 0.5,
                state: .paused
            ),
            StudioGlobalTask(
                id: "queue-new-2",
                source: "Queue",
                title: "Queue Item 2",
                progress: 0.1,
                state: .paused
            ),
        ]
        model.syncQueueTasks(replacementQueueTasks, isPaused: true)

        #expect(model.isQueuePaused)
        #expect(model.tasks.count == 4)
        #expect(!model.tasks.contains { $0.id == "queue-old" })
        #expect(model.tasks.filter { $0.source == "Queue" }.map(\.id) == ["queue-new-1", "queue-new-2"])
        #expect(model.tasks.contains { $0.id == "pdf-1" && $0.source == "PDF" })
        #expect(model.tasks.contains { $0.id == "drop-1" && $0.source == "Continuity" })

        model.syncQueueTasks([], isPaused: false)
        #expect(!model.isQueuePaused)
        #expect(model.tasks.filter { $0.source == "Queue" }.isEmpty)
        #expect(model.tasks.count == 2)
        #expect(model.tasks.contains { $0.id == "pdf-1" })
        #expect(model.tasks.contains { $0.id == "drop-1" })
    }

    @Test func upsertTaskUpdatesInPlaceAndCapsFinishedHistoryAtTwenty() {
        let model = StudioGlobalActivityModel()
        let baseDate = Date(timeIntervalSince1970: 1_750_000_000)

        model.upsertTask(
            StudioGlobalTask(
                id: "active-1",
                source: "PDF",
                title: "Index Document",
                progress: 0.3,
                state: .running,
                timestamp: baseDate
            )
        )
        model.upsertTask(
            StudioGlobalTask(
                id: "active-1",
                source: "PDF",
                title: "Index Document",
                detail: "Page 12 of 20",
                progress: 0.6,
                state: .running,
                timestamp: baseDate.addingTimeInterval(1)
            )
        )

        #expect(model.tasks.count == 1)
        #expect(model.tasks[0].detail == "Page 12 of 20")
        #expect(model.tasks[0].progress == 0.6)

        for index in 0..<25 {
            model.upsertTask(
                StudioGlobalTask(
                    id: "done-\(index)",
                    source: "File Lab",
                    title: "Batch #\(index)",
                    state: index.isMultiple(of: 5) ? .failed : .completed,
                    timestamp: baseDate.addingTimeInterval(Double(index + 2))
                )
            )
        }

        #expect(model.activeTasks.count == 1)
        #expect(model.activeTasks[0].id == "active-1")
        #expect(model.recentCompletedTasks.count == StudioGlobalActivityModel.maxFinishedHistory)
        #expect(model.recentCompletedTasks.first?.id == "done-24")
        #expect(!model.recentCompletedTasks.contains { $0.id == "done-0" })
        #expect(!model.recentCompletedTasks.contains { $0.id == "done-4" })
    }

    @Test func syncFromActivityLogMapsStatesWithoutDuplicates() {
        let model = StudioGlobalActivityModel()
        model.upsertTask(
            StudioGlobalTask(id: "pdf-keep", source: "PDF", title: "Split Pages", progress: 0.5, state: .running)
        )

        let start = Date(timeIntervalSince1970: 1_750_001_000)
        let runningID = UUID()
        let completedID = UUID()
        let failedID = UUID()

        let firstSnapshot = [
            StudioActivityEntry(
                id: runningID,
                owner: "recipes",
                title: "Run Workflow",
                detail: "Step 1",
                startedAt: start,
                status: .running
            ),
            StudioActivityEntry(
                id: completedID,
                owner: "file-lab",
                title: "Verify Archive",
                detail: "12 files",
                startedAt: start.addingTimeInterval(-5),
                finishedAt: start.addingTimeInterval(-2),
                status: .completed,
                summary: "All verified"
            ),
            StudioActivityEntry(
                id: failedID,
                owner: "continuity",
                title: "Send Bundle",
                startedAt: start.addingTimeInterval(-10),
                finishedAt: start.addingTimeInterval(-8),
                status: .failed,
                summary: "Peer disconnected"
            ),
        ]

        model.syncFromActivityLog(firstSnapshot)
        #expect(model.tasks.count == 4)

        let runningTask = model.tasks.first { $0.id == runningID.uuidString }
        let completedTask = model.tasks.first { $0.id == completedID.uuidString }
        let failedTask = model.tasks.first { $0.id == failedID.uuidString }

        #expect(runningTask?.source == "Studio")
        #expect(runningTask?.state == .running)
        #expect(runningTask?.detail == "Step 1")
        #expect(completedTask?.source == "Studio")
        #expect(completedTask?.state == .completed)
        #expect(completedTask?.detail == "All verified")
        #expect(failedTask?.source == "Studio")
        #expect(failedTask?.state == .failed)
        #expect(failedTask?.detail == "Peer disconnected")

        // Re-syncing the same IDs with updated state must update in place without duplicating.
        let updatedSnapshot = [
            StudioActivityEntry(
                id: runningID,
                owner: "recipes",
                title: "Run Workflow",
                detail: "Step 1",
                startedAt: start,
                finishedAt: start.addingTimeInterval(3),
                status: .completed,
                summary: "Completed 3 steps"
            ),
            firstSnapshot[1],
            firstSnapshot[2],
        ]

        model.syncFromActivityLog(updatedSnapshot)
        #expect(model.tasks.count == 4)
        let updatedTask = model.tasks.first { $0.id == runningID.uuidString }
        #expect(updatedTask?.state == .completed)
        #expect(updatedTask?.detail == "Completed 3 steps")
        #expect(model.tasks.contains { $0.id == "pdf-keep" && $0.source == "PDF" })
    }

    @Test func removeFinishedTasksRetainsActiveAndPausedAndVisibilityTracksLinger() {
        let baseDate = Date(timeIntervalSince1970: 1_750_002_000)
        let model = StudioGlobalActivityModel(recentLingerInterval: 5)

        #expect(!model.shouldShowPill(at: baseDate))

        model.upsertTask(
            StudioGlobalTask(
                id: "run-1",
                source: "Queue",
                title: "Active Job",
                progress: 0.4,
                state: .running,
                timestamp: baseDate
            )
        )
        model.upsertTask(
            StudioGlobalTask(
                id: "pause-1",
                source: "Queue",
                title: "Paused Job",
                progress: 0.2,
                state: .paused,
                timestamp: baseDate
            )
        )
        model.upsertTask(
            StudioGlobalTask(
                id: "done-1",
                source: "PDF",
                title: "Finished PDF",
                state: .completed,
                timestamp: baseDate
            )
        )
        model.upsertTask(
            StudioGlobalTask(
                id: "fail-1",
                source: "Continuity",
                title: "Failed Transfer",
                state: .failed,
                timestamp: baseDate
            )
        )

        #expect(model.shouldShowPill(at: baseDate.addingTimeInterval(30)))

        model.removeFinishedTasks()
        #expect(model.tasks.count == 2)
        #expect(model.tasks.allSatisfy { $0.state.isActive })
        #expect(model.recentCompletedTasks.isEmpty)

        model.clearAll()
        #expect(model.tasks.isEmpty)
        #expect(!model.shouldShowPill(at: baseDate))

        model.upsertTask(
            StudioGlobalTask(
                id: "recent-1",
                source: "File Lab",
                title: "Rename Folder",
                state: .completed,
                timestamp: baseDate
            )
        )
        #expect(model.shouldShowPill(at: baseDate.addingTimeInterval(3)))
        #expect(!model.shouldShowPill(at: baseDate.addingTimeInterval(10)))

        model.hasRecentBadge = true
        #expect(model.shouldShowPill(at: baseDate.addingTimeInterval(10)))
    }
}
