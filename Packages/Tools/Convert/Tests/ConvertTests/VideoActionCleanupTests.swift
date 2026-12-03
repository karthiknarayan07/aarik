import Foundation
import Testing

@testable import Convert

@Suite struct VideoActionCleanupTests {
    @Test func cleanupSkipsWhileAnotherActionHoldsTheFolder() async throws {
        let folder = URL.temporaryDirectory.appending(path: "action-lock-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = folder.appending(path: "clip (Audio).m4a")
        let stale = folder.appending(path: ".\(output.lastPathComponent).partial-\(UUID().uuidString)")
        let other = folder.appending(path: ".other.m4a.partial-\(UUID().uuidString)")
        let malformed = folder.appending(path: ".\(output.lastPathComponent).partial-not-a-uuid")
        try Data("old".utf8).write(to: stale)
        try Data("unrelated".utf8).write(to: other)
        try Data("unrelated".utf8).write(to: malformed)
        var first: VideoActionDirectoryLease? = try await .acquire(directory: folder, output: output)
        #expect(!FileManager.default.fileExists(atPath: stale.path))
        #expect(FileManager.default.fileExists(atPath: other.path))
        #expect(FileManager.default.fileExists(atPath: malformed.path))
        try Data("active".utf8).write(to: stale)
        var second: VideoActionDirectoryLease? = try await .acquire(directory: folder, output: output)
        #expect(FileManager.default.fileExists(atPath: stale.path))
        #expect(first != nil && second != nil)
        first = nil
        second = nil
        let third = try await VideoActionDirectoryLease.acquire(directory: folder, output: output)
        #expect(!FileManager.default.fileExists(atPath: stale.path))
        withExtendedLifetime(third) {}
    }
}
