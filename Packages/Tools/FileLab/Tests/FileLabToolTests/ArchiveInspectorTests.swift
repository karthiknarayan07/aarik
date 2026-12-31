import AppCore
import Foundation
import Testing

@testable import FileLabTool

private func makeArchiveTestDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(
        path: "archive-inspector-tests-\(UUID().uuidString)",
        directoryHint: .isDirectory
    )
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func collectAllPaths(under directory: URL) throws -> [String] {
    guard let enumerator = FileManager.default.enumerator(
        at: directory,
        includingPropertiesForKeys: nil,
        options: []
    ) else {
        return []
    }
    var paths: [String] = []
    while let item = enumerator.nextObject() as? URL {
        paths.append(item.lastPathComponent)
    }
    return paths
}

@Suite struct ArchiveInspectorTests {
    @Test func isSafeRelativePathRejectsZipSlipAndAcceptsNormalPaths() {
        #expect(!ArchiveInspectorService.isSafeRelativePath(""))
        #expect(!ArchiveInspectorService.isSafeRelativePath("../escape.txt"))
        #expect(!ArchiveInspectorService.isSafeRelativePath("/etc/passwd"))
        #expect(!ArchiveInspectorService.isSafeRelativePath("a/../../b.txt"))
        #expect(!ArchiveInspectorService.isSafeRelativePath("a/.."))
        #expect(!ArchiveInspectorService.isSafeRelativePath("folder\\nested.txt"))
        #expect(!ArchiveInspectorService.isSafeRelativePath("C:windows.txt"))
        #expect(!ArchiveInspectorService.isSafeRelativePath("./file.txt"))

        #expect(ArchiveInspectorService.isSafeRelativePath("docs/report.pdf"))
        #expect(ArchiveInspectorService.isSafeRelativePath("README.md"))
        #expect(ArchiveInspectorService.isSafeRelativePath("assets/v1..2/hero.png"))
        #expect(ArchiveInspectorService.isSafeRelativePath("docs/"))
    }

    @Test func isMacOSJunkPathDetectsFinderClutter() {
        #expect(ArchiveInspectorService.isMacOSJunkPath(".DS_Store"))
        #expect(ArchiveInspectorService.isMacOSJunkPath("nested/.DS_Store"))
        #expect(ArchiveInspectorService.isMacOSJunkPath("__MACOSX/foo"))
        #expect(ArchiveInspectorService.isMacOSJunkPath("__MACOSX/"))
        #expect(ArchiveInspectorService.isMacOSJunkPath("._bar.png"))
        #expect(ArchiveInspectorService.isMacOSJunkPath("docs/._report.pdf"))

        #expect(!ArchiveInspectorService.isMacOSJunkPath("docs/report.pdf"))
        #expect(!ArchiveInspectorService.isMacOSJunkPath(".gitignore"))
        #expect(!ArchiveInspectorService.isMacOSJunkPath("images/photo_01.png"))
    }

    @Test func crc32MatchesStandardIEEEVector() {
        let standardPayload = Data("123456789".utf8)
        #expect(ArchiveInspectorService.crc32(of: standardPayload) == 0xCBF4_3926)
        #expect(ArchiveInspectorService.crc32(of: Data()) == 0x0000_0000)
    }

    @Test func inspectAndSelectivelyExtractStoredAndDeflateWithJunkAndCollisionProtection() async throws {
        let rootDir = try makeArchiveTestDir()
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let zipURL = rootDir.appending(path: "bundle.zip")
        let extractDir = rootDir.appending(path: "extracted", directoryHint: .isDirectory)

        let storedPayload = Data("Stored readme payload for quick verification.".utf8)
        let deflateText = String(repeating: "Selective ZIP deflate content line 0123456789.\n", count: 80)
        let deflatePayload = Data(deflateText.utf8)
        let dsStorePayload = Data([0x00, 0x00, 0x00, 0x01, 0x42, 0x75, 0x64, 0x31])

        try ArchiveInspectorService.makeTestZip(
            entries: [
                (path: "docs/", data: Data(), compress: false),
                (path: "docs/report.txt", data: deflatePayload, compress: true),
                (path: "notes/readme.txt", data: storedPayload, compress: false),
                (path: ".DS_Store", data: dsStorePayload, compress: false),
                (path: "__MACOSX/._report.txt", data: Data([0x00, 0x05, 0x16, 0x07]), compress: false),
            ],
            at: zipURL
        )

        // Inspect without extracting anything to disk.
        let inspection = try await ArchiveInspectorService.inspectZip(at: zipURL)
        #expect(inspection.archiveName == "bundle.zip")
        #expect(inspection.archiveByteSize > 0)
        #expect(inspection.fileCount == 4)
        #expect(inspection.directoryCount == 1)
        #expect(inspection.junkCount == 2)
        #expect(inspection.junkBytes == Int64(dsStorePayload.count + 4))
        #expect(!FileManager.default.fileExists(atPath: extractDir.path))

        let reportEntry = try #require(inspection.entries.first { $0.path == "docs/report.txt" })
        #expect(reportEntry.compressionMethod == 8)
        #expect(reportEntry.uncompressedBytes == Int64(deflatePayload.count))
        #expect(reportEntry.compressedBytes < reportEntry.uncompressedBytes)
        #expect(reportEntry.compressionRatioPercent > 50)
        #expect(reportEntry.crc32 == ArchiveInspectorService.crc32(of: deflatePayload))
        #expect(!reportEntry.isMacOSJunk)

        let readmeEntry = try #require(inspection.entries.first { $0.path == "notes/readme.txt" })
        #expect(readmeEntry.compressionMethod == 0)
        #expect(readmeEntry.compressionRatioPercent == 0)

        // Selectively extract ONLY docs/report.txt (plus .DS_Store which must be skipped).
        let firstExtract = try await ArchiveInspectorService.extractEntries(
            ["docs/report.txt", ".DS_Store"],
            from: zipURL,
            into: extractDir,
            flattenFolders: false,
            skipMacOSJunk: true
        )
        #expect(firstExtract.extractedURLs.count == 1)
        #expect(firstExtract.skippedJunkCount == 1)
        #expect(firstExtract.totalBytesWritten == Int64(deflatePayload.count))

        let extractedReportURL = try #require(firstExtract.extractedURLs.first)
        #expect(extractedReportURL.lastPathComponent == "report.txt")
        #expect(extractedReportURL.deletingLastPathComponent().lastPathComponent == "docs")

        let extractedBytes = try Data(contentsOf: extractedReportURL)
        #expect(extractedBytes == deflatePayload)
        #expect(ArchiveInspectorService.crc32(of: extractedBytes) == reportEntry.crc32)

        // Ensure unselected files and junk were NOT written.
        let unselectedPath = extractDir.appending(path: "notes/readme.txt")
        let junkPath = extractDir.appending(path: ".DS_Store")
        #expect(!FileManager.default.fileExists(atPath: unselectedPath.path))
        #expect(!FileManager.default.fileExists(atPath: junkPath.path))

        // Re-extracting the same file must never overwrite; it creates report-2.txt.
        let secondExtract = try await ArchiveInspectorService.extractEntries(
            ["docs/report.txt"],
            from: zipURL,
            into: extractDir,
            flattenFolders: false,
            skipMacOSJunk: true
        )
        #expect(secondExtract.extractedURLs.count == 1)
        let renamedURL = try #require(secondExtract.extractedURLs.first)
        #expect(renamedURL.lastPathComponent == "report-2.txt")
        #expect(try Data(contentsOf: renamedURL) == deflatePayload)
        #expect(try Data(contentsOf: extractedReportURL) == deflatePayload)

        // Verify zero .partial- leftovers anywhere in the destination directory tree.
        let allNames = try collectAllPaths(under: extractDir)
        #expect(allNames.allSatisfy { !$0.contains(".partial-") })
    }

    @Test func extractRejectsZipSlipEntryAndFlattensSafeSubfolders() async throws {
        let rootDir = try makeArchiveTestDir()
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let zipURL = rootDir.appending(path: "mixed.zip")
        let extractDir = rootDir.appending(path: "out", directoryHint: .isDirectory)
        let safePayload = Data("Nested safe payload".utf8)

        try ArchiveInspectorService.makeTestZip(
            entries: [
                (path: "../escape.txt", data: Data("evil".utf8), compress: false),
                (path: "deep/nested/safe.txt", data: safePayload, compress: true),
            ],
            at: zipURL
        )

        await #expect(throws: ArchiveInspectorError.unsafeEntryPath("../escape.txt")) {
            try await ArchiveInspectorService.extractEntries(
                ["../escape.txt"],
                from: zipURL,
                into: extractDir,
                flattenFolders: true
            )
        }
        let escapedURL = rootDir.appending(path: "escape.txt")
        #expect(!FileManager.default.fileExists(atPath: escapedURL.path))

        let flattened = try await ArchiveInspectorService.extractEntries(
            ["deep/nested/safe.txt"],
            from: zipURL,
            into: extractDir,
            flattenFolders: true
        )
        let outputURL = try #require(flattened.extractedURLs.first)
        #expect(outputURL.deletingLastPathComponent().standardizedFileURL == extractDir.standardizedFileURL)
        #expect(outputURL.lastPathComponent == "safe.txt")
        #expect(try Data(contentsOf: outputURL) == safePayload)
    }

    @Test func inspectRejectsNonZipAndCorruptPayloadFailsChecksum() async throws {
        let rootDir = try makeArchiveTestDir()
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let plainTextURL = rootDir.appending(path: "not-a-zip.txt")
        try Data("Hello plain text, definitely not a ZIP archive.".utf8).write(to: plainTextURL)

        await #expect(throws: ArchiveInspectorError.notAZipArchive) {
            try await ArchiveInspectorService.inspectZip(at: plainTextURL)
        }

        // Build a Stored ZIP, flip one byte in its payload, and verify CRC-32 mismatch is caught.
        let corruptZipURL = rootDir.appending(path: "corrupt.zip")
        let original = Data("ABCDEFGHIJKLMNOP".utf8)
        try ArchiveInspectorService.makeTestZip(
            entries: [(path: "check.bin", data: original, compress: false)],
            at: corruptZipURL
        )
        var rawZip = try Data(contentsOf: corruptZipURL)
        let payloadOffset = 30 + "check.bin".utf8.count
        rawZip[payloadOffset] ^= 0xFF
        try rawZip.write(to: corruptZipURL)

        let extractDir = rootDir.appending(path: "corrupt-out", directoryHint: .isDirectory)
        await #expect(throws: ArchiveInspectorError.checksumMismatch("check.bin")) {
            try await ArchiveInspectorService.extractEntries(
                ["check.bin"],
                from: corruptZipURL,
                into: extractDir
            )
        }
        let leftovers = (try? collectAllPaths(under: extractDir)) ?? []
        #expect(leftovers.allSatisfy { !$0.contains(".partial-") })
    }

    @Test @MainActor func modelFiltersSelectsAndExtractsWithRelaunchGate() async throws {
        let rootDir = try makeArchiveTestDir()
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let zipURL = rootDir.appending(path: "model-sample.zip")
        let extractDir = rootDir.appending(path: "model-out", directoryHint: .isDirectory)
        let docData = Data("Quarterly summary".utf8)
        let imageData = Data(repeating: 0xAB, count: 256)

        try ArchiveInspectorService.makeTestZip(
            entries: [
                (path: "docs/summary.txt", data: docData, compress: true),
                (path: "images/banner.bin", data: imageData, compress: false),
                (path: ".DS_Store", data: Data([0x01, 0x02]), compress: false),
            ],
            at: zipURL
        )

        let gate = RelaunchGate()
        let model = ArchiveInspectorModel(relaunchGate: gate)
        model.loadArchive(from: zipURL)
        await model.waitForCurrentTask()

        #expect(model.error == nil)
        #expect(model.inspection?.fileCount == 3)
        #expect(model.filteredEntries.count == 2)
        #expect(!model.canExtract)

        model.hideMacOSJunk = false
        #expect(model.filteredEntries.count == 3)

        model.hideMacOSJunk = true
        model.searchQuery = "summary"
        #expect(model.filteredEntries.map(\.path) == ["docs/summary.txt"])

        model.selectAllVisible()
        #expect(model.selectedCount == 1)
        #expect(model.selectedBytes == Int64(docData.count))
        #expect(model.canExtract)

        model.extractSelected(to: extractDir)
        await model.waitForCurrentTask()

        #expect(!gate.isBusy)
        #expect(model.error == nil)
        #expect(model.lastResult?.extractedURLs.count == 1)
        #expect(model.lastResult?.totalBytesWritten == Int64(docData.count))

        model.clearSelection()
        #expect(!model.canExtract)

        await model.cancelAndWait()
    }
}
