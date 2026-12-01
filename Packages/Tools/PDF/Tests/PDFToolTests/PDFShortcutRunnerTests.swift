import CoreGraphics
import Foundation
import PDFKit
import Testing

@testable import PDFTool

struct PDFShortcutRunnerTests {
    private func makePDF(_ url: URL, width: CGFloat) throws {
        var bounds = CGRect(x: 0, y: 0, width: width, height: 100)
        let context = try #require(CGContext(url as CFURL, mediaBox: &bounds, nil))
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()
    }

    @Test func mergeReturnsVerifiedPDFWithoutChangingInputs() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appending(path: "first.pdf")
        let second = root.appending(path: "second.pdf")
        try makePDF(first, width: 100)
        try makePDF(second, width: 200)
        let before = try [Data(contentsOf: first), Data(contentsOf: second)]
        let store = PDFTemporaryStore(root: root.appending(path: "copies"))
        let output = try await PDFShortcutRunner.merge(inputs: [first, second], store: store)
        let pdf = try #require(PDFDocument(url: output))
        #expect(pdf.pageCount == 2)
        #expect(pdf.page(at: 0)?.bounds(for: .mediaBox).width == 100)
        #expect(pdf.page(at: 1)?.bounds(for: .mediaBox).width == 200)
        #expect(try [Data(contentsOf: first), Data(contentsOf: second)] == before)
    }

    @Test func failedMergeLeavesInputsAndCleansItsTemporaryFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appending(path: "first.pdf")
        try makePDF(first, width: 100)
        let storeRoot = root.appending(path: "copies")
        let store = PDFTemporaryStore(root: storeRoot)
        await #expect(throws: (any Error).self) {
            try await PDFShortcutRunner.merge(inputs: [first, root.appending(path: "missing.pdf")], store: store)
        }
        #expect(FileManager.default.fileExists(atPath: first.path))
        #expect((try? FileManager.default.contentsOfDirectory(atPath: storeRoot.path))?.isEmpty == true)
    }
}
