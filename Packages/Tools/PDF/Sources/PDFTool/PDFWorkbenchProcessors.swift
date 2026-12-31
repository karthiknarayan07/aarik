import CoreGraphics
import CoreText
import Darwin
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

// MARK: - Watermark

public enum PDFWatermarkColor: String, CaseIterable, Identifiable, Sendable {
    case gray, red, blue, black

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .gray: "Gray"
        case .red: "Red"
        case .blue: "Blue"
        case .black: "Black"
        }
    }

    var cgColor: CGColor {
        switch self {
        case .gray: CGColor(red: 0.45, green: 0.45, blue: 0.48, alpha: 1)
        case .red: CGColor(red: 0.85, green: 0.16, blue: 0.16, alpha: 1)
        case .blue: CGColor(red: 0.12, green: 0.36, blue: 0.85, alpha: 1)
        case .black: CGColor(red: 0.08, green: 0.08, blue: 0.1, alpha: 1)
        }
    }
}

public struct PDFWatermarkOptions: Sendable, Equatable {
    public var text: String
    public var opacity: Double
    public var fontSize: CGFloat
    public var angleDegrees: Double
    public var color: PDFWatermarkColor

    public init(
        text: String,
        opacity: Double = 0.28,
        fontSize: CGFloat = 48,
        angleDegrees: Double = -35,
        color: PDFWatermarkColor = .gray
    ) {
        self.text = text
        self.opacity = opacity
        self.fontSize = fontSize
        self.angleDegrees = angleDegrees
        self.color = color
    }
}

enum PDFWatermarker {
    static func apply(
        document: PDFDocument,
        output: URL,
        options: PDFWatermarkOptions,
        progress: @Sendable (PDFProgress) -> Void,
        checkpoint: () throws -> Void
    ) throws {
        let trimmed = options.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw PDFError.invalidInput }

        let partial = output.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).partial.pdf")
        defer { try? FileManager.default.removeItem(at: partial) }

        let total = document.pageCount
        progress(PDFProgress(completed: 0, total: total))

        guard let consumer = CGDataConsumer(url: partial as CFURL) else { throw PDFError.write }
        var firstMediaBox = document.page(at: 0)?.bounds(for: .mediaBox) ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let context = CGContext(consumer: consumer, mediaBox: &firstMediaBox, nil) else {
            throw PDFError.write
        }

        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, max(12, options.fontSize), nil)
        let cgColor =
            options.color.cgColor.copy(alpha: CGFloat(max(0.05, min(0.95, options.opacity))))
            ?? options.color.cgColor
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): cgColor,
        ]
        let attrString = NSAttributedString(string: trimmed, attributes: attributes)
        let line = CTLineCreateWithAttributedString(attrString)
        let textBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)

        for index in 0..<total {
            try checkpoint()
            guard let page = document.page(at: index) else { throw PDFError.invalidInput }
            var box = page.bounds(for: .mediaBox)
            let boxData = Data(bytes: &box, count: MemoryLayout<CGRect>.size) as CFData
            context.beginPDFPage([kCGPDFContextMediaBox as String: boxData] as CFDictionary)
            page.draw(with: .mediaBox, to: context)

            context.saveGState()
            context.translateBy(x: box.midX, y: box.midY)
            context.rotate(by: CGFloat(options.angleDegrees * .pi / 180.0))
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: -textBounds.width / 2.0, y: -textBounds.height / 2.0)
            CTLineDraw(line, context)
            context.restoreGState()

            context.endPDFPage()
            progress(PDFProgress(completed: index + 1, total: total))
        }
        context.closePDF()

        // Preserve original document metadata, page rotation, and display boxes before verification.
        if let rendered = PDFDocument(url: partial) {
            rendered.documentAttributes = document.documentAttributes
            for index in 0..<min(document.pageCount, rendered.pageCount) {
                guard let src = document.page(at: index), let dst = rendered.page(at: index) else { continue }
                dst.rotation = src.rotation
                for displayBox: PDFDisplayBox in [.cropBox, .bleedBox, .trimBox, .artBox] {
                    dst.setBounds(src.bounds(for: displayBox), for: displayBox)
                }
            }
            let stampedPartial = output.deletingLastPathComponent().appending(
                path: ".\(UUID().uuidString).partial2.pdf")
            defer { try? FileManager.default.removeItem(at: stampedPartial) }
            guard rendered.write(to: stampedPartial) else { throw PDFError.write }
            guard let check = PDFDocument(url: stampedPartial) else {
                throw PDFError.verification("unreadable watermarked output")
            }
            if let reason = PDFVerification.mismatchCompressed(expected: document, actual: check) {
                throw PDFError.verification(reason)
            }
            guard link(stampedPartial.path, output.path) == 0 else {
                throw errno == EEXIST ? PDFError.exists : PDFError.write
            }
            return
        }
        throw PDFError.verification("unreadable watermarked output")
    }
}

// MARK: - True Redaction

public struct PDFRedactionOptions: Sendable, Equatable {
    public var terms: [String]
    public var redactEmails: Bool
    public var redactPhoneNumbers: Bool
    public var caseSensitive: Bool
    public var dpi: CGFloat

    public init(
        terms: [String] = [],
        redactEmails: Bool = false,
        redactPhoneNumbers: Bool = false,
        caseSensitive: Bool = false,
        dpi: CGFloat = 180
    ) {
        self.terms = terms
        self.redactEmails = redactEmails
        self.redactPhoneNumbers = redactPhoneNumbers
        self.caseSensitive = caseSensitive
        self.dpi = dpi
    }

    public var hasAnyRule: Bool {
        redactEmails || redactPhoneNumbers || !cleanedTerms.isEmpty
    }

    var cleanedTerms: [String] {
        terms
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

enum PDFRedactor {
    private static let emailPattern = #"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#
    private static let phonePattern = #"(?<!\d)(?:\+?\d[\d\s().-]{6,}\d)(?!\d)"#

    static func redact(
        document: PDFDocument,
        output: URL,
        options: PDFRedactionOptions,
        progress: @Sendable (PDFProgress) -> Void,
        checkpoint: () throws -> Void
    ) throws {
        guard options.hasAnyRule else { throw PDFError.invalidInput }

        let partial = output.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).redact.partial.pdf")
        defer { try? FileManager.default.removeItem(at: partial) }

        let matchesPerPage = try collectMatches(in: document, options: options)
        let pageCount = document.pageCount
        progress(PDFProgress(completed: 0, total: pageCount))

        let outDoc = PDFDocument()
        outDoc.documentAttributes = document.documentAttributes

        for index in 0..<pageCount {
            try checkpoint()
            guard let page = document.page(at: index) else { throw PDFError.invalidInput }
            let redactionRects = matchesPerPage[index] ?? []

            if redactionRects.isEmpty {
                guard let copy = page.copy() as? PDFPage else { throw PDFError.invalidInput }
                outDoc.insert(copy, at: outDoc.pageCount)
            } else {
                // Flatten redacted pages into an opaque raster image with solid black boxes so hidden vector
                // glyphs underneath can NEVER be selected, searched, or copied.
                let flattened = try renderFlattenedRedactedPage(
                    page: page, redactionRects: redactionRects, dpi: options.dpi)
                outDoc.insert(flattened, at: outDoc.pageCount)
            }
            progress(PDFProgress(completed: index + 1, total: pageCount))
        }

        try checkpoint()
        guard outDoc.write(to: partial) else { throw PDFError.write }
        try checkpoint()

        guard let verificationDoc = PDFDocument(url: partial) else {
            throw PDFError.verification("unreadable redacted output")
        }
        guard verificationDoc.pageCount == document.pageCount else {
            throw PDFError.verification("page count")
        }

        // Strict verification: NO redacted string or regex match may appear anywhere in the saved PDF text layer.
        for pageIndex in 0..<verificationDoc.pageCount {
            let text = verificationDoc.page(at: pageIndex)?.string ?? ""
            if try containsAnyForbiddenMatch(in: text, options: options) {
                throw PDFError.verification("redacted text remained in document text layer")
            }
        }

        guard link(partial.path, output.path) == 0 else {
            throw errno == EEXIST ? PDFError.exists : PDFError.write
        }
    }

    private static func collectMatches(
        in document: PDFDocument,
        options: PDFRedactionOptions
    ) throws -> [Int: [CGRect]] {
        var rectsByPage: [Int: [CGRect]] = [:]
        let pageIndexes = Dictionary(
            uniqueKeysWithValues: (0..<document.pageCount).compactMap { idx in
                document.page(at: idx).map { (ObjectIdentifier($0), idx) }
            })

        let compareOptions: NSString.CompareOptions = options.caseSensitive ? [] : [.caseInsensitive]
        for term in options.cleanedTerms {
            for selection in document.findString(term, withOptions: compareOptions) {
                for page in selection.pages {
                    guard let pageIndex = pageIndexes[ObjectIdentifier(page)] else { continue }
                    rectsByPage[pageIndex, default: []].append(selection.bounds(for: page))
                }
            }
        }

        var patterns: [NSRegularExpression] = []
        if options.redactEmails {
            patterns.append(try NSRegularExpression(pattern: emailPattern, options: [.caseInsensitive]))
        }
        if options.redactPhoneNumbers {
            patterns.append(try NSRegularExpression(pattern: phonePattern, options: []))
        }

        if !patterns.isEmpty {
            for index in 0..<document.pageCount {
                guard let page = document.page(at: index), let text = page.string, !text.isEmpty else { continue }
                let fullRange = NSRange(location: 0, length: (text as NSString).length)
                for regex in patterns {
                    for match in regex.matches(in: text, options: [], range: fullRange) {
                        if let sel = page.selection(for: match.range) {
                            rectsByPage[index, default: []].append(sel.bounds(for: page))
                        }
                    }
                }
            }
        }
        return rectsByPage
    }

    private static func containsAnyForbiddenMatch(in text: String, options: PDFRedactionOptions) throws -> Bool {
        guard !text.isEmpty else { return false }
        let compareOptions: String.CompareOptions = options.caseSensitive ? [] : [.caseInsensitive]
        for term in options.cleanedTerms {
            if text.range(of: term, options: compareOptions) != nil {
                return true
            }
        }
        let fullRange = NSRange(location: 0, length: (text as NSString).length)
        if options.redactEmails {
            let regex = try NSRegularExpression(pattern: emailPattern, options: [.caseInsensitive])
            if regex.firstMatch(in: text, options: [], range: fullRange) != nil { return true }
        }
        if options.redactPhoneNumbers {
            let regex = try NSRegularExpression(pattern: phonePattern, options: [])
            if regex.firstMatch(in: text, options: [], range: fullRange) != nil { return true }
        }
        return false
    }

    private static func renderFlattenedRedactedPage(
        page: PDFPage, redactionRects: [CGRect], dpi: CGFloat
    ) throws -> PDFPage {
        let mediaBox = page.bounds(for: .mediaBox)
        let scale = max(1.0, dpi / 72.0)
        let width = max(1, Int((mediaBox.width * scale).rounded()))
        let height = max(1, Int((mediaBox.height * scale).rounded()))

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard
            let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            throw PDFError.write
        }

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        ctx.saveGState()
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -mediaBox.origin.x, y: -mediaBox.origin.y)
        page.draw(with: .mediaBox, to: ctx)

        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        for rect in redactionRects {
            ctx.fill(rect.insetBy(dx: -1.5, dy: -1.5))
        }
        ctx.restoreGState()

        guard let raster = ctx.makeImage() else { throw PDFError.write }
        guard let stampedPage = makePDFPage(from: raster, boxSize: mediaBox.size) else {
            throw PDFError.write
        }
        return stampedPage
    }

    static func makePDFPage(from image: CGImage, boxSize: CGSize) -> PDFPage? {
        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: boxSize)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
            let pdfCtx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
        else { return nil }
        pdfCtx.beginPDFPage(nil)
        pdfCtx.draw(image, in: mediaBox)
        pdfCtx.endPDFPage()
        pdfCtx.closePDF()
        return PDFDocument(data: data as Data)?.page(at: 0)
    }
}

// MARK: - Split PDF

public enum PDFSplitMode: Equatable, Sendable {
    case everyNPages(Int)
    case customRanges(String)
}

public enum PDFSplitter {
    /// Parses page chunk arrays (`[[Int]]` zero-based) for either equal N-page splits or comma-separated ranges
    /// such as `"1-3, 4-5, 6"`.
    public static func pageChunks(mode: PDFSplitMode, pageCount: Int) throws -> [[Int]] {
        guard pageCount > 0 else { throw PDFError.invalidInput }
        switch mode {
        case .everyNPages(let step):
            let size = max(1, step)
            var chunks: [[Int]] = []
            var start = 0
            while start < pageCount {
                let end = min(pageCount, start + size)
                chunks.append(Array(start..<end))
                start = end
            }
            return chunks

        case .customRanges(let spec):
            let trimmed = spec.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw PDFError.pages }
            let parts = trimmed.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            var chunks: [[Int]] = []
            for part in parts where !part.isEmpty {
                let pages = try parseRangeSegment(part, pageCount: pageCount)
                chunks.append(pages)
            }
            guard !chunks.isEmpty else { throw PDFError.pages }
            return chunks
        }
    }

    private static func parseRangeSegment(_ segment: String, pageCount: Int) throws -> [Int] {
        let bounds = segment.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if bounds.count == 1 {
            guard let oneBased = Int(bounds[0]), (1...pageCount).contains(oneBased) else { throw PDFError.pages }
            return [oneBased - 1]
        }
        guard bounds.count == 2,
            let startOne = Int(bounds[0]), let endOne = Int(bounds[1]),
            (1...pageCount).contains(startOne), (1...pageCount).contains(endOne),
            startOne <= endOne
        else { throw PDFError.pages }
        return Array((startOne - 1)...(endOne - 1))
    }

    /// Splits `input` into verified child PDFs inside `outputDirectory` and returns their URLs.
    public static func split(
        input: URL,
        outputDirectory: URL,
        mode: PDFSplitMode,
        flattenUnsupported: Bool = false,
        progress: @Sendable (PDFProgress) -> Void = { _ in },
        checkpoint: () throws -> Void = { try Task.checkCancellation() }
    ) throws -> [URL] {
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        guard let doc = PDFDocument(url: input) else { throw PDFError.invalidInput }
        let chunks = try pageChunks(mode: mode, pageCount: doc.pageCount)
        let stem = PDFOutputName.sanitizedStem(input.deletingPathExtension().lastPathComponent)

        progress(PDFProgress(completed: 0, total: chunks.count))
        var outputs: [URL] = []

        for (index, chunk) in chunks.enumerated() {
            try checkpoint()
            let suffix = PDFOutputName.extractSuffix(chunk)
            let chunkURL = outputDirectory.appending(path: "\(stem) (\(suffix) · Part \(index + 1)).pdf")
            try PDFProcessor.run(
                inputs: [input], output: chunkURL, operation: .extract(pages: chunk),
                flattenUnsupported: flattenUnsupported, progress: { _ in }, checkpoint: checkpoint)
            outputs.append(chunkURL)
            progress(PDFProgress(completed: index + 1, total: chunks.count))
        }
        return outputs
    }
}

// MARK: - PDF ↔ Images

public enum PDFImagePageSize: String, CaseIterable, Identifiable, Sendable {
    case fitImage, a4, letter

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .fitImage: "Fit Image"
        case .a4: "A4"
        case .letter: "US Letter"
        }
    }

    var pointSize: CGSize? {
        switch self {
        case .fitImage: nil
        case .a4: CGSize(width: 595.28, height: 841.89)
        case .letter: CGSize(width: 612, height: 792)
        }
    }
}

public enum PDFImageExportFormat: String, CaseIterable, Identifiable, Sendable {
    case png, jpeg

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .png: "PNG"
        case .jpeg: "JPEG"
        }
    }
    var fileExtension: String { rawValue }
    var utType: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        }
    }
}

public enum PDFImageConverter {
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "webp", "gif"]

    static func isSupportedImage(_ url: URL) -> Bool {
        imageExtensions.contains(url.pathExtension.lowercased())
    }

    /// Combines ordered image URLs into one verified multi-page PDF.
    public static func imagesToPDF(
        images: [URL],
        output: URL,
        pageSize: PDFImagePageSize = .fitImage,
        margins: CGFloat = 24,
        progress: @Sendable (PDFProgress) -> Void = { _ in },
        checkpoint: () throws -> Void = { try Task.checkCancellation() }
    ) throws {
        guard !images.isEmpty else { throw PDFError.invalidInput }
        let partial = output.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).images.partial.pdf")
        defer { try? FileManager.default.removeItem(at: partial) }

        guard let consumer = CGDataConsumer(url: partial as CFURL) else { throw PDFError.write }
        var defaultBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &defaultBox, nil) else {
            throw PDFError.write
        }

        progress(PDFProgress(completed: 0, total: images.count))

        for (index, url) in images.enumerated() {
            try checkpoint()
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                throw PDFError.invalidInput
            }
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let rawW = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
            let rawH = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
            let maxPixel = max(rawW, rawH)
            let cgImage: CGImage
            if maxPixel > 0,
                let oriented = CGImageSourceCreateThumbnailAtIndex(
                    source, 0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                    ] as CFDictionary)
            {
                cgImage = oriented
            } else if let fallback = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                cgImage = fallback
            } else {
                throw PDFError.invalidInput
            }

            let imgSize = CGSize(width: CGFloat(cgImage.width), height: CGFloat(cgImage.height))
            guard imgSize.width > 0, imgSize.height > 0 else { throw PDFError.invalidInput }

            let box: CGRect
            let drawRect: CGRect
            if let targetSize = pageSize.pointSize {
                // Match portrait/landscape automatically for fixed paper sizes so landscape photos fill comfortably.
                let orientedSize: CGSize =
                    imgSize.width > imgSize.height
                    ? CGSize(width: targetSize.height, height: targetSize.width)
                    : targetSize
                box = CGRect(origin: .zero, size: orientedSize)
                let avail = box.insetBy(dx: margins, dy: margins)
                let scale = min(avail.width / imgSize.width, avail.height / imgSize.height)
                let w = imgSize.width * scale
                let h = imgSize.height * scale
                drawRect = CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
            } else {
                box = CGRect(origin: .zero, size: imgSize)
                drawRect = box
            }

            var pageBox = box
            let boxData = Data(bytes: &pageBox, count: MemoryLayout<CGRect>.size) as CFData
            ctx.beginPDFPage([kCGPDFContextMediaBox as String: boxData] as CFDictionary)
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(pageBox)
            ctx.draw(cgImage, in: drawRect)
            ctx.endPDFPage()
            progress(PDFProgress(completed: index + 1, total: images.count))
        }
        ctx.closePDF()

        guard let check = PDFDocument(url: partial), check.pageCount == images.count else {
            throw PDFError.verification("image page count")
        }
        guard link(partial.path, output.path) == 0 else {
            throw errno == EEXIST ? PDFError.exists : PDFError.write
        }
    }

    /// Exports every page of `input` as PNG or JPEG images inside `outputDirectory`.
    public static func pdfToImages(
        input: URL,
        outputDirectory: URL,
        format: PDFImageExportFormat = .png,
        dpi: CGFloat = 150,
        jpegQuality: Double = 0.88,
        progress: @Sendable (PDFProgress) -> Void = { _ in },
        checkpoint: () throws -> Void = { try Task.checkCancellation() }
    ) throws -> [URL] {
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        guard let document = PDFDocument(url: input), document.pageCount > 0 else {
            throw PDFError.invalidInput
        }
        let stem = PDFOutputName.sanitizedStem(input.deletingPathExtension().lastPathComponent)
        let widthDigits = max(3, String(document.pageCount).count)
        let scale = max(1.0, dpi / 72.0)

        progress(PDFProgress(completed: 0, total: document.pageCount))
        var outputs: [URL] = []

        for index in 0..<document.pageCount {
            try checkpoint()
            guard let page = document.page(at: index) else { throw PDFError.invalidInput }
            let box = page.bounds(for: .mediaBox)
            let w = max(1, Int((box.width * scale).rounded()))
            let h = max(1, Int((box.height * scale).rounded()))
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            guard
                let ctx = CGContext(
                    data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                    space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
            else { throw PDFError.write }

            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.scaleBy(x: scale, y: scale)
            ctx.translateBy(x: -box.origin.x, y: -box.origin.y)
            page.draw(with: .mediaBox, to: ctx)

            guard let cgImage = ctx.makeImage() else { throw PDFError.write }
            let num = String(format: "%0\(widthDigits)d", index + 1)
            let dest = outputDirectory.appending(path: "\(stem)-Page-\(num).\(format.fileExtension)")
            let partial = outputDirectory.appending(path: ".\(UUID().uuidString).img.\(format.fileExtension)")
            defer { try? FileManager.default.removeItem(at: partial) }

            guard
                let destRef = CGImageDestinationCreateWithURL(
                    partial as CFURL, format.utType.identifier as CFString, 1, nil)
            else { throw PDFError.write }

            var props: [CFString: Any] = [:]
            if format == .jpeg { props[kCGImageDestinationLossyCompressionQuality] = jpegQuality }
            CGImageDestinationAddImage(destRef, cgImage, props as CFDictionary)
            guard CGImageDestinationFinalize(destRef) else { throw PDFError.write }
            guard link(partial.path, dest.path) == 0 else {
                throw errno == EEXIST ? PDFError.exists : PDFError.write
            }
            outputs.append(dest)
            progress(PDFProgress(completed: index + 1, total: document.pageCount))
        }
        return outputs
    }
}
