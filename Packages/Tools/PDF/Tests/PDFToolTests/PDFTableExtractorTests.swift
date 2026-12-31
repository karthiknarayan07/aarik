import AppCore
import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import PDFTool

@MainActor
private final class TableExtractorTestPasteboard: Pasteboarding {
    var text: String?
    var fileURLs: [URL] = []

    func copy(text: String) {
        self.text = text
    }

    func copy(fileURLs: [URL]) {
        self.fileURLs = fileURLs
    }
}

struct PDFTableExtractorTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(
            path: "PDFTableExtractorTests-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeInvoicePDF(at url: URL, rows: [[(String, CGFloat)]]) throws {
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
                context.textPosition = CGPoint(x: x, y: y)
                CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
            }
            y -= 36
        }

        context.endPDFPage()
        context.closePDF()
    }

    // MARK: Spatial Clustering & Options

    @Test func clusterFragmentsIntoRowsHandlesInvoiceTableWithVerticalJitter() {
        let fragments: [PDFTextFragment] = [
            // Row 0 (header) with ±2 pt jitter
            PDFTextFragment(text: "Item", minX: 48, maxX: 84, midY: 701, height: 14),
            PDFTextFragment(text: "Qty", minX: 296, maxX: 322, midY: 699, height: 14),
            PDFTextFragment(text: "Amount", minX: 440, maxX: 492, midY: 702, height: 14),
            // Row 1 with multi-word cell split into 2 nearby fragments
            PDFTextFragment(text: "Design", minX: 48, maxX: 94, midY: 665, height: 14),
            PDFTextFragment(text: "Audit", minX: 98, maxX: 134, midY: 667, height: 14),
            PDFTextFragment(text: "2", minX: 304, maxX: 314, midY: 663, height: 14),
            PDFTextFragment(text: "$400.00", minX: 442, maxX: 496, midY: 666, height: 14),
            // Row 2
            PDFTextFragment(text: "Hosting", minX: 48, maxX: 102, midY: 629, height: 14),
            PDFTextFragment(text: "1", minX: 304, maxX: 314, midY: 631, height: 14),
            PDFTextFragment(text: "$50.00", minX: 448, maxX: 496, midY: 628, height: 14),
            // Row 3 (Total row with empty Qty column)
            PDFTextFragment(text: "Total", minX: 48, maxX: 84, midY: 593, height: 14),
            PDFTextFragment(text: "$450.00", minX: 442, maxX: 496, midY: 595, height: 14),
        ]

        let rows = PDFTableExtractor.clusterFragmentsIntoRows(
            fragments,
            options: PDFTableExtractionOptions()
        )

        #expect(rows.count == 4)
        #expect(
            rows == [
                ["Item", "Qty", "Amount"],
                ["Design Audit", "2", "$400.00"],
                ["Hosting", "1", "$50.00"],
                ["Total", "", "$450.00"],
            ]
        )
    }

    @Test func optionsClampRowToleranceAndColumnGap() {
        var options = PDFTableExtractionOptions(rowTolerancePoints: 0.5, columnGapPoints: 200.0)
        #expect(options.rowTolerancePoints == 2.0)
        #expect(options.columnGapPoints == 80.0)

        options.rowTolerancePoints = 99.0
        options.columnGapPoints = 1.0
        #expect(options.rowTolerancePoints == 24.0)
        #expect(options.columnGapPoints == 4.0)
    }

    // MARK: Export Rendering

    @Test func renderFormatsRFC4180CSVTSVJSONHeaderOnAndOffAndMarkdown() throws {
        let table = ExtractedPDFTable(
            pageIndex: 0,
            title: "Page 1",
            rows: [
                ["Item", "Notes", "Amount"],
                ["Plan, \"Pro\"", "Line 1\nLine 2 | VIP", "$1,250.00"],
                ["Support\tTier", "Standard", "$99.00"],
            ],
            firstRowIsHeader: true,
            usedOCR: false
        )

        // RFC-4180 CSV escaping for commas, quotes, and newlines
        let csv = PDFTableExtractor.render(table, format: .csv)
        let expectedCSV = [
            "Item,Notes,Amount",
            "\"Plan, \"\"Pro\"\"\",\"Line 1\nLine 2 | VIP\",\"$1,250.00\"",
            "Support\tTier,Standard,$99.00",
        ].joined(separator: "\n")
        #expect(csv == expectedCSV)

        // TSV sanitizes embedded tabs and newlines for clean Excel / Numbers paste
        let tsv = PDFTableExtractor.render(table, format: .tsv)
        let tsvLines = tsv.split(separator: "\n", omittingEmptySubsequences: false)
        #expect(tsvLines.count == 3)
        #expect(tsvLines[0] == "Item\tNotes\tAmount")
        #expect(tsvLines[1] == "Plan, \"Pro\"\tLine 1 Line 2 | VIP\t$1,250.00")
        #expect(tsvLines[2] == "Support Tier\tStandard\t$99.00")

        // JSON with firstRowIsHeader == true encodes pretty sorted objects
        let jsonObjects = PDFTableExtractor.render(table, format: .json)
        #expect(jsonObjects.contains("\n"))
        let decodedObjects = try JSONDecoder().decode([[String: String]].self, from: Data(jsonObjects.utf8))
        #expect(decodedObjects.count == 2)
        #expect(decodedObjects[0]["Item"] == "Plan, \"Pro\"")
        #expect(decodedObjects[0]["Amount"] == "$1,250.00")
        #expect(decodedObjects[1]["Notes"] == "Standard")

        // JSON with firstRowIsHeader == false encodes array of arrays
        var headerless = table
        headerless.firstRowIsHeader = false
        let jsonArrays = PDFTableExtractor.render(headerless, format: .json)
        let decodedArrays = try JSONDecoder().decode([[String]].self, from: Data(jsonArrays.utf8))
        #expect(decodedArrays.count == 3)
        #expect(decodedArrays[0] == ["Item", "Notes", "Amount"])
        #expect(decodedArrays[2] == ["Support\tTier", "Standard", "$99.00"])

        // GFM Markdown escapes pipes and newlines
        let markdown = PDFTableExtractor.render(table, format: .markdown)
        #expect(
            markdown == """
                | Item | Notes | Amount |
                | --- | --- | --- |
                | Plan, "Pro" | Line 1 Line 2 \\| VIP | $1,250.00 |
                | Support\tTier | Standard | $99.00 |
                """
        )

        // Headerless Markdown synthesizes Column 1..N headers
        let headerlessMarkdown = PDFTableExtractor.render(headerless, format: .markdown)
        #expect(headerlessMarkdown.hasPrefix("| Column 1 | Column 2 | Column 3 |\n| --- | --- | --- |\n| Item |"))

        // Multi-table renderAll
        let secondTable = ExtractedPDFTable(
            pageIndex: 1,
            title: "Page 2",
            rows: [["Code", "Total"], ["INV-2", "$10.00"]],
            firstRowIsHeader: true,
            usedOCR: true
        )
        let combinedMD = PDFTableExtractor.renderAll([table, secondTable], format: .markdown)
        #expect(combinedMD.contains("## Page 1"))
        #expect(combinedMD.contains("## Page 2"))
        #expect(combinedMD.contains("INV-2"))
    }

    // MARK: Inline Editing Mutations

    @Test func inlineTableMutationsUpdateCellAndDeleteRow() {
        var table = ExtractedPDFTable(
            pageIndex: 0,
            title: "Page 1",
            rows: [
                ["Item", "Qty", "Amount"],
                ["Widget", "1", "$25.00"],
                ["Shipping", "1", "$5.00"],
            ],
            firstRowIsHeader: true,
            usedOCR: false
        )

        #expect(table.rowCount == 3)
        #expect(table.columnCount == 3)
        #expect(table.headers == ["Item", "Qty", "Amount"])
        #expect(table.dataRows.count == 2)

        table.updateCell(row: 1, column: 1, value: "4")
        table.updateCell(row: 1, column: 2, value: "$100.00")
        table.updateCell(row: 99, column: 0, value: "Ignored")
        table.updateCell(row: 0, column: 99, value: "Ignored")

        #expect(table.rows[1] == ["Widget", "4", "$100.00"])

        table.deleteRow(at: 2)
        table.deleteRow(at: 99)
        #expect(table.rowCount == 2)
        #expect(table.dataRows == [["Widget", "4", "$100.00"]])
    }

    // MARK: End-to-End PDF Extraction & Collision-Free Export

    @Test func extractFromCoreGraphicsInvoicePDFAndWriteExportCollisionFree() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let pdfURL = dir.appending(path: "Sample-Invoice.pdf")
        try makeInvoicePDF(
            at: pdfURL,
            rows: [
                [("Item", 50), ("Qty", 300), ("Amount", 440)],
                [("Design Audit", 50), ("2", 300), ("$400.00", 440)],
                [("Cloud Hosting", 50), ("1", 300), ("$50.00", 440)],
                [("Total", 50), ("3", 300), ("$450.00", 440)],
            ]
        )

        let report = try await PDFTableExtractor.extract(
            from: pdfURL,
            options: PDFTableExtractionOptions(mode: .auto, firstRowIsHeader: true)
        )

        #expect(report.sourceURL == pdfURL)
        #expect(report.fileName == "Sample-Invoice.pdf")
        #expect(report.pageCount == 1)
        #expect(report.tables.count == 1)

        let table = try #require(report.tables.first)
        #expect(table.usedOCR == false)
        #expect(table.columnCount == 3)
        #expect(table.rowCount == 4)
        #expect(table.headers == ["Item", "Qty", "Amount"])
        #expect(table.dataRows[0] == ["Design Audit", "2", "$400.00"])
        #expect(table.dataRows[1] == ["Cloud Hosting", "1", "$50.00"])
        #expect(table.dataRows[2] == ["Total", "3", "$450.00"])

        // Atomic collision-free export check (-2, -3 suffixes & zero .partial- leftovers)
        let existingURL = dir.appending(path: "invoice.csv")
        try Data("ORIGINAL UNTOUCHED".utf8).write(to: existingURL)

        let csvContent = PDFTableExtractor.render(table, format: .csv)
        let firstSaved = try PDFTableExtractor.writeExport(
            csvContent,
            baseName: "invoice",
            format: .csv,
            into: dir
        )
        let secondSaved = try PDFTableExtractor.writeExport(
            csvContent,
            baseName: "invoice",
            format: .csv,
            into: dir
        )

        #expect(firstSaved.lastPathComponent == "invoice-2.csv")
        #expect(secondSaved.lastPathComponent == "invoice-3.csv")
        #expect(try String(contentsOf: existingURL, encoding: .utf8) == "ORIGINAL UNTOUCHED")
        #expect(try String(contentsOf: firstSaved, encoding: .utf8) == csvContent)
        #expect(try String(contentsOf: secondSaved, encoding: .utf8) == csvContent)

        let contents = try FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: []
        )
        #expect(!contents.contains { $0.lastPathComponent.contains(".partial-") })
    }

    @Test func extractThrowsUnreadableAndNoTablesFoundOnInvalidOrBlankPDF() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let corruptURL = dir.appending(path: "Corrupt.pdf")
        try Data("not a pdf".utf8).write(to: corruptURL)

        await #expect(throws: PDFTableExtractorError.unreadablePDF) {
            _ = try await PDFTableExtractor.extract(from: corruptURL)
        }

        let blankURL = dir.appending(path: "Blank.pdf")
        try makeInvoicePDF(at: blankURL, rows: [])

        await #expect(throws: PDFTableExtractorError.noTablesFound) {
            _ = try await PDFTableExtractor.extract(
                from: blankURL,
                options: PDFTableExtractionOptions(mode: .nativeText)
            )
        }
    }

    // MARK: ViewModel Integration

    @MainActor
    @Test func viewModelLoadsEditsCopiesAndExportsToFolder() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let pdfURL = dir.appending(path: "Vendor-Invoice.pdf")
        try makeInvoicePDF(
            at: pdfURL,
            rows: [
                [("Item", 50), ("Qty", 300), ("Amount", 440)],
                [("License", 50), ("5", 300), ("$500.00", 440)],
                [("Tax", 50), ("1", 300), ("$45.00", 440)],
            ]
        )

        let gate = RelaunchGate()
        let coordinator = PDFWorkCoordinator(relaunchGate: gate)
        let suite = "PDFTableExtractorTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let recent = RecentOutputsStore(defaults: defaults)

        let model = PDFTableExtractorViewModel(coordinator: coordinator, recentOutputs: recent)
        model.loadPDF(pdfURL)

        for _ in 0..<200 where model.isExtracting {
            try await Task.sleep(for: .milliseconds(25))
        }

        #expect(!model.isExtracting)
        #expect(model.tables.count == 1)
        #expect(model.selectedTable?.rowCount == 3)

        model.updateCell(row: 1, column: 2, value: "$550.00")
        model.deleteRow(at: 2)
        #expect(model.selectedTable?.rowCount == 2)
        #expect(model.selectedTable?.rows[1][2] == "$550.00")

        let pasteboard = TableExtractorTestPasteboard()
        #expect(model.copyTableTSV(pasteboard: pasteboard))
        #expect(pasteboard.text == "Item\tQty\tAmount\nLicense\t5\t$550.00")

        model.exportFormat = .markdown
        #expect(model.copyTableFormatted(pasteboard: pasteboard))
        #expect(pasteboard.text?.contains("| License | 5 | $550.00 |") == true)

        model.exportFormat = .csv
        let exportDir = dir.appending(path: "Exports", directoryHint: .isDirectory)
        model.exportToFolder(exportDir)

        for _ in 0..<200 where model.isExporting {
            try await Task.sleep(for: .milliseconds(25))
        }

        #expect(!model.isExporting)
        #expect(!gate.isBusy)
        let exportedURL = try #require(model.exportedURL)
        #expect(FileManager.default.fileExists(atPath: exportedURL.path(percentEncoded: false)))
        #expect(recent.entries.count == 1)

        model.clear()
        #expect(model.sourceURL == nil)
        #expect(model.tables.isEmpty)
    }
}
