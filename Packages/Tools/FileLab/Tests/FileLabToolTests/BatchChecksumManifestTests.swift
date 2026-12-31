import AppCore
import Foundation
import Testing

@testable import FileLabTool

private func makeManifestTestDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(
        path: "batch-checksum-manifest-tests-\(UUID().uuidString)",
        directoryHint: .isDirectory
    )
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func writeTestFile(_ data: Data, to url: URL) throws {
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    try data.write(to: url)
}

private func collectFileNames(under directory: URL) -> [String] {
    guard let enumerator = FileManager.default.enumerator(
        at: directory,
        includingPropertiesForKeys: nil,
        options: []
    ) else {
        return []
    }
    var names: [String] = []
    while let item = enumerator.nextObject() as? URL {
        names.append(item.lastPathComponent)
    }
    return names
}

@Suite struct BatchChecksumManifestTests {
    private static let emptySHA256 = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
    private static let abcSHA256 = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    private static let emptySHA512 =
        "cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce"
        + "47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e"
    private static let abcSHA512 =
        "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a"
        + "2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f"

    @Test func formatAndParseManifestRoundTripsSHA256AndSHA512WithCommentsAndBinaryIndicator() throws {
        let sha256Entries = [
            ChecksumManifestEntry(relativePath: "z/last.txt", hexDigest: Self.abcSHA256, byteSize: 3),
            ChecksumManifestEntry(relativePath: "a/first.txt", hexDigest: Self.emptySHA256, byteSize: 0),
        ]

        let formatted256 = BatchChecksumManifestService.formatManifest(sha256Entries)
        let expected256 = "\(Self.emptySHA256)  a/first.txt\n\(Self.abcSHA256)  z/last.txt\n"
        #expect(formatted256 == expected256)

        let parsed256 = try BatchChecksumManifestService.parseManifest(formatted256)
        #expect(parsed256.algorithm == .sha256)
        #expect(parsed256.entries.count == 2)
        #expect(parsed256.entries[0].relativePath == "a/first.txt")
        #expect(parsed256.entries[0].hexDigest == Self.emptySHA256)
        #expect(parsed256.entries[1].relativePath == "z/last.txt")
        #expect(parsed256.entries[1].hexDigest == Self.abcSHA256)

        // Parse SHA-512 with comments, blank lines, CRLF, uppercase hex, and `*` binary indicator.
        let sha512Text = [
            "# Generated offline manifest",
            "",
            "\(Self.abcSHA512.uppercased()) *assets/hero image.png",
            "   # Indented comment",
            "\(Self.emptySHA512)  ./empty.bin",
            "",
        ].joined(separator: "\r\n")

        let parsed512 = try BatchChecksumManifestService.parseManifest(sha512Text)
        #expect(parsed512.algorithm == .sha512)
        #expect(parsed512.entries.count == 2)
        #expect(parsed512.entries[0].relativePath == "assets/hero image.png")
        #expect(parsed512.entries[0].hexDigest == Self.abcSHA512)
        #expect(parsed512.entries[1].relativePath == "empty.bin")
        #expect(parsed512.entries[1].hexDigest == Self.emptySHA512)
    }

    @Test func parseManifestRejectsZipSlipTraversalAbsoluteAndMalformedLines() {
        let traversalLine = "\(Self.abcSHA256)  ../escape.txt\n"
        #expect(throws: BatchChecksumManifestError.unsafeManifestPath("../escape.txt")) {
            _ = try BatchChecksumManifestService.parseManifest(traversalLine)
        }

        let nestedTraversal = "\(Self.abcSHA256)  a/../../secret.txt\n"
        #expect(throws: BatchChecksumManifestError.unsafeManifestPath("a/../../secret.txt")) {
            _ = try BatchChecksumManifestService.parseManifest(nestedTraversal)
        }

        let absoluteLine = "\(Self.abcSHA256)  /etc/passwd\n"
        #expect(throws: BatchChecksumManifestError.unsafeManifestPath("/etc/passwd")) {
            _ = try BatchChecksumManifestService.parseManifest(absoluteLine)
        }

        let mixedAlgorithms = "\(Self.abcSHA256)  one.txt\n\(Self.abcSHA512)  two.txt\n"
        #expect(throws: BatchChecksumManifestError.invalidManifestFormat) {
            _ = try BatchChecksumManifestService.parseManifest(mixedAlgorithms)
        }

        #expect(throws: BatchChecksumManifestError.invalidManifestFormat) {
            _ = try BatchChecksumManifestService.parseManifest("# only comments\n\n")
        }

        #expect(throws: BatchChecksumManifestError.invalidManifestFormat) {
            _ = try BatchChecksumManifestService.parseManifest("not-a-valid-hex  file.txt\n")
        }
    }

    @Test func streamDigestMatchesStandardVectorsAndMultiChunkFiles() throws {
        let dir = try makeManifestTestDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let emptyURL = dir.appending(path: "empty.dat")
        try Data().write(to: emptyURL)
        let empty256 = try BatchChecksumManifestService.streamDigest(of: emptyURL, algorithm: .sha256)
        #expect(empty256.hex == Self.emptySHA256)
        #expect(empty256.byteSize == 0)

        let abcURL = dir.appending(path: "abc.txt")
        try Data("abc".utf8).write(to: abcURL)
        let abc512 = try BatchChecksumManifestService.streamDigest(of: abcURL, algorithm: .sha512)
        #expect(abc512.hex == Self.abcSHA512)
        #expect(abc512.byteSize == 3)

        // Larger than 1 MB chunk size to exercise multi-chunk streaming.
        let largeURL = dir.appending(path: "large.bin")
        let largePayload = Data(repeating: 0x5A, count: 1_310_720)
        try largePayload.write(to: largeURL)
        let large256 = try BatchChecksumManifestService.streamDigest(of: largeURL, algorithm: .sha256)
        #expect(large256.hex.count == 64)
        #expect(large256.byteSize == Int64(largePayload.count))
    }

    @Test func generateWriteAndVerifyDetectsVerifiedModifiedMissingAndExtraFiles() async throws {
        let rootDir = try makeManifestTestDir()
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let payloadDir = rootDir.appending(path: "release-bundle", directoryHint: .isDirectory)
        let exportDir = rootDir.appending(path: "manifests", directoryHint: .isDirectory)

        let alphaURL = payloadDir.appending(path: "alpha.txt")
        let betaURL = payloadDir.appending(path: "nested/beta.bin")
        let gammaURL = payloadDir.appending(path: "nested/deep/gamma.txt")

        try writeTestFile(Data("alpha original".utf8), to: alphaURL)
        try writeTestFile(Data([0x10, 0x20, 0x30, 0x40]), to: betaURL)
        try writeTestFile(Data("gamma untouched".utf8), to: gammaURL)

        let report = try await BatchChecksumManifestService.generateManifest(
            for: payloadDir,
            algorithm: .sha256,
            skipMacOSJunk: true,
            policy: StudioBatchPolicy(maxConcurrency: 2)
        )
        #expect(report.algorithm == .sha256)
        #expect(report.entries.count == 3)
        #expect(report.entries.map(\.relativePath) == ["alpha.txt", "nested/beta.bin", "nested/deep/gamma.txt"])
        #expect(report.totalBytes == Int64("alpha original".utf8.count + 4 + "gamma untouched".utf8.count))
        #expect(report.skippedJunkCount == 0)

        let formatted = BatchChecksumManifestService.formatManifest(report.entries)
        let manifestURL = try await BatchChecksumManifestService.writeManifestFile(
            formatted,
            baseName: "release-bundle",
            algorithm: .sha256,
            into: exportDir
        )
        #expect(manifestURL.lastPathComponent == "release-bundle.sha256")

        // Verify untouched folder -> all 3 verified.
        let cleanVerification = try await BatchChecksumManifestService.verifyFolder(
            payloadDir,
            against: manifestURL,
            skipMacOSJunk: true,
            policy: StudioBatchPolicy(maxConcurrency: 2)
        )
        #expect(cleanVerification.isAllVerified)
        #expect(cleanVerification.verifiedCount == 3)
        #expect(cleanVerification.modifiedCount == 0)
        #expect(cleanVerification.missingCount == 0)
        #expect(cleanVerification.extraCount == 0)

        // Mutate: modify alpha.txt, delete nested/beta.bin, add extra/unlisted.txt.
        try Data("alpha TAMPERED".utf8).write(to: alphaURL)
        try FileManager.default.removeItem(at: betaURL)
        let extraURL = payloadDir.appending(path: "extra/unlisted.txt")
        try writeTestFile(Data("surprise file".utf8), to: extraURL)

        let dirtyVerification = try await BatchChecksumManifestService.verifyFolder(
            payloadDir,
            against: manifestURL,
            skipMacOSJunk: true,
            policy: StudioBatchPolicy(maxConcurrency: 2)
        )
        #expect(!dirtyVerification.isAllVerified)
        #expect(dirtyVerification.verifiedCount == 1)
        #expect(dirtyVerification.modifiedCount == 1)
        #expect(dirtyVerification.missingCount == 1)
        #expect(dirtyVerification.extraCount == 1)

        let byPath = Dictionary(uniqueKeysWithValues: dirtyVerification.items.map { ($0.relativePath, $0) })
        #expect(byPath["nested/deep/gamma.txt"]?.status == .verified)
        #expect(byPath["alpha.txt"]?.status == .modified)
        #expect(byPath["alpha.txt"]?.expectedDigest != byPath["alpha.txt"]?.actualDigest)
        #expect(byPath["nested/beta.bin"]?.status == .missing)
        #expect(byPath["nested/beta.bin"]?.actualDigest == nil)
        #expect(byPath["extra/unlisted.txt"]?.status == .extra)
        #expect(byPath["extra/unlisted.txt"]?.expectedDigest == nil)

        // Render Markdown and CSV exports.
        let markdown = BatchChecksumManifestService.renderVerificationMarkdown(dirtyVerification)
        #expect(markdown.contains("# Folder Integrity Audit"))
        #expect(markdown.contains("Issues Detected"))
        #expect(markdown.contains("`alpha.txt`"))
        #expect(markdown.contains("`nested/beta.bin`"))
        #expect(markdown.contains("`extra/unlisted.txt`"))

        let csv = BatchChecksumManifestService.renderVerificationCSV(dirtyVerification)
        #expect(csv.hasPrefix("status,relative_path,byte_size,expected_digest,actual_digest\n"))
        #expect(csv.contains("modified,alpha.txt,"))
        #expect(csv.contains("missing,nested/beta.bin,"))
        #expect(csv.contains("extra,extra/unlisted.txt,"))
    }

    @Test func skipsMacOSJunkAndWritesCollisionFreeManifestWithoutPartialLeftovers() async throws {
        let rootDir = try makeManifestTestDir()
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let folderDir = rootDir.appending(path: "photos", directoryHint: .isDirectory)
        let exportDir = rootDir.appending(path: "out", directoryHint: .isDirectory)

        try writeTestFile(Data("real document".utf8), to: folderDir.appending(path: "doc.txt"))
        try writeTestFile(Data([0x00, 0x01]), to: folderDir.appending(path: ".DS_Store"))
        try writeTestFile(Data([0x00, 0x02]), to: folderDir.appending(path: "._doc.txt"))
        try writeTestFile(Data([0x00, 0x03]), to: folderDir.appending(path: "__MACOSX/._ghost.txt"))

        let filteredReport = try await BatchChecksumManifestService.generateManifest(
            for: folderDir,
            algorithm: .sha512,
            skipMacOSJunk: true
        )
        #expect(filteredReport.entries.map(\.relativePath) == ["doc.txt"])
        #expect(filteredReport.skippedJunkCount == 3)

        let unfilteredReport = try await BatchChecksumManifestService.generateManifest(
            for: folderDir,
            algorithm: .sha512,
            skipMacOSJunk: false
        )
        #expect(unfilteredReport.entries.count == 4)
        #expect(unfilteredReport.skippedJunkCount == 0)

        let firstContent = BatchChecksumManifestService.formatManifest(filteredReport.entries)
        let secondContent = BatchChecksumManifestService.formatManifest(unfilteredReport.entries)

        let firstURL = try await BatchChecksumManifestService.writeManifestFile(
            firstContent,
            baseName: "photos",
            algorithm: .sha512,
            into: exportDir
        )
        let secondURL = try await BatchChecksumManifestService.writeManifestFile(
            secondContent,
            baseName: "photos",
            algorithm: .sha512,
            into: exportDir
        )

        #expect(firstURL.lastPathComponent == "photos.sha512")
        #expect(secondURL.lastPathComponent == "photos-2.sha512")
        #expect(try String(contentsOf: firstURL, encoding: .utf8) == firstContent)
        #expect(try String(contentsOf: secondURL, encoding: .utf8) == secondContent)

        let allExportFiles = collectFileNames(under: exportDir)
        #expect(allExportFiles.allSatisfy { !$0.contains(".partial-") })
    }

    @Test @MainActor func modelGeneratesExportsAndVerifiesWithRelaunchGateAndRecentOutputs() async throws {
        let rootDir = try makeManifestTestDir()
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let folderDir = rootDir.appending(path: "project-files", directoryHint: .isDirectory)
        let exportDir = rootDir.appending(path: "exports", directoryHint: .isDirectory)

        let oneURL = folderDir.appending(path: "notes.txt")
        let twoURL = folderDir.appending(path: "data/sample.json")
        try writeTestFile(Data("hello notes".utf8), to: oneURL)
        try writeTestFile(Data("{\"ok\":true}".utf8), to: twoURL)

        let suiteName = "BatchChecksumManifestTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let gate = RelaunchGate()
        let recentOutputs = RecentOutputsStore(defaults: defaults)
        let model = BatchChecksumManifestModel(relaunchGate: gate, recentOutputs: recentOutputs)

        #expect(!model.canGenerate)
        #expect(!model.canVerify)
        #expect(!model.canExportManifest)

        model.selectFolder(folderDir)
        #expect(model.canGenerate)

        model.generate()
        await model.waitForCurrentTask()

        #expect(!gate.isBusy)
        #expect(model.error == nil)
        #expect(model.manifestReport?.fileCount == 2)
        #expect(model.canExportManifest)

        model.searchQuery = "sample"
        #expect(model.filteredManifestEntries.map(\.relativePath) == ["data/sample.json"])
        model.searchQuery = ""

        model.exportManifest(to: exportDir)
        await model.waitForCurrentTask()

        #expect(!gate.isBusy)
        #expect(model.error == nil)
        let exportedURL = try #require(model.lastExportURL)
        #expect(exportedURL.lastPathComponent == "project-files.sha256")
        #expect(recentOutputs.entries.count == 1)
        #expect(recentOutputs.entries.first?.outputURLs == [exportedURL])

        // Tamper with one file, then verify through the model.
        try Data("modified notes".utf8).write(to: oneURL)

        model.selectManifest(exportedURL)
        #expect(model.mode == .verify)
        #expect(model.canVerify)

        model.verify()
        await model.waitForCurrentTask()

        #expect(!gate.isBusy)
        #expect(model.error == nil)
        let verification = try #require(model.verificationReport)
        #expect(!verification.isAllVerified)
        #expect(verification.verifiedCount == 1)
        #expect(verification.modifiedCount == 1)

        model.statusFilter = .modified
        #expect(model.filteredVerificationItems.map(\.relativePath) == ["notes.txt"])

        model.statusFilter = .verified
        #expect(model.filteredVerificationItems.map(\.relativePath) == ["data/sample.json"])

        await model.cancelAndWait()
        model.clear()
        #expect(model.folderURL == nil)
        #expect(model.manifestReport == nil)
        #expect(model.verificationReport == nil)
    }
}
