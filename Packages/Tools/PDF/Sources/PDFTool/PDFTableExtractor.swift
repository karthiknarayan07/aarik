import CoreGraphics
import Foundation
import ImageIO
import MediaEngine
import PDFKit
import UniformTypeIdentifiers
import Vision

/// Detection strategy for extracting tabular rows and columns from PDF pages.
public enum PDFTableDetectionMode: String, CaseIterable, Identifiable, Sendable {
    case auto
    case nativeText
    case visionOCR

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto: "Auto (Native + OCR Fallback)"
        case .nativeText: "Native PDF Text Only"
        case .visionOCR: "Scanned / Vision OCR"
        }
    }

    public var detail: String {
        switch self {
        case .auto: "Reads embedded PDF coordinates first and falls back to Vision OCR on scanned pages."
        case .nativeText: "Fastest mode for digital invoices and statements with embedded text."
        case .visionOCR: "Renders each page and recognizes cell positions with Apple Vision OCR."
        }
    }
}

/// Output format for copying or exporting extracted PDF tables.
public enum PDFTableExportFormat: String, CaseIterable, Identifiable, Sendable {
    case csv
    case tsv
    case json
    case markdown

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .csv: "CSV"
        case .tsv: "TSV (Excel / Numbers)"
        case .json: "JSON"
        case .markdown: "Markdown Table"
        }
    }

    public var fileExtension: String {
        switch self {
        case .csv: "csv"
        case .tsv: "tsv"
        case .json: "json"
        case .markdown: "md"
        }
    }

    public var contentType: UTType {
        switch self {
        case .csv: .commaSeparatedText
        case .tsv: .tabSeparatedText
        case .json: .json
        case .markdown: UTType(filenameExtension: "md") ?? .plainText
        }
    }
}

/// Tunable spatial clustering and header options for PDF table extraction.
public struct PDFTableExtractionOptions: Equatable, Hashable, Sendable {
    public static let rowToleranceRange: ClosedRange<Double> = 2.0...24.0
    public static let columnGapRange: ClosedRange<Double> = 4.0...80.0

    public var mode: PDFTableDetectionMode
    public var firstRowIsHeader: Bool
    public var rowTolerancePoints: Double {
        didSet {
            let clamped = Self.clamp(rowTolerancePoints, to: Self.rowToleranceRange)
            if rowTolerancePoints != clamped {
                rowTolerancePoints = clamped
            }
        }
    }
    public var columnGapPoints: Double {
        didSet {
            let clamped = Self.clamp(columnGapPoints, to: Self.columnGapRange)
            if columnGapPoints != clamped {
                columnGapPoints = clamped
            }
        }
    }
    public var trimEmptyColumns: Bool

    public init(
        mode: PDFTableDetectionMode = .auto,
        firstRowIsHeader: Bool = true,
        rowTolerancePoints: Double = 6.0,
        columnGapPoints: Double = 14.0,
        trimEmptyColumns: Bool = true
    ) {
        self.mode = mode
        self.firstRowIsHeader = firstRowIsHeader
        self.rowTolerancePoints = Self.clamp(rowTolerancePoints, to: Self.rowToleranceRange)
        self.columnGapPoints = Self.clamp(columnGapPoints, to: Self.columnGapRange)
        self.trimEmptyColumns = trimEmptyColumns
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

/// A positioned text run in bottom-left PDF page coordinates (larger `midY` is higher on the page).
public struct PDFTextFragment: Equatable, Sendable {
    public let text: String
    public let minX: Double
    public let maxX: Double
    public let midY: Double
    public let height: Double

    public init(text: String, minX: Double, maxX: Double, midY: Double, height: Double) {
        self.text = text
        self.minX = minX
        self.maxX = maxX
        self.midY = midY
        self.height = height
    }
}

/// Editable tabular data extracted from one PDF page.
public struct ExtractedPDFTable: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public let pageIndex: Int
    public var title: String
    public var rows: [[String]]
    public var firstRowIsHeader: Bool
    public let usedOCR: Bool

    public init(
        id: UUID = UUID(),
        pageIndex: Int,
        title: String,
        rows: [[String]],
        firstRowIsHeader: Bool = true,
        usedOCR: Bool = false
    ) {
        self.id = id
        self.pageIndex = pageIndex
        self.title = title
        self.rows = rows
        self.firstRowIsHeader = firstRowIsHeader
        self.usedOCR = usedOCR
    }

    public var columnCount: Int {
        rows.map(\.count).max() ?? 0
    }

    public var rowCount: Int {
        rows.count
    }

    public var headers: [String] {
        let count = columnCount
        guard count > 0, !rows.isEmpty else { return [] }
        if firstRowIsHeader {
            return paddedRow(rows[0], to: count)
        }
        return (1...count).map { "Column \($0)" }
    }

    public var dataRows: [[String]] {
        let count = columnCount
        guard count > 0, !rows.isEmpty else { return [] }
        if firstRowIsHeader {
            guard rows.count > 1 else { return [] }
            return rows.dropFirst().map { paddedRow($0, to: count) }
        }
        return rows.map { paddedRow($0, to: count) }
    }

    public mutating func updateCell(row: Int, column: Int, value: String) {
        guard rows.indices.contains(row), column >= 0 else { return }
        let limit = max(columnCount, rows[row].count)
        guard column < limit else { return }
        if rows[row].count <= column {
            rows[row].append(contentsOf: repeatElement("", count: column - rows[row].count + 1))
        }
        rows[row][column] = value
    }

    public mutating func deleteRow(at row: Int) {
        guard rows.indices.contains(row) else { return }
        rows.remove(at: row)
    }

    private func paddedRow(_ row: [String], to count: Int) -> [String] {
        if row.count >= count {
            return Array(row.prefix(count))
        }
        return row + repeatElement("", count: count - row.count)
    }
}

/// Complete table extraction summary returned for one PDF file.
public struct PDFTableExtractionReport: Equatable, Sendable {
    public let sourceURL: URL
    public let fileName: String
    public let pageCount: Int
    public let tables: [ExtractedPDFTable]

    public init(sourceURL: URL, fileName: String, pageCount: Int, tables: [ExtractedPDFTable]) {
        self.sourceURL = sourceURL
        self.fileName = fileName
        self.pageCount = pageCount
        self.tables = tables
    }
}

/// Errors thrown while reading a PDF, detecting tables, or writing collision-free exports.
public enum PDFTableExtractorError: LocalizedError, Equatable, Sendable {
    case unreadablePDF
    case encryptedPDF
    case noTablesFound
    case outputCollisionLimitReached(String)

    public var errorDescription: String? {
        switch self {
        case .unreadablePDF:
            "This file could not be opened as a readable PDF."
        case .encryptedPDF:
            "This PDF is password-protected. Unlock it first to extract tables."
        case .noTablesFound:
            "No tabular text was detected in this PDF. Try adjusting tolerances or switching to Vision OCR."
        case .outputCollisionLimitReached(let name):
            "Could not find an unused filename for “\(name)”."
        }
    }
}

/// Offline PDF table and invoice extractor with native PDFKit bounds, Vision OCR fallback, and atomic exports.
public enum PDFTableExtractor: Sendable {
    private static let pdfRenderScale: CGFloat = 2.0
    private static let maxRenderDimension: CGFloat = 4096
    private static let maxCollisionAttempts = 10_000

    /// Clusters positioned text fragments into aligned rows and columns using row tolerance and column gap rules.
    public static func clusterFragmentsIntoRows(
        _ fragments: [PDFTextFragment],
        options: PDFTableExtractionOptions
    ) -> [[String]] {
        let cleaned = fragments.compactMap { fragment -> PDFTextFragment? in
            let trimmed = fragment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let lowX = min(fragment.minX, fragment.maxX)
            let highX = max(fragment.minX, fragment.maxX)
            return PDFTextFragment(
                text: trimmed,
                minX: lowX,
                maxX: highX,
                midY: fragment.midY,
                height: max(fragment.height, 0)
            )
        }
        guard !cleaned.isEmpty else { return [] }

        // 1. Group fragments into visual rows top-to-bottom (descending midY).
        let sortedByY = cleaned.sorted { lhs, rhs in
            if lhs.midY != rhs.midY { return lhs.midY > rhs.midY }
            return lhs.minX < rhs.minX
        }

        var rawRows: [[PDFTextFragment]] = []
        var rowMeanYs: [Double] = []
        let rowTolerance = options.rowTolerancePoints

        for fragment in sortedByY {
            if let lastMean = rowMeanYs.last, abs(fragment.midY - lastMean) <= rowTolerance {
                let rowIdx = rawRows.count - 1
                rawRows[rowIdx].append(fragment)
                let count = Double(rawRows[rowIdx].count)
                rowMeanYs[rowIdx] = ((lastMean * (count - 1)) + fragment.midY) / count
            } else {
                rawRows.append([fragment])
                rowMeanYs.append(fragment.midY)
            }
        }

        // 2. Within each visual row, sort left-to-right and merge fragments separated by less than columnGapPoints.
        let columnGap = options.columnGapPoints
        var rowSpans: [[CellSpan]] = []
        rowSpans.reserveCapacity(rawRows.count)

        for (rowIndex, row) in rawRows.enumerated() {
            let leftToRight = row.sorted { lhs, rhs in
                if lhs.minX != rhs.minX { return lhs.minX < rhs.minX }
                return lhs.maxX < rhs.maxX
            }

            var spans: [CellSpan] = []
            for fragment in leftToRight {
                if var previous = spans.last, fragment.minX - previous.maxX < columnGap {
                    previous.text += " " + fragment.text
                    previous.minX = min(previous.minX, fragment.minX)
                    previous.maxX = max(previous.maxX, fragment.maxX)
                    spans[spans.count - 1] = previous
                } else {
                    spans.append(
                        CellSpan(
                            rowIndex: rowIndex,
                            text: fragment.text,
                            minX: fragment.minX,
                            maxX: fragment.maxX
                        )
                    )
                }
            }
            rowSpans.append(spans)
        }

        // 3. Assign cell spans into global columns while preventing two spans from the same row sharing a column.
        let allSpans = rowSpans.flatMap { $0 }.sorted { lhs, rhs in
            if lhs.minX != rhs.minX { return lhs.minX < rhs.minX }
            return lhs.maxX < rhs.maxX
        }

        var columns: [ColumnCluster] = []
        let mergeSlack = columnGap * 0.5

        for span in allSpans {
            var bestIndex: Int?
            var bestScore = -Double.infinity

            for (index, column) in columns.enumerated() {
                guard !column.rowIndices.contains(span.rowIndex) else { continue }

                let overlap = min(span.maxX, column.maxX) - max(span.minX, column.minX)
                let spanWidth = max(span.maxX - span.minX, 1)
                let columnWidth = max(column.maxX - column.minX, 1)

                if overlap >= 0 {
                    let unionWidth = max(max(span.maxX, column.maxX) - min(span.minX, column.minX), 1)
                    let iou = overlap / unionWidth
                    let coverage = overlap / min(spanWidth, columnWidth)
                    let score = 10.0 + iou + coverage
                    if score > bestScore {
                        bestScore = score
                        bestIndex = index
                    }
                } else {
                    let gap = -overlap
                    if gap < mergeSlack {
                        let score = 1.0 - (gap / max(mergeSlack, 1))
                        if score > bestScore {
                            bestScore = score
                            bestIndex = index
                        }
                    }
                }
            }

            if let bestIndex {
                columns[bestIndex].add(span)
            } else {
                columns.append(ColumnCluster(first: span))
            }
        }

        columns.sort { lhs, rhs in
            if lhs.anchorMinX != rhs.anchorMinX { return lhs.anchorMinX < rhs.anchorMinX }
            return lhs.minX < rhs.minX
        }

        // 4. Materialize rectangular grid.
        var grid = Array(repeating: Array(repeating: "", count: columns.count), count: rowSpans.count)
        for (colIndex, column) in columns.enumerated() {
            for span in column.spans {
                if grid[span.rowIndex][colIndex].isEmpty {
                    grid[span.rowIndex][colIndex] = span.text
                } else {
                    grid[span.rowIndex][colIndex] += " " + span.text
                }
            }
        }

        // Drop completely blank rows.
        grid.removeAll { row in
            row.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }

        guard !grid.isEmpty else { return [] }

        // 5. Optionally trim columns that are empty across every row.
        if options.trimEmptyColumns {
            let colCount = grid[0].count
            let nonEmptyColumns = (0..<colCount).filter { colIndex in
                grid.contains { !$0[colIndex].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            }
            if nonEmptyColumns.count != colCount {
                grid = grid.map { row in
                    nonEmptyColumns.map { row[$0] }
                }
            }
        }

        return grid.filter { !$0.isEmpty }
    }

    /// Extracts tables from every page of `url` off the main actor using native PDF text and optional Vision OCR.
    public static func extract(
        from url: URL,
        options: PDFTableExtractionOptions = PDFTableExtractionOptions()
    ) async throws -> PDFTableExtractionReport {
        let worker = Task.detached(priority: .userInitiated) { () throws -> PDFTableExtractionReport in
            try extractSync(from: url, options: options)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    /// Renders a single extracted table into CSV, TSV, JSON, or GitHub-flavored Markdown.
    public static func render(_ table: ExtractedPDFTable, format: PDFTableExportFormat) -> String {
        switch format {
        case .csv:
            renderCSV(table)
        case .tsv:
            renderTSV(table)
        case .json:
            renderJSON(table)
        case .markdown:
            renderMarkdown(table)
        }
    }

    /// Renders one or more extracted tables into CSV, TSV, JSON, or GitHub-flavored Markdown.
    public static func renderAll(_ tables: [ExtractedPDFTable], format: PDFTableExportFormat) -> String {
        guard !tables.isEmpty else {
            return format == .json ? "[]" : ""
        }
        if tables.count == 1 {
            return render(tables[0], format: format)
        }

        switch format {
        case .csv:
            return tables.map { renderCSV($0) }.joined(separator: "\n\n")
        case .tsv:
            return tables.map { renderTSV($0) }.joined(separator: "\n\n")
        case .json:
            return renderAllJSON(tables)
        case .markdown:
            return tables.map { table in
                "## \(table.title)\n\n" + renderMarkdown(table)
            }.joined(separator: "\n\n")
        }
    }

    /// Writes `content` to a hidden sibling `.partial-<uuid>` file and atomically moves it without overwriting.
    public static func writeExport(
        _ content: String,
        baseName: String,
        format: PDFTableExportFormat,
        into directory: URL
    ) throws -> URL {
        let accessed = directory.startAccessingSecurityScopedResource()
        defer { if accessed { directory.stopAccessingSecurityScopedResource() } }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let stem = sanitizedFileStem(from: baseName)
        let ext = format.fileExtension
        let partialURL = directory.appending(path: ".\(stem).partial-\(UUID().uuidString).\(ext)")
        defer { try? FileManager.default.removeItem(at: partialURL) }

        try Data(content.utf8).write(to: partialURL, options: [.atomic])

        for suffix in 1...maxCollisionAttempts {
            let candidateName =
                suffix == 1
                ? "\(stem).\(ext)"
                : "\(stem)-\(suffix).\(ext)"
            let candidateURL = directory.appending(path: candidateName)
            do {
                try AtomicOutput.moveWithoutReplacing(partialURL, to: candidateURL)
                return candidateURL
            } catch let error as POSIXError where error.code == .EEXIST {
                continue
            }
        }

        throw PDFTableExtractorError.outputCollisionLimitReached(stem)
    }

    // MARK: Extraction Pipeline

    private static func extractSync(
        from url: URL,
        options: PDFTableExtractionOptions
    ) throws -> PDFTableExtractionReport {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        try Task.checkCancellation()

        guard let document = PDFDocument(url: url) else {
            throw PDFTableExtractorError.unreadablePDF
        }
        if document.isLocked {
            throw PDFTableExtractorError.encryptedPDF
        }

        let pageCount = document.pageCount
        var tables: [ExtractedPDFTable] = []

        for pageIndex in 0..<pageCount {
            try Task.checkCancellation()

            let pageTable: ExtractedPDFTable? = try autoreleasepool {
                guard let page = document.page(at: pageIndex) else { return nil }
                return try extractTable(
                    from: page,
                    document: document,
                    pageIndex: pageIndex,
                    options: options
                )
            }

            if let pageTable {
                tables.append(pageTable)
            }
        }

        guard !tables.isEmpty else {
            throw PDFTableExtractorError.noTablesFound
        }

        return PDFTableExtractionReport(
            sourceURL: url,
            fileName: url.lastPathComponent,
            pageCount: pageCount,
            tables: tables
        )
    }

    private static func extractTable(
        from page: PDFPage,
        document: PDFDocument,
        pageIndex: Int,
        options: PDFTableExtractionOptions
    ) throws -> ExtractedPDFTable? {
        let rows: [[String]]
        let usedOCR: Bool

        switch options.mode {
        case .nativeText:
            let nativeFragments = extractNativeFragments(from: page, options: options)
            rows = clusterFragmentsIntoRows(nativeFragments, options: options)
            usedOCR = false

        case .visionOCR:
            try Task.checkCancellation()
            let ocrFragments = try extractVisionFragments(from: page, document: document, pageIndex: pageIndex)
            rows = clusterFragmentsIntoRows(ocrFragments, options: options)
            usedOCR = true

        case .auto:
            let nativeFragments = extractNativeFragments(from: page, options: options)
            let nativeRows = clusterFragmentsIntoRows(nativeFragments, options: options)
            let nativeColumns = nativeRows.map(\.count).max() ?? 0

            if nativeColumns >= 2 && !nativeRows.isEmpty {
                rows = nativeRows
                usedOCR = false
            } else {
                try Task.checkCancellation()
                var ocrRows: [[String]] = []
                do {
                    let ocrFragments = try extractVisionFragments(
                        from: page,
                        document: document,
                        pageIndex: pageIndex
                    )
                    ocrRows = clusterFragmentsIntoRows(ocrFragments, options: options)
                } catch let error as CancellationError {
                    throw error
                } catch {
                    if nativeRows.isEmpty {
                        throw error
                    }
                }

                let ocrColumns = ocrRows.map(\.count).max() ?? 0
                if !ocrRows.isEmpty && ocrColumns >= nativeColumns {
                    rows = ocrRows
                    usedOCR = true
                } else {
                    rows = nativeRows
                    usedOCR = false
                }
            }
        }

        guard !rows.isEmpty else { return nil }
        return ExtractedPDFTable(
            pageIndex: pageIndex,
            title: "Page \(pageIndex + 1)",
            rows: rows,
            firstRowIsHeader: options.firstRowIsHeader,
            usedOCR: usedOCR
        )
    }

    // MARK: Native PDFKit Fragment Extraction

    private static func extractNativeFragments(
        from page: PDFPage,
        options: PDFTableExtractionOptions
    ) -> [PDFTextFragment] {
        var fragments: [PDFTextFragment] = []

        if let text = page.string, !text.isEmpty {
            let nsText = text as NSString
            let fullRange = NSRange(location: 0, length: nsText.length)
            if let tokenRegex = try? NSRegularExpression(pattern: #"\S+"#, options: []) {
                let matches = tokenRegex.matches(in: text, options: [], range: fullRange)
                fragments.reserveCapacity(matches.count)

                for match in matches {
                    let range = match.range
                    let token = nsText.substring(with: range)
                    let selectionBounds = page.selection(for: range)?.bounds(for: page) ?? .null

                    let needsCharacterSplit =
                        selectionBounds.isNull
                        || selectionBounds.isEmpty
                        || (range.length > 1
                            && selectionBounds.height > 0
                            && selectionBounds.width > CGFloat(range.length) * selectionBounds.height * 1.5)

                    if needsCharacterSplit {
                        let split = splitTokenByCharacterBounds(
                            nsText: nsText,
                            range: range,
                            page: page,
                            options: options
                        )
                        if !split.isEmpty {
                            fragments.append(contentsOf: split)
                            continue
                        }
                    }

                    if !selectionBounds.isNull && !selectionBounds.isEmpty
                        && selectionBounds.width > 0 && selectionBounds.height > 0
                    {
                        fragments.append(
                            PDFTextFragment(
                                text: token,
                                minX: Double(selectionBounds.minX),
                                maxX: Double(selectionBounds.maxX),
                                midY: Double(selectionBounds.midY),
                                height: Double(selectionBounds.height)
                            )
                        )
                    }
                }
            }
        }

        if !fragments.isEmpty {
            return fragments
        }

        // Line-level fallback when page.string ranges are unavailable.
        let mediaBox = page.bounds(for: .mediaBox)
        guard let fullSelection = page.selection(for: mediaBox) else { return [] }
        for lineSelection in fullSelection.selectionsByLine() {
            let raw = (lineSelection.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { continue }
            let bounds = lineSelection.bounds(for: page)
            guard !bounds.isNull && !bounds.isEmpty && bounds.width > 0 && bounds.height > 0 else { continue }
            fragments.append(
                PDFTextFragment(
                    text: raw,
                    minX: Double(bounds.minX),
                    maxX: Double(bounds.maxX),
                    midY: Double(bounds.midY),
                    height: Double(bounds.height)
                )
            )
        }
        return fragments
    }

    private static func splitTokenByCharacterBounds(
        nsText: NSString,
        range: NSRange,
        page: PDFPage,
        options: PDFTableExtractionOptions
    ) -> [PDFTextFragment] {
        var results: [PDFTextFragment] = []
        var runStart: Int?
        var runRect = CGRect.null
        var lastRect = CGRect.null

        func flushRun(end: Int) {
            guard let start = runStart, end > start, !runRect.isNull, !runRect.isEmpty else { return }
            let text = nsText.substring(with: NSRange(location: start, length: end - start))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                results.append(
                    PDFTextFragment(
                        text: text,
                        minX: Double(runRect.minX),
                        maxX: Double(runRect.maxX),
                        midY: Double(runRect.midY),
                        height: Double(runRect.height)
                    )
                )
            }
            runStart = nil
            runRect = .null
            lastRect = .null
        }

        let upper = range.location + range.length
        for offset in range.location..<upper {
            let rect = page.characterBounds(at: offset)
            guard !rect.isNull && !rect.isEmpty && rect.width > 0 && rect.height > 0 else { continue }

            if runStart != nil, !lastRect.isNull {
                let horizontalGap = Double(rect.minX - lastRect.maxX)
                let verticalJump = abs(Double(rect.midY - lastRect.midY))
                if horizontalGap >= options.columnGapPoints || verticalJump > options.rowTolerancePoints {
                    flushRun(end: offset)
                }
            }

            if runStart == nil {
                runStart = offset
                runRect = rect
            } else {
                runRect = runRect.union(rect)
            }
            lastRect = rect
        }
        flushRun(end: upper)
        return results
    }

    // MARK: Vision OCR Fragment Extraction

    private static func extractVisionFragments(
        from page: PDFPage,
        document: PDFDocument,
        pageIndex: Int
    ) throws -> [PDFTextFragment] {
        guard let image = renderPDFPage(page, document: document, pageIndex: pageIndex) else {
            return []
        }

        try Task.checkCancellation()

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true

        let orientation = cgOrientation(forPDFRotation: page.rotation)
        let handler = VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:])
        try handler.perform([request])

        var mediaBox = page.bounds(for: .mediaBox)
        if mediaBox.isEmpty {
            mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        }
        let normalizedRotation = ((page.rotation % 360) + 360) % 360
        let pageSize =
            (normalizedRotation == 90 || normalizedRotation == 270)
            ? CGSize(width: mediaBox.height, height: mediaBox.width)
            : mediaBox.size

        var fragments: [PDFTextFragment] = []
        let observations = request.results ?? []

        for observation in observations {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let fullString = candidate.string
            guard !fullString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }

            let wordRanges = nonWhitespaceRanges(in: fullString)
            var addedWordFragments = false

            for wordRange in wordRanges {
                let word = String(fullString[wordRange])
                if let rectObservation = try? candidate.boundingBox(for: wordRange) {
                    let box = rectObservation.boundingBox
                    if !box.isNull && !box.isEmpty {
                        fragments.append(scaledVisionFragment(text: word, normalizedBox: box, pageSize: pageSize))
                        addedWordFragments = true
                    }
                }
            }

            if !addedWordFragments {
                let box = observation.boundingBox
                if !box.isNull && !box.isEmpty {
                    fragments.append(
                        scaledVisionFragment(
                            text: fullString.trimmingCharacters(in: .whitespacesAndNewlines),
                            normalizedBox: box,
                            pageSize: pageSize
                        )
                    )
                }
            }
        }

        return fragments
    }

    private static func scaledVisionFragment(
        text: String,
        normalizedBox: CGRect,
        pageSize: CGSize
    ) -> PDFTextFragment {
        PDFTextFragment(
            text: text,
            minX: Double(normalizedBox.minX * pageSize.width),
            maxX: Double(normalizedBox.maxX * pageSize.width),
            midY: Double(normalizedBox.midY * pageSize.height),
            height: Double(normalizedBox.height * pageSize.height)
        )
    }

    private static func nonWhitespaceRanges(in string: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var tokenStart: String.Index?
        var index = string.startIndex

        while index < string.endIndex {
            if string[index].isWhitespace {
                if let start = tokenStart {
                    ranges.append(start..<index)
                    tokenStart = nil
                }
            } else if tokenStart == nil {
                tokenStart = index
            }
            index = string.index(after: index)
        }
        if let start = tokenStart {
            ranges.append(start..<string.endIndex)
        }
        return ranges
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

    private static func cgOrientation(forPDFRotation rotation: Int) -> CGImagePropertyOrientation {
        let normalized = ((rotation % 360) + 360) % 360
        return switch normalized {
        case 90: .right
        case 180: .down
        case 270: .left
        default: .up
        }
    }

    // MARK: Format Renderers

    private static func normalizedRows(of table: ExtractedPDFTable) -> [[String]] {
        let count = table.columnCount
        guard count > 0 else { return [] }
        return table.rows.map { row in
            if row.count >= count {
                return Array(row.prefix(count))
            }
            return row + repeatElement("", count: count - row.count)
        }
    }

    private static func renderCSV(_ table: ExtractedPDFTable) -> String {
        normalizedRows(of: table)
            .map { row in row.map(escapeCSVField).joined(separator: ",") }
            .joined(separator: "\n")
    }

    private static func escapeCSVField(_ field: String) -> String {
        let needsQuotes = field.contains { character in
            character == "," || character == "\"" || character == "\n" || character == "\r"
        }
        guard needsQuotes else { return field }
        let escaped = field.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }

    private static func renderTSV(_ table: ExtractedPDFTable) -> String {
        normalizedRows(of: table)
            .map { row in row.map(escapeTSVField).joined(separator: "\t") }
            .joined(separator: "\n")
    }

    private static func escapeTSVField(_ field: String) -> String {
        field
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
    }

    private static func renderJSON(_ table: ExtractedPDFTable) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let payload = makeJSONPayload(for: table)
        guard let data = try? encoder.encode(payload), let text = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return text
    }

    private static func renderAllJSON(_ tables: [ExtractedPDFTable]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let entries = tables.map { table in
            MultiTableJSONEntry(
                pageIndex: table.pageIndex,
                title: table.title,
                usedOCR: table.usedOCR,
                rows: makeJSONPayload(for: table)
            )
        }
        guard let data = try? encoder.encode(entries), let text = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return text
    }

    private static func makeJSONPayload(for table: ExtractedPDFTable) -> JSONTablePayload {
        guard table.firstRowIsHeader else {
            return .arrays(normalizedRows(of: table))
        }

        let keys = uniqueJSONHeaders(from: table.headers)
        let objects: [[String: String]] = table.dataRows.map { row in
            var dict: [String: String] = [:]
            dict.reserveCapacity(keys.count)
            for (index, key) in keys.enumerated() {
                dict[key] = index < row.count ? row[index] : ""
            }
            return dict
        }
        return .objects(objects)
    }

    private static func uniqueJSONHeaders(from rawHeaders: [String]) -> [String] {
        var counts: [String: Int] = [:]
        var result: [String] = []
        result.reserveCapacity(rawHeaders.count)

        for (index, raw) in rawHeaders.enumerated() {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let base = trimmed.isEmpty ? "Column \(index + 1)" : trimmed
            let seenCount = counts[base, default: 0] + 1
            counts[base] = seenCount
            result.append(seenCount == 1 ? base : "\(base) \(seenCount)")
        }
        return result
    }

    private static func renderMarkdown(_ table: ExtractedPDFTable) -> String {
        let count = table.columnCount
        guard count > 0, !table.rows.isEmpty else { return "" }

        let headerCells = table.headers.map(escapeMarkdownCell)
        let separatorCells = Array(repeating: "---", count: count)
        var lines: [String] = [
            "| " + headerCells.joined(separator: " | ") + " |",
            "| " + separatorCells.joined(separator: " | ") + " |",
        ]
        for row in table.dataRows {
            let cells = row.map(escapeMarkdownCell)
            lines.append("| " + cells.joined(separator: " | ") + " |")
        }
        return lines.joined(separator: "\n")
    }

    private static func escapeMarkdownCell(_ cell: String) -> String {
        cell
            .replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }

    private static func sanitizedFileStem(from baseName: String) -> String {
        let raw = URL(filePath: baseName).deletingPathExtension().lastPathComponent
        let cleaned =
            raw
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." {
            return "extracted-table"
        }
        return cleaned
    }
}

// MARK: Internal Clustering & JSON Helpers

private struct CellSpan {
    let rowIndex: Int
    var text: String
    var minX: Double
    var maxX: Double
}

private struct ColumnCluster {
    var spans: [CellSpan]
    var rowIndices: Set<Int>
    var minX: Double
    var maxX: Double

    init(first: CellSpan) {
        self.spans = [first]
        self.rowIndices = [first.rowIndex]
        self.minX = first.minX
        self.maxX = first.maxX
    }

    var anchorMinX: Double {
        let sorted = spans.map(\.minX).sorted()
        return sorted[sorted.count / 2]
    }

    mutating func add(_ span: CellSpan) {
        spans.append(span)
        rowIndices.insert(span.rowIndex)
        minX = min(minX, span.minX)
        maxX = max(maxX, span.maxX)
    }
}

private enum JSONTablePayload: Encodable {
    case objects([[String: String]])
    case arrays([[String]])

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .objects(let records):
            try container.encode(records)
        case .arrays(let matrix):
            try container.encode(matrix)
        }
    }
}

private struct MultiTableJSONEntry: Encodable {
    let pageIndex: Int
    let title: String
    let usedOCR: Bool
    let rows: JSONTablePayload
}
