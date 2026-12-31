import AppCore
import Foundation
import Synchronization
import Testing

@Suite("DiagnosticErrorLog")
struct DiagnosticErrorLogTests {
    private final class NotificationCapture: Sendable {
        private let state = Mutex<(object: DiagnosticErrorEntry?, userInfo: DiagnosticErrorEntry?)>((nil, nil))

        func store(object: DiagnosticErrorEntry?, userInfo: DiagnosticErrorEntry?) {
            state.withLock { $0 = (object, userInfo) }
        }

        var value: (object: DiagnosticErrorEntry?, userInfo: DiagnosticErrorEntry?) {
            state.withLock { $0 }
        }
    }

    private func makeTempDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "DiagnosticErrorLogTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test func recordOrdersNewestFirstAndFormatsLine() async {
        let log = DiagnosticErrorLog()
        let firstDate = Date(timeIntervalSince1970: 1_700_000_000)
        let secondDate = Date(timeIntervalSince1970: 1_700_000_060)

        let first = await log.record(
            source: "queue",
            message: "First error",
            fileID: "AppCore/Queue.swift",
            function: "enqueue()",
            line: 42,
            now: firstDate
        )
        let second = await log.record(
            source: "convert",
            message: "Second error",
            fileID: "Convert/Runner.swift",
            function: "run()",
            line: 99,
            now: secondDate
        )

        let entries = await log.entries()
        #expect(entries == [second, first])
        #expect(first.formattedLine.contains(firstDate.formatted(.iso8601)))
        #expect(first.formattedLine.contains("[queue]"))
        #expect(first.formattedLine.contains("First error"))
        #expect(first.formattedLine.contains("(AppCore/Queue.swift:42 enqueue())"))
    }

    @Test func recordPrunesOldestEntriesBeyondMaxEntries() async {
        let log = DiagnosticErrorLog()
        let overflow = 15
        let total = DiagnosticErrorLog.maxEntries + overflow
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        for index in 0..<total {
            await log.record(
                source: "diagnostics",
                message: "Error #\(index)",
                now: baseDate.addingTimeInterval(TimeInterval(index))
            )
        }

        let entries = await log.entries()
        #expect(entries.count == DiagnosticErrorLog.maxEntries)
        #expect(entries.first?.message == "Error #\(total - 1)")
        #expect(entries.last?.message == "Error #\(overflow)")
    }

    @Test func persistsRoundTripViaPrivateFileStoreAndClearPersistsEmpty() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let diagnosticsDir = root.appending(path: "Diagnostics", directoryHint: .isDirectory)
        let fileURL = diagnosticsDir.appending(path: "errors.json")

        let log = DiagnosticErrorLog(fileURL: fileURL)
        let firstDate = Date(timeIntervalSince1970: 1_700_001_000.25)
        let secondDate = Date(timeIntervalSince1970: 1_700_001_100.75)

        let first = await log.record(source: "settings", message: "Import failed", now: firstDate)
        let second = await log.record(source: "updater", message: "Signature check failed", now: secondDate)

        let fileAttrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let filePerms = try #require(fileAttrs[.posixPermissions] as? Int) & 0o777
        #expect(filePerms == PrivateFileStore.filePermissions)

        let dirAttrs = try FileManager.default.attributesOfItem(atPath: diagnosticsDir.path)
        let dirPerms = try #require(dirAttrs[.posixPermissions] as? Int) & 0o777
        #expect(dirPerms == PrivateFileStore.directoryPermissions)

        let reloaded = DiagnosticErrorLog(fileURL: fileURL)
        #expect(await reloaded.entries() == [second, first])

        await reloaded.clear()
        #expect(await reloaded.entries().isEmpty)

        let afterClear = DiagnosticErrorLog(fileURL: fileURL)
        #expect(await afterClear.entries().isEmpty)
    }

    @Test func corruptedPersistenceFileLoadsEmptyAndRecovers() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let fileURL = root.appending(path: "errors.json")
        try Data("not-valid-json".utf8).write(to: fileURL)

        let log = DiagnosticErrorLog(fileURL: fileURL)
        #expect(await log.entries().isEmpty)

        let recorded = await log.record(source: "migration", message: "Recovered")
        let reloaded = DiagnosticErrorLog(fileURL: fileURL)
        #expect(await reloaded.entries() == [recorded])
    }

    @Test @MainActor func recordPostsStudioDidEncounterErrorNotification() async {
        let log = DiagnosticErrorLog()
        let uniqueSource = "notify-\(UUID().uuidString)"
        let capture = NotificationCapture()

        let observer = NotificationCenter.default.addObserver(
            forName: .studioDidEncounterError,
            object: nil,
            queue: nil
        ) { notification in
            let fromObject = notification.object as? DiagnosticErrorEntry
            let fromUserInfo = notification.userInfo?[DiagnosticErrorLog.entryUserInfoKey] as? DiagnosticErrorEntry
            if fromObject?.source == uniqueSource || fromUserInfo?.source == uniqueSource {
                capture.store(object: fromObject, userInfo: fromUserInfo)
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let recorded = await log.record(source: uniqueSource, message: "Disk full")
        let received = capture.value
        #expect(received.object == recorded)
        #expect(received.userInfo == recorded)
    }

    @Test func formattedTextRedactsUserPathsByDefaultAndCanPreserveRawPaths() async {
        let log = DiagnosticErrorLog()
        #expect(await log.formattedText().isEmpty)

        let uuid = "1234ABCD-5678-90EF-1234-567890ABCDEF"
        let message =
            "Failed copying /Users/alice/Movies/clip.mov to "
            + "/var/mobile/Containers/Data/Application/\(uuid)/tmp/out.mov"
        await log.record(source: "convert", message: message)

        let redacted = await log.formattedText()
        #expect(redacted.contains("~/Movies/clip.mov"))
        #expect(redacted.contains("<app-container>/tmp/out.mov"))
        #expect(!redacted.contains("alice"))
        #expect(!redacted.contains(uuid))

        let raw = await log.formattedText(redactUserPaths: false)
        #expect(raw.contains("/Users/alice/Movies/clip.mov"))
        #expect(raw.contains("/var/mobile/Containers/Data/Application/\(uuid)/tmp/out.mov"))
    }
}
