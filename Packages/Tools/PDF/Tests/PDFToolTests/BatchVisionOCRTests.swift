import AppCore
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers
import os
@testable import PDFTool

@MainActor
private final class BatchOCRTestPasteboard: Pasteboarding {
    var text: String?
    var fileURLs: [URL] = []

    func copy(text: String) {
        self.text = text
    }

    func copy(fileURLs: [URL]) {
        self.fileURLs = fileURLs
    }
}

struct BatchVisionOCRTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(
            path: "BatchVisionOCRTests-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeTextPNG(at url: URL, lines: [String]) throws {
        let width = 1400
        let height = 700
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let bitmap = try #require(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )

        bitmap.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 56, nil)
        let black = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        var y = CGFloat(height - 130)

        for line in lines {
            let attributed = NSAttributedString(
                string: line,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): black,
                ]
            )
            bitmap.textPosition = CGPoint(x: 64, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), bitmap)
            y -= 110
        }

        let cgImage = try #require(bitmap.makeImage())
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, cgImage, nil)
        #expect(CGImageDestinationFinalize(destination))
    }

    private func makeTextPDF(at url: URL, pages: [[String]]) throws {
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 28, nil)
        let black = CGColor(red: 0, green: 0, blue: 0, alpha: 1)

        for lines in pages {
            var media = box
            let pageInfo: [CFString: Any] = [
                kCGPDFContextMediaBox: Data(bytes: &media, count: MemoryLayout<CGRect>.size)
            ]
            context.beginPDFPage(pageInfo as CFDictionary)
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            context.fill(box)

            var y: CGFloat = 680
            for line in lines {
                let attributed = NSAttributedString(
                    string: line,
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): font,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): black,
                    ]
                )
                context.textPosition = CGPoint(x: 48, y: y)
                CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
                y -= 52
            }
            context.endPDFPage()
        }
        context.closePDF()
    }

    // MARK: Entity Extraction

    @Test func extractEntitiesDetectsEmailsURLsDatesAmountsAndDeduplicatesInOrder() {
        let sample = """
            Invoice dated 2026-05-15 (repeat 2026-05-15) due May 20, 2026.
            Contact billing@example.com or support@acme.org; CC billing@example.com.
            Pay online at https://acme.org/pay or https://docs.example.com/help (mirror: https://acme.org/pay).
            Subtotal $1,250.00, EU fee €45.50, UK £99, India ₹ 12,500.75. Repeat total: $1,250.00.
            """

        let entities = BatchOCREntities.extract(from: sample)

        #expect(entities.emails == ["billing@example.com", "support@acme.org"])
        #expect(entities.urls == ["https://acme.org/pay", "https://docs.example.com/help"])
        #expect(entities.amounts == ["$1,250.00", "€45.50", "£99", "₹ 12,500.75"])
        #expect(!entities.dates.isEmpty)
        #expect(Set(entities.dates).count == entities.dates.count)
        #expect(!entities.urls.contains { $0.contains("@") })
        #expect(
            entities.totalCount
                == entities.emails.count + entities.urls.count + entities.dates.count + entities.amounts.count
        )

        let empty = BatchOCREntities.extract(from: "   \n\t  ")
        #expect(empty == .empty)
        #expect(empty.totalCount == 0)
        #expect(empty.isEmpty)
    }

    // MARK: Multi-Format Export Rendering

    @Test func renderExportFormatsMarkdownPlainTextJSONAndRFC4180CSV() throws {
        let doc1 = BatchOCRDocumentResult(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111111") ?? UUID(),
            sourceURL: URL(filePath: "/tmp/Invoice, Q1.pdf"),
            fileName: "Invoice, Q1.pdf",
            pageCount: 2,
            extractedText: "Quoted \"VIP\" item, total $42.50\nSecond line for billing@example.com",
            wordCount: 10,
            entities: BatchOCREntities(
                emails: ["billing@example.com"],
                urls: ["https://example.com/pay"],
                dates: ["2026-05-15"],
                amounts: ["$42.50"]
            ),
            errorMessage: nil
        )
        let doc2 = BatchOCRDocumentResult(
            id: UUID(uuidString: "22222222-2222-2222-2222-222222222222") ?? UUID(),
            sourceURL: URL(filePath: "/tmp/Corrupt.png"),
            fileName: "Corrupt.png",
            pageCount: 0,
            extractedText: "",
            wordCount: 0,
            entities: .empty,
            errorMessage: "Unreadable image"
        )
        let results = [doc1, doc2]

        // Markdown
        let markdown = BatchVisionOCRService.renderExport(results, format: .markdown)
        #expect(markdown.contains("## Invoice, Q1.pdf"))
        #expect(markdown.contains("## Corrupt.png"))
        #expect(markdown.contains("- **Emails:** billing@example.com"))
        #expect(markdown.contains("- **URLs:** https://example.com/pay"))
        #expect(markdown.contains("- **Dates:** 2026-05-15"))
        #expect(markdown.contains("- **Amounts:** $42.50"))
        #expect(markdown.contains("- **Error:** Unreadable image"))
        #expect(markdown.contains("Quoted \"VIP\" item"))

        // Plain Text
        let plain = BatchVisionOCRService.renderExport(results, format: .plainText)
        #expect(plain.contains("=== Invoice, Q1.pdf ==="))
        #expect(plain.contains("=== Corrupt.png ==="))
        #expect(plain.contains("Error: Unreadable image"))
        #expect(plain.contains("Second line for billing@example.com"))

        // JSON round-trip + sorted pretty output
        let json = BatchVisionOCRService.renderExport(results, format: .json)
        #expect(json.contains("\n"))
        let decoded = try JSONDecoder().decode([BatchOCRDocumentResult].self, from: Data(json.utf8))
        #expect(decoded == results)

        // RFC-4180 CSV quoting for commas, double quotes, and newlines
        let csv = BatchVisionOCRService.renderExport(results, format: .csv)
        #expect(
            csv.hasPrefix(
                "file_name,source_path,page_count,word_count,emails,urls,dates,amounts,extracted_text,error_message\n"
            )
        )
        #expect(csv.contains("\"Invoice, Q1.pdf\""))
        #expect(csv.contains("\"Quoted \"\"VIP\"\" item, total $42.50\nSecond line for billing@example.com\""))
        #expect(csv.contains("Corrupt.png,/tmp/Corrupt.png,0,0,,,,,,Unreadable image"))
    }

    // MARK: Atomic Collision-Free Per-File Export

    @Test func writePerFileTextExportsNeverOverwritesExistingFilesAndAvoidsCollisions() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let existingURL = dir.appending(path: "invoice.txt")
        try Data("ORIGINAL UNTOUCHED CONTENT".utf8).write(to: existingURL)

        let results = [
            BatchOCRDocumentResult(
                sourceURL: dir.appending(path: "invoice.pdf"),
                fileName: "invoice.pdf",
                pageCount: 1,
                extractedText: "First invoice OCR text",
                wordCount: 4,
                entities: .empty
            ),
            BatchOCRDocumentResult(
                sourceURL: dir.appending(path: "invoice.png"),
                fileName: "invoice.png",
                pageCount: 1,
                extractedText: "Second invoice OCR text",
                wordCount: 4,
                entities: .empty
            ),
            BatchOCRDocumentResult(
                sourceURL: dir.appending(path: "receipt.jpg"),
                fileName: "receipt.jpg",
                pageCount: 1,
                extractedText: "Receipt OCR text",
                wordCount: 3,
                entities: .empty
            ),
        ]

        let written = try BatchVisionOCRService.writePerFileTextExports(results, into: dir)

        #expect(written.count == 3)
        #expect(written.map(\.lastPathComponent) == ["invoice-2.txt", "invoice-3.txt", "receipt.txt"])

        // Existing file is completely untouched
        let untouched = try String(contentsOf: existingURL, encoding: .utf8)
        #expect(untouched == "ORIGINAL UNTOUCHED CONTENT")

        // Each exported file has exact recognized content
        #expect(try String(contentsOf: written[0], encoding: .utf8) == "First invoice OCR text")
        #expect(try String(contentsOf: written[1], encoding: .utf8) == "Second invoice OCR text")
        #expect(try String(contentsOf: written[2], encoding: .utf8) == "Receipt OCR text")

        // No leftover partial files
        let directoryItems = try FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: []
        )
        #expect(!directoryItems.contains { $0.lastPathComponent.contains(".partial-") })
    }

    // MARK: Real Off-Main Vision OCR

    @Test func processRunsOffMainActorOnRenderedTextPNGAndPDF() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let pngURL = dir.appending(path: "Receipt-01.png")
        try makeTextPNG(
            at: pngURL,
            lines: [
                "INVOICE 4092",
                "TOTAL $1,250.00",
                "billing@example.com",
            ]
        )

        let pdfURL = dir.appending(path: "Statement-02.pdf")
        try makeTextPDF(
            at: pdfURL,
            pages: [
                [
                    "STATEMENT 8841",
                    "AMOUNT $320.50",
                ]
            ]
        )

        let recordedProgress = OSAllocatedUnfairLock<[BatchOCRProgress]>(initialState: [])
        let results = try await BatchVisionOCRService.process(
            urls: [pngURL, pdfURL],
            accuracy: .accurate,
            usesLanguageCorrection: true
        ) { progress in
            recordedProgress.withLock { $0.append(progress) }
        }

        #expect(results.count == 2)

        let pngResult = results[0]
        #expect(pngResult.fileName == "Receipt-01.png")
        #expect(pngResult.pageCount == 1)
        #expect(pngResult.errorMessage == nil)
        #expect(pngResult.wordCount > 0)
        #expect(pngResult.extractedText.localizedCaseInsensitiveContains("INVOICE"))
        #expect(pngResult.extractedText.contains("4092"))

        let pdfResult = results[1]
        #expect(pdfResult.fileName == "Statement-02.pdf")
        #expect(pdfResult.pageCount == 1)
        #expect(pdfResult.errorMessage == nil)
        #expect(pdfResult.wordCount > 0)
        #expect(pdfResult.extractedText.localizedCaseInsensitiveContains("STATEMENT"))
        #expect(pdfResult.extractedText.contains("8841"))

        let updates = recordedProgress.withLock { $0 }
        #expect(!updates.isEmpty)
        #expect(updates.last?.completedCount == 2)
        #expect(updates.last?.totalCount == 2)
        #expect(updates.last?.fraction == 1.0)
    }

    @Test func processHandlesBlankPDFAndUnreadableFileGracefully() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let blankPDF = dir.appending(path: "Blank.pdf")
        try makeTextPDF(at: blankPDF, pages: [[]])

        let corruptPNG = dir.appending(path: "Corrupt.png")
        try Data("not a valid png".utf8).write(to: corruptPNG)

        let results = try await BatchVisionOCRService.process(urls: [blankPDF, corruptPNG], accuracy: .fast)

        #expect(results.count == 2)
        #expect(results[0].pageCount == 1)
        #expect(results[0].errorMessage == nil)
        #expect(results[0].extractedText.isEmpty)
        #expect(results[0].wordCount == 0)

        #expect(results[1].fileName == "Corrupt.png")
        #expect(results[1].errorMessage != nil)
        #expect(results[1].extractedText.isEmpty)
    }

    // MARK: ViewModel, RelaunchGate, and RecentOutputs Integration

    @MainActor
    @Test func viewModelEnforcesBatchCapFiltersResultsAndRecordsRecentOutputs() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let gate = RelaunchGate()
        let coordinator = PDFWorkCoordinator(relaunchGate: gate)
        let suite = "BatchVisionOCRTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let recent = RecentOutputsStore(defaults: defaults)

        let model = BatchVisionOCRViewModel(coordinator: coordinator, recentOutputs: recent)

        // Unsupported file is rejected
        let unsupported = dir.appending(path: "notes.txt")
        #expect(!model.addInputs([unsupported]))
        #expect(model.inputURLs.isEmpty)

        // Cap at maxBatchFiles (50)
        let oversizedBatch = (1...55).map { dir.appending(path: "scan-\($0).png") }
        #expect(model.addInputs(oversizedBatch))
        #expect(model.inputURLs.count == BatchVisionOCRService.maxBatchFiles)
        #expect(model.notice?.kind == .warning)

        model.clearAll()
        #expect(model.inputURLs.isEmpty)

        // Run real OCR through coordinator + verify search, pasteboard copy, and recentOutputs export
        let pngURL = dir.appending(path: "VendorReceipt.png")
        try makeTextPNG(
            at: pngURL,
            lines: [
                "VENDOR RECEIPT 7712",
                "TOTAL $89.00",
            ]
        )

        #expect(model.addInputs([pngURL]))
        model.runBatchOCR()

        for _ in 0..<200 where model.isRunning {
            try await Task.sleep(for: .milliseconds(25))
        }

        #expect(!model.isRunning)
        #expect(!gate.isBusy)
        #expect(model.results.count == 1)
        #expect(model.results[0].extractedText.localizedCaseInsensitiveContains("VENDOR"))

        // Live search filtering
        model.searchQuery = "7712"
        #expect(model.filteredResults.count == 1)
        model.searchQuery = "NONEXISTENT_QUERY_XYZ"
        #expect(model.filteredResults.isEmpty)
        model.searchQuery = ""

        // Copy all Markdown & Plain
        let pasteboard = BatchOCRTestPasteboard()
        model.copyAll(format: .markdown, pasteboard: pasteboard)
        #expect(pasteboard.text?.contains("## VendorReceipt.png") == true)
        #expect(model.copyFeedback == .allMarkdown)

        model.copyAll(format: .plainText, pasteboard: pasteboard)
        #expect(pasteboard.text?.contains("=== VendorReceipt.png ===") == true)
        #expect(model.copyFeedback == .allPlain)

        // Per-file folder export records into RecentOutputsStore
        let exportDir = dir.appending(path: "Exports", directoryHint: .isDirectory)
        model.exportPerFileText(to: exportDir)
        for _ in 0..<200 where model.isExportingFolder {
            try await Task.sleep(for: .milliseconds(25))
        }

        #expect(!model.isExportingFolder)
        #expect(!gate.isBusy)
        #expect(model.lastExportSummary?.urls.count == 1)
        #expect(recent.entries.count == 1)
        #expect(recent.entries.first?.toolID == DocumentTool().id)
        #expect(recent.entries.first?.actionTitle == BatchVisionOCRViewModel.actionTitle)

        model.cancelAndCleanUp()
        await coordinator.cancelAllAndWait()
    }

    // MARK: Parallel Execution & Cancellation

    @Test(.timeLimit(.minutes(1)))
    func processParallelPreservesOrderIsolatesErrorsAndHandlesDuplicateBasenames() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let folderA = dir.appending(path: "batch-a", directoryHint: .isDirectory)
        let folderB = dir.appending(path: "batch-b", directoryHint: .isDirectory)
        let exportDir = dir.appending(path: "exports", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderB, withIntermediateDirectories: true)

        let receiptA = folderA.appending(path: "receipt.png")
        let corrupt = folderA.appending(path: "corrupt.png")
        let receiptB = folderB.appending(path: "receipt.png")
        let statement = folderB.appending(path: "statement.pdf")

        try makeTextPNG(at: receiptA, lines: ["ALPHA RECEIPT 1001"])
        try Data("not-a-png".utf8).write(to: corrupt)
        try makeTextPNG(at: receiptB, lines: ["GAMMA RECEIPT 3003"])
        try makeTextPDF(at: statement, pages: [["DELTA STATEMENT 4004"]])

        let inputs = [receiptA, corrupt, receiptB, statement]
        let recordedProgress = OSAllocatedUnfairLock<[BatchOCRProgress]>(initialState: [])

        let results = try await BatchVisionOCRService.process(
            urls: inputs,
            accuracy: .fast,
            usesLanguageCorrection: false,
            policy: StudioBatchPolicy(maxConcurrency: 3)
        ) { progress in
            recordedProgress.withLock { $0.append(progress) }
        }

        #expect(results.count == 4)
        #expect(results.map(\.sourceURL) == inputs)
        #expect(results[0].errorMessage == nil)
        #expect(results[0].extractedText.contains("1001"))
        #expect(results[1].errorMessage != nil)
        #expect(results[2].errorMessage == nil)
        #expect(results[2].extractedText.contains("3003"))
        #expect(results[3].errorMessage == nil)
        #expect(results[3].extractedText.contains("4004"))

        let updates = recordedProgress.withLock { $0 }
        #expect(updates.map(\.completedCount) == [0, 1, 2, 3, 4])
        #expect(updates.allSatisfy { $0.totalCount == 4 })
        #expect(updates.last?.fraction == 1.0)

        let exported = try BatchVisionOCRService.writePerFileTextExports(results, into: exportDir)
        #expect(
            exported.map(\.lastPathComponent)
                == ["receipt.txt", "corrupt.txt", "receipt-2.txt", "statement.txt"]
        )
        #expect(Set(exported).count == 4)
    }

    @Test(.timeLimit(.minutes(1)))
    func processParallelRespectsCancellation() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let png1 = dir.appending(path: "doc-1.png")
        let png2 = dir.appending(path: "doc-2.png")
        try makeTextPNG(at: png1, lines: ["CANCEL TEST 1"])
        try makeTextPNG(at: png2, lines: ["CANCEL TEST 2"])

        let batchTask = Task {
            while !Task.isCancelled {
                await Task.yield()
            }
            return try await BatchVisionOCRService.process(
                urls: [png1, png2],
                accuracy: .fast,
                policy: StudioBatchPolicy(maxConcurrency: 3)
            )
        }
        batchTask.cancel()

        await #expect(throws: CancellationError.self) {
            _ = try await batchTask.value
        }
    }
}
