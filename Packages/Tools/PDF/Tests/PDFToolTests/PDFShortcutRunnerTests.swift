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

    @Test func extractAndRotateUseOneBasedPageNumbers() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appending(path: "input.pdf")
        var bounds = CGRect(x: 0, y: 0, width: 100, height: 120)
        let context = try #require(CGContext(input as CFURL, mediaBox: &bounds, nil))
        for _ in 0..<3 { context.beginPDFPage(nil); context.endPDFPage() }
        context.closePDF()
        let store = PDFTemporaryStore(root: root.appending(path: "copies"))
        let extracted = try await PDFShortcutRunner.extract(input: input, pages: [1, 3], store: store)
        let extractPDF = try #require(PDFDocument(url: extracted))
        #expect(extractPDF.pageCount == 2)
        let rotated = try await PDFShortcutRunner.rotate(input: input, pages: [2], degrees: 90, store: store)
        let rotatePDF = try #require(PDFDocument(url: rotated))
        #expect((0..<3).map { rotatePDF.page(at: $0)?.rotation } == [0, 90, 0])
        #expect((0..<3).map { PDFDocument(url: input)?.page(at: $0)?.rotation } == [0, 0, 0])
        await #expect(throws: (any Error).self) {
            try await PDFShortcutRunner.extract(input: input, pages: [0], store: store)
        }
    }

    @Test func ocrAndCompressReturnVerifiedCopiesThroughShortcutRunner() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appending(path: "scan.pdf")

        let width = 1200
        let height = 1600
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<1000 {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                pixels[offset] = UInt8((x * 5 + y * 9) % 256)
                pixels[offset + 1] = UInt8((x * 3 + y * 11) % 256)
                pixels[offset + 2] = UInt8((x * 7 + y * 13) % 256)
                pixels[offset + 3] = 255
            }
        }
        let image = try pixels.withUnsafeMutableBytes { bytes -> CGImage in
            let bitmap = try #require(
                CGContext(
                    data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            return try #require(bitmap.makeImage())
        }
        var bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let writer = try #require(CGContext(input as CFURL, mediaBox: &bounds, nil))
        writer.beginPDFPage(nil)
        writer.draw(image, in: bounds)
        writer.endPDFPage()
        writer.closePDF()

        let store = PDFTemporaryStore(root: root.appending(path: "copies"))
        let compressed = try await PDFShortcutRunner.compress(input: input, preset: .smaller, store: store)
        let inputSize = Int64((try input.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        let compressedSize = Int64((try compressed.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        #expect(compressedSize < inputSize)

        let ocrOutput = try await PDFShortcutRunner.ocr(input: input, store: store)
        #expect(PDFDocument(url: ocrOutput)?.pageCount == 1)
    }
}
