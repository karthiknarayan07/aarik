import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Testing

@testable import PDFTool

struct PDFScanWriterTests {
    private func image(width: Int, height: Int) throws -> CGImage {
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(context.makeImage())
    }

    @Test func writesAndVerifiesPagesInOrder() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let output = root.appending(path: "Scan.pdf")
        let writer = try PDFScanWriter(output: output)
        try await writer.append(image(width: 40, height: 60))
        try await writer.append(image(width: 70, height: 30))
        try await writer.finish()
        let pdf = try #require(PDFDocument(url: output))
        #expect(pdf.pageCount == 2)
        #expect(pdf.page(at: 0)?.bounds(for: .mediaBox).size == CGSize(width: 40, height: 60))
        #expect(pdf.page(at: 1)?.bounds(for: .mediaBox).size == CGSize(width: 70, height: 30))
        let page = try #require(pdf.page(at: 0))
        let rendered = try #require(
            CGContext(
                data: nil, width: 40, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        page.draw(with: .mediaBox, to: rendered)
        let pixels = try #require(rendered.data?.assumingMemoryBound(to: UInt8.self))
        let center = 30 * rendered.bytesPerRow + 20 * 4
        #expect(pixels[center + 2] > pixels[center + 1])
        #expect(pixels[center + 1] > pixels[center])
    }

    @Test func refusesAnEmptyScan() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = try PDFScanWriter(output: root.appending(path: "Scan.pdf"))
        await #expect(throws: PDFScanError.self) { try await writer.finish() }
    }

    @Test func refusesToOverwriteAnExistingFile() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let output = root.appending(path: "Scan.pdf")
        let original = Data("existing".utf8)
        try original.write(to: output)
        #expect(throws: PDFScanError.self) { try PDFScanWriter(output: output) }
        #expect(try Data(contentsOf: output) == original)
    }

    @Test func respectsScannedImageOrientation() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let output = root.appending(path: "Scan.pdf")
        let writer = try PDFScanWriter(output: output)
        try await writer.append(image(width: 40, height: 60), orientation: .right)
        try await writer.finish()
        let pdf = try #require(PDFDocument(url: output))
        #expect(pdf.page(at: 0)?.bounds(for: .mediaBox).size == CGSize(width: 60, height: 40))
    }
}
