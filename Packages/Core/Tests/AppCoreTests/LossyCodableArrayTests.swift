import Foundation
import Testing

@testable import AppCore

@Suite("LossyCodableArray")
struct LossyCodableArrayTests {
    private struct SampleItem: Codable, Equatable, Sendable {
        let id: Int
        let name: String
    }

    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LossyCodableArrayTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeJob(name: String) -> Job {
        Job(
            toolID: "test-tool",
            source: URL(fileURLWithPath: "/tmp/\(name).mov"),
            sourceBookmark: Data(),
            settings: Data()
        )
    }

    @Test func decodesValidArrayWithoutDroppingEntries() throws {
        let items = [SampleItem(id: 1, name: "alpha"), SampleItem(id: 2, name: "beta")]
        let data = try JSONEncoder().encode(items)

        let decoded = try JSONDecoder().decode(LossyCodableArray<SampleItem>.self, from: data)

        #expect(decoded.elements == items)
        #expect(decoded.droppedCount == 0)
    }

    @Test func decodesEmptyArray() throws {
        let decoded = try JSONDecoder().decode(LossyCodableArray<SampleItem>.self, from: Data("[]".utf8))

        #expect(decoded.elements.isEmpty)
        #expect(decoded.droppedCount == 0)
    }

    @Test func skipsAllMalformedJSONTypesAndPreservesValidEntriesInOrder() throws {
        let json = """
            [
                {"id": 1, "name": "first"},
                {"bad": {"nested": [1, null, true, "text"]}},
                [1, 2, {"nested": false}],
                "unexpected-string",
                42,
                3.14,
                true,
                false,
                null,
                {"id": 2, "name": "second"},
                {"id": 99},
                {"id": 3, "name": "third"}
            ]
            """

        let decoded = try JSONDecoder().decode(LossyCodableArray<SampleItem>.self, from: Data(json.utf8))

        #expect(
            decoded.elements == [
                SampleItem(id: 1, name: "first"),
                SampleItem(id: 2, name: "second"),
                SampleItem(id: 3, name: "third"),
            ]
        )
        #expect(decoded.droppedCount == 9)
    }

    @Test func decodesAllMalformedEntriesAsEmptyWithFullDropCount() throws {
        let json = """
            [null, "broken", 123, {"missing": true}, [1, 2]]
            """

        let decoded = try JSONDecoder().decode(LossyCodableArray<SampleItem>.self, from: Data(json.utf8))

        #expect(decoded.elements.isEmpty)
        #expect(decoded.droppedCount == 5)
    }

    @Test func nonArrayRootPayloadsFailDecoding() {
        let invalidPayloads = [
            "{\"id\": 1, \"name\": \"object-root\"}",
            "{ not valid json",
            "\"plain-string\"",
            "42",
            "null",
        ]

        for payload in invalidPayloads {
            #expect(throws: Error.self) {
                _ = try JSONDecoder().decode(LossyCodableArray<SampleItem>.self, from: Data(payload.utf8))
            }
        }
    }

    @Test func jobStorePartialCorruptionRecoversValidJobsAndPreservesRawBackup() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let jobA = makeJob(name: "clip-a")
        let jobB = makeJob(name: "clip-b")
        let encoder = JSONEncoder()
        let encodedA = try #require(String(data: try encoder.encode(jobA), encoding: .utf8))
        let encodedB = try #require(String(data: try encoder.encode(jobB), encoding: .utf8))
        let mixedPayload = Data("[\(encodedA),{\"corrupt\":[1,null,true]},null,\(encodedB)]".utf8)

        let store = JobStore(directory: dir)
        try mixedPayload.write(to: store.fileURL)

        let loaded = store.loadReportingProblems()

        #expect(loaded.jobs == [jobA, jobB])
        #expect(loaded.droppedCount == 2)
        #expect(!loaded.mustNotSave)
        let backupURL = try #require(loaded.setAside)
        #expect(backupURL.lastPathComponent.hasPrefix("jobs.json.corrupt-"))
        #expect(try Data(contentsOf: backupURL) == mixedPayload)
        #expect(FileManager.default.fileExists(atPath: store.fileURL.path))
        #expect(try Data(contentsOf: store.fileURL) == mixedPayload)
    }

    @Test func jobStorePartialCorruptionMarksMustNotSaveIfBackupWriteFails() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let jobA = makeJob(name: "clip-a")
        let encodedA = try #require(String(data: try JSONEncoder().encode(jobA), encoding: .utf8))
        let mixedPayload = Data("[\(encodedA),{\"corrupt\":true}]".utf8)

        var store = JobStore(directory: dir)
        store.writeBackup = { _, _, _ in throw CocoaError(.fileWriteNoPermission) }
        try mixedPayload.write(to: store.fileURL)

        let loaded = store.loadReportingProblems()

        #expect(loaded.jobs == [jobA])
        #expect(loaded.droppedCount == 1)
        #expect(loaded.setAside == nil)
        #expect(loaded.mustNotSave)
        #expect(try Data(contentsOf: store.fileURL) == mixedPayload)
    }

    @Test func jobStoreTotalParseFailureStillQuarantinesFileAndReturnsEmpty() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = JobStore(directory: dir)
        let objectRoot = Data("{\"not\": \"an array\"}".utf8)
        try objectRoot.write(to: store.fileURL)

        let loaded = store.loadReportingProblems()

        #expect(loaded.jobs.isEmpty)
        #expect(loaded.droppedCount == 0)
        #expect(!loaded.mustNotSave)
        let aside = try #require(loaded.setAside)
        #expect(aside.lastPathComponent.hasPrefix("jobs.json.corrupt-"))
        #expect(try Data(contentsOf: aside) == objectRoot)
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
    }
}
