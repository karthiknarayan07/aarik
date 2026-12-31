import AppCore
import CoreGraphics
import CoreText
import FileLabTool
import Foundation
import PDFKit
import PDFTool
import Testing

@testable import StudioCLIKit

private func makeTempDir(_ prefix: String) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(
        path: "\(prefix)-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func makeTextPDF(at url: URL, pageTexts: [String]) throws {
    let data = NSMutableData()
    var mediaBox = CGRect(x: 0, y: 0, width: 400, height: 300)
    let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
    let ctx = try #require(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))
    let font = CTFontCreateWithName("Helvetica" as CFString, 14, nil)

    for text in pageTexts {
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(mediaBox)
        let attr = NSAttributedString(
            string: text,
            attributes: [.font: font, .foregroundColor: CGColor(red: 0, green: 0, blue: 0, alpha: 1)])
        let ctLine = CTLineCreateWithAttributedString(attr)
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: 36, y: 240)
        CTLineDraw(ctLine, ctx)
        ctx.endPDFPage()
    }
    ctx.closePDF()
    try (data as Data).write(to: url)
}

@Suite struct StudioCLITests {
    private struct DecodedAuditJSON: Decodable {
        struct Category: Decodable {
            let id: String
            let title: String
            let fileCount: Int
            let totalBytes: Int64
            let sharePercent: Double
        }

        struct Folder: Decodable {
            let name: String
            let path: String
            let fileCount: Int
            let totalBytes: Int64
        }

        struct File: Decodable {
            let name: String
            let path: String
            let category: String
            let byteSize: Int64
        }

        let folder: String
        let totalBytes: Int64
        let totalFileCount: Int
        let categories: [Category]
        let topFolders: [Folder]
        let largestFiles: [File]
    }

    @Test func parserHandlesAllSubcommandsAndFlags() throws {
        let shrink = try CLIParser.parse([
            "shrink", "in.mov", "out.mov", "--short-side", "720", "--h264", "--target-mb", "8",
        ])
        #expect(shrink == .shrink(input: "in.mov", output: "out.mov", shortSide: 720, h264: true, targetMB: 8))

        let pdf = try CLIParser.parse(["pdf", "compress", "a.pdf", "b.pdf", "--preset", "smaller", "--target-mb", "2"])
        #expect(pdf == .pdfCompress(input: "a.pdf", output: "b.pdf", preset: .smaller, targetMB: 2))

        let ocr = try CLIParser.parse(["pdf", "ocr", "a.pdf", "b.pdf"])
        #expect(ocr == .pdfOCR(input: "a.pdf", output: "b.pdf"))

        let scrub = try CLIParser.parse(["scrub", "pic.jpg", "clean.jpg"])
        #expect(scrub == .scrub(input: "pic.jpg", output: "clean.jpg"))

        let transcribe = try CLIParser.parse(["transcribe", "memo.m4a", "--format", "srt"])
        #expect(transcribe == .transcribe(input: "memo.m4a", format: .srt))

        let checksum = try CLIParser.parse(["checksum", "app.dmg", "--expect", "abc"])
        #expect(checksum == .checksum(input: "app.dmg", expected: "abc"))

        let zip = try CLIParser.parse(["zip", "a.txt", "b.txt", "out.zip"])
        #expect(zip == .zip(inputs: ["a.txt", "b.txt"], output: "out.zip"))
    }

    @Test func parserHandlesPDFMergeAndSplitSubcommands() throws {
        let mergeTwo = try CLIParser.parse(["pdf", "merge", "a.pdf", "b.pdf", "-o", "merged.pdf"])
        #expect(mergeTwo == .pdfMerge(inputs: ["a.pdf", "b.pdf"], output: "merged.pdf"))

        let mergeThree = try CLIParser.parse(["pdf", "merge", "-o", "all.pdf", "1.pdf", "2.pdf", "3.pdf"])
        #expect(mergeThree == .pdfMerge(inputs: ["1.pdf", "2.pdf", "3.pdf"], output: "all.pdf"))

        let split = try CLIParser.parse(["pdf", "split", "book.pdf", "--every", "2", "-o", "parts"])
        #expect(split == .pdfSplit(input: "book.pdf", every: 2, outputDirectory: "parts"))

        let splitReordered = try CLIParser.parse(["pdf", "split", "-o", "parts", "--every", "3", "book.pdf"])
        #expect(splitReordered == .pdfSplit(input: "book.pdf", every: 3, outputDirectory: "parts"))

        #expect(throws: CLIParseError.self) { _ = try CLIParser.parse(["pdf", "merge", "a.pdf", "-o", "out.pdf"]) }
        #expect(throws: CLIParseError.self) { _ = try CLIParser.parse(["pdf", "merge", "a.pdf", "b.pdf"]) }
        #expect(throws: CLIParseError.self) {
            _ = try CLIParser.parse(["pdf", "merge", "a.pdf", "b.pdf", "--bogus", "-o", "out.pdf"])
        }
        #expect(throws: CLIParseError.self) {
            _ = try CLIParser.parse(["pdf", "split", "book.pdf", "--every", "0", "-o", "parts"])
        }
        #expect(throws: CLIParseError.self) {
            _ = try CLIParser.parse(["pdf", "split", "book.pdf", "--every", "-1", "-o", "parts"])
        }
        #expect(throws: CLIParseError.self) {
            _ = try CLIParser.parse(["pdf", "split", "book.pdf", "--every", "abc", "-o", "parts"])
        }
        #expect(throws: CLIParseError.self) {
            _ = try CLIParser.parse(["pdf", "split", "book.pdf", "--every", "2"])
        }
        #expect(throws: CLIParseError.self) {
            _ = try CLIParser.parse(["pdf", "split", "book.pdf", "-o", "parts"])
        }
    }

    @Test func parserHandlesCleanAuditSubcommand() throws {
        let summary = try CLIParser.parse(["clean", "audit", "/tmp/downloads"])
        #expect(summary == .cleanAudit(folder: "/tmp/downloads", json: false))

        let jsonOut = try CLIParser.parse(["clean", "audit", "/tmp/downloads", "--json"])
        #expect(jsonOut == .cleanAudit(folder: "/tmp/downloads", json: true))

        let jsonFirst = try CLIParser.parse(["clean", "audit", "--json", "/tmp/downloads"])
        #expect(jsonFirst == .cleanAudit(folder: "/tmp/downloads", json: true))

        #expect(throws: CLIParseError.self) { _ = try CLIParser.parse(["clean"]) }
        #expect(throws: CLIParseError.self) { _ = try CLIParser.parse(["clean", "audit"]) }
        #expect(throws: CLIParseError.self) { _ = try CLIParser.parse(["clean", "sweep", "/tmp"]) }
        #expect(throws: CLIParseError.self) { _ = try CLIParser.parse(["clean", "audit", "/tmp", "--yaml"]) }
        #expect(throws: CLIParseError.self) { _ = try CLIParser.parse(["clean", "audit", "/tmp/a", "/tmp/b"]) }
    }

    @Test func parserHandlesDevSubcommandsAndRejectsInvalidArgs() throws {
        #expect(try CLIParser.parse(["dev", "uuid"]) == .dev(.uuid(lowercase: false)))
        #expect(try CLIParser.parse(["dev", "uuid", "--lowercase"]) == .dev(.uuid(lowercase: true)))
        #expect(
            try CLIParser.parse(["dev", "base64", "encode", "hello"])
                == .dev(.base64Encode("hello", urlSafe: false)))
        #expect(
            try CLIParser.parse(["dev", "base64", "encode", "--url-safe", "a?b"])
                == .dev(.base64Encode("a?b", urlSafe: true)))
        #expect(try CLIParser.parse(["dev", "base64", "decode", "aGVsbG8="]) == .dev(.base64Decode("aGVsbG8=")))
        #expect(
            try CLIParser.parse(["dev", "json", "pretty", "{\"b\":1,\"a\":2}"])
                == .dev(.jsonPretty("{\"b\":1,\"a\":2}")))
        #expect(try CLIParser.parse(["dev", "json", "minify", "{ \"a\": 1 }"]) == .dev(.jsonMinify("{ \"a\": 1 }")))
        #expect(try CLIParser.parse(["dev", "url", "encode", "hello world"]) == .dev(.urlEncode("hello world")))
        #expect(try CLIParser.parse(["dev", "url", "decode", "hello%20world"]) == .dev(.urlDecode("hello%20world")))
        #expect(try CLIParser.parse(["dev", "jwt", "hdr.pay.sig"]) == .dev(.jwtDecode("hdr.pay.sig")))
        #expect(try CLIParser.parse(["dev", "jwt", "decode", "hdr.pay.sig"]) == .dev(.jwtDecode("hdr.pay.sig")))

        let invalidInputs: [[String]] = [
            ["dev"],
            ["dev", "unknown", "x"],
            ["dev", "uuid", "extra"],
            ["dev", "base64", "pretty", "abc"],
            ["dev", "base64", "encode"],
            ["dev", "base64", "decode"],
            ["dev", "json", "encode", "{}"],
            ["dev", "json", "pretty"],
            ["dev", "url", "minify", "abc"],
            ["dev", "url", "encode"],
            ["dev", "jwt"],
            ["dev", "jwt", "decode"],
            ["dev", "jwt", "encode", "hdr.pay.sig"],
        ]
        for args in invalidInputs {
            #expect(throws: CLIParseError.self) { _ = try CLIParser.parse(args) }
        }
    }

    @Test func usageTextDocumentsAllNewSubcommands() throws {
        #expect(CLICommand.usageText == CLIParser.helpText)
        #expect(CLICommand.usageText.contains("pdf merge"))
        #expect(CLICommand.usageText.contains("pdf split"))
        #expect(CLICommand.usageText.contains("clean audit"))
        #expect(CLICommand.usageText.contains("dev json"))
        #expect(CLICommand.usageText.contains("dev base64"))
        #expect(CLICommand.usageText.contains("dev url"))
        #expect(CLICommand.usageText.contains("dev jwt"))
        #expect(CLICommand.usageText.contains("dev uuid"))
    }

    @Test func checksumExecutionVerifiesRealFile() async throws {
        let dir = try makeTempDir("cli-test")
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appending(path: "hello.txt")
        try Data("hello".utf8).write(to: file)

        let out = try await CLIRunner.execute(
            .checksum(
                input: file.path,
                expected: "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"))
        #expect(out.hasPrefix("MATCH "))
    }

    @Test func parserSupportsMarkdownAliasAndHelp() throws {
        #expect(try CLIParser.parse(["--help"]) == .help)
        #expect(
            try CLIParser.parse(["transcribe", "memo.m4a", "--format", "md"])
                == .transcribe(input: "memo.m4a", format: .markdown))
    }

    @Test func checksumMismatchThrowsError() async throws {
        let dir = try makeTempDir("cli-mismatch")
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appending(path: "hello.txt")
        try Data("hello".utf8).write(to: file)

        await #expect(throws: CLIRunError.self) {
            _ = try await CLIRunner.execute(.checksum(input: file.path, expected: "0000"))
        }
    }

    @Test func scrubRefusesToOverwriteExistingOutputFile() async throws {
        let dir = try makeTempDir("cli-scrub")
        defer { try? FileManager.default.removeItem(at: dir) }

        let input = dir.appending(path: "photo.jpg")
        let existing = dir.appending(path: "existing.jpg")
        try Data("input".utf8).write(to: input)
        try Data("keep-me".utf8).write(to: existing)

        await #expect(throws: CLIRunError.outputExists(existing.path)) {
            _ = try await CLIRunner.execute(.scrub(input: input.path, output: existing.path))
        }
        #expect(try Data(contentsOf: existing) == Data("keep-me".utf8))
    }

    @Test func pdfMergeCombinesInputsAtomicallyAndRefusesOverwrite() async throws {
        let dir = try makeTempDir("cli-pdf-merge")
        defer { try? FileManager.default.removeItem(at: dir) }

        let first = dir.appending(path: "first.pdf")
        let second = dir.appending(path: "second.pdf")
        let merged = dir.appending(path: "merged.pdf")
        try makeTextPDF(at: first, pageTexts: ["Alpha One", "Alpha Two"])
        try makeTextPDF(at: second, pageTexts: ["Beta Three"])

        let summary = try await CLIRunner.execute(.pdfMerge(inputs: [first.path, second.path], output: merged.path))
        #expect(summary.contains("Merged 2 PDFs"))

        let doc = try #require(PDFDocument(url: merged))
        #expect(doc.pageCount == 3)
        #expect(doc.page(at: 0)?.string?.contains("Alpha One") == true)
        #expect(doc.page(at: 2)?.string?.contains("Beta Three") == true)

        let entries = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(entries.allSatisfy { !$0.contains(".partial") })

        let originalData = try Data(contentsOf: merged)
        await #expect(throws: CLIRunError.outputExists(merged.path)) {
            _ = try await CLIRunner.execute(.pdfMerge(inputs: [first.path, second.path], output: merged.path))
        }
        #expect(try Data(contentsOf: merged) == originalData)
    }

    @Test func pdfSplitSplitsEveryNPagesAndProtectsExistingFilePath() async throws {
        let dir = try makeTempDir("cli-pdf-split")
        defer { try? FileManager.default.removeItem(at: dir) }

        let input = dir.appending(path: "five.pdf")
        try makeTextPDF(at: input, pageTexts: ["Page 1", "Page 2", "Page 3", "Page 4", "Page 5"])

        let outDir = dir.appending(path: "split-out", directoryHint: .isDirectory)
        let message = try await CLIRunner.execute(.pdfSplit(input: input.path, every: 2, outputDirectory: outDir.path))
        #expect(message.contains("3 files"))

        let entries = try FileManager.default.contentsOfDirectory(at: outDir, includingPropertiesForKeys: nil)
        let produced = entries.filter { $0.pathExtension.lowercased() == "pdf" }
        #expect(produced.count == 3)
        let part1 = try #require(produced.first { $0.lastPathComponent.contains("Part 1") })
        let part2 = try #require(produced.first { $0.lastPathComponent.contains("Part 2") })
        let part3 = try #require(produced.first { $0.lastPathComponent.contains("Part 3") })
        #expect(PDFDocument(url: part1)?.pageCount == 2)
        #expect(PDFDocument(url: part2)?.pageCount == 2)
        #expect(PDFDocument(url: part3)?.pageCount == 1)

        let blockingFile = dir.appending(path: "occupied")
        try Data("do-not-replace".utf8).write(to: blockingFile)
        await #expect(throws: CLIRunError.outputExists(blockingFile.path)) {
            _ = try await CLIRunner.execute(.pdfSplit(input: input.path, every: 2, outputDirectory: blockingFile.path))
        }
        #expect(try Data(contentsOf: blockingFile) == Data("do-not-replace".utf8))
    }

    @Test func cleanAuditOutputsAlignedTextAndStructuredJSON() async throws {
        let dir = try makeTempDir("cli-clean-audit")
        defer { try? FileManager.default.removeItem(at: dir) }

        let folderSpecs: [(String, String, Int)] = [
            ("Videos", "clip.mov", 5_000),
            ("Docs", "report.pdf", 3_000),
            ("Photos", "shot.png", 2_000),
            ("Archives", "bundle.zip", 1_500),
            ("Notes", "readme.txt", 900),
            ("Misc", "extra.bin", 400),
        ]
        for (subdir, filename, byteCount) in folderSpecs {
            let subURL = dir.appending(path: subdir, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: subURL, withIntermediateDirectories: true)
            try Data(repeating: 0x41, count: byteCount).write(to: subURL.appending(path: filename))
        }

        let textOut = try await CLIRunner.execute(.cleanAudit(folder: dir.path, json: false))
        #expect(textOut.contains("Storage Audit:"))
        #expect(textOut.contains("Total:"))
        #expect(textOut.contains("6 files"))
        #expect(textOut.contains("Categories"))
        #expect(textOut.contains("Videos"))
        #expect(textOut.contains("Top 5 Folders"))
        #expect(textOut.contains("Top 5 Largest Files"))
        #expect(textOut.contains("clip.mov"))
        #expect(!textOut.contains("extra.bin"))

        let jsonOut = try await CLIRunner.execute(.cleanAudit(folder: dir.path, json: true))
        let decoded = try JSONDecoder().decode(DecodedAuditJSON.self, from: Data(jsonOut.utf8))
        #expect(decoded.totalFileCount == 6)
        #expect(decoded.totalBytes == 12_800)
        #expect(decoded.categories.first?.id == "video")
        #expect(decoded.topFolders.count == 5)
        #expect(decoded.topFolders.first?.name == "Videos")
        #expect(decoded.largestFiles.count == 5)
        #expect(decoded.largestFiles.first?.name == "clip.mov")

        let missingPath = dir.appending(path: "does-not-exist").path
        await #expect(throws: CLIRunError.pathNotFound(missingPath)) {
            _ = try await CLIRunner.execute(.cleanAudit(folder: missingPath, json: false))
        }

        let singleFile = dir.appending(path: "Videos").appending(path: "clip.mov").path
        await #expect(throws: CLIRunError.notADirectory(singleFile)) {
            _ = try await CLIRunner.execute(.cleanAudit(folder: singleFile, json: false))
        }
    }

    @Test func devCommandsExecuteTextUtilitiesAndReportErrors() async throws {
        let upperUUID = try await CLIRunner.execute(.dev(.uuid(lowercase: false)))
        #expect(UUID(uuidString: upperUUID) != nil)
        #expect(upperUUID == upperUUID.uppercased())

        let lowerUUID = try await CLIRunner.execute(.dev(.uuid(lowercase: true)))
        #expect(UUID(uuidString: lowerUUID) != nil)
        #expect(lowerUUID == lowerUUID.lowercased())

        let encodedB64 = try await CLIRunner.execute(.dev(.base64Encode("hello", urlSafe: false)))
        #expect(encodedB64 == "aGVsbG8=")

        let decodedB64 = try await CLIRunner.execute(.dev(.base64Decode("aGVsbG8=")))
        #expect(decodedB64 == "hello")

        let urlSafeB64 = try await CLIRunner.execute(.dev(.base64Encode("subjects?_d=1", urlSafe: true)))
        #expect(!urlSafeB64.contains("+"))
        #expect(!urlSafeB64.contains("/"))
        #expect(!urlSafeB64.contains("="))

        let prettyJSON = try await CLIRunner.execute(.dev(.jsonPretty("{\"b\":1,\"a\":2}")))
        let aIndex = try #require(prettyJSON.range(of: "\"a\"")?.lowerBound)
        let bIndex = try #require(prettyJSON.range(of: "\"b\"")?.lowerBound)
        #expect(aIndex < bIndex)
        #expect(prettyJSON.contains("\n"))

        let minifiedJSON = try await CLIRunner.execute(.dev(.jsonMinify("{\n  \"b\": 1,\n  \"a\": 2\n}")))
        #expect(minifiedJSON == "{\"a\":2,\"b\":1}")

        let encodedURL = try await CLIRunner.execute(.dev(.urlEncode("hello world&x=1")))
        #expect(encodedURL == "hello%20world%26x%3D1")

        let decodedURL = try await CLIRunner.execute(.dev(.urlDecode("hello%20world%26x%3D1")))
        #expect(decodedURL == "hello world&x=1")

        let headerSeg = DevTextUtilities.encodeBase64("{\"alg\":\"HS256\",\"typ\":\"JWT\"}", urlSafe: true)
        let payloadSeg = DevTextUtilities.encodeBase64("{\"sub\":\"42\",\"role\":\"admin\"}", urlSafe: true)
        let token = "\(headerSeg).\(payloadSeg).signature"
        let jwtOut = try await CLIRunner.execute(.dev(.jwtDecode(token)))
        #expect(jwtOut.contains("Header:"))
        #expect(jwtOut.contains("Payload:"))
        #expect(jwtOut.contains("HS256"))
        #expect(jwtOut.contains("admin"))
        #expect(jwtOut.contains(DevTextUtilities.jwtOfflineDisclaimer))

        await #expect(throws: DevTextUtilityError.self) {
            _ = try await CLIRunner.execute(.dev(.jsonPretty("{not-json}")))
        }
        await #expect(throws: DevTextUtilityError.invalidBase64) {
            _ = try await CLIRunner.execute(.dev(.base64Decode("!!!")))
        }
        await #expect(throws: DevTextUtilityError.invalidURLPercentEncoding) {
            _ = try await CLIRunner.execute(.dev(.urlDecode("%ZZ")))
        }
        await #expect(throws: DevTextUtilityError.self) {
            _ = try await CLIRunner.execute(.dev(.jwtDecode("not-a-jwt")))
        }
    }

    @Test func parserHandlesSettingsSubcommandsAndRejectsInvalidArgs() throws {
        #expect(try CLIParser.parse(["settings", "export", "backup.json"]) == .settings(.export(output: "backup.json")))
        #expect(try CLIParser.parse(["settings", "import", "backup.json"]) == .settings(.import(input: "backup.json")))
        #expect(try CLIParser.parse(["settings", "reset"]) == .settings(.reset))
        #expect(CLICommand.usageText.contains("studiocli settings"))

        let invalidInputs: [[String]] = [
            ["settings"],
            ["settings", "export"],
            ["settings", "export", "a.json", "b.json"],
            ["settings", "export", "--force"],
            ["settings", "import"],
            ["settings", "reset", "extra"],
            ["settings", "unknown"],
        ]
        for args in invalidInputs {
            #expect(throws: CLIParseError.self) { _ = try CLIParser.parse(args) }
        }
    }

    @Test func settingsExportImportAndResetRoundTripWithoutOverwriting() throws {
        let dir = try makeTempDir("cli-settings")
        defer { try? FileManager.default.removeItem(at: dir) }

        let suiteName = "cli-settings-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(AppAppearance.dark.rawValue, forKey: AppAppearance.defaultsKey)
        defaults.set(["audio"], forKey: "tools.disabledIDs")
        defaults.set("/local/only/path", forKey: "output.defaultSaveFolder")

        let backupFile = dir.appending(path: "settings-backup.json")
        let exportMessage = try CLIRunner.executeSettings(
            .export(output: backupFile.path),
            defaults: defaults,
            appVersion: "1.0-test")
        #expect(exportMessage.contains("Exported 2 preferences"))
        #expect(FileManager.default.fileExists(atPath: backupFile.path))

        #expect(throws: CLIRunError.outputExists(backupFile.path)) {
            _ = try CLIRunner.executeSettings(.export(output: backupFile.path), defaults: defaults)
        }

        let resetMessage = try CLIRunner.executeSettings(.reset, defaults: defaults)
        #expect(resetMessage.contains("Reset portable preferences"))
        #expect(defaults.string(forKey: AppAppearance.defaultsKey) == nil)
        #expect(defaults.string(forKey: "output.defaultSaveFolder") == "/local/only/path")

        let importMessage = try CLIRunner.executeSettings(.import(input: backupFile.path), defaults: defaults)
        #expect(importMessage.contains("Imported 2 preferences"))
        #expect(defaults.string(forKey: AppAppearance.defaultsKey) == AppAppearance.dark.rawValue)
        #expect(defaults.stringArray(forKey: "tools.disabledIDs") == ["audio"])

        let missingPath = dir.appending(path: "missing.json").path
        #expect(throws: CLIRunError.pathNotFound(missingPath)) {
            _ = try CLIRunner.executeSettings(.import(input: missingPath), defaults: defaults)
        }
    }

    @Test func parserHandlesAppIPCSubcommandsAndRejectsInvalidArgs() throws {
        #expect(try CLIParser.parse(["app", "status"]) == .app(.status, bundleID: nil))
        #expect(try CLIParser.parse(["app", "jobs"]) == .app(.jobs, bundleID: nil))
        #expect(try CLIParser.parse(["app", "pause"]) == .app(.pause, bundleID: nil))
        #expect(try CLIParser.parse(["app", "resume"]) == .app(.resume, bundleID: nil))
        #expect(
            try CLIParser.parse(["app", "--bundle-id", "com.example.studio", "enqueue", "/tmp/a.mov", "/tmp/b.mov"])
                == .app(.enqueue(paths: ["/tmp/a.mov", "/tmp/b.mov"]), bundleID: "com.example.studio"))
        #expect(
            try CLIParser.parse(["app", "recipe", "Share Safe", "/tmp/a.jpg"])
                == .app(.runRecipe(name: "Share Safe", paths: ["/tmp/a.jpg"]), bundleID: nil))
        #expect(CLICommand.usageText.contains("studiocli app"))

        let invalidInputs: [[String]] = [
            ["app"],
            ["app", "--bundle-id"],
            ["app", "--bundle-id", "com.example.studio"],
            ["app", "status", "extra"],
            ["app", "enqueue"],
            ["app", "recipe", "OnlyName"],
            ["app", "unknown"],
        ]
        for args in invalidInputs {
            #expect(throws: CLIParseError.self) { _ = try CLIParser.parse(args) }
        }
    }

    @Test func buildAppleScriptEscapesQuotesBackslashesAndNewlinesSafely() {
        let script = CLIRunner.buildAppleScript(
            for: .runRecipe(name: "Quote \"Test\" \\ Line\nBreak", paths: ["/tmp/a \"b\".pdf"]),
            appBundleID: "com.example.studio")
        #expect(script.contains("tell application id \"com.example.studio\""))
        #expect(script.contains("Quote \\\"Test\\\" \\\\ Line Break"))
        #expect(script.contains("/tmp/a \\\"b\\\".pdf"))
        #expect(!script.contains("Line\nBreak"))

        #expect(
            CLIRunner.resolveAppBundleID(
                explicit: nil,
                environment: ["STUDIO_APP_BUNDLE_ID": "com.example.env"],
                executableURL: nil) == "com.example.env")
    }
}
