import Foundation
import MediaEngine
import UniformTypeIdentifiers

/// Supported tabular file and export formats in the structured data studio.
public enum DataTableFormat: String, CaseIterable, Identifiable, Sendable {
    case csv
    case tsv
    case json
    case markdown

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .csv: "CSV"
        case .tsv: "TSV"
        case .json: "JSON"
        case .markdown: "Markdown"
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

/// Inferred dominant value type for a table column.
public enum DataTableColumnKind: String, Equatable, Sendable {
    case number
    case boolean
    case date
    case text
    case empty

    public var title: String {
        switch self {
        case .number: "Number"
        case .boolean: "Boolean"
        case .date: "Date"
        case .text: "Text"
        case .empty: "Empty"
        }
    }
}

/// Summary statistics computed for one column of a loaded table.
public struct DataTableColumnStats: Identifiable, Equatable, Sendable {
    public let id: Int
    public let name: String
    public let kind: DataTableColumnKind
    public let nonEmptyCount: Int
    public let uniqueCount: Int
    public let numericMin: Double?
    public let numericMax: Double?
    public let numericSum: Double?
    public let numericMean: Double?

    public init(
        id: Int,
        name: String,
        kind: DataTableColumnKind,
        nonEmptyCount: Int,
        uniqueCount: Int,
        numericMin: Double? = nil,
        numericMax: Double? = nil,
        numericSum: Double? = nil,
        numericMean: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.nonEmptyCount = nonEmptyCount
        self.uniqueCount = uniqueCount
        self.numericMin = numericMin
        self.numericMax = numericMax
        self.numericSum = numericSum
        self.numericMean = numericMean
    }
}

/// Parsed tabular dataset with detected format and per-column profile statistics.
public struct DataTableDocument: Equatable, Sendable {
    public let sourceURL: URL?
    public let fileName: String
    public let detectedFormat: DataTableFormat
    public let headers: [String]
    public let rows: [[String]]
    public let columnStats: [DataTableColumnStats]

    public init(
        sourceURL: URL?,
        fileName: String,
        detectedFormat: DataTableFormat,
        headers: [String],
        rows: [[String]],
        columnStats: [DataTableColumnStats]
    ) {
        self.sourceURL = sourceURL
        self.fileName = fileName
        self.detectedFormat = detectedFormat
        self.headers = headers
        self.rows = rows
        self.columnStats = columnStats
    }

    public var rowCount: Int { rows.count }

    public var columnCount: Int { headers.count }
}

/// Sort direction applied to a selected table column.
public enum DataTableSortDirection: String, Equatable, Sendable {
    case ascending
    case descending
}

/// Errors thrown while loading, parsing, or exporting tabular datasets.
public enum DataTableStudioError: LocalizedError, Equatable, Sendable {
    case unreadableFile
    case emptyContent
    case invalidJSONStructure
    case outputCollisionLimitReached(String)

    public var errorDescription: String? {
        switch self {
        case .unreadableFile:
            "The selected file could not be read as text."
        case .emptyContent:
            "The file contains no tabular data."
        case .invalidJSONStructure:
            "Expected a JSON array of objects or a JSON array of row arrays."
        case .outputCollisionLimitReached(let fileName):
            "Could not find an unused output name for \"\(fileName)\"."
        }
    }
}

/// Pure-Swift offline CSV/TSV/JSON parser, column profiler, sorter, renderer, and atomic exporter.
public enum DataTableStudioService: Sendable {
    private static let maxJSONNestingDepth = 128
    private static let maxCollisionAttempts = 10_000

    // MARK: - CSV / TSV Parsing (RFC-4180)

    /// Parses RFC-4180 delimited text handling quoted delimiters, escaped `""`, CRLF/LF, and multiline cells.
    public static func parseCSV(
        _ text: String,
        delimiter: Character = ","
    ) -> (headers: [String], rows: [[String]]) {
        var cleaned = text
        if cleaned.hasPrefix("\u{FEFF}") {
            cleaned.removeFirst()
        }
        guard !cleaned.isEmpty else { return ([], []) }

        let chars = Array(cleaned)
        var records: [[String]] = []
        var currentRow: [String] = []
        var currentField = ""
        var inQuotes = false
        var fieldStarted = false
        var index = 0

        while index < chars.count {
            let ch = chars[index]
            if inQuotes {
                if ch == "\"" {
                    if index + 1 < chars.count && chars[index + 1] == "\"" {
                        currentField.append("\"")
                        index += 2
                    } else {
                        inQuotes = false
                        index += 1
                    }
                } else if ch == "\r\n" || ch == "\r" {
                    currentField.append("\n")
                    index += 1
                } else {
                    currentField.append(ch)
                    index += 1
                }
            } else {
                if ch == "\"" && !fieldStarted {
                    inQuotes = true
                    fieldStarted = true
                    index += 1
                } else if ch == delimiter {
                    currentRow.append(currentField)
                    currentField = ""
                    fieldStarted = false
                    index += 1
                } else if ch == "\r\n" || ch == "\n" || ch == "\r" {
                    currentRow.append(currentField)
                    records.append(currentRow)
                    currentRow = []
                    currentField = ""
                    fieldStarted = false
                    index += 1
                } else {
                    currentField.append(ch)
                    fieldStarted = true
                    index += 1
                }
            }
        }

        if fieldStarted || !currentRow.isEmpty {
            currentRow.append(currentField)
            records.append(currentRow)
        }

        while let last = records.last, last.count == 1 && last[0].isEmpty {
            records.removeLast()
        }

        guard let rawHeaders = records.first else { return ([], []) }
        let rawRows = Array(records.dropFirst())
        return normalizeTable(headers: rawHeaders, rows: rawRows)
    }

    // MARK: - JSON Parsing (Deterministic Column Order)

    /// Parses a JSON array of objects (preserving deterministic first-seen column order) or array of arrays.
    public static func parseJSON(_ data: Data) throws -> (headers: [String], rows: [[String]]) {
        guard !data.isEmpty else { throw DataTableStudioError.emptyContent }

        var bytes = Array(data)
        if bytes.count >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF {
            bytes.removeFirst(3)
        }

        var parser = OrderedJSONParser(bytes: bytes)
        parser.skipWhitespace()
        if parser.isAtEnd {
            throw DataTableStudioError.emptyContent
        }

        let root = try parser.parseRoot()
        guard case .array(let elements) = root else {
            throw DataTableStudioError.invalidJSONStructure
        }
        guard !elements.isEmpty else {
            throw DataTableStudioError.emptyContent
        }

        if elements.allSatisfy({ if case .object = $0 { true } else { false } }) {
            var headers: [String] = []
            var seenHeaders: Set<String> = []

            for element in elements {
                guard case .object(let pairs) = element else { continue }
                for (key, _) in pairs where seenHeaders.insert(key).inserted {
                    headers.append(key)
                }
            }
            guard !headers.isEmpty else {
                throw DataTableStudioError.emptyContent
            }

            var rows: [[String]] = []
            rows.reserveCapacity(elements.count)
            for element in elements {
                guard case .object(let pairs) = element else { continue }
                var lookup: [String: JSONValue] = [:]
                lookup.reserveCapacity(pairs.count)
                for (key, value) in pairs {
                    lookup[key] = value
                }
                let row = headers.map { key in
                    lookup[key].map(stringifyJSONValue) ?? ""
                }
                rows.append(row)
            }
            return (headers, rows)
        }

        if elements.allSatisfy({ if case .array = $0 { true } else { false } }) {
            guard case .array(let firstRowValues) = elements[0], !firstRowValues.isEmpty else {
                throw DataTableStudioError.emptyContent
            }
            let rawHeaders = firstRowValues.map(stringifyJSONValue)
            var rawRows: [[String]] = []
            rawRows.reserveCapacity(max(0, elements.count - 1))
            for element in elements.dropFirst() {
                guard case .array(let values) = element else { continue }
                rawRows.append(values.map(stringifyJSONValue))
            }
            return normalizeTable(headers: rawHeaders, rows: rawRows)
        }

        throw DataTableStudioError.invalidJSONStructure
    }

    // MARK: - Format Detection

    /// Detects the tabular format from the file extension first, falling back to inspecting sample content.
    public static func detectFormat(url: URL, sample: String) -> DataTableFormat {
        switch url.pathExtension.lowercased() {
        case "csv":
            return .csv
        case "tsv", "tab":
            return .tsv
        case "json":
            return .json
        case "md", "markdown":
            return .markdown
        default:
            break
        }

        var trimmed = sample
        if trimmed.hasPrefix("\u{FEFF}") {
            trimmed.removeFirst()
        }
        trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("[") || trimmed.hasPrefix("{") {
            return .json
        }

        let lines = trimmed
            .split(whereSeparator: { $0.isNewline })
            .prefix(5)
            .map(String.init)

        if let firstLine = lines.first,
            firstLine.trimmingCharacters(in: .whitespaces).hasPrefix("|"),
            lines.count >= 2,
            isMarkdownSeparatorLine(lines[1])
        {
            return .markdown
        }

        var tabCount = 0
        var commaCount = 0
        for line in lines {
            var inQuotes = false
            for ch in line {
                if ch == "\"" {
                    inQuotes.toggle()
                } else if !inQuotes {
                    if ch == "\t" {
                        tabCount += 1
                    } else if ch == "," {
                        commaCount += 1
                    }
                }
            }
        }

        if tabCount > 0 && tabCount >= commaCount {
            return .tsv
        }
        return .csv
    }

    // MARK: - Column Profiling

    /// Infers column kinds and computes non-empty counts, unique counts, and numeric summaries per column.
    public static func computeColumnStats(
        headers: [String],
        rows: [[String]]
    ) -> [DataTableColumnStats] {
        headers.enumerated().map { colIndex, name in
            var nonEmptyCount = 0
            var uniqueValues: Set<String> = []
            var numericValues: [Double] = []
            var booleanCount = 0
            var dateCount = 0
            var allNumeric = true
            var allBoolean = true
            var allDate = true

            for row in rows {
                let raw = colIndex < row.count ? row[colIndex] : ""
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }

                nonEmptyCount += 1
                uniqueValues.insert(trimmed)

                if allNumeric {
                    if let number = parseFiniteNumber(trimmed) {
                        numericValues.append(number)
                    } else {
                        allNumeric = false
                    }
                }

                if allBoolean {
                    if isBooleanToken(trimmed) {
                        booleanCount += 1
                    } else {
                        allBoolean = false
                    }
                }

                if allDate {
                    if isISODateToken(trimmed) {
                        dateCount += 1
                    } else {
                        allDate = false
                    }
                }
            }

            let kind: DataTableColumnKind
            if nonEmptyCount == 0 {
                kind = .empty
            } else if allNumeric && numericValues.count == nonEmptyCount {
                kind = .number
            } else if allBoolean && booleanCount == nonEmptyCount {
                kind = .boolean
            } else if allDate && dateCount == nonEmptyCount {
                kind = .date
            } else {
                kind = .text
            }

            if kind == .number, let minValue = numericValues.min(), let maxValue = numericValues.max() {
                let sum = numericValues.reduce(0, +)
                let mean = sum / Double(numericValues.count)
                return DataTableColumnStats(
                    id: colIndex,
                    name: name,
                    kind: kind,
                    nonEmptyCount: nonEmptyCount,
                    uniqueCount: uniqueValues.count,
                    numericMin: minValue,
                    numericMax: maxValue,
                    numericSum: sum,
                    numericMean: mean
                )
            }

            return DataTableColumnStats(
                id: colIndex,
                name: name,
                kind: kind,
                nonEmptyCount: nonEmptyCount,
                uniqueCount: uniqueValues.count
            )
        }
    }

    // MARK: - Filtering & Sorting

    /// Filters rows case-insensitively across all cells and optionally sorts by one column (numeric-aware).
    public static func filterAndSort(
        rows: [[String]],
        query: String,
        sortColumn: Int?,
        direction: DataTableSortDirection
    ) -> [[String]] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered: [[String]]
        if trimmedQuery.isEmpty {
            filtered = rows
        } else {
            filtered = rows.filter { row in
                row.contains { cell in
                    cell.localizedCaseInsensitiveContains(trimmedQuery)
                }
            }
        }

        guard let col = sortColumn, col >= 0 else {
            return filtered
        }

        return filtered.sorted { lhs, rhs in
            let leftText = col < lhs.count ? lhs[col].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let rightText = col < rhs.count ? rhs[col].trimmingCharacters(in: .whitespacesAndNewlines) : ""

            if leftText.isEmpty && rightText.isEmpty {
                return false
            }
            if leftText.isEmpty {
                return false
            }
            if rightText.isEmpty {
                return true
            }

            let leftNumber = parseFiniteNumber(leftText)
            let rightNumber = parseFiniteNumber(rightText)

            switch (leftNumber, rightNumber) {
            case (.some(let lNum), .some(let rNum)):
                if lNum != rNum {
                    return direction == .ascending ? (lNum < rNum) : (lNum > rNum)
                }
                return false
            case (.some, .none):
                return direction == .ascending
            case (.none, .some):
                return direction == .descending
            case (.none, .none):
                let order = leftText.localizedCaseInsensitiveCompare(rightText)
                switch order {
                case .orderedAscending:
                    return direction == .ascending
                case .orderedDescending:
                    return direction == .descending
                case .orderedSame:
                    return false
                }
            }
        }
    }

    // MARK: - Rendering

    /// Renders tabular headers and rows into CSV, TSV, pretty sorted-keys JSON, or a GFM Markdown table.
    public static func render(
        headers: [String],
        rows: [[String]],
        format: DataTableFormat
    ) -> String {
        switch format {
        case .csv:
            return renderDelimited(headers: headers, rows: rows, delimiter: ",")
        case .tsv:
            return renderDelimited(headers: headers, rows: rows, delimiter: "\t")
        case .json:
            return renderJSON(headers: headers, rows: rows)
        case .markdown:
            return renderMarkdown(headers: headers, rows: rows)
        }
    }

    // MARK: - Async Off-Main File I/O

    /// Loads and profiles a tabular file off the main actor.
    @concurrent
    public static func load(from url: URL) async throws -> DataTableDocument {
        try Task.checkCancellation()
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw DataTableStudioError.unreadableFile
        }
        try Task.checkCancellation()

        guard !data.isEmpty else {
            throw DataTableStudioError.emptyContent
        }

        guard let text = decodeText(from: data) else {
            throw DataTableStudioError.unreadableFile
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DataTableStudioError.emptyContent
        }

        let sample = String(text.prefix(4096))
        let format = detectFormat(url: url, sample: sample)
        try Task.checkCancellation()

        let parsed: (headers: [String], rows: [[String]])
        switch format {
        case .csv:
            parsed = parseCSV(text, delimiter: ",")
        case .tsv:
            parsed = parseCSV(text, delimiter: "\t")
        case .json:
            parsed = try parseJSON(data)
        case .markdown:
            parsed = parseMarkdownTable(text)
        }

        guard !parsed.headers.isEmpty else {
            throw DataTableStudioError.emptyContent
        }
        try Task.checkCancellation()

        let stats = computeColumnStats(headers: parsed.headers, rows: parsed.rows)
        return DataTableDocument(
            sourceURL: url,
            fileName: url.lastPathComponent,
            detectedFormat: format,
            headers: parsed.headers,
            rows: parsed.rows,
            columnStats: stats
        )
    }

    /// Renders and writes a table atomically via `.partial-<uuid>` and `AtomicOutput.moveWithoutReplacing`.
    @concurrent
    public static func writeExport(
        headers: [String],
        rows: [[String]],
        baseName: String,
        format: DataTableFormat,
        into directory: URL
    ) async throws -> URL {
        try Task.checkCancellation()
        guard !headers.isEmpty else {
            throw DataTableStudioError.emptyContent
        }

        let accessed = directory.startAccessingSecurityScopedResource()
        defer { if accessed { directory.stopAccessingSecurityScopedResource() } }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let rendered = render(headers: headers, rows: rows, format: format)
        let payload = Data(rendered.utf8)
        try Task.checkCancellation()

        let stem = sanitizeBaseName(baseName, fileExtension: format.fileExtension)
        let initialName = "\(stem).\(format.fileExtension)"
        let partialURL = directory.appending(path: ".\(initialName).partial-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: partialURL) }

        try payload.write(to: partialURL)
        try Task.checkCancellation()

        for attempt in 1...maxCollisionAttempts {
            let candidateName =
                attempt == 1
                ? initialName
                : "\(stem)-\(attempt).\(format.fileExtension)"
            let candidateURL = directory.appending(path: candidateName)
            do {
                try AtomicOutput.moveWithoutReplacing(partialURL, to: candidateURL)
                return candidateURL
            } catch let posix as POSIXError where posix.code == .EEXIST {
                continue
            }
        }

        throw DataTableStudioError.outputCollisionLimitReached(initialName)
    }

    // MARK: - Private Helpers

    private static func normalizeTable(
        headers: [String],
        rows: [[String]]
    ) -> (headers: [String], rows: [[String]]) {
        guard !headers.isEmpty else { return ([], []) }

        let maxRowWidth = rows.reduce(headers.count) { max($0, $1.count) }
        var normalizedHeaders = headers
        if normalizedHeaders.count < maxRowWidth {
            for col in normalizedHeaders.count..<maxRowWidth {
                normalizedHeaders.append("Column \(col + 1)")
            }
        }

        let normalizedRows = rows.map { row in
            if row.count == maxRowWidth {
                return row
            }
            var padded = row
            padded.append(contentsOf: repeatElement("", count: maxRowWidth - row.count))
            return padded
        }

        return (normalizedHeaders, normalizedRows)
    }

    private static func decodeText(from data: Data) -> String? {
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        if let utf16 = String(data: data, encoding: .utf16) {
            return utf16
        }
        return String(data: data, encoding: .isoLatin1)
    }

    private static func parseFiniteNumber(_ text: String) -> Double? {
        guard let value = Double(text), value.isFinite else { return nil }
        return value
    }

    private static func isBooleanToken(_ text: String) -> Bool {
        switch text.lowercased() {
        case "true", "false", "yes", "no":
            true
        default:
            false
        }
    }

    private static func isISODateToken(_ text: String) -> Bool {
        let ascii = Array(text.utf8)
        guard ascii.count >= 10 else { return false }
        guard ascii[4] == UInt8(ascii: "-"), ascii[7] == UInt8(ascii: "-") else { return false }

        let digitIndices = [0, 1, 2, 3, 5, 6, 8, 9]
        for idx in digitIndices {
            guard ascii[idx] >= UInt8(ascii: "0"), ascii[idx] <= UInt8(ascii: "9") else {
                return false
            }
        }

        let month = Int(ascii[5] - 48) * 10 + Int(ascii[6] - 48)
        let day = Int(ascii[8] - 48) * 10 + Int(ascii[9] - 48)
        guard (1...12).contains(month), (1...31).contains(day) else { return false }

        if ascii.count == 10 {
            return true
        }
        let separator = ascii[10]
        guard separator == UInt8(ascii: "T") || separator == UInt8(ascii: "t") || separator == UInt8(ascii: " ") else {
            return false
        }
        guard ascii.count >= 16, ascii[13] == UInt8(ascii: ":") else { return false }
        for idx in [11, 12, 14, 15] {
            guard ascii[idx] >= UInt8(ascii: "0"), ascii[idx] <= UInt8(ascii: "9") else {
                return false
            }
        }
        return true
    }

    private static func isMarkdownSeparatorLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("-") else { return false }
        let allowed: Set<Character> = ["|", "-", ":", " ", "\t"]
        return !trimmed.isEmpty && trimmed.allSatisfy { allowed.contains($0) }
    }

    private static func parseMarkdownTable(_ text: String) -> (headers: [String], rows: [[String]]) {
        var cleaned = text
        if cleaned.hasPrefix("\u{FEFF}") {
            cleaned.removeFirst()
        }
        let lines = cleaned
            .split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        guard lines.count >= 2, lines[0].contains("|"), isMarkdownSeparatorLine(lines[1]) else {
            return parseCSV(text, delimiter: ",")
        }

        let rawHeaders = splitMarkdownRow(lines[0])
        var rawRows: [[String]] = []
        for line in lines.dropFirst(2) {
            guard line.contains("|") else { continue }
            rawRows.append(splitMarkdownRow(line))
        }
        return normalizeTable(headers: rawHeaders, rows: rawRows)
    }

    private static func splitMarkdownRow(_ line: String) -> [String] {
        var body = line
        if body.hasPrefix("|") {
            body.removeFirst()
        }
        if body.hasSuffix("|") && !body.hasSuffix("\\|") {
            body.removeLast()
        }

        var cells: [String] = []
        var current = ""
        let chars = Array(body)
        var index = 0
        while index < chars.count {
            let ch = chars[index]
            if ch == "\\" && index + 1 < chars.count && chars[index + 1] == "|" {
                current.append("|")
                index += 2
            } else if ch == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
                index += 1
            } else {
                current.append(ch)
                index += 1
            }
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func renderDelimited(
        headers: [String],
        rows: [[String]],
        delimiter: Character
    ) -> String {
        guard !headers.isEmpty else { return "" }
        let sep = String(delimiter)
        var lines: [String] = []
        lines.reserveCapacity(rows.count + 1)
        lines.append(headers.map { escapeDelimitedCell($0, delimiter: delimiter) }.joined(separator: sep))

        for row in rows {
            var cells: [String] = []
            cells.reserveCapacity(headers.count)
            for col in 0..<headers.count {
                let value = col < row.count ? row[col] : ""
                cells.append(escapeDelimitedCell(value, delimiter: delimiter))
            }
            lines.append(cells.joined(separator: sep))
        }
        return lines.joined(separator: "\n")
    }

    private static func escapeDelimitedCell(_ value: String, delimiter: Character) -> String {
        let needsQuoting = value.contains { ch in
            ch == delimiter || ch == "\"" || ch == "\n" || ch == "\r" || ch == "\r\n"
        }
        guard needsQuoting else { return value }
        let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }

    private static func renderJSON(headers: [String], rows: [[String]]) -> String {
        guard !headers.isEmpty else { return "[]" }

        let keys = deduplicatedKeys(from: headers)
        let objects: [[String: String]] = rows.map { row in
            var dict: [String: String] = [:]
            dict.reserveCapacity(keys.count)
            for (index, key) in keys.enumerated() {
                dict[key] = index < row.count ? row[index] : ""
            }
            return dict
        }

        let options: JSONSerialization.WritingOptions = [
            .prettyPrinted,
            .sortedKeys,
            .withoutEscapingSlashes,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: objects, options: options),
            let text = String(data: data, encoding: .utf8)
        else {
            return "[]"
        }
        return text
    }

    private static func deduplicatedKeys(from headers: [String]) -> [String] {
        var used: Set<String> = []
        var result: [String] = []
        result.reserveCapacity(headers.count)

        for (index, rawHeader) in headers.enumerated() {
            let trimmed = rawHeader.trimmingCharacters(in: .whitespacesAndNewlines)
            let base = trimmed.isEmpty ? "column_\(index + 1)" : rawHeader
            if used.insert(base).inserted {
                result.append(base)
            } else {
                var suffix = 2
                while !used.insert("\(base)_\(suffix)").inserted {
                    suffix += 1
                }
                result.append("\(base)_\(suffix)")
            }
        }
        return result
    }

    private static func renderMarkdown(headers: [String], rows: [[String]]) -> String {
        guard !headers.isEmpty else { return "" }

        var lines: [String] = []
        lines.reserveCapacity(rows.count + 2)
        lines.append("| " + headers.map(escapeMarkdownCell).joined(separator: " | ") + " |")
        lines.append("| " + repeatElement("---", count: headers.count).joined(separator: " | ") + " |")

        for row in rows {
            var cells: [String] = []
            cells.reserveCapacity(headers.count)
            for col in 0..<headers.count {
                let value = col < row.count ? row[col] : ""
                cells.append(escapeMarkdownCell(value))
            }
            lines.append("| " + cells.joined(separator: " | ") + " |")
        }
        return lines.joined(separator: "\n")
    }

    private static func escapeMarkdownCell(_ value: String) -> String {
        value
            .replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\r\n", with: "<br>")
            .replacingOccurrences(of: "\n", with: "<br>")
            .replacingOccurrences(of: "\r", with: "<br>")
    }

    private static func sanitizeBaseName(_ rawName: String, fileExtension: String) -> String {
        var cleaned = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned = cleaned.replacingOccurrences(of: "/", with: "-")
        cleaned = cleaned.replacingOccurrences(of: "\\", with: "-")
        cleaned = cleaned.replacingOccurrences(of: ":", with: "-")
        while cleaned.hasPrefix(".") {
            cleaned.removeFirst()
        }
        let suffix = ".\(fileExtension.lowercased())"
        if cleaned.lowercased().hasSuffix(suffix) && cleaned.count > suffix.count {
            cleaned.removeLast(suffix.count)
        }
        let finalStem = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        return finalStem.isEmpty ? "table" : finalStem
    }

    // MARK: - Ordered RFC-8259 JSON Parser

    private enum JSONValue: Sendable {
        case object([(String, JSONValue)])
        case array([JSONValue])
        case string(String)
        case number(String)
        case bool(Bool)
        case null
    }

    private static func stringifyJSONValue(_ value: JSONValue) -> String {
        switch value {
        case .string(let text):
            return text
        case .number(let raw):
            return raw
        case .bool(let flag):
            return flag ? "true" : "false"
        case .null:
            return ""
        case .array, .object:
            return encodeCompactJSON(value)
        }
    }

    private static func encodeCompactJSON(_ value: JSONValue) -> String {
        switch value {
        case .null:
            return "null"
        case .bool(let flag):
            return flag ? "true" : "false"
        case .number(let raw):
            return raw
        case .string(let text):
            return quoteJSONString(text)
        case .array(let elements):
            return "[" + elements.map(encodeCompactJSON).joined(separator: ",") + "]"
        case .object(let pairs):
            let body = pairs.map { key, val in
                "\(quoteJSONString(key)):\(encodeCompactJSON(val))"
            }.joined(separator: ",")
            return "{\(body)}"
        }
    }

    private static func quoteJSONString(_ text: String) -> String {
        var result = "\""
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x22: result += "\\\""
            case 0x5C: result += "\\\\"
            case 0x08: result += "\\b"
            case 0x0C: result += "\\f"
            case 0x0A: result += "\\n"
            case 0x0D: result += "\\r"
            case 0x09: result += "\\t"
            case 0x00..<0x20:
                let hex = String(scalar.value, radix: 16)
                let padded = String(repeating: "0", count: max(0, 4 - hex.count)) + hex
                result += "\\u\(padded)"
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        result.append("\"")
        return result
    }

    private struct OrderedJSONParser {
        let bytes: [UInt8]
        var offset = 0

        var isAtEnd: Bool { offset >= bytes.count }

        mutating func skipWhitespace() {
            while offset < bytes.count {
                switch bytes[offset] {
                case 0x20, 0x09, 0x0A, 0x0D:
                    offset += 1
                default:
                    return
                }
            }
        }

        mutating func parseRoot() throws -> JSONValue {
            skipWhitespace()
            let value = try parseValue(depth: 0)
            skipWhitespace()
            guard isAtEnd else { throw DataTableStudioError.invalidJSONStructure }
            return value
        }

        private mutating func parseValue(depth: Int) throws -> JSONValue {
            guard depth < DataTableStudioService.maxJSONNestingDepth else {
                throw DataTableStudioError.invalidJSONStructure
            }
            skipWhitespace()
            guard offset < bytes.count else {
                throw DataTableStudioError.invalidJSONStructure
            }

            switch bytes[offset] {
            case UInt8(ascii: "{"):
                return try parseObject(depth: depth + 1)
            case UInt8(ascii: "["):
                return try parseArray(depth: depth + 1)
            case UInt8(ascii: "\""):
                return .string(try parseString())
            case UInt8(ascii: "t"):
                try expectLiteral("true")
                return .bool(true)
            case UInt8(ascii: "f"):
                try expectLiteral("false")
                return .bool(false)
            case UInt8(ascii: "n"):
                try expectLiteral("null")
                return .null
            case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"):
                return .number(try parseNumber())
            default:
                throw DataTableStudioError.invalidJSONStructure
            }
        }

        private mutating func parseObject(depth: Int) throws -> JSONValue {
            offset += 1  // skip '{'
            skipWhitespace()
            var pairs: [(String, JSONValue)] = []
            if offset < bytes.count && bytes[offset] == UInt8(ascii: "}") {
                offset += 1
                return .object(pairs)
            }

            while true {
                skipWhitespace()
                guard offset < bytes.count && bytes[offset] == UInt8(ascii: "\"") else {
                    throw DataTableStudioError.invalidJSONStructure
                }
                let key = try parseString()
                skipWhitespace()
                guard offset < bytes.count && bytes[offset] == UInt8(ascii: ":") else {
                    throw DataTableStudioError.invalidJSONStructure
                }
                offset += 1
                let value = try parseValue(depth: depth)
                pairs.append((key, value))

                skipWhitespace()
                guard offset < bytes.count else {
                    throw DataTableStudioError.invalidJSONStructure
                }
                if bytes[offset] == UInt8(ascii: ",") {
                    offset += 1
                    continue
                }
                if bytes[offset] == UInt8(ascii: "}") {
                    offset += 1
                    return .object(pairs)
                }
                throw DataTableStudioError.invalidJSONStructure
            }
        }

        private mutating func parseArray(depth: Int) throws -> JSONValue {
            offset += 1  // skip '['
            skipWhitespace()
            var items: [JSONValue] = []
            if offset < bytes.count && bytes[offset] == UInt8(ascii: "]") {
                offset += 1
                return .array(items)
            }

            while true {
                let item = try parseValue(depth: depth)
                items.append(item)
                skipWhitespace()
                guard offset < bytes.count else {
                    throw DataTableStudioError.invalidJSONStructure
                }
                if bytes[offset] == UInt8(ascii: ",") {
                    offset += 1
                    continue
                }
                if bytes[offset] == UInt8(ascii: "]") {
                    offset += 1
                    return .array(items)
                }
                throw DataTableStudioError.invalidJSONStructure
            }
        }

        private mutating func parseString() throws -> String {
            offset += 1  // skip opening '"'
            var output: [UInt8] = []

            while offset < bytes.count {
                let byte = bytes[offset]
                if byte == UInt8(ascii: "\"") {
                    offset += 1
                    guard let decoded = String(bytes: output, encoding: .utf8) else {
                        throw DataTableStudioError.invalidJSONStructure
                    }
                    return decoded
                }
                if byte < 0x20 {
                    throw DataTableStudioError.invalidJSONStructure
                }
                if byte == UInt8(ascii: "\\") {
                    offset += 1
                    guard offset < bytes.count else {
                        throw DataTableStudioError.invalidJSONStructure
                    }
                    let esc = bytes[offset]
                    offset += 1
                    switch esc {
                    case UInt8(ascii: "\""): output.append(UInt8(ascii: "\""))
                    case UInt8(ascii: "\\"): output.append(UInt8(ascii: "\\"))
                    case UInt8(ascii: "/"): output.append(UInt8(ascii: "/"))
                    case UInt8(ascii: "b"): output.append(0x08)
                    case UInt8(ascii: "f"): output.append(0x0C)
                    case UInt8(ascii: "n"): output.append(0x0A)
                    case UInt8(ascii: "r"): output.append(0x0D)
                    case UInt8(ascii: "t"): output.append(0x09)
                    case UInt8(ascii: "u"):
                        let scalar = try parseUnicodeEscape()
                        output.append(contentsOf: String(scalar).utf8)
                    default:
                        throw DataTableStudioError.invalidJSONStructure
                    }
                } else {
                    output.append(byte)
                    offset += 1
                }
            }
            throw DataTableStudioError.invalidJSONStructure
        }

        private mutating func parseUnicodeEscape() throws -> Unicode.Scalar {
            let firstUnit = try parseHex4()
            if (0xD800...0xDBFF).contains(firstUnit) {
                guard offset + 1 < bytes.count,
                    bytes[offset] == UInt8(ascii: "\\"),
                    bytes[offset + 1] == UInt8(ascii: "u")
                else {
                    throw DataTableStudioError.invalidJSONStructure
                }
                offset += 2
                let secondUnit = try parseHex4()
                guard (0xDC00...0xDFFF).contains(secondUnit) else {
                    throw DataTableStudioError.invalidJSONStructure
                }
                let codePoint = 0x10000 + ((firstUnit - 0xD800) << 10) + (secondUnit - 0xDC00)
                guard let scalar = Unicode.Scalar(codePoint) else {
                    throw DataTableStudioError.invalidJSONStructure
                }
                return scalar
            }
            guard let scalar = Unicode.Scalar(firstUnit) else {
                throw DataTableStudioError.invalidJSONStructure
            }
            return scalar
        }

        private mutating func parseHex4() throws -> UInt32 {
            guard offset + 4 <= bytes.count else {
                throw DataTableStudioError.invalidJSONStructure
            }
            var value: UInt32 = 0
            for _ in 0..<4 {
                let byte = bytes[offset]
                offset += 1
                let digit: UInt32
                switch byte {
                case UInt8(ascii: "0")...UInt8(ascii: "9"):
                    digit = UInt32(byte - UInt8(ascii: "0"))
                case UInt8(ascii: "a")...UInt8(ascii: "f"):
                    digit = UInt32(byte - UInt8(ascii: "a")) + 10
                case UInt8(ascii: "A")...UInt8(ascii: "F"):
                    digit = UInt32(byte - UInt8(ascii: "A")) + 10
                default:
                    throw DataTableStudioError.invalidJSONStructure
                }
                value = (value << 4) | digit
            }
            return value
        }

        private mutating func parseNumber() throws -> String {
            let start = offset
            if offset < bytes.count && bytes[offset] == UInt8(ascii: "-") {
                offset += 1
            }
            guard offset < bytes.count else {
                throw DataTableStudioError.invalidJSONStructure
            }
            if bytes[offset] == UInt8(ascii: "0") {
                offset += 1
            } else if bytes[offset] >= UInt8(ascii: "1") && bytes[offset] <= UInt8(ascii: "9") {
                while offset < bytes.count && isDigit(bytes[offset]) {
                    offset += 1
                }
            } else {
                throw DataTableStudioError.invalidJSONStructure
            }

            if offset < bytes.count && bytes[offset] == UInt8(ascii: ".") {
                offset += 1
                guard offset < bytes.count && isDigit(bytes[offset]) else {
                    throw DataTableStudioError.invalidJSONStructure
                }
                while offset < bytes.count && isDigit(bytes[offset]) {
                    offset += 1
                }
            }

            if offset < bytes.count && (bytes[offset] == UInt8(ascii: "e") || bytes[offset] == UInt8(ascii: "E")) {
                offset += 1
                if offset < bytes.count && (bytes[offset] == UInt8(ascii: "+") || bytes[offset] == UInt8(ascii: "-")) {
                    offset += 1
                }
                guard offset < bytes.count && isDigit(bytes[offset]) else {
                    throw DataTableStudioError.invalidJSONStructure
                }
                while offset < bytes.count && isDigit(bytes[offset]) {
                    offset += 1
                }
            }

            guard let raw = String(bytes: bytes[start..<offset], encoding: .utf8) else {
                throw DataTableStudioError.invalidJSONStructure
            }
            return raw
        }

        private mutating func expectLiteral(_ literal: String) throws {
            let expected = Array(literal.utf8)
            guard offset + expected.count <= bytes.count else {
                throw DataTableStudioError.invalidJSONStructure
            }
            for idx in 0..<expected.count {
                guard bytes[offset + idx] == expected[idx] else {
                    throw DataTableStudioError.invalidJSONStructure
                }
            }
            offset += expected.count
        }

        private func isDigit(_ byte: UInt8) -> Bool {
            byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9")
        }
    }
}
