import AppCore
import Foundation
import Synchronization
import Testing

@testable import CleanerTool

private final class BreakdownRecordingTrasher: FileTrasher, Sendable {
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

private func makeBreakdownTempDir() throws -> URL {
    let dir = URL.temporaryDirectory.appending(
        path: "storage-breakdown-tests-\(UUID().uuidString)",
        directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func writeBytes(_ count: Int, to url: URL) throws {
    let parent = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    try Data(repeating: 0x42, count: count).write(to: url)
}

@Suite struct StorageBreakdownAnalyzerTests {
    @Test func categorizesCommonFileTypesByExtension() {
        #expect(StorageBreakdownAnalyzer.categorize(url: URL(filePath: "/tmp/clip.MOV")) == .video)
        #expect(StorageBreakdownAnalyzer.categorize(url: URL(filePath: "/tmp/movie.mp4")) == .video)
        #expect(StorageBreakdownAnalyzer.categorize(url: URL(filePath: "/tmp/raw.mkv")) == .video)

        #expect(StorageBreakdownAnalyzer.categorize(url: URL(filePath: "/tmp/photo.HEIC")) == .image)
        #expect(StorageBreakdownAnalyzer.categorize(url: URL(filePath: "/tmp/shot.png")) == .image)
        #expect(StorageBreakdownAnalyzer.categorize(url: URL(filePath: "/tmp/camera.dng")) == .image)

        #expect(StorageBreakdownAnalyzer.categorize(url: URL(filePath: "/tmp/report.pdf")) == .document)
        #expect(StorageBreakdownAnalyzer.categorize(url: URL(filePath: "/tmp/notes.docx")) == .document)
        #expect(StorageBreakdownAnalyzer.categorize(url: URL(filePath: "/tmp/budget.xlsx")) == .document)
        #expect(StorageBreakdownAnalyzer.categorize(url: URL(filePath: "/tmp/readme.md")) == .document)

        #expect(StorageBreakdownAnalyzer.categorize(url: URL(filePath: "/tmp/bundle.zip")) == .archive)
        #expect(StorageBreakdownAnalyzer.categorize(url: URL(filePath: "/tmp/installer.dmg")) == .archive)
        #expect(StorageBreakdownAnalyzer.categorize(url: URL(filePath: "/tmp/backup.tar.gz")) == .archive)

        #expect(StorageBreakdownAnalyzer.categorize(url: URL(filePath: "/tmp/blob.bin")) == .other)
        #expect(StorageBreakdownAnalyzer.categorize(url: URL(filePath: "/tmp/noextension")) == .other)
    }

    @Test func aggregatesNestedFoldersAndOrdersCategoriesBySize() throws {
        let root = try makeBreakdownTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        try writeBytes(50_000, to: root.appending(path: "Videos/2026/holiday.mov"))
        try writeBytes(30_000, to: root.appending(path: "Videos/2025/clip.mp4"))
        try writeBytes(25_000, to: root.appending(path: "Archives/installer.dmg"))
        try writeBytes(12_000, to: root.appending(path: "Photos/nested/deep/shot.png"))
        try writeBytes(4_000, to: root.appending(path: "loose.pdf"))

        let progressCounts = Mutex<[Int]>([])
        let report = try StorageBreakdownAnalyzer.analyze(folder: root) { count in
            progressCounts.withLock { $0.append(count) }
        }

        #expect(report.totalFileCount == 5)
        #expect(report.totalBytes == 121_000)

        // Categories are non-empty only and sorted by totalBytes descending.
        #expect(report.categories.map(\.category) == [.video, .archive, .image, .document])
        #expect(report.categories.first?.totalBytes == 80_000)
        #expect(report.categories.first?.fileCount == 2)

        // Nested files aggregate into their immediate child subfolders, ordered largest first.
        #expect(report.topFolders.map(\.name) == ["Videos", "Archives", "Photos"])
        #expect(report.topFolders[0].totalBytes == 80_000)
        #expect(report.topFolders[0].fileCount == 2)
        #expect(report.topFolders[1].totalBytes == 25_000)
        #expect(report.topFolders[2].totalBytes == 12_000)

        // Progress callback reached totalFileCount.
        let reported = progressCounts.withLock { $0 }
        #expect(reported.last == 5)
    }

    @Test func skipsFileAndDirectorySymlinksWithoutLoopsOrDoubleCounting() throws {
        let root = try makeBreakdownTempDir()
        let external = try makeBreakdownTempDir()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: external)
        }

        let realVideo = root.appending(path: "Media/real.mp4")
        try writeBytes(10_000, to: realVideo)
        let externalFile = external.appending(path: "outside.dmg")
        try writeBytes(99_000, to: externalFile)

        let fm = FileManager.default
        // Symlink to an internal file (must not double-count).
        try fm.createSymbolicLink(at: root.appending(path: "Media/alias.mp4"), withDestinationURL: realVideo)
        // Symlink loop pointing back to root (must not hang or double-count).
        try fm.createSymbolicLink(at: root.appending(path: "Media/loop-to-root"), withDestinationURL: root)
        // Symlink pointing to an external folder (must not traverse outside root).
        try fm.createSymbolicLink(at: root.appending(path: "ExternalLink"), withDestinationURL: external)

        let report = try StorageBreakdownAnalyzer.analyze(folder: root)

        #expect(report.totalFileCount == 1)
        #expect(report.totalBytes == 10_000)
        #expect(report.largestFiles.count == 1)
        #expect(report.largestFiles.first?.name == "real.mp4")
        #expect(report.topFolders.count == 1)
        #expect(report.topFolders.first?.name == "Media")
    }

    @Test func ranksTop25LargestFilesAndSupportsCategoryDrillDown() throws {
        let root = try makeBreakdownTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        // Create 30 videos of sizes 10_000...39_000 so global top 25 contains only videos.
        for i in 1...30 {
            let size = 9_000 + i * 1_000
            try writeBytes(size, to: root.appending(path: String(format: "Videos/v%02d.mp4", i)))
        }
        // Create 2 smaller PDFs that fall outside the global top 25.
        try writeBytes(2_500, to: root.appending(path: "Docs/b.pdf"))
        try writeBytes(1_200, to: root.appending(path: "Docs/a.pdf"))

        let report = try StorageBreakdownAnalyzer.analyze(folder: root)

        #expect(report.totalFileCount == 32)
        #expect(report.largestFiles.count == 25)
        #expect(report.largestFiles.first?.byteSize == 39_000)
        #expect(report.largestFiles.last?.byteSize == 15_000)

        // Category bucket keeps at most 10 largest files per category.
        let videoBucket = try #require(report.categories.first { $0.category == .video })
        #expect(videoBucket.fileCount == 30)
        #expect(videoBucket.largestFiles.count == 10)

        // Filtering by .document still surfaces the PDFs even though global top 25 is all videos.
        let docFiles = report.largestFiles(for: .document)
        #expect(docFiles.map(\.name) == ["b.pdf", "a.pdf"])
        #expect(docFiles.map(\.byteSize) == [2_500, 1_200])
    }

    @MainActor
    @Test func storageAuditModelPopulatesBreakdownAndMovesSelectedFilesToTrashSafely() async throws {
        let root = try makeBreakdownTempDir()
        let trashDir = try makeBreakdownTempDir()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: trashDir)
        }

        let bigArchive = root.appending(path: "Downloads/installer.dmg")
        let smallDoc = root.appending(path: "Docs/notes.pdf")
        try writeBytes(50_000, to: bigArchive)
        try writeBytes(5_000, to: smallDoc)

        let fakeTrasher = BreakdownRecordingTrasher(trashDirectory: trashDir)
        let workspace = CleanerWorkspace(trasher: fakeTrasher)
        let model = workspace.model(for: .storageAudit)
        model.addLocations([root])
        model.startScan()

        for _ in 0..<40 where model.isWorking {
            try await Task.sleep(for: .milliseconds(50))
        }

        let breakdown = try #require(model.storageBreakdown)
        #expect(breakdown.totalFileCount == 2)
        #expect(breakdown.totalBytes == 55_000)

        // Mark a file that is below the 25 MB clutter threshold using its breakdown entry ID.
        let archiveEntry = try #require(breakdown.largestFiles.first { $0.name == "installer.dmg" })
        model.toggleTrashMark(itemID: archiveEntry.id)
        #expect(model.markedURLs.count == 1)
        #expect(model.markedTotalBytes == 50_000)

        model.moveMarkedToTrash()
        for _ in 0..<40 where model.isWorking {
            try await Task.sleep(for: .milliseconds(50))
        }

        #expect(model.lastTrashSummary?.movedCount == 1)
        #expect(fakeTrasher.trashed.withLock { $0.count } == 1)
        #expect(!FileManager.default.fileExists(atPath: bigArchive.path))
        #expect(FileManager.default.fileExists(atPath: smallDoc.path))

        let updatedBreakdown = try #require(model.storageBreakdown)
        #expect(updatedBreakdown.totalFileCount == 1)
        #expect(updatedBreakdown.totalBytes == 5_000)
        #expect(updatedBreakdown.categories.map(\.category) == [.document])
    }
}
