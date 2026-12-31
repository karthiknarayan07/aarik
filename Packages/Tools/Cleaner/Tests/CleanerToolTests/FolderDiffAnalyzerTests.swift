import AppCore
import Foundation
import Synchronization
import Testing

@testable import CleanerTool

private final class DiffRecordingTrasher: FileTrasher, Sendable {
    let trashDirectory: URL
    let trashed = Mutex<[URL]>([])

    init(trashDirectory: URL) {
        self.trashDirectory = trashDirectory
        try? FileManager.default.createDirectory(at: trashDirectory, withIntermediateDirectories: true)
    }

    func moveToTrash(_ url: URL) throws -> URL {
        let dest = trashDirectory.appending(path: "\(UUID().uuidString)-\(url.lastPathComponent)")
        try FileManager.default.moveItem(at: url, to: dest)
        trashed.withLock { $0.append(url) }
        return dest
    }
}

private func makeDiffTempDir(_ label: String = "root") throws -> URL {
    let dir = URL.temporaryDirectory.appending(
        path: "folder-diff-tests-\(label)-\(UUID().uuidString)",
        directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func writeData(_ data: Data, to url: URL) throws {
    let parent = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    try data.write(to: url)
}

@Suite struct FolderDiffAnalyzerTests {
    @Test func comparesFoldersDetectingMissingModifiedSameSizeAndIdenticalFiles() throws {
        let left = try makeDiffTempDir("left")
        let right = try makeDiffTempDir("right")
        defer {
            try? FileManager.default.removeItem(at: left)
            try? FileManager.default.removeItem(at: right)
        }

        try writeData(Data("left-only-12".utf8), to: left.appending(path: "only-left/note.txt"))
        try writeData(Data(repeating: 0xAA, count: 1024), to: left.appending(path: "shared/identical.bin"))
        try writeData(Data(repeating: 0x11, count: 1024), to: left.appending(path: "shared/same-size-diff.bin"))
        try writeData(Data("hello".utf8), to: left.appending(path: "shared/size-diff.txt"))

        try writeData(Data("right-only-20-bytes!".utf8), to: right.appending(path: "only-right/extra.txt"))
        try writeData(Data(repeating: 0xAA, count: 1024), to: right.appending(path: "shared/identical.bin"))
        try writeData(Data(repeating: 0x22, count: 1024), to: right.appending(path: "shared/same-size-diff.bin"))
        try writeData(Data("hello world".utf8), to: right.appending(path: "shared/size-diff.txt"))

        let progressCounts = Mutex<[Int]>([])
        let report = try FolderDiffAnalyzer.compare(
            left: left,
            right: right,
            verifySameSizeWithHash: true
        ) { count in
            progressCounts.withLock { $0.append(count) }
        }

        #expect(report.onlyInLeftCount == 1)
        #expect(report.onlyInLeftBytes == 12)
        #expect(report.onlyInLeftEntries.map(\.relativePath) == ["only-left/note.txt"])

        #expect(report.onlyInRightCount == 1)
        #expect(report.onlyInRightBytes == 20)
        #expect(report.onlyInRightEntries.map(\.relativePath) == ["only-right/extra.txt"])

        #expect(report.modifiedCount == 2)
        #expect(report.modifiedEntries.map(\.relativePath) == ["shared/same-size-diff.bin", "shared/size-diff.txt"])

        #expect(report.identicalCount == 1)
        #expect(report.identicalBytes == 1024)
        #expect(report.identicalEntries.map(\.relativePath) == ["shared/identical.bin"])

        let lastProgress = progressCounts.withLock { $0.last }
        #expect(lastProgress == 8)

        // With SHA-256 verification disabled, same-size files are treated as identical.
        let fastReport = try FolderDiffAnalyzer.compare(
            left: left,
            right: right,
            verifySameSizeWithHash: false)
        #expect(fastReport.identicalCount == 2)
        #expect(fastReport.modifiedCount == 1)
        #expect(fastReport.modifiedEntries.map(\.relativePath) == ["shared/size-diff.txt"])
    }

    @Test func skipsSymlinksDSStoreAndHiddenFiles() throws {
        let left = try makeDiffTempDir("left-skip")
        let right = try makeDiffTempDir("right-skip")
        let external = try makeDiffTempDir("external")
        defer {
            try? FileManager.default.removeItem(at: left)
            try? FileManager.default.removeItem(at: right)
            try? FileManager.default.removeItem(at: external)
        }

        let leftVisible = left.appending(path: "visible.txt")
        let rightVisible = right.appending(path: "visible.txt")
        try writeData(Data("same".utf8), to: leftVisible)
        try writeData(Data("same".utf8), to: rightVisible)

        try writeData(Data("ds-left".utf8), to: left.appending(path: ".DS_Store"))
        try writeData(Data("ds-right-different".utf8), to: right.appending(path: ".DS_Store"))
        try writeData(Data("secret".utf8), to: left.appending(path: ".hidden-file"))
        try writeData(Data("nested-secret".utf8), to: right.appending(path: ".hidden-dir/secret.txt"))
        try writeData(Data("outside".utf8), to: external.appending(path: "outside.txt"))

        let fm = FileManager.default
        try fm.createSymbolicLink(at: left.appending(path: "alias.txt"), withDestinationURL: leftVisible)
        try fm.createSymbolicLink(at: left.appending(path: "loop"), withDestinationURL: left)
        try fm.createSymbolicLink(at: right.appending(path: "external-link"), withDestinationURL: external)

        let report = try FolderDiffAnalyzer.compare(left: left, right: right)

        #expect(report.entries.count == 1)
        #expect(report.entries.first?.relativePath == "visible.txt")
        #expect(report.entries.first?.status == .identical)
    }

    @Test func copyMissingFilesCreatesSubdirsAndNeverOverwritesExistingFiles() throws {
        let left = try makeDiffTempDir("left-copy")
        let right = try makeDiffTempDir("right-copy")
        defer {
            try? FileManager.default.removeItem(at: left)
            try? FileManager.default.removeItem(at: right)
        }

        let newSource = left.appending(path: "deep/nested/new.txt")
        let collidingSource = left.appending(path: "existing/keep.txt")
        let existingDest = right.appending(path: "existing/keep.txt")

        try writeData(Data("brand new payload".utf8), to: newSource)
        try writeData(Data("left must not overwrite".utf8), to: collidingSource)
        try writeData(Data("right original stays intact".utf8), to: existingDest)

        let entries = [
            FolderDiffEntry(
                relativePath: "deep/nested/new.txt",
                status: .onlyInLeft,
                leftURL: newSource,
                rightURL: nil,
                leftBytes: 17,
                rightBytes: nil),
            FolderDiffEntry(
                relativePath: "existing/keep.txt",
                status: .onlyInLeft,
                leftURL: collidingSource,
                rightURL: nil,
                leftBytes: 23,
                rightBytes: nil),
        ]

        let copied = try FolderDiffAnalyzer.copyMissingFiles(entries, to: right)

        #expect(copied.count == 1)
        let copiedTarget = right.appending(path: "deep/nested/new.txt")
        #expect(copied.first?.standardizedFileURL.path == copiedTarget.standardizedFileURL.path)
        #expect(try Data(contentsOf: copiedTarget) == Data("brand new payload".utf8))
        #expect(try Data(contentsOf: existingDest) == Data("right original stays intact".utf8))

        // Verify no uncommitted partial files remain in destination.
        let rightItems = try FileManager.default.contentsOfDirectory(
            at: right.appending(path: "existing", directoryHint: .isDirectory),
            includingPropertiesForKeys: nil)
        #expect(rightItems.allSatisfy { !$0.lastPathComponent.contains(".partial-") })
    }

    @Test func copyMissingFilesRejectsTraversalPathsAndSkipsModifiedEntries() throws {
        let left = try makeDiffTempDir("left-safe")
        let right = try makeDiffTempDir("right-safe")
        defer {
            try? FileManager.default.removeItem(at: left)
            try? FileManager.default.removeItem(at: right)
        }

        let src = left.appending(path: "doc.txt")
        let dst = right.appending(path: "doc.txt")
        try writeData(Data("left-modified".utf8), to: src)
        try writeData(Data("right-modified".utf8), to: dst)

        let modifiedEntry = FolderDiffEntry(
            relativePath: "doc.txt",
            status: .modified,
            leftURL: src,
            rightURL: dst,
            leftBytes: 13,
            rightBytes: 14)

        let copiedModified = try FolderDiffAnalyzer.copyMissingFiles([modifiedEntry], to: right)
        #expect(copiedModified.isEmpty)
        #expect(try Data(contentsOf: dst) == Data("right-modified".utf8))

        let badEntry = FolderDiffEntry(
            relativePath: "../escape.txt",
            status: .onlyInLeft,
            leftURL: src,
            rightURL: nil,
            leftBytes: 13,
            rightBytes: nil)

        #expect(throws: FolderDiffError.invalidRelativePath("../escape.txt")) {
            _ = try FolderDiffAnalyzer.copyMissingFiles([badEntry], to: right)
        }
    }

    @MainActor
    @Test func viewModelComparesCopiesMissingAndTrashesOnlyIdenticalRightCopies() async throws {
        let left = try makeDiffTempDir("vm-left")
        let right = try makeDiffTempDir("vm-right")
        let trashDir = try makeDiffTempDir("vm-trash")
        defer {
            try? FileManager.default.removeItem(at: left)
            try? FileManager.default.removeItem(at: right)
            try? FileManager.default.removeItem(at: trashDir)
        }

        let leftOnly = left.appending(path: "sub/missing.txt")
        let leftIdentical = left.appending(path: "photo.dat")
        let rightIdentical = right.appending(path: "photo.dat")
        let rightOnly = right.appending(path: "extra.txt")

        try writeData(Data("missing-payload".utf8), to: leftOnly)
        try writeData(Data(repeating: 0x55, count: 2048), to: leftIdentical)
        try writeData(Data(repeating: 0x55, count: 2048), to: rightIdentical)
        try writeData(Data("right-only".utf8), to: rightOnly)

        let gate = RelaunchGate()
        let fakeTrasher = DiffRecordingTrasher(trashDirectory: trashDir)
        let workspace = CleanerWorkspace(relaunchGate: gate, trasher: fakeTrasher)
        let model = workspace.folderDiffModel

        // Comparing the same folder against itself is refused.
        #expect(model.setLeftFolder(left))
        #expect(model.setRightFolder(left))
        model.compareFolders()
        #expect(model.error != nil)
        #expect(model.report == nil)

        // Compare Left vs Right.
        #expect(model.setRightFolder(right))
        model.compareFolders()
        await model.waitForCurrentTask()

        let report = try #require(model.report)
        #expect(report.onlyInLeftCount == 1)
        #expect(report.onlyInRightCount == 1)
        #expect(report.identicalCount == 1)
        #expect(!gate.isBusy)
        #expect(!workspace.hasWork)

        // Filter pills narrow displayed entries.
        model.selectedFilter = .onlyInLeft
        #expect(model.filteredEntries.map(\.relativePath) == ["sub/missing.txt"])
        model.selectedFilter = nil
        #expect(model.filteredEntries.count == 3)

        // Copy Left-only files to Right without overwriting anything.
        model.copyLeftOnlyToRight()
        await model.waitForCurrentTask()

        let copiedFile = right.appending(path: "sub/missing.txt")
        #expect(FileManager.default.fileExists(atPath: copiedFile.path))
        #expect(try Data(contentsOf: copiedFile) == Data("missing-payload".utf8))
        #expect(model.report?.onlyInLeftCount == 0)
        #expect(model.report?.identicalCount == 2)

        // Move identical Right copies to Trash while keeping Left originals untouched.
        model.moveIdenticalRightCopiesToTrash()
        await model.waitForCurrentTask()

        let trashedPaths = Set(fakeTrasher.trashed.withLock { $0 }.map { $0.standardizedFileURL.path })
        #expect(trashedPaths.count == 2)
        #expect(trashedPaths.contains(rightIdentical.standardizedFileURL.path))
        #expect(trashedPaths.contains(copiedFile.standardizedFileURL.path))
        #expect(FileManager.default.fileExists(atPath: leftOnly.path))
        #expect(FileManager.default.fileExists(atPath: leftIdentical.path))
        #expect(FileManager.default.fileExists(atPath: rightOnly.path))
        #expect(!FileManager.default.fileExists(atPath: rightIdentical.path))
        #expect(model.report?.identicalCount == 0)
        #expect(model.report?.onlyInLeftCount == 2)
        #expect(!gate.isBusy)

        // Swap flips Left and Right and clears stale results.
        model.swapFolders()
        #expect(model.leftFolderURL?.standardizedFileURL.path == right.standardizedFileURL.path)
        #expect(model.rightFolderURL?.standardizedFileURL.path == left.standardizedFileURL.path)
        #expect(model.report == nil)

        await workspace.cancelAllAndWait()
        #expect(!workspace.hasWork)
    }
}
