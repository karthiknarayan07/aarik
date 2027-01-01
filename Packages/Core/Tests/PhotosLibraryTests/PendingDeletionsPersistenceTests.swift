import Foundation
import Testing

@testable import PhotosLibrary

@Suite struct PendingDeletionsPersistenceTests {
    @Test func corruptFileIsSetAsideInsteadOfSilentlyOverwritten() throws {
        let dir = FileManager.default.temporaryDirectory.appending(
            path: "pd-corrupt-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appending(path: "pending-deletions.json")
        try Data("{corrupt-json".utf8).write(to: fileURL)

        let store = PendingDeletions(fileURL: fileURL)
        #expect(store.loadError != nil)
        #expect(store.all.isEmpty)

        store.add(assetID: "asset-1", jobID: UUID(), replacedBy: "asset-2")
        let entries = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(entries.contains { $0.hasPrefix("pending-deletions.json.corrupt-") })
        #expect(store.lastSaveError == nil)
    }
}
