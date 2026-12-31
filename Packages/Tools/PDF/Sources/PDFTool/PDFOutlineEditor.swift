import CoreGraphics
import Foundation
import MediaEngine
import PDFKit

/// A single bookmark node in a flattened, editable PDF outline tree.
public struct PDFOutlineItem: Identifiable, Equatable, Hashable, Codable, Sendable {
    public static let maxLevel = 4

    public let id: UUID
    public var title: String
    public var pageIndex: Int {
        didSet {
            let clamped = max(0, pageIndex)
            if pageIndex != clamped {
                pageIndex = clamped
            }
        }
    }
    public var level: Int {
        didSet {
            let clamped = Self.clampLevel(level)
            if level != clamped {
                level = clamped
            }
        }
    }

    public init(
        id: UUID = UUID(),
        title: String,
        pageIndex: Int,
        level: Int = 0
    ) {
        self.id = id
        self.title = title
        self.pageIndex = max(0, pageIndex)
        self.level = Self.clampLevel(level)
    }

    public static func clampLevel(_ value: Int) -> Int {
        min(max(0, value), maxLevel)
    }
}

/// An inclusive 0-based page span representing one chapter to split out of a PDF.
public struct PDFChapterRange: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let startPage: Int
    public let endPage: Int
    public let pageCount: Int

    public init(
        id: UUID = UUID(),
        title: String,
        startPage: Int,
        endPage: Int,
        pageCount: Int? = nil
    ) {
        let safeStart = max(0, startPage)
        let safeEnd = max(safeStart, endPage)
        self.id = id
        self.title = title
        self.startPage = safeStart
        self.endPage = safeEnd
        self.pageCount = pageCount ?? (safeEnd - safeStart + 1)
    }

    /// Human-readable 1-based page span such as `"p. 1"` or `"pp. 1–4"`.
    public var pageSpanDescription: String {
        if startPage == endPage {
            return "p. \(startPage + 1)"
        }
        return "pp. \(startPage + 1)–\(endPage + 1)"
    }
}

/// Read-only inspection snapshot of a PDF document and its existing outline bookmarks.
public struct PDFOutlineInspection: Equatable, Sendable {
    public let sourceURL: URL
    public let fileName: String
    public let pageCount: Int
    public let items: [PDFOutlineItem]

    public init(
        sourceURL: URL,
        fileName: String,
        pageCount: Int,
        items: [PDFOutlineItem]
    ) {
        self.sourceURL = sourceURL
        self.fileName = fileName
        self.pageCount = pageCount
        self.items = items
    }
}

/// Verified summary of chapter PDFs written by `PDFOutlineEditor.splitByChapters`.
public struct PDFChapterSplitResult: Equatable, Sendable {
    public let chapterFiles: [URL]
    public let chapterCount: Int
    public let totalPagesWritten: Int

    public init(
        chapterFiles: [URL],
        chapterCount: Int,
        totalPagesWritten: Int
    ) {
        self.chapterFiles = chapterFiles
        self.chapterCount = chapterCount
        self.totalPagesWritten = totalPagesWritten
    }
}

/// Errors thrown while inspecting, editing, saving, or splitting PDF outlines.
public enum PDFOutlineEditorError: LocalizedError, Equatable, Sendable {
    case unreadablePDF
    case encryptedPDF
    case noChaptersToSplit
    case writeFailed(String)
    case outputCollisionLimitReached(String)

    public var errorDescription: String? {
        switch self {
        case .unreadablePDF:
            "Could not open this file as a readable PDF."
        case .encryptedPDF:
            "This PDF is password-protected. Unlock it first before editing its outline or splitting chapters."
        case .noChaptersToSplit:
            "Add or detect at least one valid bookmark before splitting into chapters."
        case .writeFailed(let detail):
            detail.isEmpty ? "Could not write and verify the PDF output." : detail
        case .outputCollisionLimitReached(let name):
            "Could not find an unused filename for “\(name)”."
        }
    }
}

/// Offline PDF outline inspection, heading detection, Markdown TOC rendering, outline writing, and chapter splitting.
public enum PDFOutlineEditor: Sendable {
    private static let maxCollisionAttempts = 10_000
    private static let maxFileComponentLength = 80

    /// Inspects `url` and extracts its page count and flattened outline bookmarks.
    public static func inspect(url: URL) throws -> PDFOutlineInspection {
        try readCoordinated(url) { readable in
            let document = try openUnlockedDocument(at: readable)
            var extracted: [PDFOutlineItem] = []
            if let root = document.outlineRoot {
                for childIndex in 0..<root.numberOfChildren {
                    guard let child = root.child(at: childIndex) else { continue }
                    collectOutlineItems(
                        from: child,
                        in: document,
                        level: 0,
                        into: &extracted
                    )
                }
            }
            return PDFOutlineInspection(
                sourceURL: url,
                fileName: url.lastPathComponent,
                pageCount: document.pageCount,
                items: extracted
            )
        }
    }

    /// Scans text across pages of `url` to heuristically detect chapter, part, section, numbered, and title headings.
    public static func autoDetectHeadings(in url: URL, maxLevel: Int = 1) throws -> [PDFOutlineItem] {
        let allowedMaxLevel = PDFOutlineItem.clampLevel(maxLevel)
        return try readCoordinated(url) { readable in
            let document = try openUnlockedDocument(at: readable)
            var detected: [PDFOutlineItem] = []
            var seenPerPage: Set<String> = []

            for pageIndex in 0..<document.pageCount {
                guard let page = document.page(at: pageIndex) else { continue }
                let rawText = page.string ?? ""
                let lines = rawText
                    .components(separatedBy: .newlines)
                    .map { normalizeWhitespace($0) }
                    .filter { !$0.isEmpty }
                guard !lines.isEmpty else { continue }

                var matchedExplicitOnPage = false
                for line in lines {
                    guard let headingLevel = matchExplicitHeadingLevel(for: line) else { continue }
                    matchedExplicitOnPage = true
                    guard headingLevel <= allowedMaxLevel else { continue }
                    let dedupeKey = "\(pageIndex)|\(line.lowercased())"
                    guard seenPerPage.insert(dedupeKey).inserted else { continue }
                    detected.append(
                        PDFOutlineItem(
                            title: line,
                            pageIndex: pageIndex,
                            level: headingLevel
                        )
                    )
                }

                if !matchedExplicitOnPage,
                    let firstLine = lines.first,
                    isStandaloneTitleLine(firstLine, totalLinesOnPage: lines.count)
                {
                    let dedupeKey = "\(pageIndex)|\(firstLine.lowercased())"
                    if seenPerPage.insert(dedupeKey).inserted {
                        detected.append(
                            PDFOutlineItem(
                                title: firstLine,
                                pageIndex: pageIndex,
                                level: 0
                            )
                        )
                    }
                }
            }

            return detected
        }
    }

    /// Computes non-overlapping, sorted chapter page spans from the shallowest bookmark level present in `items`.
    public static func chapterRanges(
        from items: [PDFOutlineItem],
        totalPages: Int,
        includeFrontMatter: Bool = false
    ) -> [PDFChapterRange] {
        guard totalPages > 0, !items.isEmpty else { return [] }

        let inBounds = items.filter { $0.pageIndex >= 0 && $0.pageIndex < totalPages }
        guard !inBounds.isEmpty else { return [] }

        let chapterLevel = inBounds.map(\.level).min() ?? 0
        let chapterCandidates = inBounds.filter { $0.level == chapterLevel }
        guard !chapterCandidates.isEmpty else { return [] }

        let sorted = chapterCandidates.enumerated().sorted { lhs, rhs in
            if lhs.element.pageIndex != rhs.element.pageIndex {
                return lhs.element.pageIndex < rhs.element.pageIndex
            }
            return lhs.offset < rhs.offset
        }

        var anchors: [PDFOutlineItem] = []
        var seenPages: Set<Int> = []
        anchors.reserveCapacity(sorted.count)
        for entry in sorted {
            let item = entry.element
            guard seenPages.insert(item.pageIndex).inserted else { continue }
            anchors.append(item)
        }
        guard !anchors.isEmpty else { return [] }

        var ranges: [PDFChapterRange] = []
        ranges.reserveCapacity(anchors.count + (includeFrontMatter ? 1 : 0))

        if includeFrontMatter, let firstStart = anchors.first?.pageIndex, firstStart > 0 {
            ranges.append(
                PDFChapterRange(
                    title: "Front Matter",
                    startPage: 0,
                    endPage: firstStart - 1
                )
            )
        }

        for (index, anchor) in anchors.enumerated() {
            let start = anchor.pageIndex
            let end = index + 1 < anchors.count ? anchors[index + 1].pageIndex - 1 : totalPages - 1
            let trimmedTitle = anchor.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTitle = trimmedTitle.isEmpty ? "Chapter \(index + 1)" : trimmedTitle
            ranges.append(
                PDFChapterRange(
                    title: resolvedTitle,
                    startPage: start,
                    endPage: end
                )
            )
        }

        return ranges
    }

    /// Formats outline bookmarks as a nested Markdown bullet list with 1-based page references.
    public static func renderMarkdownTOC(_ items: [PDFOutlineItem]) -> String {
        guard !items.isEmpty else { return "" }
        return items.map { item in
            let indent = String(repeating: "  ", count: PDFOutlineItem.clampLevel(item.level))
            let trimmedTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayTitle = trimmedTitle.isEmpty ? "Untitled" : trimmedTitle
            return "\(indent)- \(displayTitle) (p. \(item.pageIndex + 1))"
        }
        .joined(separator: "\n")
    }

    /// Sanitizes a raw heading or filename stem into a safe single path component with a guaranteed fallback.
    public static func sanitizeFileComponent(_ raw: String, fallback: String) -> String {
        let cleaned = cleanComponent(raw)
        if !cleaned.isEmpty {
            return cleaned
        }
        let cleanedFallback = cleanComponent(fallback)
        return cleanedFallback.isEmpty ? "Chapter" : cleanedFallback
    }

    /// Rebuilds the `PDFOutline` tree from `items`, writes a verified `.partial-` sibling, and atomically moves it
    /// without replacing existing files (appending `-2`, `-3`, … on collisions).
    @concurrent
    public static func saveWithOutline(
        from sourceURL: URL,
        items: [PDFOutlineItem],
        to outputURL: URL
    ) async throws -> URL {
        try Task.checkCancellation()

        let outputDirectory = outputURL.deletingLastPathComponent()
        let outAccess = outputDirectory.startAccessingSecurityScopedResource()
        defer { if outAccess { outputDirectory.stopAccessingSecurityScopedResource() } }
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let rawStem = outputURL.deletingPathExtension().lastPathComponent
        let safeStem = sanitizeFileComponent(rawStem, fallback: "Document")
        let fileExtension = outputURL.pathExtension.isEmpty ? "pdf" : outputURL.pathExtension
        let preferredURL = outputDirectory.appending(path: "\(safeStem).\(fileExtension)")

        let partialURL = outputDirectory.appending(
            path: ".\(safeStem).partial-\(UUID().uuidString).\(fileExtension)"
        )
        defer { try? FileManager.default.removeItem(at: partialURL) }

        let expectedPageCount = try readCoordinated(sourceURL) { readable -> Int in
            let document = try openUnlockedDocument(at: readable)
            let pageCount = document.pageCount
            try Task.checkCancellation()

            if items.isEmpty {
                document.outlineRoot = nil
            } else {
                document.outlineRoot = buildOutlineTree(from: items, in: document)
            }

            guard document.write(to: partialURL) else {
                throw PDFOutlineEditorError.writeFailed("Could not write the outlined PDF copy.")
            }
            return pageCount
        }

        try Task.checkCancellation()

        guard let verified = PDFDocument(url: partialURL) else {
            throw PDFOutlineEditorError.writeFailed("Could not reopen the outlined PDF for verification.")
        }
        guard verified.pageCount == expectedPageCount else {
            throw PDFOutlineEditorError.writeFailed(
                "Page count mismatch after saving outline (expected \(expectedPageCount), got \(verified.pageCount))."
            )
        }
        if !items.isEmpty {
            guard let verifiedRoot = verified.outlineRoot,
                countOutlineNodes(in: verifiedRoot) == items.count
            else {
                throw PDFOutlineEditorError.writeFailed("Outline bookmarks could not be verified in the saved PDF.")
            }
        }

        return try moveAtomicallyWithUniqueName(partialURL: partialURL, preferredURL: preferredURL)
    }

    /// Splits `sourceURL` into verified `"01 - <Chapter>.pdf"` files inside `directory` without replacing existing
    /// files (appending `-2`, `-3`, … on collisions).
    @concurrent
    public static func splitByChapters(
        from sourceURL: URL,
        items: [PDFOutlineItem],
        includeFrontMatter: Bool = false,
        into directory: URL
    ) async throws -> PDFChapterSplitResult {
        try Task.checkCancellation()

        let outAccess = directory.startAccessingSecurityScopedResource()
        defer { if outAccess { directory.stopAccessingSecurityScopedResource() } }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        return try readCoordinated(sourceURL) { readable -> PDFChapterSplitResult in
            let sourceDocument = try openUnlockedDocument(at: readable)
            let totalPages = sourceDocument.pageCount
            let ranges = chapterRanges(
                from: items,
                totalPages: totalPages,
                includeFrontMatter: includeFrontMatter
            )
            guard !ranges.isEmpty else {
                throw PDFOutlineEditorError.noChaptersToSplit
            }

            let indexWidth = max(2, String(ranges.count).count)
            var writtenURLs: [URL] = []
            writtenURLs.reserveCapacity(ranges.count)
            var totalPagesWritten = 0

            for (index, range) in ranges.enumerated() {
                try Task.checkCancellation()
                let chapterNumber = zeroPadded(index + 1, width: indexWidth)
                let cleanTitle = sanitizeFileComponent(range.title, fallback: "Chapter \(index + 1)")
                let baseName = "\(chapterNumber) - \(cleanTitle)"

                let chapterURL = try writeVerifiedChapter(
                    from: sourceDocument,
                    range: range,
                    baseName: baseName,
                    into: directory
                )
                writtenURLs.append(chapterURL)
                totalPagesWritten += range.pageCount
            }

            return PDFChapterSplitResult(
                chapterFiles: writtenURLs,
                chapterCount: writtenURLs.count,
                totalPagesWritten: totalPagesWritten
            )
        }
    }

    // MARK: Private Helpers

    private static func openUnlockedDocument(at url: URL) throws -> PDFDocument {
        guard let document = PDFDocument(url: url) else {
            throw PDFOutlineEditorError.unreadablePDF
        }
        if document.isLocked {
            throw PDFOutlineEditorError.encryptedPDF
        }
        guard document.pageCount > 0 else {
            throw PDFOutlineEditorError.unreadablePDF
        }
        return document
    }

    private static func readCoordinated<Value>(_ url: URL, _ body: (URL) throws -> Value) throws -> Value {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw PDFOutlineEditorError.unreadablePDF
        }
        var coordinationError: NSError?
        var outcome: Result<Value, any Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readable in
            outcome = Result { try body(readable) }
        }
        if let coordinationError {
            throw coordinationError
        }
        guard let outcome else {
            throw PDFOutlineEditorError.unreadablePDF
        }
        return try outcome.get()
    }

    private static func collectOutlineItems(
        from node: PDFOutline,
        in document: PDFDocument,
        level: Int,
        into items: inout [PDFOutlineItem]
    ) {
        let label = (node.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedPage = resolvePageIndex(for: node, in: document)
        if !label.isEmpty || resolvedPage != nil {
            items.append(
                PDFOutlineItem(
                    title: label.isEmpty ? "Untitled" : label,
                    pageIndex: resolvedPage ?? 0,
                    level: PDFOutlineItem.clampLevel(level)
                )
            )
        }
        for childIndex in 0..<node.numberOfChildren {
            guard let child = node.child(at: childIndex) else { continue }
            collectOutlineItems(from: child, in: document, level: level + 1, into: &items)
        }
    }

    private static func resolvePageIndex(for node: PDFOutline, in document: PDFDocument) -> Int? {
        let destinationPage = node.destination?.page ?? (node.action as? PDFActionGoTo)?.destination.page
        guard let page = destinationPage else { return nil }
        let index = document.index(for: page)
        guard index != NSNotFound, index >= 0, index < document.pageCount else { return nil }
        return index
    }

    private static func buildOutlineTree(from items: [PDFOutlineItem], in document: PDFDocument) -> PDFOutline {
        let root = PDFOutline()
        var ancestorStack: [(level: Int, node: PDFOutline)] = []
        let maxPageIndex = max(0, document.pageCount - 1)

        for item in items {
            let clampedLevel = PDFOutlineItem.clampLevel(item.level)
            let clampedPage = min(max(0, item.pageIndex), maxPageIndex)
            let trimmedTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)

            let outline = PDFOutline()
            outline.label = trimmedTitle.isEmpty ? "Untitled" : trimmedTitle
            outline.isOpen = true

            if let page = document.page(at: clampedPage) {
                let bounds = page.bounds(for: .cropBox)
                outline.destination = PDFDestination(page: page, at: CGPoint(x: bounds.minX, y: bounds.maxY))
            }

            while let last = ancestorStack.last, last.level >= clampedLevel {
                ancestorStack.removeLast()
            }
            let parent = ancestorStack.last?.node ?? root
            parent.insertChild(outline, at: parent.numberOfChildren)
            ancestorStack.append((level: clampedLevel, node: outline))
        }

        return root
    }

    private static func countOutlineNodes(in root: PDFOutline) -> Int {
        var total = 0
        for childIndex in 0..<root.numberOfChildren {
            guard let child = root.child(at: childIndex) else { continue }
            total += 1 + countOutlineNodes(in: child)
        }
        return total
    }

    private static func writeVerifiedChapter(
        from sourceDocument: PDFDocument,
        range: PDFChapterRange,
        baseName: String,
        into directory: URL
    ) throws -> URL {
        let chapterDocument = PDFDocument()
        if let attributes = sourceDocument.documentAttributes {
            var updatedAttributes = attributes
            updatedAttributes[PDFDocumentAttribute.titleAttribute] = range.title
            chapterDocument.documentAttributes = updatedAttributes
        }

        for pageIndex in range.startPage...range.endPage {
            try Task.checkCancellation()
            guard let page = sourceDocument.page(at: pageIndex),
                let pageCopy = page.copy() as? PDFPage
            else {
                throw PDFOutlineEditorError.writeFailed("Could not copy page \(pageIndex + 1) for “\(range.title)”.")
            }
            chapterDocument.insert(pageCopy, at: chapterDocument.pageCount)
        }

        let partialURL = directory.appending(path: ".\(baseName).partial-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: partialURL) }

        guard chapterDocument.write(to: partialURL) else {
            throw PDFOutlineEditorError.writeFailed("Could not write chapter “\(range.title)”.")
        }

        guard let verified = PDFDocument(url: partialURL), verified.pageCount == range.pageCount else {
            throw PDFOutlineEditorError.writeFailed("Verification failed for chapter “\(range.title)”.")
        }

        let preferredURL = directory.appending(path: "\(baseName).pdf")
        return try moveAtomicallyWithUniqueName(partialURL: partialURL, preferredURL: preferredURL)
    }

    private static func moveAtomicallyWithUniqueName(partialURL: URL, preferredURL: URL) throws -> URL {
        let directory = preferredURL.deletingLastPathComponent()
        let stem = preferredURL.deletingPathExtension().lastPathComponent
        let fileExtension = preferredURL.pathExtension.isEmpty ? "pdf" : preferredURL.pathExtension

        for attempt in 1...maxCollisionAttempts {
            try Task.checkCancellation()
            let candidateName =
                attempt == 1
                ? "\(stem).\(fileExtension)"
                : "\(stem)-\(attempt).\(fileExtension)"
            let candidateURL = directory.appending(path: candidateName)
            do {
                try AtomicOutput.moveWithoutReplacing(partialURL, to: candidateURL)
                return candidateURL
            } catch let posix as POSIXError where posix.code == .EEXIST {
                continue
            } catch {
                throw PDFOutlineEditorError.writeFailed(
                    "Could not move “\(candidateName)” into place: \(error.localizedDescription)"
                )
            }
        }

        throw PDFOutlineEditorError.outputCollisionLimitReached(preferredURL.lastPathComponent)
    }

    private static func zeroPadded(_ value: Int, width: Int) -> String {
        let raw = String(value)
        guard raw.count < width else { return raw }
        return String(repeating: "0", count: width - raw.count) + raw
    }

    private static func cleanComponent(_ raw: String) -> String {
        let forbidden: Set<Unicode.Scalar> = ["/", ":", "\\", "|", "*", "?", "\"", "<", ">"]
        let mapped = String(
            String.UnicodeScalarView(
                raw.unicodeScalars.compactMap { scalar -> Unicode.Scalar? in
                    if forbidden.contains(scalar) {
                        return "-"
                    }
                    if scalar == "\0" || scalar.properties.generalCategory == .control {
                        return nil
                    }
                    return scalar
                }
            )
        )
        let collapsed = normalizeWhitespace(mapped)
        let trimmed = trimEdgeDotsAndSpaces(collapsed)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != ".." else { return "" }
        if trimmed.count > maxFileComponentLength {
            return trimEdgeDotsAndSpaces(String(trimmed.prefix(maxFileComponentLength)))
        }
        return trimmed
    }

    private static func trimEdgeDotsAndSpaces(_ value: String) -> String {
        let startTrimmed = value.drop { $0 == "." || $0.isWhitespace }
        let endTrimmed = startTrimmed.reversed().drop { $0.isWhitespace }.reversed()
        return String(endTrimmed)
    }

    private static func normalizeWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: Heading Detection Heuristics

    private static func matchExplicitHeadingLevel(for line: String) -> Int? {
        guard line.count >= 3, line.count <= 100 else { return nil }
        let words = line.split(whereSeparator: \.isWhitespace)
        guard words.count <= 14 else { return nil }

        let fullRange = NSRange(location: 0, length: (line as NSString).length)

        // Part / Chapter / Appendix prefixes -> level 0.
        if let topRegex = try? NSRegularExpression(
            pattern: #"^(?:chapter|part|appendix)\s+(?:\d+|[ivxlcdm]+|[a-z])\b(?:[\s:.\-–—]+.*)?$"#,
            options: [.caseInsensitive]
        ),
            topRegex.firstMatch(in: line, options: [], range: fullRange) != nil
        {
            return 0
        }

        // Section prefix -> level 1 (or deeper if sub-numbered like "Section 1.2.3").
        if let sectionRegex = try? NSRegularExpression(
            pattern: #"^section\s+(\d+(?:\.\d+)*|[ivxlcdm]+|[a-z])\b(?:[\s:.\-–—]+.*)?$"#,
            options: [.caseInsensitive]
        ),
            let match = sectionRegex.firstMatch(in: line, options: [], range: fullRange)
        {
            let token = (line as NSString).substring(with: match.range(at: 1))
            let dotCount = token.filter { $0 == "." }.count
            return PDFOutlineItem.clampLevel(1 + dotCount)
        }

        // Numbered headings: "1. Title" (level 0), "1.2 Title" (level 1), "1.2.3 Title" (level 2).
        if let numberedRegex = try? NSRegularExpression(
            pattern: #"^(?:(\d{1,2})\.\s+|(\d{1,2}(?:\.\d{1,2})+)\.?\s+)([A-Za-z][^\n]*)$"#,
            options: []
        ),
            let match = numberedRegex.firstMatch(in: line, options: [], range: fullRange)
        {
            if isLikelyBodySentence(line, wordCount: words.count) {
                return nil
            }
            if match.range(at: 1).location != NSNotFound {
                return 0
            }
            if match.range(at: 2).location != NSNotFound {
                let prefix = (line as NSString).substring(with: match.range(at: 2))
                let dotCount = prefix.filter { $0 == "." }.count
                return PDFOutlineItem.clampLevel(dotCount)
            }
        }

        return nil
    }

    private static func isStandaloneTitleLine(_ line: String, totalLinesOnPage: Int) -> Bool {
        guard totalLinesOnPage >= 1 else { return false }
        guard line.count >= 3, line.count <= 72 else { return false }
        let words = line.split(whereSeparator: \.isWhitespace)
        guard (1...10).contains(words.count) else { return false }
        guard line.contains(where: \.isLetter) else { return false }
        guard let firstLetter = line.first(where: \.isLetter), firstLetter.isUppercase else { return false }

        if let last = line.last, [".", ",", ";"].contains(last) {
            return false
        }

        let fullRange = NSRange(location: 0, length: (line as NSString).length)
        if let pageNumberRegex = try? NSRegularExpression(
            pattern: #"^(?:page\s+)?\d+(?:\s*(?:/|of)\s*\d+)?$"#,
            options: [.caseInsensitive]
        ),
            pageNumberRegex.firstMatch(in: line, options: [], range: fullRange) != nil
        {
            return false
        }

        return true
    }

    private static func isLikelyBodySentence(_ line: String, wordCount: Int) -> Bool {
        if wordCount > 10 {
            return true
        }
        if let last = line.last, [".", ",", ";"].contains(last), wordCount > 5 {
            return true
        }
        return false
    }
}
