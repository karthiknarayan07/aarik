import Foundation
import PDFKit
import Testing
@testable import PDFTool

private func makePDF(at url: URL, pages: Int = 1, catalogExtra: String = "") throws {
    var objects = ["<< /Type /Catalog /Pages 2 0 R \(catalogExtra) >>"]
    let kids = (0..<pages).map { "\(3 + $0) 0 R" }.joined(separator: " ")
    objects.append("<< /Type /Pages /Count \(pages) /Kids [\(kids)] >>")
    for _ in 0..<pages { objects.append("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] >>") }
    objects.append("<< >>")
    var content = "%PDF-1.4\n"
    var offsets: [Int] = []
    for (index, object) in objects.enumerated() {
        offsets.append(content.utf8.count)
        content += "\(index + 1) 0 obj\n\(object)\nendobj\n"
    }
    let xref = content.utf8.count
    content += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
    for offset in offsets { content += String(format: "%010d 00000 n \n", offset) }
    content += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
    try Data(content.utf8).write(to: url)
}

private func temporaryDirectory() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

struct PDFOutputNameTests {
    @Test func namesFollowTheInputAndOperation() {
        let input = URL(filePath: "/tmp/Tax Return.pdf")
        #expect(PDFOutputName.make(inputs: [input], operation: .protect("x")) == "Tax Return (Locked).pdf")
        #expect(PDFOutputName.make(inputs: [input], operation: .unlock("x")) == "Tax Return (Unlocked).pdf")
        #expect(PDFOutputName.make(inputs: [input], operation: .extract(2...5)) == "Tax Return (Pages 2–5).pdf")
        #expect(PDFOutputName.make(inputs: [input], operation: .extract(3...3)) == "Tax Return (Page 3).pdf")
        #expect(PDFOutputName.make(inputs: [input], operation: .rotate(1...2, 90)) == "Tax Return (Rotated).pdf")
        let second = URL(filePath: "/tmp/b.pdf")
        #expect(PDFOutputName.make(inputs: [input, second], operation: .merge) == "Tax Return (Merged).pdf")
    }

    @Test func stemsAreSanitized() {
        #expect(PDFOutputName.sanitizedStem("a/b:c") == "a-b-c")
        #expect(PDFOutputName.sanitizedStem("..hidden") == "hidden")
        #expect(PDFOutputName.sanitizedStem("  \u{7}\n ") == "Document")
        #expect(PDFOutputName.sanitizedStem("") == "Document")
        let long = PDFOutputName.sanitizedStem(String(repeating: "é", count: 500))
        #expect(long.count == PDFOutputName.maxStemCharacters)
        #expect(
            PDFOutputName.isValid(PDFOutputName.make(inputs: [URL(filePath: "/tmp/\(long).pdf")], operation: .merge)))
    }

    @Test func validNamesAreVisiblePDFsAndOnePathComponent() {
        #expect(PDFOutputName.isValid("Report (Locked).pdf"))
        #expect(!PDFOutputName.isValid(".hidden.pdf"))
        #expect(!PDFOutputName.isValid("a/b.pdf"))
        #expect(!PDFOutputName.isValid("a:b.pdf"))
        #expect(!PDFOutputName.isValid("report.txt"))
        #expect(!PDFOutputName.isValid(".pdf"))
        #expect(!PDFOutputName.isValid(String(repeating: "a", count: 300) + ".pdf"))
    }

    @Test func storeKeepsOnlyDirectoriesWithOneValidOutput() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PDFTemporaryStore(root: root)
        #expect(throws: PDFError.write) { try store.makeOutput(named: "../escape.pdf") }
        let output = try store.makeOutput(named: "Report (Locked).pdf")
        #expect(output.lastPathComponent == "Report (Locked).pdf")
        try Data("copy".utf8).write(to: output)
        let second = output.deletingLastPathComponent().appending(path: "Other.pdf")
        try Data("keep".utf8).write(to: second)
        store.discard(output)
        store.sweep()
        #expect(FileManager.default.fileExists(atPath: output.path))
        #expect(FileManager.default.fileExists(atPath: second.path))
        try FileManager.default.removeItem(at: second)
        store.discard(output)
        #expect(!FileManager.default.fileExists(atPath: output.deletingLastPathComponent().path))
    }

    @Test func discardRefusesAnUnrelatedPDFName() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PDFTemporaryStore(root: root)
        let output = try store.makeOutput(named: "Mine.pdf")
        store.discard(output.deletingLastPathComponent().appending(path: ".pdf-tool-owned"))
        #expect(FileManager.default.fileExists(atPath: output.deletingLastPathComponent().path))
    }
}

struct PDFFeatureTests {
    @Test func unsupportedErrorNamesWhatWasFound() {
        let message = PDFError.unsupported([.forms, .bookmarks, .scripts]).localizedDescription
        #expect(message.contains("forms, bookmarks and scripts"))
        #expect(PDFError.unsupported([.comments]).localizedDescription.contains("comments or links"))
    }

    @Test func detectsEachFeatureInTheCatalog() throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cases: [(String, [PDFFeature])] = [
            ("/Perms << >>", [.signatures]),
            ("/Names << /EmbeddedFiles << >> >>", [.attachments]),
            ("/Names << /JavaScript << >> >>", [.scripts]),
            ("/AcroForm << /Fields [] >> /Perms << >>", [.forms, .signatures]),
            ("", []),
        ]
        for (extra, expected) in cases {
            let url = dir.appending(path: "\(UUID().uuidString).pdf")
            try makePDF(at: url, catalogExtra: extra)
            let document = try #require(PDFDocument(url: url))
            #expect(PDFStructuralSafety.unsupportedFeatures(document) == expected)
        }
    }
}

struct PDFPageCounterTests {
    @Test func readsThePageCountAndRejectsBadFiles() throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let good = dir.appending(path: "good.pdf")
        try makePDF(at: good, pages: 7)
        #expect(try PDFPageCounter.pageCount(of: good) == 7)
        let junk = dir.appending(path: "junk.pdf")
        try Data("not a pdf".utf8).write(to: junk)
        #expect(throws: PDFError.invalidInput) { try PDFPageCounter.pageCount(of: junk) }
        let locked = dir.appending(path: "locked.pdf")
        try PDFProcessor.run(inputs: [good], output: locked, operation: .protect("secret"))
        #expect(throws: PDFError.password) { try PDFPageCounter.pageCount(of: locked) }
    }

    @Test func clampKeepsBothStepsInRangeAndOrdered() {
        #expect(PDFPageCounter.clamp(first: 0, last: 99, count: 12, changedFirst: true) == (1, 12))
        #expect(PDFPageCounter.clamp(first: 8, last: 5, count: 12, changedFirst: true) == (8, 8))
        #expect(PDFPageCounter.clamp(first: 8, last: 5, count: 12, changedFirst: false) == (5, 5))
        #expect(PDFPageCounter.clamp(first: 3, last: 3, count: 1, changedFirst: false) == (1, 1))
    }
}

@MainActor
struct PDFToolModelTests {
    private func makeModel(root: URL) -> PDFToolModel {
        PDFToolModel(
            coordinator: PDFWorkCoordinator(), session: PDFOutputSession(store: PDFTemporaryStore(root: root)))
    }

    private func settle(_ model: PDFToolModel) async {
        for _ in 0..<400 where model.isWorking || model.isReadingPages { try? await Task.sleep(for: .milliseconds(25)) }
    }

    @Test func choosingAFileReadsPagesAndClampsTheRange() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "Report.pdf")
        try makePDF(at: source, pages: 6)
        let model = makeModel(root: dir.appending(path: "work"))
        model.select(.extract)
        model.choose([source])
        await settle(model)
        #expect(model.pageCount == 6)
        #expect(model.lastPage == 6)
        model.setFirstPage(99)
        #expect(model.firstPage == 6 && model.lastPage == 6)
        model.setFirstPage(2)
        model.setLastPage(4)
        model.acknowledged = true
        #expect(model.canStart)
        model.start()
        await settle(model)
        let result = try #require(model.result)
        #expect(result.lastPathComponent == "Report (Pages 2–4).pdf")
        #expect(PDFDocument(url: result)?.pageCount == 3)
        #expect(PDFDocument(url: source)?.pageCount == 6)
        model.discardResult()
        for _ in 0..<100 where FileManager.default.fileExists(atPath: result.path) {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(!FileManager.default.fileExists(atPath: result.path))
    }

    @Test func unreadableFileShowsTheErrorInsteadOfARange() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let junk = dir.appending(path: "junk.pdf")
        try Data("nope".utf8).write(to: junk)
        let model = makeModel(root: dir.appending(path: "work"))
        model.select(.rotate)
        model.choose([junk])
        await settle(model)
        #expect(model.pageCount == nil)
        #expect(model.error == PDFError.invalidInput.localizedDescription)
        #expect(model.files.isEmpty)
    }

    @Test func passwordsAreClearedAfterARunAndQuitRemovesTheFinishedCopy() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "Report.pdf")
        try makePDF(at: source)
        let model = makeModel(root: dir.appending(path: "work"))
        model.choose([source])
        model.password = "secret"
        model.confirmation = "secret"
        model.acknowledged = true
        model.start()
        await settle(model)
        #expect(model.password.isEmpty && model.confirmation.isEmpty)
        let result = try #require(model.result)
        #expect(result.lastPathComponent == "Report (Locked).pdf")
        await model.cancelAllAndWait()
        #expect(model.result == nil)
        #expect(!FileManager.default.fileExists(atPath: result.path))
    }
}
