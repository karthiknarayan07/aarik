import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers

@testable import PDFTool

private func makeTempDirectory() throws -> URL {
    let dir = URL.temporaryDirectory.appending(path: "pdf-workbench-\(UUID().uuidString)", directoryHint: .isDirectory)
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

        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var y: CGFloat = 250
        for line in lines {
            let attr = NSAttributedString(
                string: String(line),
                attributes: [.font: font, .foregroundColor: CGColor(red: 0, green: 0, blue: 0, alpha: 1)])
            let ctLine = CTLineCreateWithAttributedString(attr)
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: 36, y: y)
            CTLineDraw(ctLine, ctx)
            y -= 24
        }
        ctx.endPDFPage()
    }
    ctx.closePDF()
    try (data as Data).write(to: url)
}

private func makePNG(at url: URL, width: Int, height: Int) throws {
    let cs = CGColorSpaceCreateDeviceRGB()
    var pixels = [UInt8](repeating: 200, count: width * height * 4)
    let ctx = try #require(
        CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let image = try #require(ctx.makeImage())
    let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, image, nil)
    #expect(CGImageDestinationFinalize(dest))
}

@Suite struct PDFWorkbenchTests {
    @Test func watermarkPreservesPageCountAndBounds() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let input = dir.appending(path: "contract.pdf")
        let output = dir.appending(path: "contract-watermarked.pdf")
        try makeTextPDF(at: input, pageTexts: ["Page One Body", "Page Two Body"])

        try PDFProcessor.run(
            inputs: [input],
            output: output,
            operation: .watermark(PDFWatermarkOptions(text: "DRAFT COPY", opacity: 0.3, color: .red))
        )

        let saved = try #require(PDFDocument(url: output))
        #expect(saved.pageCount == 2)
        let page0Text = saved.page(at: 0)?.string ?? ""
        #expect(page0Text.contains("Page One Body"))
    }

    @Test func trueRedactionEliminatesSecretTextAndPatternsFromTextLayer() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let input = dir.appending(path: "sensitive.pdf")
        let output = dir.appending(path: "redacted.pdf")
        try makeTextPDF(
            at: input,
            pageTexts: [
                "Public Header\nProject Apollo Launch\nContact alice@secret.org or (415) 555-0199",
                "Unredacted Second Page Text",
            ]
        )

        let options = PDFRedactionOptions(
            terms: ["Apollo"],
            redactEmails: true,
            redactPhoneNumbers: true,
            caseSensitive: false,
            dpi: 120
        )
        try PDFProcessor.run(inputs: [input], output: output, operation: .redact(options))

        let redactedDoc = try #require(PDFDocument(url: output))
        #expect(redactedDoc.pageCount == 2)

        // Page 0 was flattened & redacted, so NONE of the secret strings or hidden layer exist anymore.
        let p0 = redactedDoc.page(at: 0)?.string ?? ""
        #expect(!p0.localizedCaseInsensitiveContains("Apollo"))
        #expect(!p0.localizedCaseInsensitiveContains("alice@secret.org"))
        #expect(!p0.contains("555-0199"))

        // Page 1 had no matches so it retains crisp selectable text intact.
        let p1 = redactedDoc.page(at: 1)?.string ?? ""
        #expect(p1.contains("Unredacted Second Page Text"))
    }

    @Test func splitterSupportsEveryNPagesAndCustomRanges() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let input = dir.appending(path: "five.pdf")
        try makeTextPDF(at: input, pageTexts: ["P1", "P2", "P3", "P4", "P5"])

        let everyTwoDir = dir.appending(path: "split-2", directoryHint: .isDirectory)
        let partURLs = try PDFSplitter.split(input: input, outputDirectory: everyTwoDir, mode: .everyNPages(2))
        #expect(partURLs.count == 3)
        let counts = partURLs.compactMap { PDFDocument(url: $0)?.pageCount }
        #expect(counts == [2, 2, 1])

        let customDir = dir.appending(path: "split-custom", directoryHint: .isDirectory)
        let customURLs = try PDFSplitter.split(
            input: input, outputDirectory: customDir, mode: .customRanges("1-2, 4-5"))
        #expect(customURLs.count == 2)
        #expect(PDFDocument(url: customURLs[0])?.pageCount == 2)
        #expect(PDFDocument(url: customURLs[1])?.pageCount == 2)
        #expect(PDFDocument(url: customURLs[1])?.page(at: 0)?.string?.contains("P4") == true)
    }

    @Test func imagesToPDFAndPDFToImagesRoundTripPages() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let img1 = dir.appending(path: "one.png")
        let img2 = dir.appending(path: "two.png")
        try makePNG(at: img1, width: 120, height: 80)
        try makePNG(at: img2, width: 80, height: 120)

        let builtPDF = dir.appending(path: "combined.pdf")
        try PDFImageConverter.imagesToPDF(images: [img1, img2], output: builtPDF, pageSize: .a4)

        let doc = try #require(PDFDocument(url: builtPDF))
        #expect(doc.pageCount == 2)

        let exportDir = dir.appending(path: "exported-images", directoryHint: .isDirectory)
        let exportedPNGs = try PDFImageConverter.pdfToImages(
            input: builtPDF, outputDirectory: exportDir, format: .png, dpi: 96)
        #expect(exportedPNGs.count == 2)
        for url in exportedPNGs {
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            #expect(CGImageSourceGetCount(source) == 1)
        }
    }

    @Test func pageNumbersAndBatesStampPreservePagesAndWriteLabels() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let input = dir.appending(path: "packet.pdf")
        let output = dir.appending(path: "bates.pdf")
        try makeTextPDF(at: input, pageTexts: ["First", "Second", "Third"])

        try PDFProcessor.run(
            inputs: [input],
            output: output,
            operation: .pageNumbers(
                PDFPageNumberOptions(
                    style: .bates, position: .bottomRight, startNumber: 10, batesPrefix: "EX-", batesDigits: 4)))

        let doc = try #require(PDFDocument(url: output))
        #expect(doc.pageCount == 3)
        #expect(doc.page(at: 0)?.string?.contains("EX-0010") == true)
        #expect(doc.page(at: 2)?.string?.contains("EX-0012") == true)
    }

    @Test func signerAppliesVectorAndTypedSignaturesAcrossSelectedPages() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let input = dir.appending(path: "agreement.pdf")
        let output = dir.appending(path: "signed.pdf")
        try makeTextPDF(at: input, pageTexts: ["Terms", "Signature Block"])

        let strokes = [
            [PDFNormalizedPoint(x: 0.1, y: 0.5), PDFNormalizedPoint(x: 0.9, y: 0.4)],
            [PDFNormalizedPoint(x: 0.2, y: 0.7), PDFNormalizedPoint(x: 0.8, y: 0.6)],
        ]
        try PDFProcessor.run(
            inputs: [input],
            output: output,
            operation: .sign(
                PDFSignOptions(
                    strokes: strokes,
                    stampLabel: "Approved",
                    includeDate: true,
                    dateText: "Dec 4, 2026",
                    placement: .bottomRight,
                    pageScope: .lastPage)))

        let signed = try #require(PDFDocument(url: output))
        #expect(signed.pageCount == 2)
        #expect(signed.page(at: 0)?.string?.contains("Approved") == false)
        #expect(signed.page(at: 1)?.string?.contains("Approved") == true)
        #expect(PDFStructuralSafety.unsupportedFeatures(signed).isEmpty)
    }

    @Test func flattenUnsupportedAllowsAnnotatedPDFToBeProcessedCleanly() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let input = dir.appending(path: "annotated.pdf")
        try makeTextPDF(at: input, pageTexts: ["Annotated Page"])
        let doc = try #require(PDFDocument(url: input))
        let note = PDFAnnotation(
            bounds: CGRect(x: 40, y: 40, width: 100, height: 30), forType: .text, withProperties: nil)
        note.contents = "Review note"
        doc.page(at: 0)?.addAnnotation(note)
        #expect(doc.write(to: input))

        let strictOutput = dir.appending(path: "strict.pdf")
        #expect(throws: PDFError.unsupported([.comments])) {
            try PDFProcessor.run(
                inputs: [input], output: strictOutput,
                operation: .watermark(PDFWatermarkOptions(text: "FINAL")))
        }

        let flattenedOutput = dir.appending(path: "flattened.pdf")
        try PDFProcessor.run(
            inputs: [input], output: flattenedOutput,
            operation: .watermark(PDFWatermarkOptions(text: "FINAL")),
            flattenUnsupported: true)

        let result = try #require(PDFDocument(url: flattenedOutput))
        #expect(result.pageCount == 1)
        #expect(PDFStructuralSafety.unsupportedFeatures(result).isEmpty)
    }

    @Test func documentConverterHandlesMarkdownAndHTML() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let md = dir.appending(path: "readme.md")
        try Data("# Project Notes\n\n- Item one\n- Item two\n\nParagraph text.".utf8).write(to: md)
        let mdPDF = dir.appending(path: "readme.pdf")
        try PDFDocumentConverter.convert(input: md, output: mdPDF, pageSize: .a4)
        let mdDoc = try #require(PDFDocument(url: mdPDF))
        #expect(mdDoc.pageCount >= 1)
        #expect(mdDoc.page(at: 0)?.string?.contains("Project Notes") == true)

        let html = dir.appending(path: "page.html")
        try Data("<html><body><h1>Invoice</h1><p>Total: $42.00</p><script>alert(1)</script></body></html>".utf8)
            .write(to: html)
        let htmlPDF = dir.appending(path: "page.pdf")
        try PDFDocumentConverter.convert(input: html, output: htmlPDF, pageSize: .letter)
        let htmlDoc = try #require(PDFDocument(url: htmlPDF))
        #expect(htmlDoc.pageCount >= 1)
        let text = htmlDoc.page(at: 0)?.string ?? ""
        #expect(text.contains("Invoice"))
        #expect(!text.contains("alert(1)"))
    }

    @Test func compressionReportsUnreachableWhenTargetIsImpossiblySmall() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let input = dir.appending(path: "sample.pdf")
        let output = dir.appending(path: "tiny.pdf")
        try makeTextPDF(at: input, pageTexts: ["Page one content with text"])

        #expect(throws: PDFError.targetSizeUnreachable(limitBytes: 10, actualBytes: 0)) {
            do {
                try PDFProcessor.run(
                    inputs: [input],
                    output: output,
                    operation: .compress(PDFCompressOptions(preset: .smaller, targetByteSize: 10)))
            } catch let err as PDFError {
                if case .targetSizeUnreachable(let limit, _) = err {
                    throw PDFError.targetSizeUnreachable(limitBytes: limit, actualBytes: 0)
                }
                throw err
            }
        }
    }
}
