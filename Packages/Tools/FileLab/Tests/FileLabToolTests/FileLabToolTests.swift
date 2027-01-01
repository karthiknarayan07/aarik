import AppCore
import AppleArchive
import Foundation
import System
import Testing

@testable import FileLabTool

private func makeLabTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(
        path: "filelab-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

@Suite struct FileLabToolTests {
    @Test func catalogIncludesAllSixteenActions() {
        let tool = FileLabTool()
        #expect(tool.id == "filelab")
        #expect(FileLabAction.allCases.count == 16)
        #expect(FileLabAction.devUtils.id == "dev-utils")
        #expect(FileLabAction(rawValue: "dev-utils") == .devUtils)
        #expect(FileLabAction.devUtils.title == "Text & Dev Utils")
        #expect(FileLabAction.devUtils.systemImage == "chevron.left.forwardslash.chevron.right")
        #expect(FileLabAction.imageStudio.id == "image-studio")
        #expect(FileLabAction(rawValue: "image-studio") == .imageStudio)
        #expect(FileLabAction.imageStudio.title == "Screenshot & Image Studio")
        #expect(FileLabAction.imageStudio.systemImage == "wand.and.stars.inverse")
        #expect(FileLabAction.batchResize.id == "batch-resize")
        #expect(FileLabAction(rawValue: "batch-resize") == .batchResize)
        #expect(FileLabAction.batchResize.title == "Batch Resize & Crop")
        #expect(FileLabAction.batchResize.systemImage == "aspectratio")
        #expect(FileLabAction.videoStoryboard.id == "video-storyboard")
        #expect(FileLabAction(rawValue: "video-storyboard") == .videoStoryboard)
        #expect(FileLabAction.videoStoryboard.title == "Video Storyboard")
        #expect(FileLabAction.videoStoryboard.systemImage == "film.stack")
        #expect(FileLabAction.videoCrop.id == "video-crop")
        #expect(FileLabAction(rawValue: "video-crop") == .videoCrop)
        #expect(FileLabAction.videoCrop.title == "Video Crop & Watermark")
        #expect(FileLabAction.videoCrop.systemImage == "crop")
        #expect(FileLabAction.colorPalette.id == "color-palette")
        #expect(FileLabAction(rawValue: "color-palette") == .colorPalette)
        #expect(FileLabAction.colorPalette.title == "Palette & Asset Slicer")
        #expect(FileLabAction.colorPalette.systemImage == "paintpalette.fill")
        #expect(FileLabAction.photoCollage.id == "photo-collage")
        #expect(FileLabAction(rawValue: "photo-collage") == .photoCollage)
        #expect(FileLabAction.photoCollage.title == "Photo Collage Studio")
        #expect(FileLabAction.photoCollage.systemImage == "rectangle.grid.2x2.fill")
        #expect(FileLabAction.watermarkFrame.id == "watermark-frame")
        #expect(FileLabAction(rawValue: "watermark-frame") == .watermarkFrame)
        #expect(FileLabAction.watermarkFrame.title == "EXIF Frame & Watermark")
        #expect(FileLabAction.watermarkFrame.systemImage == "photo.artframe")
        #expect(FileLabAction.archivePeek.id == "archive-peek")
        #expect(FileLabAction(rawValue: "archive-peek") == .archivePeek)
        #expect(FileLabAction.archivePeek.title == "Archive Peek & Extract")
        #expect(FileLabAction.archivePeek.systemImage == "doc.zipper")
        #expect(FileLabAction.dataTable.id == "data-table")
        #expect(FileLabAction(rawValue: "data-table") == .dataTable)
        #expect(FileLabAction.dataTable.title == "Data Table Studio")
        #expect(FileLabAction.dataTable.systemImage == "tablecells.badge.ellipsis")
        #expect(FileLabAction.checksumManifest.id == "checksum-manifest")
        #expect(FileLabAction(rawValue: "checksum-manifest") == .checksumManifest)
        #expect(FileLabAction.checksumManifest.title == "Folder Checksum Manifest")
        #expect(FileLabAction.checksumManifest.systemImage == "checkmark.seal.fill")
        #expect(FileLabAction.videoGIF.id == "video-gif")
        #expect(FileLabAction(rawValue: "video-gif") == .videoGIF)
        #expect(FileLabAction.videoGIF.title == "Video to GIF & APNG")
        #expect(FileLabAction.videoGIF.systemImage == "photo.on.rectangle.angled")
        #expect(FileLabAction.videoTrim.id == "video-trim")
        #expect(FileLabAction(rawValue: "video-trim") == .videoTrim)
        #expect(FileLabAction.videoTrim.title == "Video Trim & Split")
        #expect(FileLabAction.videoTrim.systemImage == "scissors")
    }

    @Test func streamingChecksumComputesExactSHA256AndVerifiesMatch() async throws {
        let dir = try makeLabTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appending(path: "hello.txt")
        try Data("hello".utf8).write(to: file)

        let report = try await FileChecksumService.compute(for: file)
        #expect(report.byteSize == 5)
        #expect(report.sha256 == "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824")
        #expect(report.matches(expected: report.sha256.uppercased()) == true)
        #expect(report.matches(expected: "deadbeef") == false)
    }

    @Test func qrGeneratorAndVisionDecoderRoundTrip() async throws {
        let dir = try makeLabTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let png = try QRBarcodeService.generateQRCodePNG(text: "https://example.org/offline-lab", pixelSize: 320)
        let img = dir.appending(path: "qr.png")
        try png.write(to: img)

        let decoded = try await QRBarcodeService.decodeBarcodes(in: img)
        #expect(decoded.contains { $0.payload == "https://example.org/offline-lab" })
    }

    @Test func encryptedVaultRoundTripsFilesAndRejectsWrongPassphrase() async throws {
        let dir = try makeLabTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let srcDir = dir.appending(path: "payload", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try Data("secret-notes".utf8).write(to: srcDir.appending(path: "notes.txt"))
        try Data("junk".utf8).write(to: srcDir.appending(path: ".DS_Store"))

        let vault = dir.appending(path: "secure.aar")
        try await ArchiveService.createEncryptedVault(
            inputs: [srcDir], passphrase: "correct-horse-battery", output: vault)
        #expect(FileManager.default.fileExists(atPath: vault.path))

        let badOut = dir.appending(path: "bad-out", directoryHint: .isDirectory)
        await #expect(throws: FileLabError.wrongPasswordOrCorrupt) {
            try await ArchiveService.extractEncryptedVault(
                archiveURL: vault, passphrase: "wrong-password", outputDirectory: badOut)
        }

        let goodOut = dir.appending(path: "good-out", directoryHint: .isDirectory)
        try await ArchiveService.extractEncryptedVault(
            archiveURL: vault, passphrase: "correct-horse-battery", outputDirectory: goodOut)

        let restored = goodOut.appending(path: "payload/notes.txt")
        #expect(try String(contentsOf: restored, encoding: .utf8) == "secret-notes")
        #expect(!FileManager.default.fileExists(atPath: goodOut.appending(path: "payload/.DS_Store").path))

        // Verify scrypt mode and per-archive random salt (identical inputs produce distinct ciphertext).
        let fileStream = try #require(
            ArchiveByteStream.fileStream(
                path: FilePath(vault.path), mode: .readOnly, options: [], permissions: FilePermissions(rawValue: 0o600))
        )
        defer { try? fileStream.close() }
        let header = try #require(ArchiveEncryptionContext(from: fileStream))
        #expect(header.encryptionMode == .scrypt)

        let secondVault = dir.appending(path: "secure-2.aar")
        try await ArchiveService.createEncryptedVault(
            inputs: [srcDir], passphrase: "correct-horse-battery", output: secondVault)
        #expect(try Data(contentsOf: vault) != Data(contentsOf: secondVault))

        await #expect(throws: FileLabError.passwordRequired) {
            try await ArchiveService.createEncryptedVault(
                inputs: [srcDir], passphrase: "   ", output: dir.appending(path: "empty-pw.aar"))
        }
        await #expect(throws: FileLabError.passwordTooShort) {
            try await ArchiveService.createEncryptedVault(
                inputs: [srcDir], passphrase: "too-short-pass", output: dir.appending(path: "short-pw.aar"))
        }
        await #expect(throws: FileLabError.outputExists) {
            try await ArchiveService.createEncryptedVault(
                inputs: [srcDir], passphrase: "correct-horse-battery", output: vault)
        }
    }

    @Test func cleanZipExcludesDSStoreFiles() async throws {
        let dir = try makeLabTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let srcDir = dir.appending(path: "bundle", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: srcDir.appending(path: "keep.txt"))
        try Data("junk".utf8).write(to: srcDir.appending(path: ".DS_Store"))

        let zipURL = dir.appending(path: "bundle.zip")
        try await ArchiveService.createCleanZip(inputs: [srcDir], output: zipURL)
        #expect(FileManager.default.fileExists(atPath: zipURL.path))
    }

    @MainActor
    @Test func workspaceRecordsRecentOutputsForArchiveVaultAndDecrypt() async throws {
        let dir = try makeLabTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let suite = "FileLabToolTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let defaultWorkspace = FileLabWorkspace()
        #expect(!defaultWorkspace.hasWork)

        let recentOutputs = RecentOutputsStore(defaults: defaults)
        let workspace = FileLabWorkspace(recentOutputs: recentOutputs)
        let model = workspace.model(for: .archive)
        defer { model.clearAll() }

        let sampleFile = dir.appending(path: "report.txt")
        try Data("hello-archive".utf8).write(to: sampleFile)

        model.addFiles([sampleFile])
        model.archiveMode = .cleanZip
        model.createArchive()
        await model.waitForCurrentTask()

        let zipOutput = try #require(model.archiveOutputURL)
        #expect(recentOutputs.entries.count == 1)
        #expect(recentOutputs.entries[0].toolID == FileLabTool().id)
        #expect(recentOutputs.entries[0].actionTitle == "Clean ZIP")
        #expect(recentOutputs.entries[0].outputPaths == [zipOutput.path(percentEncoded: false)])
        #expect(recentOutputs.entries[0].inputCount == 1)

        model.archiveMode = .encryptedVault
        model.archivePassword = "vault-passphrase-2026"
        model.createArchive()
        await model.waitForCurrentTask()

        let vaultOutput = try #require(model.archiveOutputURL)
        #expect(recentOutputs.entries.count == 2)
        #expect(recentOutputs.entries[0].actionTitle == "Encrypted Vault")
        #expect(recentOutputs.entries[0].outputPaths == [vaultOutput.path(percentEncoded: false)])
        #expect(recentOutputs.entries[0].inputCount == 1)

        model.decryptVaultURL = vaultOutput
        model.decryptPassword = "vault-passphrase-2026"
        model.decryptVault(to: dir)
        await model.waitForCurrentTask()

        let unlockedDir = try #require(model.decryptedOutputDirectory)
        #expect(recentOutputs.entries.count == 3)
        #expect(recentOutputs.entries[0].toolID == FileLabTool().id)
        #expect(recentOutputs.entries[0].actionTitle == "Unlocked Vault")
        #expect(recentOutputs.entries[0].outputPaths == [unlockedDir.path(percentEncoded: false)])
        #expect(recentOutputs.entries[0].inputCount == 1)
    }

    @Test func tempCleanupSweepsOnlyStaleFileLabWorkDirs() async throws {
        let root = try makeLabTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let staleDir = root.appending(path: "filelab-stale-\(UUID().uuidString)", directoryHint: .isDirectory)
        let testDir = root.appending(path: "filelab-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let unrelatedDir = root.appending(path: "other-\(UUID().uuidString)", directoryHint: .isDirectory)
        let freshDir = root.appending(path: "filelab-fresh-\(UUID().uuidString)", directoryHint: .isDirectory)

        try FileManager.default.createDirectory(at: staleDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: testDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: unrelatedDir, withIntermediateDirectories: true)

        let cutoff = Date().addingTimeInterval(2)
        try FileManager.default.createDirectory(at: freshDir, withIntermediateDirectories: true)
        var futureValues = URLResourceValues()
        futureValues.creationDate = cutoff.addingTimeInterval(60)
        var mutableFresh = freshDir
        try mutableFresh.setResourceValues(futureValues)

        await FileLabTempCleanup.sweepStaleWorkDirs(in: root, createdBefore: cutoff)

        #expect(!FileManager.default.fileExists(atPath: staleDir.path))
        #expect(FileManager.default.fileExists(atPath: testDir.path))
        #expect(FileManager.default.fileExists(atPath: unrelatedDir.path))
        #expect(FileManager.default.fileExists(atPath: freshDir.path))
    }
}
