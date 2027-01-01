import AppCore
import AppServices
import CoreGraphics
import Foundation
import LocalLibrary
import MediaEngine
import PhotosLibrary
import Testing

@testable import Convert

/// Verifies enqueue feedback emission, queue navigation hooks, select-mode cleanup, per-item live job status, and
/// inline active queue summaries on `ConvertModel`.
@MainActor
@Suite struct ConvertEnqueueFeedbackTests {
    private struct Rig {
        let model: ConvertModel
        let directory: URL
        func cleanUp() { try? FileManager.default.removeItem(at: directory) }
    }

    private actor GatedRunner: JobRunner {
        private let outcome: JobState
        private let reportedProgress: Double
        private let reportedPhase: String?
        private var waiters: [CheckedContinuation<Void, Never>] = []
        private var isReleased = false

        init(outcome: JobState, progress: Double = 0.42, phase: String? = "Converting…") {
            self.outcome = outcome
            self.reportedProgress = progress
            self.reportedPhase = phase
        }

        func release() {
            isReleased = true
            let pending = waiters
            waiters = []
            for waiter in pending { waiter.resume() }
        }

        func run(_ job: Job, progress: @escaping @Sendable (Double) -> Void) async throws -> JobState {
            try await run(job, progress: progress, phase: { _ in })
        }

        func run(
            _ job: Job,
            progress: @escaping @Sendable (Double) -> Void,
            phase: @escaping @Sendable (String?) -> Void
        ) async throws -> JobState {
            if let reportedPhase { phase(reportedPhase) }
            progress(reportedProgress)
            if !isReleased {
                await withCheckedContinuation { continuation in
                    waiters.append(continuation)
                }
            }
            return outcome
        }
    }

    private func rig(
        assets: [PhotoAsset]? = nil,
        autoStartDefault: Bool = false
    ) async throws -> Rig {
        let directory = URL.temporaryDirectory.appending(
            path: "enqueue-feedback-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let modified = Date(timeIntervalSince1970: 1_700_000_000)
        let resolvedAssets =
            assets ?? [
                PhotoAsset(
                    id: "A/L0/001", creationDate: modified, location: nil,
                    pixelSize: CGSize(width: 3840, height: 2160), duration: 30,
                    originalFileName: "Beach.MOV", originalByteSize: 900_000_000, modificationDate: modified)
            ]
        let suite = UserDefaults(suiteName: "ConvertEnqueueFeedbackTests-\(UUID().uuidString)")!
        let services = AppServices(
            directory: directory, defaults: suite, photoStore: FakePhotoStore(assets: resolvedAssets),
            autoStartDefault: autoStartDefault)
        let model = ConvertModel(services: services)
        await model.start()
        await model.photos.start()
        await model.photos.waitUntilIdle()
        model.selection = .photosVideos
        model.photosBrowser.selection = Set(model.photos.items.map(\.id))
        try #require(model.canAddSelectionToQueue)
        return Rig(model: model, directory: directory)
    }

    private func settle(_ model: ConvertModel) async {
        await model.services.waitForQueueCommands()
        for _ in 0..<20 { await Task.yield() }
    }

    @Test func convertSelectionNowEmitsFeedbackOpensQueueAndClearsSelectMode() async throws {
        let rig = try await rig()
        defer { rig.cleanUp() }

        let runner = GatedRunner(
            outcome: .completed(
                JobOutcome(
                    output: PhotoAssetURL.url(for: "out/001"), bytesBefore: 1_000, bytesAfter: 400,
                    report: MetadataReport(), replacedOriginal: false)))
        rig.model.queue.register(runner, forToolID: ConvertTool.photosToolID)

        var received: [ConvertEnqueueFeedback] = []
        var openQueueCount = 0
        rig.model.host.onEnqueued = { received.append($0) }
        rig.model.host.openQueue = { openQueueCount += 1 }
        rig.model.isSelecting = true

        rig.model.convertSelectionNow()
        await settle(rig.model)

        let feedback = try #require(received.first)
        #expect(received.count == 1)
        #expect(rig.model.lastEnqueueFeedback == feedback)
        #expect(feedback.addedCount == 1)
        #expect(feedback.startedImmediately)
        #expect(feedback.alreadyQueued == 0)
        #expect(feedback.unreadable == 0)
        #expect(feedback.missing == 0)
        #expect(feedback.toastTitle == "Converting 1 item…")
        #expect(feedback.showsViewQueueAction)
        #expect(openQueueCount == 1)
        #expect(!rig.model.isSelecting)
        #expect(rig.model.photosBrowser.selection.isEmpty)

        await runner.release()
        await rig.model.prepareForTermination()
    }

    @Test func addToQueueEmitsFeedbackDoesNotOpenQueueAndClearsSelectMode() async throws {
        let rig = try await rig()
        defer { rig.cleanUp() }

        var received: [ConvertEnqueueFeedback] = []
        var openQueueCount = 0
        rig.model.host.onEnqueued = { received.append($0) }
        rig.model.host.openQueue = { openQueueCount += 1 }
        rig.model.isSelecting = true

        rig.model.requestAddSelectionToQueue(startsQueue: false)
        await settle(rig.model)

        let feedback = try #require(received.first)
        #expect(received.count == 1)
        #expect(rig.model.lastEnqueueFeedback == feedback)
        #expect(feedback.addedCount == 1)
        #expect(!feedback.startedImmediately)
        #expect(feedback.alreadyQueued == 0)
        #expect(feedback.toastTitle == "Added 1 item to Queue")
        #expect(feedback.showsViewQueueAction)
        #expect(openQueueCount == 0)
        #expect(!rig.model.isSelecting)
        #expect(rig.model.photosBrowser.selection.isEmpty)

        await rig.model.prepareForTermination()
    }

    @Test func duplicateAddReportsAlreadyQueuedWithoutOpeningQueue() async throws {
        let rig = try await rig()
        defer { rig.cleanUp() }

        let runner = GatedRunner(
            outcome: .completed(
                JobOutcome(
                    output: PhotoAssetURL.url(for: "out/001"), bytesBefore: 1_000, bytesAfter: 400,
                    report: MetadataReport(), replacedOriginal: false)))
        rig.model.queue.register(runner, forToolID: ConvertTool.photosToolID)

        var received: [ConvertEnqueueFeedback] = []
        var openQueueCount = 0
        rig.model.host.onEnqueued = { received.append($0) }
        rig.model.host.openQueue = { openQueueCount += 1 }

        // First add leaves selection intact when not in multi-select mode.
        rig.model.requestAddSelectionToQueue(startsQueue: false)
        await settle(rig.model)
        #expect(received.count == 1)
        #expect(openQueueCount == 0)

        // Second add of the same item reports alreadyQueued and does not open the Queue.
        rig.model.requestAddSelectionToQueue(startsQueue: true)
        await settle(rig.model)

        #expect(received.count == 2)
        let duplicate = try #require(received.last)
        #expect(rig.model.lastEnqueueFeedback == duplicate)
        #expect(duplicate.addedCount == 0)
        #expect(!duplicate.startedImmediately)
        #expect(duplicate.alreadyQueued == 1)
        #expect(duplicate.toastTitle == "Already in Queue")
        #expect(duplicate.showsViewQueueAction)
        #expect(openQueueCount == 0)
        #expect(rig.model.alert != nil)

        await runner.release()
        await rig.model.prepareForTermination()
    }

    @Test func feedbackAndStatusHelpersFormatExpectedLabels() {
        let convertingOne = ConvertEnqueueFeedback(addedCount: 1, startedImmediately: true)
        #expect(convertingOne.toastTitle == "Converting 1 item…")
        #expect(convertingOne.showsViewQueueAction)

        let convertingMany = ConvertEnqueueFeedback(addedCount: 3, startedImmediately: true)
        #expect(convertingMany.toastTitle == "Converting 3 items…")
        #expect(convertingMany.showsViewQueueAction)

        let queuedMany = ConvertEnqueueFeedback(addedCount: 2, startedImmediately: false)
        #expect(queuedMany.toastTitle == "Added 2 items to Queue")
        #expect(queuedMany.showsViewQueueAction)

        let alreadyMany = ConvertEnqueueFeedback(addedCount: 0, startedImmediately: false, alreadyQueued: 4)
        #expect(alreadyMany.toastTitle == "4 items already in Queue")
        #expect(alreadyMany.showsViewQueueAction)

        let nothing = ConvertEnqueueFeedback(addedCount: 0, startedImmediately: false, unreadable: 1, missing: 1)
        #expect(nothing.toastTitle == "Nothing was added to Queue")
        #expect(!nothing.showsViewQueueAction)

        #expect(LibraryItemJobStatus.queued.shortBadgeText == "Queued")
        #expect(LibraryItemJobStatus.queued.isActive)
        #expect(LibraryItemJobStatus.running(progress: 0.424, phase: nil).shortBadgeText == "42%")
        #expect(LibraryItemJobStatus.running(progress: 0.424, phase: nil).isActive)
        #expect(LibraryItemJobStatus.completed(savedBytes: 512).shortBadgeText == "Done")
        #expect(!LibraryItemJobStatus.completed(savedBytes: 512).isActive)
        #expect(LibraryItemJobStatus.keptAsIs.shortBadgeText == "Kept")
        #expect(!LibraryItemJobStatus.keptAsIs.isActive)
        #expect(LibraryItemJobStatus.failed("Disk full").shortBadgeText == "Failed")
        #expect(!LibraryItemJobStatus.failed("Disk full").isActive)
    }

    @Test func jobStatusTracksLifecyclePrefersActiveOverHistoricalAndFormatsQueueSummary() async throws {
        let modified = Date(timeIntervalSince1970: 1_700_000_000)
        let assets = [
            PhotoAsset(
                id: "A/L0/001", creationDate: modified, location: nil,
                pixelSize: CGSize(width: 3840, height: 2160), duration: 30,
                originalFileName: "Beach.MOV", originalByteSize: 900_000_000, modificationDate: modified),
            PhotoAsset(
                id: "B/L0/002", creationDate: modified, location: nil,
                pixelSize: CGSize(width: 3840, height: 2160), duration: 20,
                originalFileName: "Sunset.MOV", originalByteSize: 700_000_000, modificationDate: modified),
        ]
        let rig = try await rig(assets: assets, autoStartDefault: false)
        defer { rig.cleanUp() }

        let runner = GatedRunner(
            outcome: .completed(
                JobOutcome(
                    output: PhotoAssetURL.url(for: "out/001"), bytesBefore: 1_000, bytesAfter: 400,
                    report: MetadataReport(), replacedOriginal: false)),
            progress: 0.42,
            phase: "Converting…")
        rig.model.queue.register(runner, forToolID: ConvertTool.photosToolID)

        let beach = try #require(rig.model.photos.items.first { $0.photosIdentifier == "A/L0/001" })
        let sunset = try #require(rig.model.photos.items.first { $0.photosIdentifier == "B/L0/002" })

        #expect(rig.model.jobStatus(for: beach) == nil)
        #expect(rig.model.activeQueueSummaryText == nil)
        #expect(rig.model.activeRunningProgress == nil)

        // 1. Queued while waiting for explicit start.
        rig.model.photosBrowser.selection = [beach.id]
        rig.model.requestAddSelectionToQueue(startsQueue: false)
        await settle(rig.model)
        #expect(rig.model.jobStatus(for: beach) == .queued)
        #expect(rig.model.activeQueueSummaryText == "1 item ready in Queue")
        #expect(rig.model.activeRunningProgress == nil)

        // 2. Running: live progress and single-item summary text.
        rig.model.startQueue()
        for _ in 0..<80 {
            if case .running(let progress, _) = rig.model.jobStatus(for: beach), progress >= 0.4 {
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(rig.model.jobStatus(for: beach) == .running(progress: 0.42, phase: "Converting…"))
        #expect(rig.model.activeRunningProgress == 0.42)
        #expect(rig.model.activeQueueSummaryText == "Converting Beach.MOV · 42%")

        // 3. Multi-item running summary while a second item waits.
        rig.model.photosBrowser.selection = [sunset.id]
        rig.model.requestAddSelectionToQueue(startsQueue: false)
        await settle(rig.model)
        #expect(rig.model.jobStatus(for: sunset) == .queued)
        #expect(rig.model.activeQueueSummaryText == "Converting 1 of 2 · 42%")

        // 4. Pause after current job, let Beach finish, and verify completed status.
        rig.model.toggleQueuePaused()
        await runner.release()
        for _ in 0..<80 {
            if case .completed = rig.model.jobStatus(for: beach) { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(rig.model.jobStatus(for: beach) == .completed(savedBytes: 600))
        #expect(rig.model.jobStatus(for: sunset) == .queued)
        #expect(rig.model.activeQueueSummaryText == "1 item ready in Queue")

        // 5. Re-queueing Beach prefers the active .queued job over its historical .completed job.
        rig.model.photosBrowser.selection = [beach.id]
        rig.model.requestAddSelectionToQueue(startsQueue: false)
        await settle(rig.model)
        #expect(rig.model.jobStatus(for: beach) == .queued)
        #expect(rig.model.activeQueueSummaryText == "2 items ready in Queue")

        await rig.model.prepareForTermination()
    }

    @Test func jobStatusMatchesLocalFileBySourceUsedAndPrefersMostRecentFinished() async throws {
        let rig = try await rig()
        defer { rig.cleanUp() }

        let originalURL = rig.directory.appending(path: "clip.mov")
        let movedURL = rig.directory.appending(path: "moved-clip.mov")
        let movedItem = LibraryItem(
            id: UUID(), url: movedURL, byteSize: 2_000, duration: 10,
            pixelSize: CGSize(width: 1920, height: 1080), frameRate: 30, captureDate: nil,
            badges: [], isAvailable: true, inventory: MetadataInventory())
        let originalItem = LibraryItem(
            id: UUID(), url: originalURL, byteSize: 2_000, duration: 10,
            pixelSize: CGSize(width: 1920, height: 1080), frameRate: 30, captureDate: nil,
            badges: [], isAvailable: true, inventory: MetadataInventory())

        let failed = Job(
            toolID: ConvertTool.toolID, source: originalURL, sourceBookmark: Data(), settings: Data(),
            state: .failed(reason: "Temporary error"))
        let completed = Job(
            toolID: ConvertTool.toolID, source: originalURL, sourceBookmark: Data(), settings: Data(),
            state: .completed(
                JobOutcome(
                    output: movedURL, bytesBefore: 2_000, bytesAfter: 800,
                    report: MetadataReport(), replacedOriginal: true, source: movedURL)))

        // Most recent finished wins over older failed job, and matches both source and sourceUsed.
        rig.model.jobsChanged([failed, completed])
        #expect(rig.model.jobStatus(for: originalItem) == .completed(savedBytes: 1_200))
        #expect(rig.model.jobStatus(for: movedItem) == .completed(savedBytes: 1_200))

        // Running wins over queued even when queued appears later in the list.
        let running = Job(
            toolID: ConvertTool.toolID, source: originalURL, sourceBookmark: Data(), settings: Data(),
            state: .running(progress: 0.75), phase: nil)
        let queued = Job(
            toolID: ConvertTool.toolID, source: originalURL, sourceBookmark: Data(), settings: Data(),
            state: .queued)
        rig.model.jobsChanged([completed, running, queued])
        #expect(rig.model.jobStatus(for: originalItem) == .running(progress: 0.75, phase: nil))

        await rig.model.prepareForTermination()
    }
}
