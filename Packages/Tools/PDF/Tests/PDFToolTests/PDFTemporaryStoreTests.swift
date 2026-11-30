import Foundation
import Testing
@testable import PDFTool

struct PDFTemporaryStoreTests {
    @Test func discardRemovesOnlyOwnedOutput() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PDFTemporaryStore(root: root)
        let output = try store.makeOutput()
        try Data("copy".utf8).write(to: output)
        let unrelated = root.appending(path: "other.pdf")
        try Data("keep".utf8).write(to: unrelated)
        store.discard(output)
        #expect(!FileManager.default.fileExists(atPath: output.path))
        #expect(try Data(contentsOf: unrelated) == Data("keep".utf8))
        store.discard(unrelated)
        #expect(FileManager.default.fileExists(atPath: unrelated.path))
    }

    @Test func sweepRemovesOnlyOwnedDirectories() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PDFTemporaryStore(root: root)
        let output = try store.makeOutput()
        try Data("copy".utf8).write(to: output)
        let unknown = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: unknown, withIntermediateDirectories: true)
        let userFile = unknown.appending(path: "result.pdf")
        try Data("keep".utf8).write(to: userFile)
        store.sweep()
        #expect(!FileManager.default.fileExists(atPath: output.path))
        #expect(try Data(contentsOf: userFile) == Data("keep".utf8))
    }
    @Test func cleanupLeavesDirectoriesWithUnexpectedFiles() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PDFTemporaryStore(root: root)
        let output = try store.makeOutput()
        let unrelated = output.deletingLastPathComponent().appending(path: "important.txt")
        try Data("keep".utf8).write(to: unrelated)
        store.discard(output)
        store.sweep()
        #expect(try Data(contentsOf: unrelated) == Data("keep".utf8))
    }

    @Test func sessionSweepsOnceBeforeCreatingNewCopies() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PDFTemporaryStore(root: root)
        let old = try store.makeOutput()
        try Data("old".utf8).write(to: old)
        let session = PDFOutputSession(store: store)
        let first = try await session.makeOutput()
        try Data("first".utf8).write(to: first)
        let second = try await session.makeOutput()
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(FileManager.default.fileExists(atPath: first.path))
        await session.discard(first)
        #expect(!FileManager.default.fileExists(atPath: first.path))
        await session.discard(second)
    }

    @Test func sweepNeverFollowsASymlinkOutsideItsRoot() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let root = base.appending(path: "work")
        let outside = base.appending(path: "outside")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("PDFTool".utf8).write(to: outside.appending(path: ".pdf-tool-owned"))
        let original = outside.appending(path: "result.pdf")
        try Data("keep".utf8).write(to: original)
        let link = root.appending(path: UUID().uuidString)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        PDFTemporaryStore(root: root).sweep()
        #expect(try Data(contentsOf: original) == Data("keep".utf8))
    }

}
