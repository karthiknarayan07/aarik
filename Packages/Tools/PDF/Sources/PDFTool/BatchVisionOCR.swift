import CoreGraphics
import Foundation
import ImageIO
import MediaEngine
import PDFKit
import UniformTypeIdentifiers
import Vision

/// Recognition accuracy level for offline batch Vision OCR.
public enum BatchOCRAccuracy: String, CaseIterable, Identifiable, Sendable {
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
        case .accurate: "Best for receipts, camera scans, and small print"
        case .fast: "Quicker on clean, high-contrast screenshots and pages"
        }
    }

    public var vnRecognitionLevel: VNRequestTextRecognitionLevel {
        switch self {
        case .accurate: .accurate
        case .fast: .fast
        }
    }
}

/// Export file formats for combined batch Vision OCR output.
public enum BatchOCRExportFormat: String, CaseIterable, Identifiable, Sendable {
    case markdown
    case plainText
    case json
    case csv

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .markdown: "Markdown (.md)"
        case .plainText: "Plain Text (.txt)"
        case .json: "JSON (.json)"
        case .csv: "CSV (.csv)"
        }
    }

    public var shortTitle: String {
        switch self {
        case .markdown: "Markdown"
        case .plainText: "Plain Text"
        case .json: "JSON"
        case .csv: "CSV"
        }
    }

    public var fileExtension: String {
        switch self {
        case .markdown: "md"
        case .plainText: "txt"
        case .json: "json"
        case .csv: "csv"
        }
    }

    public var contentType: UTType {
        switch self {
        case .markdown: UTType(filenameExtension: "md") ?? .plainText
        case .plainText: .plainText
        case .json: .json
        case .csv: .commaSeparatedText
        }
    }
}

/// Errors thrown by offline batch Vision OCR processing or atomic export.
public enum BatchVisionOCRError: LocalizedError, Equatable, Sendable {
    case unreadableDocument
    case encryptedPDF
    case outputCollisionLimitReached(String)

    public var errorDescription: String? {
        switch self {
        case .unreadableDocument:
            "This file could not be read as an image or PDF."
        case .encryptedPDF:
            "This PDF is password-protected and cannot be scanned."
        case .outputCollisionLimitReached(let name):
            "Could not find an unused filename for “\(name)”."
        }
    }
}

/// Structured entities deterministically extracted from recognized OCR text.
public struct BatchOCREntities: Equatable, Hashable, Codable, Sendable {
    public let emails: [String]
    public let urls: [String]
    public let dates: [String]
    public let amounts: [String]

    public static let empty = BatchOCREntities()

    public init(
        emails: [String] = [],
        urls: [String] = [],
        dates: [String] = [],
        amounts: [String] = []
    ) {
        self.emails = emails
        self.urls = urls
        self.dates = dates
        self.amounts = amounts
    }

    public var totalCount: Int {
        emails.count + urls.count + dates.count + amounts.count
    }

    public var isEmpty: Bool {
        totalCount == 0
    }

    /// Deterministically extracts emails, URLs, dates, and currency amounts, deduplicated in encounter order.
    public static func extract(from text: String) -> BatchOCREntities {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .empty
        }

        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)

        var emails: [String] = []
        var urls: [String] = []
        var dates: [String] = []
        var amounts: [String] = []

        var seenEmails: Set<String> = []
        var seenURLs: Set<String> = []
        var seenDates: Set<String> = []
        var seenAmounts: Set<String> = []

        var amountRanges: [NSRange] = []
        var emailRanges: [NSRange] = []

        if let currencyRegex = try? NSRegularExpression(
            pattern: #"(?:\$|€|£|₹)\s?\d[\d,]*(?:\.\d{1,2})?"#,
            options: []
        ) {
            for match in currencyRegex.matches(in: text, options: [], range: fullRange) {
                amountRanges.append(match.range)
                appendUnique(nsText.substring(with: match.range), to: &amounts, seen: &seenAmounts)
            }
        }

        let detectorTypes =
            NSTextCheckingResult.CheckingType.link.rawValue
            | NSTextCheckingResult.CheckingType.date.rawValue
        if let detector = try? NSDataDetector(types: detectorTypes) {
            for match in detector.matches(in: text, options: [], range: fullRange) {
                let raw = nsText.substring(with: match.range)
                if match.resultType == .link {
                    if match.url?.scheme?.lowercased() == "mailto" {
                        let cleaned = raw.replacingOccurrences(
                            of: "mailto:",
                            with: "",
                            options: [.anchored, .caseInsensitive]
                        )
                        emailRanges.append(match.range)
                        appendUnique(cleaned, to: &emails, seen: &seenEmails)
                    } else if !overlapsAny(match.range, in: emailRanges) {
                        appendUnique(raw, to: &urls, seen: &seenURLs)
                    }
                } else if match.resultType == .date {
                    if !overlapsAny(match.range, in: amountRanges) {
                        appendUnique(raw, to: &dates, seen: &seenDates)
                    }
                }
            }
        }

        if let emailRegex = try? NSRegularExpression(
            pattern: #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#,
            options: []
        ) {
            for match in emailRegex.matches(in: text, options: [], range: fullRange) {
                let candidate = nsText.substring(with: match.range)
                appendUnique(candidate, to: &emails, seen: &seenEmails)
            }
        }

        return BatchOCREntities(
            emails: emails,
            urls: urls,
            dates: dates,
            amounts: amounts
        )
    }

    private static func appendUnique(_ raw: String, to list: inout [String], seen: inout Set<String>) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return }
        list.append(trimmed)
    }

    private static func overlapsAny(_ range: NSRange, in existing: [NSRange]) -> Bool {
        existing.contains { NSIntersectionRange(range, $0).length > 0 }
    }
}

/// OCR extraction result for a single image or PDF document in a batch run.
public struct BatchOCRDocumentResult: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public let sourceURL: URL
    public let fileName: String
    public let pageCount: Int
    public let extractedText: String
    public let wordCount: Int
    public let entities: BatchOCREntities
    public let errorMessage: String?

    public init(
        id: UUID = UUID(),
        sourceURL: URL,
        fileName: String,
        pageCount: Int,
        extractedText: String,
        wordCount: Int,
        entities: BatchOCREntities,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.sourceURL = sourceURL
        self.fileName = fileName
        self.pageCount = pageCount
        self.extractedText = extractedText
        self.wordCount = wordCount
        self.entities = entities
        self.errorMessage = errorMessage
    }

    public static func countWords(in text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).count
    }
}

/// Live progress snapshot reported while running offline batch Vision OCR.
public struct BatchOCRProgress: Equatable, Sendable {
    public let completedCount: Int
    public let totalCount: Int
    public let currentFileName: String
    public let fraction: Double

    public init(
        completedCount: Int,
        totalCount: Int,
        currentFileName: String,
        fraction: Double
    ) {
        self.completedCount = completedCount
        self.totalCount = totalCount
        self.currentFileName = currentFileName
        self.fraction = min(max(fraction, 0), 1)
    }
}

/// Offline batch Vision OCR engine supporting images and PDFs, entity extraction, and atomic non-overwriting exports.
public enum BatchVisionOCRService: Sendable {
    public static let maxBatchFiles = 50
    private static let pdfRenderScale: CGFloat = 2.0
    private static let maxRenderDimension: CGFloat = 4096
    private static let maxCollisionAttempts = 10_000

    /// Returns `true` when the URL's filename extension conforms to PDF or an image format.
    public static func isSupportedInput(_ url: URL) -> Bool {
        let ext = url.pathExtension
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .pdf) || type.conforms(to: .image)
    }

    /// Processes up to `maxBatchFiles` image and PDF URLs off the main actor using Apple Vision OCR.
    public static func process(
        urls: [URL],
        accuracy: BatchOCRAccuracy = .accurate,
        usesLanguageCorrection: Bool = true,
        onProgress: @escaping @Sendable (BatchOCRProgress) -> Void = { _ in }
    ) async throws -> [BatchOCRDocumentResult] {
        let limitedURLs = Array(urls.prefix(maxBatchFiles))
        guard !limitedURLs.isEmpty else { return [] }

        let worker = Task.detached(priority: .userInitiated) { () throws -> [BatchOCRDocumentResult] in
            try processSync(
                urls: limitedURLs,
                accuracy: accuracy,
                usesLanguageCorrection: usesLanguageCorrection,
                onProgress: onProgress
            )
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    /// Renders batch OCR results into Markdown, Plain Text, pretty sorted JSON, or RFC-4180 CSV.
    public static func renderExport(_ results: [BatchOCRDocumentResult], format: BatchOCRExportFormat) -> String {
        switch format {
        case .markdown:
            renderMarkdown(results)
        case .plainText:
            renderPlainText(results)
        case .json:
            renderJSON(results)
        case .csv:
            renderCSV(results)
        }
    }

    /// Writes one `.txt` file per OCR result into `directory` atomically without ever overwriting existing files.
    public static func writePerFileTextExports(
        _ results: [BatchOCRDocumentResult],
        into directory: URL
    ) throws -> [URL] {
        let accessed = directory.startAccessingSecurityScopedResource()
        defer { if accessed { directory.stopAccessingSecurityScopedResource() } }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var writtenURLs: [URL] = []
        writtenURLs.reserveCapacity(results.count)

        for result in results {
            let stem = sanitizedFileStem(from: result.fileName)
            let url = try writeUniqueTextFile(
                contents: result.extractedText,
                stem: stem,
                fileExtension: "txt",
                into: directory
            )
            writtenURLs.append(url)
        }
        return writtenURLs
    }

    /// Writes a combined export file into `directory` atomically without ever overwriting existing files.
    public static func writeCombinedExport(
        _ results: [BatchOCRDocumentResult],
        format: BatchOCRExportFormat,
        into directory: URL,
        baseName: String = "Batch-OCR-Vault"
    ) throws -> URL {
        let accessed = directory.startAccessingSecurityScopedResource()
        defer { if accessed { directory.stopAccessingSecurityScopedResource() } }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let rendered = renderExport(results, format: format)
        let stem = sanitizedFileStem(from: baseName)
        return try writeUniqueTextFile(
            contents: rendered,
            stem: stem,
            fileExtension: format.fileExtension,
            into: directory
        )
    }

    // MARK: Processing Pipeline

    private static func processSync(
        urls: [URL],
        accuracy: BatchOCRAccuracy,
        usesLanguageCorrection: Bool,
        onProgress: @Sendable (BatchOCRProgress) -> Void
    ) throws -> [BatchOCRDocumentResult] {
        let total = urls.count
        var results: [BatchOCRDocumentResult] = []
        results.reserveCapacity(total)

        for (index, url) in urls.enumerated() {
            try Task.checkCancellation()
            let fileName = url.lastPathComponent
            onProgress(
                BatchOCRProgress(
                    completedCount: index,
                    totalCount: total,
                    currentFileName: fileName,
                    fraction: Double(index) / Double(total)
                )
            )

            let documentResult = try processOneDocument(
                url: url,
                fileIndex: index,
                totalFiles: total,
                accuracy: accuracy,
                usesLanguageCorrection: usesLanguageCorrection,
                onProgress: onProgress
            )
            results.append(documentResult)

            onProgress(
                BatchOCRProgress(
                    completedCount: index + 1,
                    totalCount: total,
                    currentFileName: fileName,
                    fraction: Double(index + 1) / Double(total)
                )
            )
        }
        return results
    }

    private static func processOneDocument(
        url: URL,
        fileIndex: Int,
        totalFiles: Int,
        accuracy: BatchOCRAccuracy,
        usesLanguageCorrection: Bool,
        onProgress: @Sendable (BatchOCRProgress) -> Void
    ) throws -> BatchOCRDocumentResult {
        let fileName = url.lastPathComponent
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        do {
            let isPDF = isPDFURL(url)
            let extracted: (pageCount: Int, text: String)
            if isPDF {
                extracted = try processPDF(
                    at: url,
                    fileName: fileName,
                    fileIndex: fileIndex,
                    totalFiles: totalFiles,
                    accuracy: accuracy,
                    usesLanguageCorrection: usesLanguageCorrection,
                    onProgress: onProgress
                )
            } else {
                extracted = try processImage(
                    at: url,
                    accuracy: accuracy,
                    usesLanguageCorrection: usesLanguageCorrection
                )
            }

            let trimmed = extracted.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let entities = BatchOCREntities.extract(from: trimmed)
            return BatchOCRDocumentResult(
                sourceURL: url,
                fileName: fileName,
                pageCount: extracted.pageCount,
                extractedText: trimmed,
                wordCount: BatchOCRDocumentResult.countWords(in: trimmed),
                entities: entities,
                errorMessage: nil
            )
        } catch let error as CancellationError {
            throw error
        } catch {
            return BatchOCRDocumentResult(
                sourceURL: url,
                fileName: fileName,
                pageCount: 0,
                extractedText: "",
                wordCount: 0,
                entities: .empty,
                errorMessage: error.localizedDescription
            )
        }
    }

    private static func isPDFURL(_ url: URL) -> Bool {
        if url.pathExtension.lowercased() == "pdf" { return true }
        if let type = UTType(filenameExtension: url.pathExtension) {
            return type.conforms(to: .pdf)
        }
        return false
    }

    private static func processPDF(
        at url: URL,
        fileName: String,
        fileIndex: Int,
        totalFiles: Int,
        accuracy: BatchOCRAccuracy,
        usesLanguageCorrection: Bool,
        onProgress: @Sendable (BatchOCRProgress) -> Void
    ) throws -> (pageCount: Int, text: String) {
        guard let document = PDFDocument(url: url) else {
            throw BatchVisionOCRError.unreadableDocument
        }
        if document.isLocked {
            throw BatchVisionOCRError.encryptedPDF
        }
        let pageCount = document.pageCount
        guard pageCount > 0 else {
            return (0, "")
        }

        var pageTexts: [String] = []
        pageTexts.reserveCapacity(pageCount)

        for pageIndex in 0..<pageCount {
            try Task.checkCancellation()

            let pageText: String = try autoreleasepool {
                guard let page = document.page(at: pageIndex) else { return "" }
                let embedded = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

                var recognized = ""
                if let image = renderPDFPage(page, document: document, pageIndex: pageIndex) {
                    try Task.checkCancellation()
                    let orientation = cgOrientation(forPDFRotation: page.rotation)
                    do {
                        recognized = try recognizeText(
                            in: image,
                            orientation: orientation,
                            accuracy: accuracy,
                            usesLanguageCorrection: usesLanguageCorrection
                        )
                    } catch let error as CancellationError {
                        throw error
                    } catch {
                        if embedded.isEmpty {
                            throw error
                        }
                    }
                }

                if !recognized.isEmpty {
                    return recognized
                }
                return embedded
            }

            if !pageText.isEmpty {
                pageTexts.append(pageText)
            }

            let subFraction = (Double(fileIndex) + Double(pageIndex + 1) / Double(pageCount)) / Double(totalFiles)
            onProgress(
                BatchOCRProgress(
                    completedCount: fileIndex,
                    totalCount: totalFiles,
                    currentFileName: fileName,
                    fraction: subFraction
                )
            )
        }

        return (pageCount, pageTexts.joined(separator: "\n\n"))
    }

    private static func processImage(
        at url: URL,
        accuracy: BatchOCRAccuracy,
        usesLanguageCorrection: Bool
    ) throws -> (pageCount: Int, text: String) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw BatchVisionOCRError.unreadableDocument
        }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else {
            throw BatchVisionOCRError.unreadableDocument
        }

        var frameTexts: [String] = []
        frameTexts.reserveCapacity(count)

        for frameIndex in 0..<count {
            try Task.checkCancellation()
            let recognized: String = try autoreleasepool {
                guard let cgImage = CGImageSourceCreateImageAtIndex(source, frameIndex, nil) else {
                    throw BatchVisionOCRError.unreadableDocument
                }
                let orientation = imageOrientation(source: source, index: frameIndex)
                return try recognizeText(
                    in: cgImage,
                    orientation: orientation,
                    accuracy: accuracy,
                    usesLanguageCorrection: usesLanguageCorrection
                )
            }
            if !recognized.isEmpty {
                frameTexts.append(recognized)
            }
        }

        return (count, frameTexts.joined(separator: "\n\n"))
    }

    private static func renderPDFPage(
        _ page: PDFPage,
        document: PDFDocument,
        pageIndex: Int
    ) -> CGImage? {
        var mediaBox = page.bounds(for: .mediaBox)
        if mediaBox.isEmpty {
            mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        }

        let rawWidth = max(mediaBox.width * pdfRenderScale, 1)
        let rawHeight = max(mediaBox.height * pdfRenderScale, 1)
        let clampScale = min(1.0, maxRenderDimension / max(rawWidth, rawHeight))
        let pixelWidth = max(Int((rawWidth * clampScale).rounded()), 1)
        let pixelHeight = max(Int((rawHeight * clampScale).rounded()), 1)

        guard
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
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
            return nil
        }

        bitmap.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        bitmap.interpolationQuality = .high
        bitmap.scaleBy(
            x: CGFloat(pixelWidth) / max(mediaBox.width, 1),
            y: CGFloat(pixelHeight) / max(mediaBox.height, 1)
        )
        bitmap.translateBy(x: -mediaBox.minX, y: -mediaBox.minY)

        if let cgPage = document.documentRef?.page(at: pageIndex + 1) {
            bitmap.drawPDFPage(cgPage)
        } else {
            page.draw(with: .mediaBox, to: bitmap)
        }

        return bitmap.makeImage()
    }

    private static func recognizeText(
        in image: CGImage,
        orientation: CGImagePropertyOrientation,
        accuracy: BatchOCRAccuracy,
        usesLanguageCorrection: Bool
    ) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = accuracy.vnRecognitionLevel
        request.usesLanguageCorrection = usesLanguageCorrection
        request.automaticallyDetectsLanguage = true

        let handler = VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:])
        try handler.perform([request])

        let observations = request.results ?? []
        let lines = observations.compactMap { observation -> String? in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let trimmed = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return lines.joined(separator: "\n")
    }

    private static func imageOrientation(source: CGImageSource, index: Int) -> CGImagePropertyOrientation {
        guard
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
            let raw = (properties[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value,
            let orientation = CGImagePropertyOrientation(rawValue: raw)
        else {
            return .up
        }
        return orientation
    }

    private static func cgOrientation(forPDFRotation rotation: Int) -> CGImagePropertyOrientation {
        let normalized = ((rotation % 360) + 360) % 360
        switch normalized {
        case 90: .right
        case 180: .down
        case 270: .left
        default: .up
        }
    }

    // MARK: Export Formatters

    private static func renderMarkdown(_ results: [BatchOCRDocumentResult]) -> String {
        let totalPages = results.reduce(0) { $0 + $1.pageCount }
        let totalWords = results.reduce(0) { $0 + $1.wordCount }
        let totalEntities = results.reduce(0) { $0 + $1.entities.totalCount }
        let fileLabel = results.count == 1 ? "file" : "files"
        let pageLabel = totalPages == 1 ? "page" : "pages"
        let wordLabel = totalWords == 1 ? "word" : "words"

        var sections: [String] = [
            "# Batch Vision OCR Vault",
            "",
            "- **Files:** \(results.count) \(fileLabel) · **Pages:** \(totalPages) \(pageLabel)"
                + " · **Words:** \(totalWords) \(wordLabel) · **Entities:** \(totalEntities)",
        ]

        for result in results {
            sections.append("")
            sections.append("## \(result.fileName)")
            sections.append("")

            let pagesWord = result.pageCount == 1 ? "page" : "pages"
            let wordsWord = result.wordCount == 1 ? "word" : "words"
            sections.append(
                "- **Pages:** \(result.pageCount) \(pagesWord) · **Words:** \(result.wordCount) \(wordsWord)"
            )

            if let errorMessage = result.errorMessage, !errorMessage.isEmpty {
                sections.append("- **Error:** \(errorMessage)")
            }

            if !result.entities.isEmpty {
                if !result.entities.emails.isEmpty {
                    sections.append("- **Emails:** \(result.entities.emails.joined(separator: ", "))")
                }
                if !result.entities.urls.isEmpty {
                    sections.append("- **URLs:** \(result.entities.urls.joined(separator: ", "))")
                }
                if !result.entities.dates.isEmpty {
                    sections.append("- **Dates:** \(result.entities.dates.joined(separator: ", "))")
                }
                if !result.entities.amounts.isEmpty {
                    sections.append("- **Amounts:** \(result.entities.amounts.joined(separator: ", "))")
                }
            }

            sections.append("")
            if result.extractedText.isEmpty {
                sections.append(result.errorMessage == nil ? "_No text recognized._" : "_Skipped due to error._")
            } else {
                sections.append(result.extractedText)
            }
        }

        return sections.joined(separator: "\n")
    }

    private static func renderPlainText(_ results: [BatchOCRDocumentResult]) -> String {
        var blocks: [String] = []
        blocks.reserveCapacity(results.count)

        for result in results {
            var lines: [String] = ["=== \(result.fileName) ==="]
            if let errorMessage = result.errorMessage, !errorMessage.isEmpty {
                lines.append("Error: \(errorMessage)")
            }
            if !result.extractedText.isEmpty {
                lines.append(result.extractedText)
            } else if result.errorMessage == nil {
                lines.append("(No text recognized)")
            }
            blocks.append(lines.joined(separator: "\n"))
        }

        return blocks.joined(separator: "\n\n")
    }

    private static func renderJSON(_ results: [BatchOCRDocumentResult]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(results), let json = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return json
    }

    private static func renderCSV(_ results: [BatchOCRDocumentResult]) -> String {
        let headers = [
            "file_name",
            "source_path",
            "page_count",
            "word_count",
            "emails",
            "urls",
            "dates",
            "amounts",
            "extracted_text",
            "error_message",
        ]
        var lines: [String] = [headers.map(escapeCSVField).joined(separator: ",")]
        lines.reserveCapacity(results.count + 1)

        for result in results {
            let fields = [
                result.fileName,
                result.sourceURL.path(percentEncoded: false),
                String(result.pageCount),
                String(result.wordCount),
                result.entities.emails.joined(separator: "; "),
                result.entities.urls.joined(separator: "; "),
                result.entities.dates.joined(separator: "; "),
                result.entities.amounts.joined(separator: "; "),
                result.extractedText,
                result.errorMessage ?? "",
            ]
            lines.append(fields.map(escapeCSVField).joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    private static func escapeCSVField(_ field: String) -> String {
        let needsQuotes = field.contains { character in
            character == "," || character == "\"" || character == "\n" || character == "\r"
        }
        guard needsQuotes else { return field }
        let escaped = field.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }

    // MARK: Atomic File Writing

    private static func writeUniqueTextFile(
        contents: String,
        stem: String,
        fileExtension: String,
        into directory: URL
    ) throws -> URL {
        let partialURL = directory.appending(path: ".\(stem).partial-\(UUID().uuidString).\(fileExtension)")
        defer { try? FileManager.default.removeItem(at: partialURL) }

        try Data(contents.utf8).write(to: partialURL, options: [.atomic])

        for suffix in 1...maxCollisionAttempts {
            let candidateName =
                suffix == 1
                ? "\(stem).\(fileExtension)"
                : "\(stem)-\(suffix).\(fileExtension)"
            let candidateURL = directory.appending(path: candidateName)
            do {
                try AtomicOutput.moveWithoutReplacing(partialURL, to: candidateURL)
                return candidateURL
            } catch let error as POSIXError where error.code == .EEXIST {
                continue
            }
        }

        throw BatchVisionOCRError.outputCollisionLimitReached(stem)
    }

    private static func sanitizedFileStem(from fileName: String) -> String {
        let raw = URL(filePath: fileName).deletingPathExtension().lastPathComponent
        let cleaned = raw
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." {
            return "document"
        }
        return cleaned
    }
}
