import AppCore
import Foundation
import Testing

@MainActor
struct RecentOutputsStoreTests {
    private func makeDefaults() -> UserDefaults {
        let suite = "RecentOutputsStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test func recordOrdersNewestFirstAndPersists() {
        let defaults = makeDefaults()
        let store = RecentOutputsStore(defaults: defaults)
        let firstDate = Date(timeIntervalSince1970: 1_765_000_000)
        let secondDate = firstDate.addingTimeInterval(60)
        let firstURL = URL(filePath: "/tmp/first-output.mp4")
        let secondURL = URL(filePath: "/tmp/second-output.pdf")

        store.record(
            toolID: "convert",
            actionTitle: "Shrink Video",
            outputs: [firstURL],
            inputCount: 1,
            bytesSaved: 42_000,
            at: firstDate
        )
        store.record(
            toolID: "pdf",
            actionTitle: "Merge PDFs",
            outputs: [secondURL],
            inputCount: 3,
            bytesSaved: 12_500,
            at: secondDate
        )

        #expect(store.entries.count == 2)
        #expect(store.entries[0].toolID == "pdf")
        #expect(store.entries[0].actionTitle == "Merge PDFs")
        #expect(store.entries[0].outputPaths == [secondURL.path(percentEncoded: false)])
        #expect(store.entries[0].outputURLs == [secondURL])
        #expect(store.entries[0].inputCount == 3)
        #expect(store.entries[0].bytesSaved == 12_500)
        #expect(store.entries[0].timestamp == secondDate)
        #expect(store.entries[1].toolID == "convert")
        #expect(store.entries[1].bytesSaved == 42_000)

        let reloaded = RecentOutputsStore(defaults: defaults)
        #expect(reloaded.entries == store.entries)
    }

    @Test func recordCapsAtMaxEntries() {
        let defaults = makeDefaults()
        let store = RecentOutputsStore(defaults: defaults)
        let base = Date(timeIntervalSince1970: 1_765_000_000)

        for index in 0..<45 {
            store.record(
                toolID: "tool-\(index)",
                actionTitle: "Action \(index)",
                outputs: [URL(filePath: "/tmp/out-\(index).bin")],
                inputCount: 1,
                bytesSaved: Int64(index * 100),
                at: base.addingTimeInterval(Double(index))
            )
        }

        #expect(store.entries.count == RecentOutputsStore.maxEntries)
        #expect(store.entries.first?.actionTitle == "Action 44")
        #expect(store.entries.last?.actionTitle == "Action 5")

        let reloaded = RecentOutputsStore(defaults: defaults)
        #expect(reloaded.entries.count == RecentOutputsStore.maxEntries)
        #expect(reloaded.entries.first?.actionTitle == "Action 44")
        #expect(reloaded.entries.last?.actionTitle == "Action 5")
    }

    @Test func removeAndClearPersistAcrossReloads() {
        let defaults = makeDefaults()
        let store = RecentOutputsStore(defaults: defaults)
        let base = Date(timeIntervalSince1970: 1_765_000_000)

        store.record(toolID: "audio", actionTitle: "First", outputs: [URL(filePath: "/tmp/1.m4a")], at: base)
        store.record(
            toolID: "pdf",
            actionTitle: "Second",
            outputs: [URL(filePath: "/tmp/2.pdf")],
            at: base.addingTimeInterval(10)
        )
        store.record(
            toolID: "filelab",
            actionTitle: "Third",
            outputs: [URL(filePath: "/tmp/3.zip")],
            at: base.addingTimeInterval(20)
        )

        let middleID = store.entries[1].id
        store.remove(id: middleID)
        #expect(store.entries.map(\.actionTitle) == ["Third", "First"])

        store.remove(id: UUID())
        #expect(store.entries.map(\.actionTitle) == ["Third", "First"])

        let afterRemove = RecentOutputsStore(defaults: defaults)
        #expect(afterRemove.entries.map(\.actionTitle) == ["Third", "First"])

        afterRemove.clear()
        #expect(afterRemove.entries.isEmpty)

        let afterClear = RecentOutputsStore(defaults: defaults)
        #expect(afterClear.entries.isEmpty)
    }

    @Test func existingURLsReturnsOnlyFilesPresentOnDisk() throws {
        let defaults = makeDefaults()
        let store = RecentOutputsStore(defaults: defaults)
        let tempDir = URL.temporaryDirectory.appending(
            path: "RecentOutputsStoreTests-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileA = tempDir.appending(path: "clip.mp4")
        let fileB = tempDir.appending(path: "notes.pdf")
        let missing = tempDir.appending(path: "missing.mov")
        try Data("video".utf8).write(to: fileA)
        try Data("pdf".utf8).write(to: fileB)

        store.record(
            toolID: "convert",
            actionTitle: "Batch Export",
            outputs: [fileA, fileB, missing],
            inputCount: 3,
            bytesSaved: 2048
        )

        let record = try #require(store.entries.first)
        let existingBefore = store.existingURLs(for: record)
        let expectedBefore = [fileA.path(percentEncoded: false), fileB.path(percentEncoded: false)]
        #expect(existingBefore.map { $0.path(percentEncoded: false) } == expectedBefore)

        try FileManager.default.removeItem(at: fileA)
        let existingAfter = store.existingURLs(for: record)
        #expect(existingAfter.map { $0.path(percentEncoded: false) } == [fileB.path(percentEncoded: false)])
    }
}
