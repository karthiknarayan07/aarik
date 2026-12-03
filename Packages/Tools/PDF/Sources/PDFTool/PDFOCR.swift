import CoreGraphics
import Foundation
import PDFKit
import Vision

public enum PDFOCRAccuracy: String, CaseIterable, Identifiable, Sendable {
    case accurate
    case fast

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .accurate: "Accurate"
        case .fast: "Fast"
        }
    }

    public var detail: String {
        switch self {
        case .accurate: "Best for camera scans, receipts and small print"
        case .fast: "Quicker on clean, high-contrast documents"
        }
    }

    var recognitionLevel: VNRequestTextRecognitionLevel {
        switch self {
        case .accurate: .accurate
        case .fast: .fast
        }
    }
}

enum PDFOCRProcessor {
    static let renderDPI: CGFloat = 200
    static let maxRenderDimension: CGFloat = 4096

    static func run(
        document: PDFDocument,
        output: URL,
        accuracy: PDFOCRAccuracy,
        progress: @Sendable (PDFProgress) -> Void,
        checkpoint: () throws -> Void
    ) throws -> String {
        guard let cgDocument = document.documentRef, document.pageCount > 0 else {
            throw PDFError.invalidInput
        }
        let total = document.pageCount
        progress(PDFProgress(completed: 0, total: total))

        let auxInfo = PDFMetadataBridge.cgContextAuxiliaryInfo(from: document.documentAttributes)
        let partial = output.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).partial")
        defer { try? FileManager.default.removeItem(at: partial) }

        var firstMediaBox = document.page(at: 0)?.bounds(for: .mediaBox) ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let pdfContext = CGContext(partial as CFURL, mediaBox: &firstMediaBox, auxInfo as CFDictionary?) else {
            throw PDFError.write
        }

        var pageRotations: [Int] = []
        var pageTexts: [String] = []

        for index in 0..<total {
            try checkpoint()
            guard let pdfPage = document.page(at: index), let cgPage = cgDocument.page(at: index + 1) else {
                throw PDFError.invalidInput
            }
            pageRotations.append(pdfPage.rotation)
            let mediaBox = pdfPage.bounds(for: .mediaBox)
            let cropBox = pdfPage.bounds(for: .cropBox)

            var pageBox = mediaBox
            var pageInfo: [CFString: Any] = [
                kCGPDFContextMediaBox: Data(bytes: &pageBox, count: MemoryLayout<CGRect>.size)
            ]
            if cropBox != mediaBox {
                var crop = cropBox
                pageInfo[kCGPDFContextCropBox] = Data(bytes: &crop, count: MemoryLayout<CGRect>.size)
            }

            let image = try renderPageForVision(cgPage: cgPage, mediaBox: mediaBox)
            try checkpoint()
            let observations = try recognizeText(in: image, accuracy: accuracy)

            pdfContext.beginPDFPage(pageInfo as CFDictionary)
            pdfContext.drawPDFPage(cgPage)

            var linesForPage: [String] = []
            for observation in observations {
                guard let candidate = observation.topCandidates(1).first else { continue }
                let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                linesForPage.append(text)
                let box = observation.boundingBox
                let pdfRect = CGRect(
                    x: mediaBox.minX + box.minX * mediaBox.width,
                    y: mediaBox.minY + box.minY * mediaBox.height,
                    width: box.width * mediaBox.width,
                    height: box.height * mediaBox.height
                )
                PDFInvisibleTextLayer.draw(text: text, in: pdfRect, context: pdfContext)
            }
            if !linesForPage.isEmpty {
                pageTexts.append(linesForPage.joined(separator: "\n"))
            } else if let existing = pdfPage.string?.trimmingCharacters(in: .whitespacesAndNewlines), !existing.isEmpty
            {
                pageTexts.append(existing)
            }

            pdfContext.endPDFPage()
            progress(PDFProgress(completed: index + 1, total: total))
        }
        pdfContext.closePDF()

        try checkpoint()
        guard let written = PDFDocument(url: partial), written.pageCount == total else {
            throw PDFError.verification("page count")
        }
        if pageRotations.contains(where: { $0 != 0 }) {
            for index in 0..<total {
                written.page(at: index)?.rotation = pageRotations[index]
            }
            written.documentAttributes = document.documentAttributes
            let rotatedPartial = output.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).partial")
            defer { try? FileManager.default.removeItem(at: rotatedPartial) }
            guard written.write(to: rotatedPartial) else { throw PDFError.write }
            try FileManager.default.removeItem(at: partial)
            try FileManager.default.moveItem(at: rotatedPartial, to: partial)
        }

        try checkpoint()
        guard let check = PDFDocument(url: partial) else { throw PDFError.verification("unreadable output") }
        guard !check.isEncrypted else { throw PDFError.verification("encryption") }
        let fullText = pageTexts.joined(separator: "\n\n")
        if let reason = PDFVerification.mismatchOCR(
            expected: document, actual: check, expectedNonEmptyText: !fullText.isEmpty)
        {
            throw PDFError.verification(reason)
        }

        try checkpoint()
        guard link(partial.path, output.path) == 0 else {
            throw errno == EEXIST ? PDFError.exists : PDFError.write
        }
        return fullText
    }

    private static func renderPageForVision(cgPage: CGPDFPage, mediaBox: CGRect) throws -> CGImage {
        let scale = renderDPI / 72.0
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
        return rendered
    }

    private static func recognizeText(
        in image: CGImage,
        accuracy: PDFOCRAccuracy
    ) throws -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = accuracy.recognitionLevel
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])
        return request.results ?? []
    }
}
