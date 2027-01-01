import AppCore
import Foundation
import Testing

@testable import CleanerTool

private func makeOrganizerTempDir(_ label: String = "root") throws -> URL {
    let dir = URL.temporaryDirectory.appending(
        path: "smart-folder-organizer-tests-\(label)-\(UUID().uuidString)",
        directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func writeFile(_ text: String, to url: URL) throws {
    let parent = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
}

private func writeSizedFile(byteCount: UInt64, to url: URL) throws {
    let parent = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: url.path, contents: nil)
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    try handle.truncate(atOffset: byteCount)
}

@Suite struct SmartFolderOrganizerTests {
    @Test func plansAllFileTypeGroupsAndSkipsAlreadyOrganizedFiles() async throws {
        let dir = try makeOrganizerTempDir("file-types")
        defer { try? FileManager.default.removeItem(at: dir) }

        try writeFile("video-bytes", to: dir.appending(path: "clip.mov"))
        try writeFile("image-bytes", to: dir.appending(path: "photo.heic"))
        try writeFile("pdf-bytes", to: dir.appending(path: "report.pdf"))
        try writeFile("zip-bytes", to: dir.appending(path: "backup.zip"))
        try writeFile("audio-bytes", to: dir.appending(path: "voice.m4a"))
        try writeFile("swift-bytes", to: dir.appending(path: "main.swift"))
        try writeFile("other-bytes", to: dir.appending(path: "mystery.bin"))
        try writeFile("already-organized", to: dir.appending(path: "PDFs & Documents/existing.pdf"))

        let plan = try await SmartFolderOrganizer.plan(
            folder: dir,
            strategy: .byFileType,
            includeSubfolders: true)

        #expect(plan.strategy == .byFileType)
        #expect(plan.items.count == 7)
        #expect(plan.collisionCount == 0)

        let byFileName = Dictionary(uniqueKeysWithValues: plan.items.map { ($0.fileName, $0) })
        #expect(byFileName["clip.mov"]?.groupName == "Videos")
        #expect(byFileName["photo.heic"]?.groupName == "Images")
        #expect(byFileName["report.pdf"]?.groupName == "PDFs & Documents")
        #expect(byFileName["backup.zip"]?.groupName == "Archives")
        #expect(byFileName["voice.m4a"]?.groupName == "Audio")
        #expect(byFileName["main.swift"]?.groupName == "Code & Text")
        #expect(byFileName["mystery.bin"]?.groupName == "Other")
        #expect(byFileName["existing.pdf"] == nil)

        let summaryNames = plan.groupSummaries.map(\.groupName)
        #expect(
            summaryNames == [
                "Videos",
                "Images",
                "PDFs & Documents",
                "Archives",
                "Audio",
                "Code & Text",
                "Other",
            ])
        #expect(plan.groupSummaries.allSatisfy { $0.count == 1 })
    }

    @Test func plansExecutesAndUndoesByYearMonthCreatingAndRemovingNestedFolders() async throws {
        let dir = try makeOrganizerTempDir("year-month")
        defer { try? FileManager.default.removeItem(at: dir) }

        let marchFile = dir.appending(path: "spring.jpg")
        let decFile = dir.appending(path: "winter.pdf")
        try writeFile("march-photo", to: marchFile)
        try writeFile("december-doc", to: decFile)

        let calendar = Calendar.current
        let marchDate = try #require(
            calendar.date(from: DateComponents(year: 2025, month: 3, day: 15, hour: 12)))
        let decDate = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 12)))

        let fm = FileManager.default
        try fm.setAttributes([.creationDate: marchDate, .modificationDate: marchDate], ofItemAtPath: marchFile.path)
        try fm.setAttributes([.creationDate: decDate, .modificationDate: decDate], ofItemAtPath: decFile.path)

        let plan = try await SmartFolderOrganizer.plan(folder: dir, strategy: .byYearMonth)
        #expect(plan.items.count == 2)

        let byName = Dictionary(uniqueKeysWithValues: plan.items.map { ($0.fileName, $0) })
        let marchPlan = try #require(byName["spring.jpg"])
        let decPlan = try #require(byName["winter.pdf"])
        #expect(marchPlan.groupName == "2025/2025-03")
        #expect(decPlan.groupName == "2026/2026-12")
        #expect(
            marchPlan.destinationURL.standardizedFileURL.path
                == dir.appending(path: "2025/2025-03/spring.jpg").standardizedFileURL.path)
        #expect(
            decPlan.destinationURL.standardizedFileURL.path
                == dir.appending(path: "2026/2026-12/winter.pdf").standardizedFileURL.path)

        let receipt = try await SmartFolderOrganizer.execute(
            plan: plan,
            selectedIDs: Set(plan.items.map(\.id)))

        #expect(receipt.movedPairs.count == 2)
        // Created directories must be deepest-first: 2026/2026-12 and 2025/2025-03 before 2026 and 2025.
        #expect(receipt.createdDirectories.count == 4)
        let firstTwoNames = Set(receipt.createdDirectories.prefix(2).map(\.lastPathComponent))
        let lastTwoNames = Set(receipt.createdDirectories.suffix(2).map(\.lastPathComponent))
        #expect(firstTwoNames == ["2025-03", "2026-12"])
        #expect(lastTwoNames == ["2025", "2026"])

        #expect(!fm.fileExists(atPath: marchFile.path))
        #expect(!fm.fileExists(atPath: decFile.path))
        #expect(try Data(contentsOf: marchPlan.destinationURL) == Data("march-photo".utf8))
        #expect(try Data(contentsOf: decPlan.destinationURL) == Data("december-doc".utf8))

        let undoResult = try await SmartFolderOrganizer.undo(receipt: receipt)
        #expect(undoResult.restoredCount == 2)
        #expect(undoResult.removedEmptyDirectoryCount == 4)
        #expect(try Data(contentsOf: marchFile) == Data("march-photo".utf8))
        #expect(try Data(contentsOf: decFile) == Data("december-doc".utf8))
        #expect(!fm.fileExists(atPath: dir.appending(path: "2025").path))
        #expect(!fm.fileExists(atPath: dir.appending(path: "2026").path))
    }

    @Test func plansBySizeTierAcrossSmallMediumAndLargeFiles() async throws {
        let dir = try makeOrganizerTempDir("size-tier")
        defer { try? FileManager.default.removeItem(at: dir) }

        try writeSizedFile(byteCount: 1_024, to: dir.appending(path: "small.dat"))
        try writeSizedFile(byteCount: 15_000_000, to: dir.appending(path: "medium.dat"))
        try writeSizedFile(byteCount: 105_000_000, to: dir.appending(path: "large.dat"))

        let plan = try await SmartFolderOrganizer.plan(folder: dir, strategy: .bySizeTier)
        #expect(plan.items.count == 3)

        let byName = Dictionary(uniqueKeysWithValues: plan.items.map { ($0.fileName, $0) })
        #expect(byName["large.dat"]?.groupName == "Large (100 MB+)")
        #expect(byName["medium.dat"]?.groupName == "Medium (10–100 MB)")
        #expect(byName["small.dat"]?.groupName == "Small (< 10 MB)")

        #expect(
            plan.groupSummaries.map(\.groupName) == [
                "Large (100 MB+)",
                "Medium (10–100 MB)",
                "Small (< 10 MB)",
            ])
    }

    @Test func skipsHiddenFilesSymlinksAndAppPackages() async throws {
        let dir = try makeOrganizerTempDir("skip-safety")
        let external = try makeOrganizerTempDir("external")
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: external)
        }

        let visibleFile = dir.appending(path: "visible.txt")
        try writeFile("hello", to: visibleFile)
        try writeFile("ds-store", to: dir.appending(path: ".DS_Store"))
        try writeFile("secret", to: dir.appending(path: ".env"))
        try writeFile("nested-secret", to: dir.appending(path: ".hidden-dir/inside.txt"))
        try writeFile("outside", to: external.appending(path: "outside.txt"))
        try writeFile("bundle-plist", to: dir.appending(path: "Sample.app/Contents/Info.plist"))

        let fm = FileManager.default
        try fm.createSymbolicLink(at: dir.appending(path: "file-link.txt"), withDestinationURL: visibleFile)
        try fm.createSymbolicLink(at: dir.appending(path: "dir-link"), withDestinationURL: external)
        try fm.createSymbolicLink(at: dir.appending(path: "loop-link"), withDestinationURL: dir)

        let flatPlan = try await SmartFolderOrganizer.plan(
            folder: dir,
            strategy: .byFileType,
            includeSubfolders: false)
        #expect(flatPlan.items.map(\.fileName) == ["visible.txt"])
        #expect(flatPlan.skippedHiddenOrSymlinkCount >= 5)

        let recursivePlan = try await SmartFolderOrganizer.plan(
            folder: dir,
            strategy: .byFileType,
            includeSubfolders: true)
        #expect(recursivePlan.items.map(\.fileName) == ["visible.txt"])
        #expect(recursivePlan.skippedHiddenOrSymlinkCount >= 5)
    }

    @Test func resolvesCollisionsAgainstDiskAndInBatchNamesAndRestoresCleanlyOnUndo() async throws {
        let dir = try makeOrganizerTempDir("collisions")
        defer { try? FileManager.default.removeItem(at: dir) }

        let existingOnDisk = dir.appending(path: "PDFs & Documents/report.pdf")
        let batchFirst = dir.appending(path: "sub-a/report.pdf")
        let batchSecond = dir.appending(path: "sub-b/report.pdf")

        try writeFile("disk-original", to: existingOnDisk)
        try writeFile("sub-a-version", to: batchFirst)
        try writeFile("sub-b-version", to: batchSecond)

        let plan = try await SmartFolderOrganizer.plan(
            folder: dir,
            strategy: .byFileType,
            includeSubfolders: true)

        #expect(plan.items.count == 2)
        #expect(plan.collisionCount == 2)
        #expect(plan.items.allSatisfy { $0.hadCollisionResolved })
        #expect(plan.items.map(\.destinationFileName) == ["report-2.pdf", "report-3.pdf"])

        let receipt = try await SmartFolderOrganizer.execute(
            plan: plan,
            selectedIDs: Set(plan.items.map(\.id)))

        // PDFs & Documents already existed, so createdDirectories must stay empty.
        #expect(receipt.createdDirectories.isEmpty)
        #expect(try Data(contentsOf: existingOnDisk) == Data("disk-original".utf8))
        #expect(
            try Data(contentsOf: dir.appending(path: "PDFs & Documents/report-2.pdf"))
                == Data("sub-a-version".utf8))
        #expect(
            try Data(contentsOf: dir.appending(path: "PDFs & Documents/report-3.pdf"))
                == Data("sub-b-version".utf8))

        let undo = try await SmartFolderOrganizer.undo(receipt: receipt)
        #expect(undo.restoredCount == 2)
        #expect(undo.removedEmptyDirectoryCount == 0)
        #expect(try Data(contentsOf: existingOnDisk) == Data("disk-original".utf8))
        #expect(try Data(contentsOf: batchFirst) == Data("sub-a-version".utf8))
        #expect(try Data(contentsOf: batchSecond) == Data("sub-b-version".utf8))
        #expect(!FileManager.default.fileExists(atPath: dir.appending(path: "PDFs & Documents/report-2.pdf").path))
        #expect(!FileManager.default.fileExists(atPath: dir.appending(path: "PDFs & Documents/report-3.pdf").path))
    }

    @Test func rollsBackPriorMovesAndEmptyFoldersOnMidBatchDestinationCollision() async throws {
        let dir = try makeOrganizerTempDir("rollback")
        defer { try? FileManager.default.removeItem(at: dir) }

        let imageFile = dir.appending(path: "a.jpg")
        let pdfFile = dir.appending(path: "b.pdf")
        let audioFile = dir.appending(path: "c.mp3")

        try writeFile("image-payload", to: imageFile)
        try writeFile("pdf-payload", to: pdfFile)
        try writeFile("audio-payload", to: audioFile)

        let plan = try await SmartFolderOrganizer.plan(folder: dir, strategy: .byFileType)
        #expect(plan.items.map(\.fileName) == ["a.jpg", "b.pdf", "c.mp3"])

        // Simulate an external race: destination for item #2 appears after planning.
        let occupiedDestination = dir.appending(path: "PDFs & Documents/b.pdf")
        try writeFile("protected-existing", to: occupiedDestination)

        await #expect(throws: SmartFolderOrganizerError.destinationOccupied("b.pdf")) {
            _ = try await SmartFolderOrganizer.execute(
                plan: plan,
                selectedIDs: Set(plan.items.map(\.id)))
        }

        let fm = FileManager.default
        // Item #1 (a.jpg) must have been rolled back and newly created Images/ removed.
        #expect(try Data(contentsOf: imageFile) == Data("image-payload".utf8))
        #expect(!fm.fileExists(atPath: dir.appending(path: "Images").path))
        // Item #2 source and pre-existing destination must both stay intact.
        #expect(try Data(contentsOf: pdfFile) == Data("pdf-payload".utf8))
        #expect(try Data(contentsOf: occupiedDestination) == Data("protected-existing".utf8))
        // Item #3 must remain untouched.
        #expect(try Data(contentsOf: audioFile) == Data("audio-payload".utf8))
        #expect(!fm.fileExists(atPath: dir.appending(path: "Audio").path))
    }

    @Test func undoRefusesToOverwriteOccupiedOriginalPathAndValidatesErrors() async throws {
        let dir = try makeOrganizerTempDir("undo-guard")
        defer { try? FileManager.default.removeItem(at: dir) }

        let noteFile = dir.appending(path: "notes.txt")
        try writeFile("original-notes", to: noteFile)

        await #expect(throws: SmartFolderOrganizerError.notADirectory("notes.txt")) {
            _ = try await SmartFolderOrganizer.plan(folder: noteFile, strategy: .byFileType)
        }

        let plan = try await SmartFolderOrganizer.plan(folder: dir, strategy: .byFileType)
        await #expect(throws: SmartFolderOrganizerError.nothingSelected) {
            _ = try await SmartFolderOrganizer.execute(plan: plan, selectedIDs: [])
        }

        let receipt = try await SmartFolderOrganizer.execute(
            plan: plan,
            selectedIDs: Set(plan.items.map(\.id)))

        // User creates a brand-new file at the original path before clicking Undo.
        try writeFile("new-notes", to: noteFile)

        await #expect(throws: SmartFolderOrganizerError.destinationOccupied("notes.txt")) {
            _ = try await SmartFolderOrganizer.undo(receipt: receipt)
        }

        // Neither the new file nor the organized file was overwritten.
        #expect(try Data(contentsOf: noteFile) == Data("new-notes".utf8))
        #expect(
            try Data(contentsOf: dir.appending(path: "Code & Text/notes.txt"))
                == Data("original-notes".utf8))
    }

    @MainActor
    @Test func viewModelPreviewsOrganizesAndUndoesWithRelaunchGate() async throws {
        let dir = try makeOrganizerTempDir("vm")
        defer { try? FileManager.default.removeItem(at: dir) }

        let photo = dir.appending(path: "sunset.png")
        let archive = dir.appending(path: "bundle.zip")
        try writeFile("png-data", to: photo)
        try writeFile("zip-data", to: archive)

        let gate = RelaunchGate()
        let model = SmartFolderOrganizerViewModel(relaunchGate: gate)

        #expect(!model.setFolder(photo))
        #expect(model.error != nil)

        #expect(model.setFolder(dir))
        #expect(model.error == nil)

        model.buildPreview()
        await model.waitForCurrentTask()

        let plan = try #require(model.plan)
        #expect(plan.items.count == 2)
        #expect(model.allSelected)
        #expect(!gate.isBusy)

        // Deselect one item and organize only the remaining selection.
        let photoItem = try #require(plan.items.first { $0.fileName == "sunset.png" })
        model.toggleSelection(for: photoItem.id)
        #expect(model.selectedCount == 1)

        model.organizeSelected()
        await model.waitForCurrentTask()

        #expect(model.lastReceipt?.movedPairs.count == 1)
        #expect(FileManager.default.fileExists(atPath: photo.path))
        #expect(!FileManager.default.fileExists(atPath: archive.path))
        #expect(FileManager.default.fileExists(atPath: dir.appending(path: "Archives/bundle.zip").path))
        #expect(!gate.isBusy)

        // Undo restores the organized file and removes the empty Archives folder.
        model.undoLastOrganize()
        await model.waitForCurrentTask()

        #expect(model.lastReceipt == nil)
        #expect(try Data(contentsOf: archive) == Data("zip-data".utf8))
        #expect(!FileManager.default.fileExists(atPath: dir.appending(path: "Archives").path))
        #expect(model.plan?.items.count == 2)
        #expect(!gate.isBusy)
    }
}
