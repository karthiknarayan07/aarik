import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import PDFTool

struct PDFProcessorTests {
    @Test func protectAndUnlockPreserveOriginal() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "source.pdf")
        let locked = dir.appending(path: "locked.pdf")
        let unlocked = dir.appending(path: "unlocked.pdf")
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        #expect(document.write(to: source))
        #expect(throws: (any Error).self) {
            try PDFProcessor.run(inputs: [source], output: unlocked, operation: .unlock("anything"))
        }
        try PDFProcessor.run(inputs: [source], output: locked, operation: .protect("secret"))
        let encrypted = try #require(PDFDocument(url: locked))
        #expect(encrypted.isLocked)
        #expect(!encrypted.unlock(withPassword: "wrong"))
        #expect(throws: (any Error).self) {
            try PDFProcessor.run(inputs: [locked], output: unlocked, operation: .unlock("wrong"))
        }
        try PDFProcessor.run(inputs: [locked], output: unlocked, operation: .unlock("secret"))
        #expect(PDFDocument(url: unlocked)?.isEncrypted == false)
        #expect(PDFDocument(url: source)?.pageCount == 1)
    }

    @Test func doesNotOverwriteDestination() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "source.pdf")
        let output = dir.appending(path: "existing.pdf")
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        #expect(document.write(to: source))
        let original = Data("existing".utf8)
        try original.write(to: output)
        #expect(throws: (any Error).self) {
            try PDFProcessor.run(inputs: [source], output: output, operation: .protect("secret"))
        }
        #expect(try Data(contentsOf: output) == original)
    }
    @Test func extractAndRotatePages() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "source.pdf")
        let extracted = dir.appending(path: "extracted.pdf")
        let rotated = dir.appending(path: "rotated.pdf")
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        document.insert(PDFPage(), at: 1)
        #expect(document.write(to: source))
        try PDFProcessor.run(inputs: [source], output: extracted, operation: .extract(pages: [1]))
        #expect(PDFDocument(url: extracted)?.pageCount == 1)
        try PDFProcessor.run(inputs: [source], output: rotated, operation: .rotate([0: 90]))
        #expect(PDFDocument(url: rotated)?.page(at: 0)?.rotation == 90)
        #expect(PDFDocument(url: source)?.page(at: 0)?.rotation == 0)
    }

    @Test func mergePreservesOrderAndRejectsInvalidRanges() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = dir.appending(path: "first.pdf")
        let second = dir.appending(path: "second.pdf")
        let merged = dir.appending(path: "merged.pdf")
        let invalid = dir.appending(path: "invalid.pdf")
        let one = PDFDocument()
        let page = PDFPage()
        page.rotation = 90
        one.insert(page, at: 0)
        #expect(one.write(to: first))
        let two = PDFDocument()
        two.insert(PDFPage(), at: 0)
        #expect(two.write(to: second))
        #expect(throws: PDFError.invalidInput) {
            try PDFProcessor.run(inputs: [first], output: invalid, operation: .merge)
        }
        try PDFProcessor.run(inputs: [first, second], output: merged, operation: .merge)
        let result = try #require(PDFDocument(url: merged))
        #expect(result.pageCount == 2)
        #expect(result.page(at: 0)?.rotation == 90)
        #expect(result.page(at: 1)?.rotation == 0)
        #expect(throws: (any Error).self) {
            try PDFProcessor.run(inputs: [first], output: invalid, operation: .extract(pages: [0, 1]))
        }
        #expect(!FileManager.default.fileExists(atPath: invalid.path))
    }

    @Test func refusesDocumentsWithAnnotations() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "source.pdf")
        let output = dir.appending(path: "output.pdf")
        let document = PDFDocument()
        let page = PDFPage()
        page.addAnnotation(
            PDFAnnotation(bounds: CGRect(x: 0, y: 0, width: 50, height: 50), forType: .text, withProperties: nil))
        document.insert(page, at: 0)
        #expect(document.write(to: source))
        #expect(throws: PDFError.unsupported([.comments])) {
            try PDFProcessor.run(inputs: [source], output: output, operation: .protect("secret"))
        }
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    @Test func verificationRejectsWrongPageRotationAndBounds() throws {
        let expected = PDFDocument()
        let source = PDFPage()
        source.setBounds(CGRect(x: 0, y: 0, width: 300, height: 400), for: .mediaBox)
        expected.insert(source, at: 0)
        let actual = PDFDocument()
        let changed = PDFPage()
        changed.setBounds(CGRect(x: 0, y: 0, width: 300, height: 400), for: .mediaBox)
        actual.insert(changed, at: 0)
        #expect(PDFVerification.matches(expected, actual))
        changed.rotation = 90
        #expect(!PDFVerification.matches(expected, actual))
        changed.rotation = 0
        changed.setBounds(CGRect(x: 0, y: 0, width: 200, height: 400), for: .mediaBox)
        #expect(!PDFVerification.matches(expected, actual))
    }

    @Test func verificationRejectsChangedDocumentMetadata() {
        let expected = PDFDocument()
        expected.insert(PDFPage(), at: 0)
        expected.documentAttributes = [
            PDFDocumentAttribute.titleAttribute: "Original", PDFDocumentAttribute.authorAttribute: "Author",
        ]
        let actual = PDFDocument()
        actual.insert(PDFPage(), at: 0)
        actual.documentAttributes = [
            PDFDocumentAttribute.titleAttribute: "Changed", PDFDocumentAttribute.authorAttribute: "Author",
        ]
        #expect(!PDFVerification.matches(expected, actual))
    }

    @Test func ownerPasswordUnlocksAnAlreadyReadableRestrictedPDF() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "restricted.pdf")
        let output = dir.appending(path: "unlocked.pdf")
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        #expect(
            document.write(
                to: source,
                withOptions: [
                    .ownerPasswordOption: "owner-secret", .userPasswordOption: "", .accessPermissionsOption: 0,
                ]))
        let protected = try #require(PDFDocument(url: source))
        #expect(protected.isEncrypted)
        #expect(!protected.isLocked)
        #expect(protected.permissionsStatus != .owner)
        #expect(throws: PDFError.permission) {
            try PDFProcessor.run(inputs: [source], output: output, operation: .unlock("wrong"))
        }
        try PDFProcessor.run(inputs: [source], output: output, operation: .unlock("owner-secret"))
        #expect(PDFDocument(url: output)?.isEncrypted == false)
    }

    @Test func realPageTextSurvivesLockAndUnlock() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "text.pdf")
        let locked = dir.appending(path: "locked.pdf")
        let unlocked = dir.appending(path: "unlocked.pdf")
        var box = CGRect(x: 0, y: 0, width: 300, height: 300)
        let context = try #require(CGContext(source as CFURL, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        let font = CTFontCreateWithName("Helvetica" as CFString, 16, nil)
        let text = NSAttributedString(
            string: "A page with real text",
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font
            ])
        context.textPosition = CGPoint(x: 30, y: 150)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        context.endPDFPage()
        context.closePDF()
        let original = try #require(PDFDocument(url: source)?.page(at: 0)?.string)
        #expect(original.contains("A page with real text"))
        try PDFProcessor.run(inputs: [source], output: locked, operation: .protect("secret"))
        try PDFProcessor.run(inputs: [locked], output: unlocked, operation: .unlock("secret"))
        #expect(PDFDocument(url: unlocked)?.page(at: 0)?.string == original)
    }

    @Test func cancellationAfterWritingRemovesThePartial() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "source.pdf")
        let output = dir.appending(path: "output.pdf")
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        #expect(document.write(to: source))
        let original = try Data(contentsOf: source)
        var checks = 0
        #expect(throws: CancellationError.self) {
            try PDFProcessor.run(inputs: [source], output: output, operation: .protect("secret"), progress: { _ in }) {
                checks += 1
                if checks == 4 { throw CancellationError() }
            }
        }
        #expect(checks == 4)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["source.pdf"])
        #expect(try Data(contentsOf: source) == original)
    }

    @Test func refusesFormCatalogEvenWithoutVisibleAnnotations() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "form.pdf")
        let output = dir.appending(path: "output.pdf")
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R /AcroForm 4 0 R >>",
            "<< /Type /Pages /Count 1 /Kids [3 0 R] >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] >>",
            "<< /Fields [] >>",
        ]
        var content = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(content.utf8.count)
            content += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let crossReference = content.utf8.count
        content += "xref\n0 5\n0000000000 65535 f \n"
        for offset in offsets { content += String(format: "%010d 00000 n \n", offset) }
        content += "trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n\(crossReference)\n%%EOF\n"
        try Data(content.utf8).write(to: source)
        let document = try #require(PDFDocument(url: source))
        #expect(document.pageCount == 1)
        #expect(document.page(at: 0)?.annotations.isEmpty == true)
        #expect(throws: PDFError.unsupported([.forms])) {
            try PDFProcessor.run(inputs: [source], output: output, operation: .protect("secret"))
        }
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    @Test func verificationAcceptsTheDisclosedCreationDateReset() {
        let expected = PDFDocument()
        expected.insert(PDFPage(), at: 0)
        expected.documentAttributes = [
            PDFDocumentAttribute.creationDateAttribute: Date(timeIntervalSince1970: 946_684_800),
            PDFDocumentAttribute.titleAttribute: "Original",
        ]
        let actual = PDFDocument()
        actual.insert(PDFPage(), at: 0)
        actual.documentAttributes = [
            PDFDocumentAttribute.creationDateAttribute: Date(timeIntervalSince1970: 1_700_000_000),
            PDFDocumentAttribute.titleAttribute: "Original",
        ]
        #expect(PDFVerification.matches(expected, actual))
    }

    @Test func titleAndAuthorSurviveLockUnlockAndExtraction() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "source.pdf")
        let locked = dir.appending(path: "locked.pdf")
        let unlocked = dir.appending(path: "unlocked.pdf")
        let extracted = dir.appending(path: "extracted.pdf")
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        document.documentAttributes = [
            PDFDocumentAttribute.titleAttribute: "Example", PDFDocumentAttribute.authorAttribute: "Author",
        ]
        #expect(document.write(to: source))
        try PDFProcessor.run(inputs: [source], output: locked, operation: .protect("secret"))
        try PDFProcessor.run(inputs: [locked], output: unlocked, operation: .unlock("secret"))
        try PDFProcessor.run(inputs: [unlocked], output: extracted, operation: .extract(pages: [0]))
        let result = try #require(PDFDocument(url: extracted))
        #expect(result.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == "Example")
        #expect(result.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String == "Author")
    }

    @Test func rejectsPasswordsThatThePDFWriterWouldTruncateOrChange() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "source.pdf")
        let output = dir.appending(path: "output.pdf")
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        #expect(document.write(to: source))
        for password in [String(repeating: "a", count: 33), "café", "hello\0world"] {
            #expect(throws: PDFError.passwordRequirements) {
                try PDFProcessor.run(inputs: [source], output: output, operation: .protect(password))
            }
            #expect(!FileManager.default.fileExists(atPath: output.path))
        }
        try PDFProcessor.run(inputs: [source], output: output, operation: .protect(String(repeating: "a", count: 32)))
        let locked = try #require(PDFDocument(url: output))
        #expect(locked.unlock(withPassword: String(repeating: "a", count: 32)))
    }

    @Test func extractedCopyPreservesDrawnPageContent() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "source.pdf")
        let output = dir.appending(path: "output.pdf")
        var box = CGRect(x: 0, y: 0, width: 64, height: 64)
        let writer = try #require(CGContext(source as CFURL, mediaBox: &box, nil))
        writer.beginPDFPage(nil)
        writer.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        writer.fill(CGRect(x: 5, y: 6, width: 35, height: 40))
        writer.endPDFPage()
        writer.closePDF()
        try PDFProcessor.run(inputs: [source], output: output, operation: .extract(pages: [0]))
        let sourceDocument = try #require(PDFDocument(url: source))
        let outputDocument = try #require(PDFDocument(url: output))
        let first = try #require(sourceDocument.page(at: 0))
        let second = try #require(outputDocument.page(at: 0))
        func render(_ page: PDFPage) throws -> [UInt8] {
            var pixels = [UInt8](repeating: 0, count: 64 * 64 * 4)
            try pixels.withUnsafeMutableBytes { bytes in
                let context = try #require(
                    CGContext(
                        data: bytes.baseAddress, width: 64, height: 64, bitsPerComponent: 8,
                        bytesPerRow: 64 * 4, space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                page.draw(with: .mediaBox, to: context)
            }
            return pixels
        }
        let before = try render(first)
        #expect(before.contains { $0 != 0 })
        #expect(try render(second) == before)
    }

    private func makeSource(pages: Int, in dir: URL) throws -> URL {
        let source = dir.appending(path: "source.pdf")
        let document = PDFDocument()
        for index in 0..<pages { document.insert(PDFPage(), at: index) }
        #expect(document.write(to: source))
        return source
    }

    private func scratch() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func extractTakesScatteredPagesOnceEachInDocumentOrder() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = try makeSource(pages: 5, in: dir)
        // Give each page its own size so the order can be read back.
        let sized = PDFDocument(url: source)!
        for index in 0..<5 {
            sized.page(at: index)?.setBounds(CGRect(x: 0, y: 0, width: 100 + index, height: 100), for: .mediaBox)
        }
        let sizedURL = dir.appending(path: "sized.pdf")
        #expect(sized.write(to: sizedURL))
        let output = dir.appending(path: "out.pdf")
        try PDFProcessor.run(inputs: [sizedURL], output: output, operation: .extract(pages: [4, 0, 2, 2]))
        let result = try #require(PDFDocument(url: output))
        #expect(result.pageCount == 3)
        #expect((0..<3).map { Int(result.page(at: $0)?.bounds(for: .mediaBox).width ?? 0) } == [100, 102, 104])
    }

    @Test func extractRefusesEmptyOrOutOfRangeSets() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = try makeSource(pages: 3, in: dir)
        for pages in [[], [3], [-1], [0, 1, 7]] {
            let output = dir.appending(path: "\(UUID().uuidString).pdf")
            #expect(throws: PDFError.pages) {
                try PDFProcessor.run(inputs: [source], output: output, operation: .extract(pages: pages))
            }
            #expect(!FileManager.default.fileExists(atPath: output.path))
        }
    }

    @Test func rotateTurnsOnlyTheNamedPagesAndAddsToTheirCurrentTurn() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = try makeSource(pages: 4, in: dir)
        let start = PDFDocument(url: source)!
        start.page(at: 1)?.rotation = 90
        let startURL = dir.appending(path: "start.pdf")
        #expect(start.write(to: startURL))
        let output = dir.appending(path: "out.pdf")
        try PDFProcessor.run(inputs: [startURL], output: output, operation: .rotate([1: 90, 3: -90, 2: 0, 0: 360]))
        let result = try #require(PDFDocument(url: output))
        #expect((0..<4).map { result.page(at: $0)?.rotation } == [0, 180, 0, 270])
        #expect(PDFDocument(url: startURL)?.page(at: 1)?.rotation == 90)
    }

    @Test func rotateRefusesNoTurnBadAnglesAndUnknownPages() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = try makeSource(pages: 2, in: dir)
        for turns in [[:], [0: 0], [0: 45], [5: 90], [-1: 90]] as [[Int: Int]] {
            let output = dir.appending(path: "\(UUID().uuidString).pdf")
            #expect(throws: PDFError.pages) {
                try PDFProcessor.run(inputs: [source], output: output, operation: .rotate(turns))
            }
        }
    }

    @Test func progressCountsPagesUpToTheTotal() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = try makeSource(pages: 5, in: dir)
        final class Log: @unchecked Sendable {
            let lock = NSLock()
            var values: [PDFProgress] = []
            func add(_ value: PDFProgress) { lock.lock(); values.append(value); lock.unlock() }
        }
        let log = Log()
        let extracted = dir.appending(path: "extracted.pdf")
        try PDFProcessor.run(inputs: [source], output: extracted, operation: .extract(pages: [0, 2, 3])) { log.add($0) }
        #expect(log.values.first == PDFProgress(completed: 0, total: 3))
        #expect(log.values.last == PDFProgress(completed: 3, total: 3))
        #expect(log.values.map(\.completed) == [0, 1, 2, 3])
        let rotated = dir.appending(path: "rotated.pdf")
        let rotateLog = Log()
        try PDFProcessor.run(inputs: [source], output: rotated, operation: .rotate([1: 90, 4: 180])) {
            rotateLog.add($0)
        }
        #expect(rotateLog.values.map(\.total) == [2, 2, 2])
        #expect(rotateLog.values.last?.completed == 2)
        let locked = dir.appending(path: "locked.pdf")
        let lockLog = Log()
        try PDFProcessor.run(inputs: [source], output: locked, operation: .protect("secret")) { lockLog.add($0) }
        #expect(lockLog.values == [PDFProgress(completed: 0, total: 1), PDFProgress(completed: 1, total: 1)])
    }

    @Test func compressShrinksImageHeavyPDFAndPreservesMetadataAndText() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "heavy.pdf")

        // Create a large high-resolution noisy image PDF so compression achieves substantial savings.
        let imageWidth = 1800
        let imageHeight = 2400
        var pixels = [UInt8](repeating: 255, count: imageWidth * imageHeight * 4)
        for y in 0..<imageHeight {
            for x in 0..<imageWidth {
                let offset = (y * imageWidth + x) * 4
                pixels[offset] = UInt8((x * 7 + y * 13) % 256)
                pixels[offset + 1] = UInt8((x * 3 + y * 19) % 256)
                pixels[offset + 2] = UInt8((x * 11 + y * 5) % 256)
                pixels[offset + 3] = 255
            }
        }
        let image = try pixels.withUnsafeMutableBytes { bytes -> CGImage in
            let context = try #require(
                CGContext(
                    data: bytes.baseAddress, width: imageWidth, height: imageHeight, bitsPerComponent: 8,
                    bytesPerRow: imageWidth * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            return try #require(context.makeImage())
        }

        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let auxInfo: [CFString: Any] = [
            kCGPDFContextTitle: "Annual Scan",
            kCGPDFContextAuthor: "Alex",
        ]
        let writer = try #require(CGContext(source as CFURL, mediaBox: &box, auxInfo as CFDictionary))
        writer.beginPDFPage(nil)
        writer.draw(image, in: box)
        let font = CTFontCreateWithName("Helvetica" as CFString, 18, nil)
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(
                string: "Searchable Invoice Header",
                attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
        writer.textPosition = CGPoint(x: 40, y: 700)
        CTLineDraw(line, writer)
        writer.endPDFPage()
        writer.beginPDFPage(nil)
        writer.draw(image, in: box)
        writer.endPDFPage()
        writer.closePDF()

        // Rotate page 2 to verify rotation survives compression.
        let rotatedSource = dir.appending(path: "heavy-rotated.pdf")
        let loaded = try #require(PDFDocument(url: source))
        loaded.page(at: 1)?.rotation = 90
        #expect(loaded.write(to: rotatedSource))

        let sourceSize = Int64((try rotatedSource.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        let output = dir.appending(path: "compressed.pdf")
        try PDFProcessor.run(
            inputs: [rotatedSource], output: output,
            operation: .compress(PDFCompressOptions(preset: .smaller, keepSearchableText: true)))
        let outputSize = Int64((try output.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        #expect(outputSize < sourceSize)
        #expect(outputSize * 2 < sourceSize, "Expected >50% size reduction on uncompressed raster scan")

        let result = try #require(PDFDocument(url: output))
        #expect(result.pageCount == 2)
        #expect(result.page(at: 0)?.rotation == 0)
        #expect(result.page(at: 1)?.rotation == 90)
        #expect(result.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == "Annual Scan")
        #expect(result.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String == "Alex")
        let pageText = result.page(at: 0)?.string ?? ""
        #expect(pageText.contains("Searchable Invoice Header"))
    }

    @Test func compressRefusesAlreadyMinimalPDFWithoutWritingOutput() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = try makeSource(pages: 1, in: dir)
        let output = dir.appending(path: "compressed.pdf")
        #expect(throws: PDFError.alreadySmall) {
            try PDFProcessor.run(
                inputs: [source], output: output, operation: .compress(PDFCompressOptions(preset: .high)))
        }
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    @Test func ocrAddsSearchableTextLayerToBitmapOnlyPDF() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "scan.pdf")
        let output = dir.appending(path: "searchable.pdf")

        // Render high-contrast text into an off-screen CGImage so the source PDF has zero text objects.
        let width = 1200
        let height = 400
        let bitmap = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 72, nil)
        let attributed = NSAttributedString(
            string: "INVOICE 2026 TOTAL",
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(
                    red: 0, green: 0, blue: 0, alpha: 1),
            ])
        bitmap.textPosition = CGPoint(x: 60, y: 170)
        CTLineDraw(CTLineCreateWithAttributedString(attributed), bitmap)
        let cgImage = try #require(bitmap.makeImage())

        var box = CGRect(x: 0, y: 0, width: 600, height: 200)
        let writer = try #require(CGContext(source as CFURL, mediaBox: &box, nil))
        writer.beginPDFPage(nil)
        writer.draw(cgImage, in: box)
        writer.endPDFPage()
        writer.closePDF()

        let beforeText =
            PDFDocument(url: source)?.page(at: 0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        #expect(beforeText.isEmpty, "Source bitmap PDF should have no embedded text layer before OCR")

        let outcome = try PDFProcessor.runWithOutcome(inputs: [source], output: output, operation: .ocr(.accurate))
        let recognized = try #require(outcome.extractedText)
        #expect(recognized.localizedCaseInsensitiveContains("INVOICE"))
        #expect(recognized.localizedCaseInsensitiveContains("2026"))

        let resultDoc = try #require(PDFDocument(url: output))
        #expect(resultDoc.pageCount == 1)
        let embedded = resultDoc.page(at: 0)?.string ?? ""
        #expect(embedded.localizedCaseInsensitiveContains("INVOICE"))
        #expect(embedded.localizedCaseInsensitiveContains("2026"))
    }

    @Test func organizeReordersDeletesAndRotatesPages() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "three.pdf")
        var box = CGRect(x: 0, y: 0, width: 300, height: 300)
        let writer = try #require(CGContext(source as CFURL, mediaBox: &box, nil))
        let font = CTFontCreateWithName("Helvetica" as CFString, 18, nil)
        for label in ["First Page", "Second Page", "Third Page"] {
            writer.beginPDFPage(nil)
            let line = CTLineCreateWithAttributedString(
                NSAttributedString(
                    string: label, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
            writer.textPosition = CGPoint(x: 20, y: 150)
            CTLineDraw(line, writer)
            writer.endPDFPage()
        }
        writer.closePDF()

        let output = dir.appending(path: "organized.pdf")
        try PDFProcessor.run(
            inputs: [source], output: output,
            operation: .organize([
                PDFPagePlan(sourceIndex: 2, rotation: 90),
                PDFPagePlan(sourceIndex: 0, rotation: -90),
            ]))
        let result = try #require(PDFDocument(url: output))
        #expect(result.pageCount == 2)
        #expect(result.page(at: 0)?.string?.contains("Third Page") == true)
        #expect(result.page(at: 0)?.rotation == 90)
        #expect(result.page(at: 1)?.string?.contains("First Page") == true)
        #expect(result.page(at: 1)?.rotation == 270)

        for badPlan in [[], [PDFPagePlan(sourceIndex: 5)], [PDFPagePlan(sourceIndex: 0, rotation: 45)]] {
            let badOut = dir.appending(path: "\(UUID().uuidString).pdf")
            #expect(throws: PDFError.pages) {
                try PDFProcessor.run(inputs: [source], output: badOut, operation: .organize(badPlan))
            }
            #expect(!FileManager.default.fileExists(atPath: badOut.path))
        }
    }

    @Test func cancellationDuringNewOperationsCleansUpPartials() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = try makeSource(pages: 2, in: dir)
        let operations: [PDFOperation] = [
            .ocr(.fast),
            .organize([PDFPagePlan(sourceIndex: 1), PDFPagePlan(sourceIndex: 0)]),
        ]
        for op in operations {
            let output = dir.appending(path: "\(UUID().uuidString).pdf")
            #expect(throws: CancellationError.self) {
                try PDFProcessor.run(inputs: [source], output: output, operation: op, progress: { _ in }) {
                    throw CancellationError()
                }
            }
            #expect(!FileManager.default.fileExists(atPath: output.path))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["source.pdf"])
    }
}
