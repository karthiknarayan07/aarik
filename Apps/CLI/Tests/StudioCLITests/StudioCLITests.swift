import AppCore
import CoreGraphics
import CoreText
import FileLabTool
import Foundation
import ImageIO
import PDFKit
import PDFTool
import Testing
import UniformTypeIdentifiers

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

private func makeTablePDF(at url: URL, rows: [[(String, CGFloat)]]) throws {
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
    let font = CTFontCreateWithName("Helvetica" as CFString, 14, nil)
    let black = CGColor(red: 0, green: 0, blue: 0, alpha: 1)

    var media = box
    let pageInfo: [CFString: Any] = [
        kCGPDFContextMediaBox: Data(bytes: &media, count: MemoryLayout<CGRect>.size)
    ]
    context.beginPDFPage(pageInfo as CFDictionary)
    context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
    context.fill(box)

    var y: CGFloat = 700
    for row in rows {
        for (text, x) in row {
            let attributed = NSAttributedString(
                string: text,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): black,
                ]
            )
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
        }
        y -= 36
    }

    context.endPDFPage()
    context.closePDF()
}

private func makeTestJPEG(
    at url: URL,
    width: Int,
    height: Int,
    metadata: [String: Any]? = nil
) throws {
    let bytesPerRow = width * 4
    var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
    for idx in stride(from: 0, to: pixels.count, by: 4) {
        pixels[idx] = 64
        pixels[idx + 1] = 128
        pixels[idx + 2] = 200
        pixels[idx + 3] = 255
    }
    let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(
        CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    )
    let image = try #require(context.makeImage())
    let destination = try #require(
        CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
    )
    CGImageDestinationAddImage(destination, image, metadata as CFDictionary?)
    #expect(CGImageDestinationFinalize(destination))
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
        #expect(CLICommand.usageText.contains("pdf tables"))
        #expect(CLICommand.usageText.contains("pdf outline"))
        #expect(CLICommand.usageText.contains("clean audit"))
        #expect(CLICommand.usageText.contains("dev json"))
        #expect(CLICommand.usageText.contains("dev base64"))
        #expect(CLICommand.usageText.contains("dev url"))
        #expect(CLICommand.usageText.contains("dev jwt"))
        #expect(CLICommand.usageText.contains("dev uuid"))
        #expect(CLICommand.usageText.contains("zip peek"))
        #expect(CLICommand.usageText.contains("zip extract"))
        #expect(CLICommand.usageText.contains("image frame"))
        #expect(CLICommand.usageText.contains("studiocli table"))
        #expect(CLICommand.usageText.contains("manifest generate"))
        #expect(CLICommand.usageText.contains("manifest verify"))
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

    private struct DecodedZipPeekJSON: Decodable {
        struct Entry: Decodable {
            let path: String
            let fileName: String
            let isDirectory: Bool
            let compressedBytes: Int64
            let uncompressedBytes: Int64
            let compressionRatioPercent: Int
            let compressionMethod: String
            let isMacOSJunk: Bool
        }

        let archive: String
        let archiveByteSize: Int64
        let fileCount: Int
        let directoryCount: Int
        let totalUncompressedBytes: Int64
        let junkCount: Int
        let junkBytes: Int64
        let includeJunk: Bool
        let entries: [Entry]
    }

    @Test func parserHandlesPDFTablesAndOutlineSubcommands() throws {
        #expect(
            try CLIParser.parse(["pdf", "tables", "invoice.pdf"])
                == .pdfTables(input: "invoice.pdf", format: .csv, outputDirectory: nil, forceOCR: false))
        #expect(
            try CLIParser.parse(["pdf", "tables", "invoice.pdf", "--format", "md", "--output", "out", "--ocr"])
                == .pdfTables(input: "invoice.pdf", format: .markdown, outputDirectory: "out", forceOCR: true))
        #expect(
            try CLIParser.parse(["pdf", "tables", "--format", "tsv", "-o", "dir", "report.pdf"])
                == .pdfTables(input: "report.pdf", format: .tsv, outputDirectory: "dir", forceOCR: false))
        #expect(
            try CLIParser.parse(["pdf", "tables", "data.pdf", "--format", "json"])
                == .pdfTables(input: "data.pdf", format: .json, outputDirectory: nil, forceOCR: false))

        #expect(
            try CLIParser.parse(["pdf", "outline", "book.pdf"])
                == .pdfOutline(input: "book.pdf", detect: false, splitDirectory: nil, includeFrontMatter: false))
        #expect(
            try CLIParser.parse(["pdf", "outline", "book.pdf", "--toc", "--detect"])
                == .pdfOutline(input: "book.pdf", detect: true, splitDirectory: nil, includeFrontMatter: false))
        #expect(
            try CLIParser.parse(["pdf", "outline", "book.pdf", "--split", "chapters", "--front-matter"])
                == .pdfOutline(input: "book.pdf", detect: false, splitDirectory: "chapters", includeFrontMatter: true))
        #expect(
            try CLIParser.parse(["pdf", "outline", "--detect", "--split", "chapters", "book.pdf"])
                == .pdfOutline(input: "book.pdf", detect: true, splitDirectory: "chapters", includeFrontMatter: false))

        let invalidInputs: [[String]] = [
            ["pdf", "tables"],
            ["pdf", "tables", "a.pdf", "b.pdf"],
            ["pdf", "tables", "a.pdf", "--format"],
            ["pdf", "tables", "a.pdf", "--format", "xml"],
            ["pdf", "tables", "a.pdf", "--format", "csv", "--format", "json"],
            ["pdf", "tables", "a.pdf", "--output"],
            ["pdf", "tables", "a.pdf", "--output", "--ocr"],
            ["pdf", "tables", "a.pdf", "--unknown"],
            ["pdf", "outline"],
            ["pdf", "outline", "a.pdf", "b.pdf"],
            ["pdf", "outline", "a.pdf", "--toc", "--split", "out"],
            ["pdf", "outline", "a.pdf", "--front-matter"],
            ["pdf", "outline", "a.pdf", "--split"],
            ["pdf", "outline", "a.pdf", "--split", "--detect"],
            ["pdf", "outline", "a.pdf", "--split", "a", "--split", "b"],
            ["pdf", "outline", "a.pdf", "--bogus"],
        ]
        for args in invalidInputs {
            #expect(throws: CLIParseError.self) { _ = try CLIParser.parse(args) }
        }
    }

    @Test func parserHandlesZipPeekExtractAndImageFrameSubcommands() throws {
        #expect(
            try CLIParser.parse(["zip", "peek", "bundle.zip"])
                == .zipPeek(archive: "bundle.zip", json: false, includeJunk: false))
        #expect(
            try CLIParser.parse(["zip", "peek", "--json", "--include-junk", "bundle.zip"])
                == .zipPeek(archive: "bundle.zip", json: true, includeJunk: true))

        #expect(
            try CLIParser.parse([
                "zip", "extract", "bundle.zip", "--entries", "docs/report.txt, notes/readme.txt",
                "--output", "extracted", "--flatten", "--include-junk",
            ])
                == .zipExtract(
                    archive: "bundle.zip",
                    entries: ["docs/report.txt", "notes/readme.txt"],
                    outputDirectory: "extracted",
                    flatten: true,
                    includeJunk: true))
        #expect(
            try CLIParser.parse(["zip", "extract", "-o", "out", "--entries", "a.txt", "bundle.zip"])
                == .zipExtract(
                    archive: "bundle.zip",
                    entries: ["a.txt"],
                    outputDirectory: "out",
                    flatten: false,
                    includeJunk: false))

        #expect(
            try CLIParser.parse(["image", "frame", "a.jpg", "b.jpg", "--output", "framed"])
                == .imageFrame(
                    inputs: ["a.jpg", "b.jpg"],
                    outputDirectory: "framed",
                    style: .galleryWhite,
                    watermark: nil,
                    tiled: false,
                    stripGPS: false))
        #expect(
            try CLIParser.parse([
                "image", "frame", "shot.jpg", "--output", "framed",
                "--style", "polaroid", "--watermark", "Studio Proof", "--tiled", "--strip-gps",
            ])
                == .imageFrame(
                    inputs: ["shot.jpg"],
                    outputDirectory: "framed",
                    style: .polaroid,
                    watermark: "Studio Proof",
                    tiled: true,
                    stripGPS: true))
        #expect(
            try CLIParser.parse(["image", "frame", "shot.jpg", "-o", "out", "--style", "minimal"])
                == .imageFrame(
                    inputs: ["shot.jpg"],
                    outputDirectory: "out",
                    style: .none,
                    watermark: nil,
                    tiled: false,
                    stripGPS: false))
        #expect(
            try CLIParser.parse(["image", "frame", "shot.jpg", "-o", "out", "--style", "cinema"])
                == .imageFrame(
                    inputs: ["shot.jpg"],
                    outputDirectory: "out",
                    style: .galleryDark,
                    watermark: nil,
                    tiled: false,
                    stripGPS: false))

        let invalidInputs: [[String]] = [
            ["zip", "peek"],
            ["zip", "peek", "a.zip", "b.zip"],
            ["zip", "peek", "a.zip", "--yaml"],
            ["zip", "extract"],
            ["zip", "extract", "a.zip", "--output", "out"],
            ["zip", "extract", "a.zip", "--entries", "a.txt"],
            ["zip", "extract", "a.zip", "--entries", ",", "--output", "out"],
            ["zip", "extract", "a.zip", "--entries", "a.txt", "--output", "o1", "--output", "o2"],
            ["zip", "extract", "a.zip", "--entries", "a.txt", "--output", "out", "--unknown"],
            ["image"],
            ["image", "resize", "a.jpg"],
            ["image", "frame"],
            ["image", "frame", "--output", "out"],
            ["image", "frame", "a.jpg"],
            ["image", "frame", "a.jpg", "--output", "out", "--style", "vintage"],
            ["image", "frame", "a.jpg", "--output", "out", "--style", "classic", "--style", "cinema"],
            ["image", "frame", "a.jpg", "--output", "out", "--watermark"],
            ["image", "frame", "a.jpg", "--output", "out", "--watermark", "--tiled"],
            ["image", "frame", "a.jpg", "--output", "out", "--bogus"],
        ]
        for args in invalidInputs {
            #expect(throws: CLIParseError.self) { _ = try CLIParser.parse(args) }
        }
    }

    @Test func zipPeekAndExtractRoundTripWithTestZip() async throws {
        let dir = try makeTempDir("cli-zip-wave16")
        defer { try? FileManager.default.removeItem(at: dir) }

        let zipURL = dir.appending(path: "bundle.zip")
        let deflateText = String(repeating: "Selective archive verification line 0123456789.\n", count: 40)
        let deflateData = Data(deflateText.utf8)
        let storedData = Data("Stored readme payload.".utf8)
        let junkData = Data([0x00, 0x00, 0x00, 0x01, 0x42, 0x75, 0x64, 0x31])

        try ArchiveInspectorService.makeTestZip(
            entries: [
                (path: "docs/", data: Data(), compress: false),
                (path: "docs/report.txt", data: deflateData, compress: true),
                (path: "notes/readme.txt", data: storedData, compress: false),
                (path: ".DS_Store", data: junkData, compress: false),
                (path: "__MACOSX/._report.txt", data: Data([0x00, 0x05, 0x16, 0x07]), compress: false),
            ],
            at: zipURL
        )

        let textPeek = try await CLIRunner.execute(
            .zipPeek(archive: zipURL.path, json: false, includeJunk: false))
        #expect(textPeek.contains("Archive: bundle.zip"))
        #expect(textPeek.contains("macOS Junk: 2"))
        #expect(textPeek.contains("docs/report.txt"))
        #expect(textPeek.contains("notes/readme.txt"))
        #expect(!textPeek.contains(".DS_Store"))

        let textPeekWithJunk = try await CLIRunner.execute(
            .zipPeek(archive: zipURL.path, json: false, includeJunk: true))
        #expect(textPeekWithJunk.contains(".DS_Store"))
        #expect(textPeekWithJunk.contains("[junk]"))

        let jsonPeek = try await CLIRunner.execute(
            .zipPeek(archive: zipURL.path, json: true, includeJunk: false))
        let decodedFiltered = try JSONDecoder().decode(DecodedZipPeekJSON.self, from: Data(jsonPeek.utf8))
        #expect(decodedFiltered.fileCount == 4)
        #expect(decodedFiltered.directoryCount == 1)
        #expect(decodedFiltered.junkCount == 2)
        #expect(decodedFiltered.includeJunk == false)
        #expect(decodedFiltered.entries.count == 3)
        #expect(decodedFiltered.entries.allSatisfy { !$0.isMacOSJunk })

        let jsonPeekAll = try await CLIRunner.execute(
            .zipPeek(archive: zipURL.path, json: true, includeJunk: true))
        let decodedAll = try JSONDecoder().decode(DecodedZipPeekJSON.self, from: Data(jsonPeekAll.utf8))
        #expect(decodedAll.includeJunk == true)
        #expect(decodedAll.entries.count == 5)

        let nestedOut = dir.appending(path: "nested-out", directoryHint: .isDirectory)
        let extractMsg = try await CLIRunner.execute(
            .zipExtract(
                archive: zipURL.path,
                entries: ["docs/report.txt", ".DS_Store"],
                outputDirectory: nestedOut.path,
                flatten: false,
                includeJunk: false))
        #expect(extractMsg.contains("Extracted 1 file"))
        #expect(extractMsg.contains("skipped 1 macOS junk"))
        let extractedReport = nestedOut.appending(path: "docs/report.txt")
        #expect(try Data(contentsOf: extractedReport) == deflateData)
        #expect(!FileManager.default.fileExists(atPath: nestedOut.appending(path: ".DS_Store").path))

        let flatOut = dir.appending(path: "flat-out", directoryHint: .isDirectory)
        let flatMsg = try await CLIRunner.execute(
            .zipExtract(
                archive: zipURL.path,
                entries: ["docs/report.txt", "notes/readme.txt"],
                outputDirectory: flatOut.path,
                flatten: true,
                includeJunk: false))
        #expect(flatMsg.contains("Extracted 2 files"))
        #expect(try Data(contentsOf: flatOut.appending(path: "report.txt")) == deflateData)
        #expect(try Data(contentsOf: flatOut.appending(path: "readme.txt")) == storedData)

        let missingZip = dir.appending(path: "missing.zip").path
        await #expect(throws: CLIRunError.pathNotFound(missingZip)) {
            _ = try await CLIRunner.execute(.zipPeek(archive: missingZip, json: false, includeJunk: false))
        }

        let blockingFile = dir.appending(path: "occupied-out")
        try Data("keep".utf8).write(to: blockingFile)
        await #expect(throws: CLIRunError.outputExists(blockingFile.path)) {
            _ = try await CLIRunner.execute(
                .zipExtract(
                    archive: zipURL.path,
                    entries: ["docs/report.txt"],
                    outputDirectory: blockingFile.path,
                    flatten: false,
                    includeJunk: false))
        }
    }

    @Test func pdfTablesExtractsToStdoutAndWritesFileAtomically() async throws {
        let dir = try makeTempDir("cli-pdf-tables")
        defer { try? FileManager.default.removeItem(at: dir) }

        let pdfURL = dir.appending(path: "invoice.pdf")
        try makeTablePDF(
            at: pdfURL,
            rows: [
                [("Item", 48), ("Qty", 290), ("Amount", 440)],
                [("Design", 48), ("2", 290), ("$400.00", 440)],
                [("Hosting", 48), ("1", 290), ("$50.00", 440)],
            ]
        )

        let csvStdout = try await CLIRunner.execute(
            .pdfTables(input: pdfURL.path, format: .csv, outputDirectory: nil, forceOCR: false))
        #expect(csvStdout.contains("Item"))
        #expect(csvStdout.contains("Design"))
        #expect(csvStdout.contains("$400.00"))

        let outDir = dir.appending(path: "table-out", directoryHint: .isDirectory)
        let writeMsg = try await CLIRunner.execute(
            .pdfTables(input: pdfURL.path, format: .markdown, outputDirectory: outDir.path, forceOCR: false))
        #expect(writeMsg.contains("Extracted 1 table"))

        let entries = try FileManager.default.contentsOfDirectory(at: outDir, includingPropertiesForKeys: nil)
        #expect(entries.allSatisfy { !$0.lastPathComponent.contains(".partial") })
        let mdFile = try #require(entries.first { $0.pathExtension == "md" })
        let mdText = try String(contentsOf: mdFile, encoding: .utf8)
        #expect(mdText.contains("| Item"))
        #expect(mdText.contains("$400.00"))

        let missingPDF = dir.appending(path: "missing.pdf").path
        await #expect(throws: CLIRunError.pathNotFound(missingPDF)) {
            _ = try await CLIRunner.execute(
                .pdfTables(input: missingPDF, format: .csv, outputDirectory: nil, forceOCR: false))
        }
    }

    @Test func pdfOutlineRendersDetectedTOCAndSplitsChapters() async throws {
        let dir = try makeTempDir("cli-pdf-outline")
        defer { try? FileManager.default.removeItem(at: dir) }

        let pdfURL = dir.appending(path: "manual.pdf")
        try makeTextPDF(
            at: pdfURL,
            pageTexts: [
                "Preliminary notes before the first chapter.",
                "Chapter 1: Getting Started",
                "Body notes continuing the opening chapter.",
                "Chapter 2: Advanced Topics",
            ]
        )

        let emptyOutline = try await CLIRunner.execute(
            .pdfOutline(input: pdfURL.path, detect: false, splitDirectory: nil, includeFrontMatter: false))
        #expect(emptyOutline.contains("No outline bookmarks found"))

        let detectedTOC = try await CLIRunner.execute(
            .pdfOutline(input: pdfURL.path, detect: true, splitDirectory: nil, includeFrontMatter: false))
        #expect(detectedTOC.contains("- Chapter 1: Getting Started (p. 2)"))
        #expect(detectedTOC.contains("- Chapter 2: Advanced Topics (p. 4)"))

        let splitDir = dir.appending(path: "chapters", directoryHint: .isDirectory)
        let splitMsg = try await CLIRunner.execute(
            .pdfOutline(input: pdfURL.path, detect: true, splitDirectory: splitDir.path, includeFrontMatter: true))
        #expect(splitMsg.contains("3 chapters"))
        #expect(splitMsg.contains("Front Matter.pdf"))

        let splitEntries = try FileManager.default.contentsOfDirectory(at: splitDir, includingPropertiesForKeys: nil)
        let chapterFiles = splitEntries.filter { $0.pathExtension.lowercased() == "pdf" }
        #expect(chapterFiles.count == 3)
        let frontMatter = try #require(chapterFiles.first { $0.lastPathComponent.contains("Front Matter") })
        let chapterOne = try #require(chapterFiles.first { $0.lastPathComponent.contains("Chapter 1") })
        let chapterTwo = try #require(chapterFiles.first { $0.lastPathComponent.contains("Chapter 2") })
        #expect(PDFDocument(url: frontMatter)?.pageCount == 1)
        #expect(PDFDocument(url: chapterOne)?.pageCount == 2)
        #expect(PDFDocument(url: chapterTwo)?.pageCount == 1)
    }

    @Test func imageFrameBatchRendersFramedPhotoAndStripsGPS() async throws {
        let dir = try makeTempDir("cli-image-frame")
        defer { try? FileManager.default.removeItem(at: dir) }

        let photoURL = dir.appending(path: "sample.jpg")
        let metadata: [String: Any] = [
            kCGImagePropertyTIFFDictionary as String: [
                kCGImagePropertyTIFFModel as String: "TestCam X1"
            ],
            kCGImagePropertyGPSDictionary as String: [
                kCGImagePropertyGPSLatitude as String: 37.7749,
                kCGImagePropertyGPSLongitude as String: 122.4194,
            ],
        ]
        try makeTestJPEG(at: photoURL, width: 120, height: 80, metadata: metadata)

        let outDir = dir.appending(path: "framed-out", directoryHint: .isDirectory)
        let message = try await CLIRunner.execute(
            .imageFrame(
                inputs: [photoURL.path],
                outputDirectory: outDir.path,
                style: .polaroid,
                watermark: "PROOF",
                tiled: true,
                stripGPS: true))
        #expect(message.contains("Rendered 1 framed image"))

        let entries = try FileManager.default.contentsOfDirectory(at: outDir, includingPropertiesForKeys: nil)
        #expect(entries.allSatisfy { !$0.lastPathComponent.contains(".partial") })
        let framedURL = try #require(entries.first { $0.pathExtension.lowercased() == "jpg" })

        let source = try #require(CGImageSourceCreateWithURL(framedURL as CFURL, nil))
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        let width = try #require(props[kCGImagePropertyPixelWidth as String] as? Int)
        let height = try #require(props[kCGImagePropertyPixelHeight as String] as? Int)
        #expect(width > 120)
        #expect(height > 80)
        #expect(props[kCGImagePropertyGPSDictionary as String] == nil)
    }

    @Test func parserHandlesTableAndManifestSubcommandsAndRejectsInvalidArgs() throws {
        #expect(
            try CLIParser.parse(["table", "sales.csv"])
                == .table(
                    input: "sales.csv",
                    format: .csv,
                    filter: nil,
                    sortColumn: nil,
                    descending: false,
                    stats: false,
                    outputDirectory: nil
                )
        )
        #expect(
            try CLIParser.parse([
                "table", "sales.json", "--format", "md", "--filter", "north",
                "--sort", "2", "--desc", "--stats", "--output", "out-dir",
            ])
                == .table(
                    input: "sales.json",
                    format: .markdown,
                    filter: "north",
                    sortColumn: 2,
                    descending: true,
                    stats: true,
                    outputDirectory: "out-dir"
                )
        )
        #expect(
            try CLIParser.parse(["table", "--format", "tsv", "-o", "tables", "data.csv"])
                == .table(
                    input: "data.csv",
                    format: .tsv,
                    filter: nil,
                    sortColumn: nil,
                    descending: false,
                    stats: false,
                    outputDirectory: "tables"
                )
        )

        #expect(
            try CLIParser.parse(["manifest", "generate", "/tmp/release"])
                == .manifestGenerate(
                    folder: "/tmp/release",
                    algorithm: .sha256,
                    outputDirectory: nil,
                    includeJunk: false
                )
        )
        #expect(
            try CLIParser.parse([
                "manifest", "generate", "/tmp/release", "--algorithm", "sha512",
                "--output", "/tmp/manifests", "--include-junk",
            ])
                == .manifestGenerate(
                    folder: "/tmp/release",
                    algorithm: .sha512,
                    outputDirectory: "/tmp/manifests",
                    includeJunk: true
                )
        )
        #expect(
            try CLIParser.parse(["manifest", "verify", "/tmp/release", "--manifest", "/tmp/release.sha256"])
                == .manifestVerify(
                    folder: "/tmp/release",
                    manifest: "/tmp/release.sha256",
                    format: .markdown,
                    includeJunk: false
                )
        )
        #expect(
            try CLIParser.parse([
                "manifest", "verify", "--format", "csv", "--include-junk",
                "--manifest", "/tmp/release.sha512", "/tmp/release",
            ])
                == .manifestVerify(
                    folder: "/tmp/release",
                    manifest: "/tmp/release.sha512",
                    format: .csv,
                    includeJunk: true
                )
        )

        let invalidInputs: [[String]] = [
            ["table"],
            ["table", "a.csv", "b.csv"],
            ["table", "a.csv", "--format"],
            ["table", "a.csv", "--format", "xml"],
            ["table", "a.csv", "--format", "csv", "--format", "json"],
            ["table", "a.csv", "--filter"],
            ["table", "a.csv", "--filter", "--stats"],
            ["table", "a.csv", "--sort"],
            ["table", "a.csv", "--sort", "-1"],
            ["table", "a.csv", "--sort", "abc"],
            ["table", "a.csv", "--sort", "0", "--sort", "1"],
            ["table", "a.csv", "--desc"],
            ["table", "a.csv", "--output"],
            ["table", "a.csv", "--output", "o1", "--output", "o2"],
            ["table", "a.csv", "--unknown"],
            ["manifest"],
            ["manifest", "check", "/tmp/release"],
            ["manifest", "generate"],
            ["manifest", "generate", "/tmp/a", "/tmp/b"],
            ["manifest", "generate", "/tmp/a", "--algorithm"],
            ["manifest", "generate", "/tmp/a", "--algorithm", "md5"],
            ["manifest", "generate", "/tmp/a", "--algorithm", "sha256", "--algorithm", "sha512"],
            ["manifest", "generate", "/tmp/a", "--output"],
            ["manifest", "generate", "/tmp/a", "--bogus"],
            ["manifest", "verify"],
            ["manifest", "verify", "/tmp/a"],
            ["manifest", "verify", "--manifest", "/tmp/a.sha256"],
            ["manifest", "verify", "/tmp/a", "--manifest"],
            ["manifest", "verify", "/tmp/a", "--manifest", "/tmp/a.sha256", "--format", "json"],
            ["manifest", "verify", "/tmp/a", "--manifest", "/tmp/a.sha256", "--bogus"],
        ]
        for args in invalidInputs {
            #expect(throws: CLIParseError.self) { _ = try CLIParser.parse(args) }
        }
    }

    @Test func tableCommandFiltersSortsProfilesAndExportsAtomically() async throws {
        let dir = try makeTempDir("cli-table-wave22")
        defer { try? FileManager.default.removeItem(at: dir) }

        let csvURL = dir.appending(path: "sales.csv")
        let csvContent = """
            Region,Product,Amount
            North,Widget,25
            South,Gadget,100
            North,Gizmo,10
            North,Widget,45
            """
        try Data(csvContent.utf8).write(to: csvURL)

        let mdOut = try await CLIRunner.execute(
            .table(
                input: csvURL.path,
                format: .markdown,
                filter: "north",
                sortColumn: 2,
                descending: true,
                stats: false,
                outputDirectory: nil
            )
        )
        #expect(mdOut.contains("| Region | Product | Amount |"))
        #expect(!mdOut.contains("South"))
        let firstIdx = try #require(mdOut.range(of: "45")?.lowerBound)
        let secondIdx = try #require(mdOut.range(of: "25")?.lowerBound)
        let thirdIdx = try #require(mdOut.range(of: "10")?.lowerBound)
        #expect(firstIdx < secondIdx)
        #expect(secondIdx < thirdIdx)

        let statsOut = try await CLIRunner.execute(
            .table(
                input: csvURL.path,
                format: .csv,
                filter: "north",
                sortColumn: nil,
                descending: false,
                stats: true,
                outputDirectory: nil
            )
        )
        #expect(statsOut.contains("Table: sales.csv (3 rows, 3 columns, CSV)"))
        #expect(statsOut.contains("Amount"))
        #expect(statsOut.contains("Number"))
        #expect(statsOut.contains("min 10"))
        #expect(statsOut.contains("max 45"))
        #expect(statsOut.contains("sum 80"))

        let outDir = dir.appending(path: "table-exports", directoryHint: .isDirectory)
        let exportMsg = try await CLIRunner.execute(
            .table(
                input: csvURL.path,
                format: .json,
                filter: "north",
                sortColumn: 2,
                descending: false,
                stats: false,
                outputDirectory: outDir.path
            )
        )
        #expect(exportMsg.contains("Exported 3 rows"))

        let entries = try FileManager.default.contentsOfDirectory(at: outDir, includingPropertiesForKeys: nil)
        #expect(entries.allSatisfy { !$0.lastPathComponent.contains(".partial") })
        let jsonFile = try #require(entries.first { $0.pathExtension == "json" })
        let jsonText = try String(contentsOf: jsonFile, encoding: .utf8)
        #expect(jsonText.contains("Gizmo"))
        #expect(!jsonText.contains("Gadget"))

        let missingCSV = dir.appending(path: "missing.csv").path
        await #expect(throws: CLIRunError.pathNotFound(missingCSV)) {
            _ = try await CLIRunner.execute(
                .table(
                    input: missingCSV,
                    format: .csv,
                    filter: nil,
                    sortColumn: nil,
                    descending: false,
                    stats: false,
                    outputDirectory: nil
                )
            )
        }

        await #expect(throws: CLIParseError.self) {
            _ = try await CLIRunner.execute(
                .table(
                    input: csvURL.path,
                    format: .csv,
                    filter: nil,
                    sortColumn: 9,
                    descending: false,
                    stats: false,
                    outputDirectory: nil
                )
            )
        }

        let blockingFile = dir.appending(path: "occupied-table-dir")
        try Data("keep".utf8).write(to: blockingFile)
        await #expect(throws: CLIRunError.outputExists(blockingFile.path)) {
            _ = try await CLIRunner.execute(
                .table(
                    input: csvURL.path,
                    format: .tsv,
                    filter: nil,
                    sortColumn: nil,
                    descending: false,
                    stats: false,
                    outputDirectory: blockingFile.path
                )
            )
        }
    }

    @Test func manifestGenerateAndVerifyRoundTripDetectsModificationsAndJunk() async throws {
        let dir = try makeTempDir("cli-manifest-wave22")
        defer { try? FileManager.default.removeItem(at: dir) }

        let targetFolder = dir.appending(path: "delivery", directoryHint: .isDirectory)
        let nestedDir = targetFolder.appending(path: "assets", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)

        let alphaFile = targetFolder.appending(path: "alpha.txt")
        let betaFile = nestedDir.appending(path: "beta.txt")
        let junkFile = targetFolder.appending(path: ".DS_Store")
        try Data("alpha payload".utf8).write(to: alphaFile)
        try Data("beta payload".utf8).write(to: betaFile)
        try Data("finder clutter".utf8).write(to: junkFile)

        let stdoutManifest = try await CLIRunner.execute(
            .manifestGenerate(
                folder: targetFolder.path,
                algorithm: .sha256,
                outputDirectory: nil,
                includeJunk: false
            )
        )
        #expect(stdoutManifest.contains("alpha.txt"))
        #expect(stdoutManifest.contains("assets/beta.txt"))
        #expect(!stdoutManifest.contains(".DS_Store"))

        let stdoutWithJunk = try await CLIRunner.execute(
            .manifestGenerate(
                folder: targetFolder.path,
                algorithm: .sha256,
                outputDirectory: nil,
                includeJunk: true
            )
        )
        #expect(stdoutWithJunk.contains(".DS_Store"))

        let manifestOutDir = dir.appending(path: "manifest-out", directoryHint: .isDirectory)
        let genMsg = try await CLIRunner.execute(
            .manifestGenerate(
                folder: targetFolder.path,
                algorithm: .sha512,
                outputDirectory: manifestOutDir.path,
                includeJunk: false
            )
        )
        #expect(genMsg.contains("Generated SHA-512 manifest for 2 files"))
        #expect(genMsg.contains("skipped 1 macOS junk"))

        let outEntries = try FileManager.default.contentsOfDirectory(
            at: manifestOutDir,
            includingPropertiesForKeys: nil
        )
        #expect(outEntries.allSatisfy { !$0.lastPathComponent.contains(".partial") })
        let manifestFile = try #require(outEntries.first { $0.pathExtension == "sha512" })

        let verifiedMD = try await CLIRunner.execute(
            .manifestVerify(
                folder: targetFolder.path,
                manifest: manifestFile.path,
                format: .markdown,
                includeJunk: false
            )
        )
        #expect(verifiedMD.contains("All Verified"))
        #expect(verifiedMD.contains("2 verified, 0 modified, 0 missing, 0 extra"))

        try Data("tampered alpha".utf8).write(to: alphaFile)
        try FileManager.default.removeItem(at: betaFile)
        let extraFile = targetFolder.appending(path: "unexpected.txt")
        try Data("surprise".utf8).write(to: extraFile)

        let issuesMD = try await CLIRunner.execute(
            .manifestVerify(
                folder: targetFolder.path,
                manifest: manifestFile.path,
                format: .markdown,
                includeJunk: false
            )
        )
        #expect(issuesMD.contains("Issues Detected"))
        #expect(issuesMD.contains("0 verified, 1 modified, 1 missing, 1 extra"))

        let issuesCSV = try await CLIRunner.execute(
            .manifestVerify(
                folder: targetFolder.path,
                manifest: manifestFile.path,
                format: .csv,
                includeJunk: false
            )
        )
        #expect(issuesCSV.contains("status,relative_path,byte_size,expected_digest,actual_digest"))
        #expect(issuesCSV.contains("modified,alpha.txt,"))
        #expect(issuesCSV.contains("missing,assets/beta.txt,"))
        #expect(issuesCSV.contains("extra,unexpected.txt,"))

        let missingFolder = dir.appending(path: "no-such-folder").path
        await #expect(throws: CLIRunError.pathNotFound(missingFolder)) {
            _ = try await CLIRunner.execute(
                .manifestGenerate(
                    folder: missingFolder,
                    algorithm: .sha256,
                    outputDirectory: nil,
                    includeJunk: false
                )
            )
        }

        await #expect(throws: CLIRunError.notADirectory(alphaFile.path)) {
            _ = try await CLIRunner.execute(
                .manifestGenerate(
                    folder: alphaFile.path,
                    algorithm: .sha256,
                    outputDirectory: nil,
                    includeJunk: false
                )
            )
        }

        let missingManifest = dir.appending(path: "missing.sha256").path
        await #expect(throws: CLIRunError.pathNotFound(missingManifest)) {
            _ = try await CLIRunner.execute(
                .manifestVerify(
                    folder: targetFolder.path,
                    manifest: missingManifest,
                    format: .markdown,
                    includeJunk: false
                )
            )
        }
    }
}
