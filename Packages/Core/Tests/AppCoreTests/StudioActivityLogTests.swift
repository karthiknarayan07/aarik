import AppCore
import Foundation
import Testing

@MainActor
@Suite("StudioActivityLog")
struct StudioActivityLogTests {
    private struct SampleFailure: LocalizedError, Equatable {
        var errorDescription: String? { "Corrupt media stream" }
    }

    private func waitUntil(
        attempts: Int = 80,
        interval: Duration = .milliseconds(15),
        condition: () -> Bool
    ) async -> Bool {
        for _ in 0..<attempts {
            if condition() { return true }
            try? await Task.sleep(for: interval)
        }
        return condition()
    }

    @Test func beginCompleteAndFailTrackStatusSummaryDurationAndNewestFirstOrder() {
        let log = StudioActivityLog(lingerDuration: .milliseconds(50))
        let start = Date(timeIntervalSince1970: 1_700_000_000)

        let firstID = log.begin(owner: "convert", title: "Encode clip", detail: "4K to 1080p", now: start)
        #expect(log.entries.count == 1)
        #expect(log.entries[0].id == firstID)
        #expect(log.entries[0].status == .running)
        #expect(log.entries[0].finishedAt == nil)
        #expect(log.entries[0].durationSeconds == nil)
        #expect(log.activeBannerEntry?.id == firstID)

        log.complete(id: firstID, summary: "Saved 45 MB", now: start.addingTimeInterval(2.5))
        #expect(log.entries[0].status == .completed)
        #expect(log.entries[0].summary == "Saved 45 MB")
        #expect(log.entries[0].durationSeconds == 2.5)
        #expect(log.activeBannerEntry?.id == firstID)
        #expect(log.activeBannerEntry?.status == .completed)

        let secondID = log.begin(owner: "pdf", title: "Merge files", now: start.addingTimeInterval(3.0))
        log.fail(id: secondID, errorMessage: "Out of space", now: start.addingTimeInterval(4.25))

        #expect(log.entries.count == 2)
        #expect(log.entries[0].id == secondID)
        #expect(log.entries[0].status == .failed)
        #expect(log.entries[0].summary == "Out of space")
        #expect(log.entries[0].durationSeconds == 1.25)
        #expect(log.entries[1].id == firstID)
    }

    @Test func activeBannerLingersAfterCompletionThenClears() async {
        let log = StudioActivityLog(lingerDuration: .milliseconds(60))
        let id = log.begin(owner: "convert", title: "Fast task")
        log.complete(id: id, summary: "Done")

        #expect(log.activeBannerEntry?.id == id)
        #expect(log.activeBannerEntry?.status == .completed)

        let cleared = await waitUntil { log.activeBannerEntry == nil }
        #expect(cleared)
    }

    @Test func newActivityCancelsPreviousLingerTimer() async {
        let log = StudioActivityLog(lingerDuration: .milliseconds(60))
        let firstID = log.begin(owner: "queue", title: "First task")
        log.complete(id: firstID, summary: "Finished")
        #expect(log.activeBannerEntry?.id == firstID)

        let secondID = log.begin(owner: "queue", title: "Second task")
        #expect(log.activeBannerEntry?.id == secondID)

        try? await Task.sleep(for: .milliseconds(120))
        #expect(log.activeBannerEntry?.id == secondID)
        #expect(log.activeBannerEntry?.status == .running)
    }

    @Test func completingOneOfTwoRunningTasksKeepsRemainingRunningTaskInBanner() async {
        let log = StudioActivityLog(lingerDuration: .milliseconds(50))
        let firstID = log.begin(owner: "convert", title: "Long task")
        let secondID = log.begin(owner: "metadata", title: "Quick task")
        #expect(log.activeBannerEntry?.id == secondID)

        log.complete(id: secondID, summary: "Done")
        #expect(log.activeBannerEntry?.id == firstID)
        #expect(log.activeBannerEntry?.status == .running)

        log.complete(id: firstID, summary: "All done")
        #expect(log.activeBannerEntry?.id == firstID)
        #expect(log.activeBannerEntry?.status == .completed)

        let cleared = await waitUntil { log.activeBannerEntry == nil }
        #expect(cleared)
    }

    @Test func logActivityTracksSuccessAndRethrowsFailure() async {
        let log = StudioActivityLog(lingerDuration: .zero)

        let result = await log.logActivity(owner: "pdf", title: "Merge PDFs", detail: "3 files") {
            await Task.yield()
            return 42
        }
        #expect(result == 42)
        #expect(log.entries.count == 1)
        #expect(log.entries[0].owner == "pdf")
        #expect(log.entries[0].title == "Merge PDFs")
        #expect(log.entries[0].detail == "3 files")
        #expect(log.entries[0].status == .completed)
        #expect(log.entries[0].finishedAt != nil)

        await #expect(throws: SampleFailure.self) {
            try await log.logActivity(owner: "convert", title: "Decode frame") {
                await Task.yield()
                throw SampleFailure()
            }
        }
        #expect(log.entries.count == 2)
        #expect(log.entries[0].owner == "convert")
        #expect(log.entries[0].title == "Decode frame")
        #expect(log.entries[0].status == .failed)
        #expect(log.entries[0].summary == "Corrupt media stream")
        #expect(log.entries[0].finishedAt != nil)
    }

    @Test func prunesOldestEntriesBeyondMaxEntriesAndClearResetsState() {
        let log = StudioActivityLog(lingerDuration: .milliseconds(50))
        let overflow = 10
        let total = StudioActivityLog.maxEntries + overflow

        for index in 0..<total {
            let id = log.begin(owner: "queue", title: "Task #\(index)")
            log.complete(id: id)
        }

        #expect(log.entries.count == StudioActivityLog.maxEntries)
        #expect(log.entries.first?.title == "Task #\(total - 1)")
        #expect(log.entries.last?.title == "Task #\(overflow)")

        log.clear()
        #expect(log.entries.isEmpty)
        #expect(log.activeBannerEntry == nil)
    }

    @Test func formattedTextRedactsPathsByDefaultAndCanPreserveRawPaths() {
        let log = StudioActivityLog(lingerDuration: .zero)
        #expect(log.formattedText().isEmpty)

        let id = log.begin(owner: "convert", title: "Shrink", detail: "/Users/bob/Videos/clip.mov")
        log.complete(id: id, summary: "Wrote /Users/bob/Videos/clip-small.mov")

        let redacted = log.formattedText()
        #expect(redacted.contains("~/Videos/clip.mov"))
        #expect(redacted.contains("~/Videos/clip-small.mov"))
        #expect(!redacted.contains("bob"))

        let raw = log.formattedText(redactUserPaths: false)
        #expect(raw.contains("/Users/bob/Videos/clip.mov"))
        #expect(raw.contains("/Users/bob/Videos/clip-small.mov"))
    }
}
