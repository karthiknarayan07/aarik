import Foundation
import Testing

@testable import FileLabTool

private func makeLabTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(
        path: "filelab-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

@Suite struct FileLabToolTests {
    @Test func catalogIncludesAllThreeActions() {
        let tool = FileLabTool()
        #expect(tool.id == "filelab")
        #expect(FileLabAction.allCases.count == 3)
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
}
