import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

public enum PDFCompressionPreset: String, CaseIterable, Identifiable, Sendable {
    case smaller
    case balanced
    case high

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .smaller: "Smaller"
        case .balanced: "Balanced"
        case .high: "High"
        }
    }

    public var detail: String {
        switch self {
        case .smaller: "100 DPI · Smallest for email and uploads"
        case .balanced: "150 DPI · Recommended balance of size and clarity"
        case .high: "220 DPI · Crisp for reading and printing"
        }
    }

    var dpi: CGFloat {
        switch self {
        case .smaller: 100
        case .balanced: 150
        case .high: 220
        }
    }

    var jpegQuality: Double {
        switch self {
        case .smaller: 0.42
        case .balanced: 0.65
        case .high: 0.84
        }
    }
}

public struct PDFCompressOptions: Sendable, Equatable {
    public var preset: PDFCompressionPreset
    public var keepSearchableText: Bool
    public var targetByteSize: Int64?

    public init(
        preset: PDFCompressionPreset = .balanced,
        keepSearchableText: Bool = true,
        targetByteSize: Int64? = nil
    ) {
        self.preset = preset
        self.keepSearchableText = keepSearchableText
        self.targetByteSize = targetByteSize
    }
}

enum PDFCompressor {
    static let maxRenderDimension: CGFloat = 4096

    static func compress(
        document: PDFDocument,
        sourceByteSize: Int64,
        output: URL,
        options: PDFCompressOptions,
        progress: @Sendable (PDFProgress) -> Void,
        checkpoint: () throws -> Void
    ) throws {
        guard let cgDocument = document.documentRef, document.pageCount > 0 else {
            throw PDFError.invalidInput
        }
        let total = document.pageCount
        progress(PDFProgress(completed: 0, total: total))

        var candidates: [(dpi: CGFloat, quality: Double)] = [
            (options.preset.dpi, options.preset.jpegQuality)
        ]
        if let target = options.targetByteSize, target > 0 {
            let fallbacks: [(CGFloat, Double)] = [
                (120, 0.50),
                (96, 0.38),
                (80, 0.28),
                (72, 0.20),
            ]
            for step in fallbacks where step.0 <= options.preset.dpi {
                if !candidates.contains(where: { $0.dpi == step.0 && $0.quality == step.1 }) {
                    candidates.append(step)
                }
            }
        }

        var smallestCandidateSize: Int64 = .max
        for (attemptIndex, candidate) in candidates.enumerated() {
            try checkpoint()
            let partial = output.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).partial")
            defer { try? FileManager.default.removeItem(at: partial) }

            try writeCompressedPDF(
                document: document,
                cgDocument: cgDocument,
                dpi: candidate.dpi,
                jpegQuality: candidate.quality,
                keepSearchableText: options.keepSearchableText,
                to: partial,
                progress: { value in
                    if attemptIndex == 0 {
                        progress(value)
                    }
                },
                checkpoint: checkpoint
            )

            let outputSize = Int64((try? partial.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            smallestCandidateSize = min(smallestCandidateSize, outputSize)

            if let target = options.targetByteSize, target > 0, outputSize > target {
                if attemptIndex == candidates.count - 1 {
                    throw PDFError.targetSizeUnreachable(limitBytes: target, actualBytes: smallestCandidateSize)
                }
                continue
            }

            if sourceByteSize > 0, outputSize >= sourceByteSize {
                throw PDFError.alreadySmall
            }

            try checkpoint()
            guard link(partial.path, output.path) == 0 else {
                throw errno == EEXIST ? PDFError.exists : PDFError.write
            }
            return
        }
    }

    private static func writeCompressedPDF(
        document: PDFDocument,
        cgDocument: CGPDFDocument,
        dpi: CGFloat,
        jpegQuality: Double,
        keepSearchableText: Bool,
        to partial: URL,
        progress: @Sendable (PDFProgress) -> Void,
        checkpoint: () throws -> Void
    ) throws {
        let total = document.pageCount
        let auxInfo = PDFMetadataBridge.cgContextAuxiliaryInfo(from: document.documentAttributes)
        var firstMediaBox = document.page(at: 0)?.bounds(for: .mediaBox) ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let pdfContext = CGContext(partial as CFURL, mediaBox: &firstMediaBox, auxInfo as CFDictionary?) else {
            throw PDFError.write
        }

        var pageRotations: [Int] = []
        for index in 0..<total {
            try checkpoint()
            guard let pdfPage = document.page(at: index), let cgPage = cgDocument.page(at: index + 1) else {
                throw PDFError.invalidInput
            }
            pageRotations.append(pdfPage.rotation)
            let mediaBox = pdfPage.bounds(for: .mediaBox)
            let cropBox = pdfPage.bounds(for: .cropBox)

            let jpegImage = try renderCompressedPageImage(
                cgPage: cgPage, mediaBox: mediaBox, dpi: dpi, jpegQuality: jpegQuality)

            var pageBox = mediaBox
            var pageInfo: [CFString: Any] = [
                kCGPDFContextMediaBox: Data(bytes: &pageBox, count: MemoryLayout<CGRect>.size)
            ]
            if cropBox != mediaBox {
                var crop = cropBox
                pageInfo[kCGPDFContextCropBox] = Data(bytes: &crop, count: MemoryLayout<CGRect>.size)
            }

            pdfContext.beginPDFPage(pageInfo as CFDictionary)
            pdfContext.draw(jpegImage, in: mediaBox)

            if keepSearchableText {
                PDFInvisibleTextLayer.drawExistingText(from: pdfPage, mediaBox: mediaBox, in: pdfContext)
            }

            pdfContext.endPDFPage()
            progress(PDFProgress(completed: index + 1, total: total))
        }
        pdfContext.closePDF()

        try checkpoint()
        guard let written = PDFDocument(url: partial), written.pageCount == total else {
            throw PDFError.verification("page count")
        }

        let needsRotationRestore = pageRotations.contains { $0 != 0 }
        if needsRotationRestore {
            for index in 0..<total {
                written.page(at: index)?.rotation = pageRotations[index]
            }
            written.documentAttributes = document.documentAttributes
            let rotatedPartial = partial.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).partial")
            defer { try? FileManager.default.removeItem(at: rotatedPartial) }
            guard written.write(to: rotatedPartial) else { throw PDFError.write }
            try FileManager.default.removeItem(at: partial)
            try FileManager.default.moveItem(at: rotatedPartial, to: partial)
        }

        try checkpoint()
        guard let check = PDFDocument(url: partial) else { throw PDFError.verification("unreadable output") }
        guard !check.isEncrypted else { throw PDFError.verification("encryption") }
        if let reason = PDFVerification.mismatchCompressed(expected: document, actual: check) {
            throw PDFError.verification(reason)
        }
    }

    private static func renderCompressedPageImage(
        cgPage: CGPDFPage,
        mediaBox: CGRect,
        dpi: CGFloat,
        jpegQuality: Double
    ) throws -> CGImage {
        let scale = dpi / 72.0
        let rawWidth = max(mediaBox.width * scale, 1)
        let rawHeight = max(mediaBox.height * scale, 1)
        let clampScale = min(1.0, maxRenderDimension / max(rawWidth, rawHeight))
        let pixelWidth = max(Int((rawWidth * clampScale).rounded()), 1)
        let pixelHeight = max(Int((rawHeight * clampScale).rounded()), 1)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
            let bitmap = CGContext(
                data: nil,
                width: pixelWidth,
                height: pixelHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
        else {
            throw PDFError.write
        }

        bitmap.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        bitmap.interpolationQuality = .high
        bitmap.scaleBy(
            x: CGFloat(pixelWidth) / max(mediaBox.width, 1),
            y: CGFloat(pixelHeight) / max(mediaBox.height, 1)
        )
        bitmap.translateBy(x: -mediaBox.minX, y: -mediaBox.minY)
        bitmap.drawPDFPage(cgPage)

        guard let rendered = bitmap.makeImage() else { throw PDFError.write }
        let encoded = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(encoded, UTType.jpeg.identifier as CFString, 1, nil)
        else {
            throw PDFError.write
        }
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: jpegQuality
        ]
        CGImageDestinationAddImage(destination, rendered, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw PDFError.write }
        guard let source = CGImageSourceCreateWithData(encoded, nil),
            let compressedImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            throw PDFError.write
        }
        return compressedImage
    }
}

enum PDFMetadataBridge {
    static func cgContextAuxiliaryInfo(from attributes: [AnyHashable: Any]?) -> [CFString: Any] {
        var info: [CFString: Any] = [:]
        guard let attributes else { return info }
        if let title = attributes[PDFDocumentAttribute.titleAttribute] as? String {
            info[kCGPDFContextTitle] = title
        }
        if let author = attributes[PDFDocumentAttribute.authorAttribute] as? String {
            info[kCGPDFContextAuthor] = author
        }
        if let subject = attributes[PDFDocumentAttribute.subjectAttribute] as? String {
            info[kCGPDFContextSubject] = subject
        }
        if let creator = attributes[PDFDocumentAttribute.creatorAttribute] as? String {
            info[kCGPDFContextCreator] = creator
        }
        if let keywords = attributes[PDFDocumentAttribute.keywordsAttribute] {
            info[kCGPDFContextKeywords] = keywords
        }
        return info
    }
}

enum PDFInvisibleTextLayer {
    /// Preserves an existing PDF text layer invisibly at line bounds (used when compressing text+image PDFs).
    static func drawExistingText(from page: PDFPage, mediaBox: CGRect, in context: CGContext) {
        guard let fullSelection = page.selection(for: mediaBox) else { return }
        for lineSelection in fullSelection.selectionsByLine() {
            guard let text = lineSelection.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                continue
            }
            let bounds = lineSelection.bounds(for: page)
            draw(text: text, in: bounds, context: context)
        }
    }

    static func draw(text: String, in rect: CGRect, context: CGContext) {
        guard !text.isEmpty, rect.width > 0.5, rect.height > 0.5 else { return }
        let targetFontSize = max(rect.height * 0.85, 4)
        let font = CTFontCreateWithName("Helvetica" as CFString, targetFontSize, nil)
        let attributed = NSAttributedString(
            string: text,
            attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]
        )
        let line = CTLineCreateWithAttributedString(attributed)
        let naturalWidth = CTLineGetTypographicBounds(line, nil, nil, nil)
        let scaleX = naturalWidth > 0 ? rect.width / CGFloat(naturalWidth) : 1

        context.saveGState()
        context.setTextDrawingMode(.invisible)
        context.textMatrix = CGAffineTransform(translationX: rect.minX, y: rect.minY + rect.height * 0.15)
            .scaledBy(x: max(scaleX, 0.01), y: 1)
        CTLineDraw(line, context)
        context.restoreGState()
    }
}
