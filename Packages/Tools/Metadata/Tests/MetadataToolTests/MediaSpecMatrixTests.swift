import CoreGraphics
import Foundation
import ImageIO
import MediaTestSupport
import PDFKit
import Testing
import UniformTypeIdentifiers

@testable import MetadataTool

private func makeMatrixTempDir() throws -> URL {
    let dir = URL.temporaryDirectory.appending(
        path: "spec-matrix-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func makePNGFixture(at url: URL, width: Int, height: Int) throws {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    var pixels = [UInt8](repeating: 180, count: width * height * 4)
    let ctx = try #require(
        CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    )
    let cgImage = try #require(ctx.makeImage())
    let dest = try #require(
        CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, cgImage, nil)
    #expect(CGImageDestinationFinalize(dest))
}

private func makePDFFixture(at url: URL, pageCount: Int, author: String) throws {
    let doc = PDFDocument()
    for index in 0..<pageCount {
        doc.insert(PDFPage(), at: index)
    }
    doc.documentAttributes = [
        PDFDocumentAttribute.authorAttribute: author
    ]
    #expect(doc.write(to: url))
}

@Suite struct MediaSpecMatrixTests {
    @Test func rowDifferenceDetectionHandlesIdenticalDifferingPlaceholderAndSingleColumn() {
        let identical = MediaSpecRow(id: "codec", label: "Format / Codec", values: ["HEVC (hvc1)", "HEVC (hvc1)"])
        #expect(!identical.hasDifference)

        let differing = MediaSpecRow(id: "dims", label: "Dimensions", values: ["1920 × 1080", "3840 × 2160"])
        #expect(differing.hasDifference)

        let partialMissing = MediaSpecRow(id: "pages", label: "PDF Pages", values: ["—", "4"])
        #expect(partialMissing.hasDifference)

        let normalizedPlaceholders = MediaSpecRow(id: "empty", label: "Empty", values: ["", "—", "  "])
        #expect(!normalizedPlaceholders.hasDifference)

        let singleColumn = MediaSpecRow(id: "single", label: "Kind", values: ["Video"])
        #expect(!singleColumn.hasDifference)
    }

    @Test func reportFilteringAndDifferingRowCount() {
        let columns = [
            MediaSpecColumn(
                id: "/tmp/a.mov", url: URL(filePath: "/tmp/a.mov"), fileName: "a.mov", kind: .video, byteSize: 1000),
            MediaSpecColumn(
                id: "/tmp/b.mov", url: URL(filePath: "/tmp/b.mov"), fileName: "b.mov", kind: .video, byteSize: 2000),
        ]
        let rows = [
            MediaSpecRow(id: "kind", label: "Kind", values: ["Video", "Video"]),
            MediaSpecRow(id: "dims", label: "Dimensions", values: ["3840 × 2160", "1920 × 1080"]),
            MediaSpecRow(id: "fps", label: "Frame Rate", values: ["60 fps", "60 fps"]),
            MediaSpecRow(id: "hdr", label: "HDR / Color", values: ["HDR (HLG)", "SDR (Rec. 709)"]),
        ]
        let report = MediaSpecMatrixReport(columns: columns, rows: rows)

        #expect(report.differingRowCount == 2)
        #expect(report.rows(onlyDifferences: false).count == 4)
        #expect(report.rows(onlyDifferences: true).map(\.id) == ["dims", "hdr"])
    }

    @Test func analyzerCapsInputAtMaxFiles() async throws {
        let empty = await MediaSpecMatrixAnalyzer.analyze(urls: [])
        #expect(empty.columns.isEmpty)
        #expect(empty.rows.isEmpty)

        let dir = try makeMatrixTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        var urls: [URL] = []
        for index in 1...12 {
            let file = dir.appending(path: String(format: "img_%02d.png", index))
            try makePNGFixture(at: file, width: 16, height: 16)
            urls.append(file)
        }

        let report = await MediaSpecMatrixAnalyzer.analyze(urls: urls)
        #expect(MediaSpecMatrixAnalyzer.maxFiles == 10)
        #expect(report.columns.count == 10)
        #expect(report.columns.first?.fileName == "img_01.png")
        #expect(report.columns.last?.fileName == "img_10.png")
        #expect(!report.rows.isEmpty)
        #expect(report.rows.allSatisfy { $0.values.count == 10 })
    }

    @Test func markdownExporterEscapesPipesAndNewlinesAndSupportsOnlyDifferences() {
        let emptyReport = MediaSpecMatrixReport(columns: [], rows: [])
        #expect(MediaSpecMatrixExporter.markdown(emptyReport).isEmpty)

        let columns = [
            MediaSpecColumn(
                id: "1", url: URL(filePath: "/tmp/clip|A.mov"), fileName: "clip|A.mov", kind: .video, byteSize: 500),
            MediaSpecColumn(
                id: "2", url: URL(filePath: "/tmp/clipB.mov"), fileName: "clipB.mov", kind: .video, byteSize: 700),
        ]
        let rows = [
            MediaSpecRow(id: "kind", label: "Kind", values: ["Video", "Video"]),
            MediaSpecRow(id: "codec", label: "Format | Codec", values: ["HEVC | 10-bit", "H.264\n8-bit"]),
        ]
        let report = MediaSpecMatrixReport(columns: columns, rows: rows)

        let fullMarkdown = MediaSpecMatrixExporter.markdown(report)
        let lines = fullMarkdown.components(separatedBy: "\n")
        #expect(lines.count == 4)
        #expect(lines[0] == "| Spec | clip\\|A.mov | clipB.mov |")
        #expect(lines[1] == "| --- | --- | --- |")
        #expect(lines[2] == "| Kind | Video | Video |")
        #expect(lines[3] == "| Format \\| Codec | HEVC \\| 10-bit | H.264 8-bit |")

        let diffMarkdown = MediaSpecMatrixExporter.markdown(report, onlyDifferences: true)
        let diffLines = diffMarkdown.components(separatedBy: "\n")
        #expect(diffLines.count == 3)
        #expect(diffLines[2] == "| Format \\| Codec | HEVC \\| 10-bit | H.264 8-bit |")
    }

    @Test func csvExporterFollowsRFC4180ForCommasQuotesAndNewlines() {
        let emptyReport = MediaSpecMatrixReport(columns: [], rows: [])
        #expect(MediaSpecMatrixExporter.csv(emptyReport).isEmpty)

        let columns = [
            MediaSpecColumn(
                id: "1", url: URL(filePath: "/tmp/a,b.png"), fileName: "a,b.png", kind: .image, byteSize: 100),
            MediaSpecColumn(
                id: "2", url: URL(filePath: "/tmp/c\"d.pdf"), fileName: "c\"d.pdf", kind: .pdf, byteSize: 200),
        ]
        let rows = [
            MediaSpecRow(id: "kind", label: "Kind", values: ["Image", "Image"]),
            MediaSpecRow(
                id: "author",
                label: "Camera, Author",
                values: ["Shot in \"Paris\", France", "Line 1\nLine 2"]
            ),
        ]
        let report = MediaSpecMatrixReport(columns: columns, rows: rows)

        let fullCSV = MediaSpecMatrixExporter.csv(report)
        let expectedFull = [
            "Spec,\"a,b.png\",\"c\"\"d.pdf\"",
            "Kind,Image,Image",
            "\"Camera, Author\",\"Shot in \"\"Paris\"\", France\",\"Line 1\nLine 2\"",
        ].joined(separator: "\n")
        #expect(fullCSV == expectedFull)

        let diffCSV = MediaSpecMatrixExporter.csv(report, onlyDifferences: true)
        let expectedDiff = [
            "Spec,\"a,b.png\",\"c\"\"d.pdf\"",
            "\"Camera, Author\",\"Shot in \"\"Paris\"\", France\",\"Line 1\nLine 2\"",
        ].joined(separator: "\n")
        #expect(diffCSV == expectedDiff)
    }

    @Test func analyzerInspectsGeneratedPNGAndPDFFilesOffMainActor() async throws {
        let dir = try makeMatrixTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let smallPNG = dir.appending(path: "small.png")
        let largePNG = dir.appending(path: "large.png")
        let reportPDF = dir.appending(path: "brief.pdf")

        try makePNGFixture(at: smallPNG, width: 64, height: 48)
        try makePNGFixture(at: largePNG, width: 128, height: 96)
        try makePDFFixture(at: reportPDF, pageCount: 2, author: "Taylor Editor")

        let report = await MediaSpecMatrixAnalyzer.analyze(urls: [smallPNG, largePNG, reportPDF])

        #expect(report.columns.count == 3)
        #expect(report.columns.map(\.fileName) == ["small.png", "large.png", "brief.pdf"])
        #expect(report.columns.map(\.kind) == [.image, .image, .pdf])
        #expect(report.columns.allSatisfy { $0.byteSize > 0 })

        let rowByID = Dictionary(uniqueKeysWithValues: report.rows.map { ($0.id, $0) })

        let kindRow = try #require(rowByID["kind"])
        #expect(kindRow.values == ["Image", "Image", "PDF"])
        #expect(kindRow.hasDifference)

        let dimsRow = try #require(rowByID["dimensions"])
        #expect(dimsRow.values[0].hasPrefix("64 × 48"))
        #expect(dimsRow.values[1].hasPrefix("128 × 96"))
        #expect(dimsRow.values[2].contains("pt"))
        #expect(dimsRow.hasDifference)

        let formatRow = try #require(rowByID["formatCodec"])
        #expect(formatRow.values[0].contains("PNG"))
        #expect(formatRow.values[1].contains("PNG"))
        #expect(formatRow.values[2].hasPrefix("PDF"))
        #expect(formatRow.hasDifference)

        let authorRow = try #require(rowByID["cameraAuthor"])
        #expect(authorRow.values == ["—", "—", "Taylor Editor"])
        #expect(authorRow.hasDifference)

        let pagesRow = try #require(rowByID["pdfPages"])
        #expect(pagesRow.values == ["—", "—", "2"])
        #expect(pagesRow.hasDifference)

        let encryptionRow = try #require(rowByID["encryption"])
        #expect(encryptionRow.values == ["—", "—", "None"])
        #expect(encryptionRow.hasDifference)

        // Video/audio-only rows where every column is "—" are omitted cleanly.
        #expect(rowByID["frameRate"] == nil)
        #expect(rowByID["duration"] == nil)
        #expect(rowByID["bitrate"] == nil)
        #expect(report.differingRowCount >= 6)
    }

    @MainActor
    @Test func modelCapsSpecMatrixInputsAndExportsToPasteboard() async throws {
        let dir = try makeMatrixTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let pngA = dir.appending(path: "a.png")
        let pngB = dir.appending(path: "b.png")
        try makePNGFixture(at: pngA, width: 32, height: 32)
        try makePNGFixture(at: pngB, width: 64, height: 32)

        let workspace = MetadataWorkspace()
        let model = workspace.model(for: .specMatrix)
        let pasteboard = FakePasteboard()

        model.addFiles([pngA, pngB])
        await model.waitForCurrentWork()

        let report = try #require(model.specMatrixReport)
        #expect(report.columns.count == 2)
        #expect(model.remainingSpecMatrixSlots == 8)

        model.copySpecMatrix(as: .markdown, pasteboard: pasteboard)
        #expect(pasteboard.text == MediaSpecMatrixExporter.markdown(report, onlyDifferences: false))

        model.specMatrixOnlyDifferences = true
        model.copySpecMatrix(as: .csv, pasteboard: pasteboard)
        #expect(pasteboard.text == MediaSpecMatrixExporter.csv(report, onlyDifferences: true))

        model.removeFile(url: pngA)
        await model.waitForCurrentWork()
        #expect(model.inputURLs == [pngB])
        #expect(model.specMatrixReport?.columns.count == 1)

        model.clearAll()
        #expect(model.inputURLs.isEmpty)
        #expect(model.specMatrixReport == nil)

        await workspace.cancelAllAndWait()
    }
}
