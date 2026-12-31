import Foundation
import PDFTool
import Testing

@testable import StudioCLIKit

@Suite struct StudioCLITests {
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

    @Test func checksumExecutionVerifiesRealFile() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(
            path: "cli-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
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
        #expect(try CLIParser.parse(["transcribe", "memo.m4a", "--format", "md"])
            == .transcribe(input: "memo.m4a", format: .markdown))
    }

    @Test func checksumMismatchThrowsError() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(
            path: "cli-mismatch-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appending(path: "hello.txt")
        try Data("hello".utf8).write(to: file)

        await #expect(throws: CLIRunError.self) {
            _ = try await CLIRunner.execute(.checksum(input: file.path, expected: "0000"))
        }
    }

    @Test func scrubRefusesToOverwriteExistingOutputFile() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(
            path: "cli-scrub-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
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
}
