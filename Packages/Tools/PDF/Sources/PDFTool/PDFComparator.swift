import Foundation
import PDFKit

/// The diff classification of one text line when comparing two PDF pages.
public enum PDFDiffLineKind: String, Codable, Equatable, Hashable, Sendable {
    case unchanged
    case added
    case removed
}

/// One line in a unified line-level diff for a PDF page.
public struct PDFDiffLine: Identifiable, Equatable, Hashable, Sendable {
    public let id: Int
    public let kind: PDFDiffLineKind
    public let text: String

    public init(id: Int, kind: PDFDiffLineKind, text: String) {
        self.id = id
        self.kind = kind
        self.text = text
    }
}

/// Text and presence comparison for a single 1-based page slot across two PDFs.
public struct PDFPageDiff: Identifiable, Equatable, Sendable {
    /// Zero-based page index across `0..<max(leftPageCount, rightPageCount)`.
    public let id: Int
    /// One-based page number displayed to the user.
    public let pageNumber: Int
    public let leftExists: Bool
    public let rightExists: Bool
    public let lines: [PDFDiffLine]
    public let addedCount: Int
    public let removedCount: Int
    public let isChanged: Bool

    public init(
        id: Int,
        pageNumber: Int,
        leftExists: Bool,
        rightExists: Bool,
        lines: [PDFDiffLine],
        addedCount: Int,
        removedCount: Int,
        isChanged: Bool
    ) {
        self.id = id
        self.pageNumber = pageNumber
        self.leftExists = leftExists
        self.rightExists = rightExists
        self.lines = lines
        self.addedCount = addedCount
        self.removedCount = removedCount
        self.isChanged = isChanged
    }
}

/// Complete offline comparison result for an original (left) and updated (right) PDF.
public struct PDFComparisonReport: Equatable, Sendable {
    public let leftURL: URL
    public let rightURL: URL
    public let leftPageCount: Int
    public let rightPageCount: Int
    public let pages: [PDFPageDiff]
    public let changedPageCount: Int
    public let totalAddedLines: Int
    public let totalRemovedLines: Int

    public init(
        leftURL: URL,
        rightURL: URL,
        leftPageCount: Int,
        rightPageCount: Int,
        pages: [PDFPageDiff],
        changedPageCount: Int,
        totalAddedLines: Int,
        totalRemovedLines: Int
    ) {
        self.leftURL = leftURL
        self.rightURL = rightURL
        self.leftPageCount = leftPageCount
        self.rightPageCount = rightPageCount
        self.pages = pages
        self.changedPageCount = changedPageCount
        self.totalAddedLines = totalAddedLines
        self.totalRemovedLines = totalRemovedLines
    }

    /// Formats a clean Markdown summary listing changed pages with `+` and `-` diff lines for copy or export.
    public func markdownSummary() -> String {
        let leftPagesLabel = leftPageCount == 1 ? "page" : "pages"
        let rightPagesLabel = rightPageCount == 1 ? "page" : "pages"
        var sections: [String] = [
            "# PDF Comparison Report",
            "",
            "- **Original:** \(leftURL.lastPathComponent) (\(leftPageCount) \(leftPagesLabel))",
            "- **Updated:** \(rightURL.lastPathComponent) (\(rightPageCount) \(rightPagesLabel))",
            "- **Changed Pages:** \(changedPageCount) of \(pages.count)",
            "- **Lines:** +\(totalAddedLines) / -\(totalRemovedLines)",
        ]

        let changedPages = pages.filter(\.isChanged)
        if changedPages.isEmpty {
            sections.append("")
            sections.append("No text or page differences were found.")
            return sections.joined(separator: "\n")
        }

        for page in changedPages {
            let status: String
            if !page.leftExists && page.rightExists {
                status = " (Added Page)"
            } else if page.leftExists && !page.rightExists {
                status = " (Removed Page)"
            } else {
                status = ""
            }

            sections.append("")
            sections.append("## Page \(page.pageNumber)\(status) (+\(page.addedCount) / -\(page.removedCount))")

            let diffEntries = page.lines.compactMap { line -> String? in
                switch line.kind {
                case .added: "+ \(line.text)"
                case .removed: "- \(line.text)"
                case .unchanged: nil
                }
            }

            if diffEntries.isEmpty {
                sections.append("")
                sections.append("_No extractable text on this page._")
            } else {
                sections.append("")
                sections.append("```diff")
                sections.append(contentsOf: diffEntries)
                sections.append("```")
            }
        }

        return sections.joined(separator: "\n")
    }
}

/// Errors thrown when opening or comparing two PDF documents.
public enum PDFComparatorError: LocalizedError, Equatable, Sendable {
    case unreadablePDF(String)
    case lockedPDF(String)

    public var errorDescription: String? {
        switch self {
        case .unreadablePDF(let name):
            "Could not open “\(name)” as a readable PDF."
        case .lockedPDF(let name):
            "“\(name)” is password-protected. Unlock it first, then compare it."
        }
    }
}

/// Offline PDF text extraction and Myers line-level comparison engine.
public enum PDFComparator {
    /// Computes a deterministic unified line-level diff between two strings using Swift stdlib `difference(from:)`.
    public static func diffLines(left: String, right: String) -> [PDFDiffLine] {
        let leftLines = normalizedLines(left)
        let rightLines = normalizedLines(right)
        guard !leftLines.isEmpty || !rightLines.isEmpty else { return [] }

        let difference = rightLines.difference(from: leftLines)
        var removedOffsets = Set<Int>()
        for change in difference.removals {
            if case .remove(let offset, _, _) = change {
                removedOffsets.insert(offset)
            }
        }

        var insertedOffsets = Set<Int>()
        for change in difference.insertions {
            if case .insert(let offset, _, _) = change {
                insertedOffsets.insert(offset)
            }
        }

        var result: [PDFDiffLine] = []
        result.reserveCapacity(leftLines.count + insertedOffsets.count)

        var leftIndex = 0
        var rightIndex = 0
        while leftIndex < leftLines.count || rightIndex < rightLines.count {
            while leftIndex < leftLines.count && removedOffsets.contains(leftIndex) {
                result.append(PDFDiffLine(id: result.count, kind: .removed, text: leftLines[leftIndex]))
                leftIndex += 1
            }
            while rightIndex < rightLines.count && insertedOffsets.contains(rightIndex) {
                result.append(PDFDiffLine(id: result.count, kind: .added, text: rightLines[rightIndex]))
                rightIndex += 1
            }
            if leftIndex < leftLines.count && rightIndex < rightLines.count {
                result.append(PDFDiffLine(id: result.count, kind: .unchanged, text: rightLines[rightIndex]))
                leftIndex += 1
                rightIndex += 1
            }
        }

        return result
    }

    /// Opens two PDFs via coordinated security-scoped reads, extracts per-page text, and diffs every page slot.
    public static func compare(
        left: URL,
        right: URL,
        progress: (@Sendable (Int, Int) -> Void)? = nil
    ) throws -> PDFComparisonReport {
        try Task.checkCancellation()
        let leftPages = try extractPageTexts(from: left)
        try Task.checkCancellation()
        let rightPages = try extractPageTexts(from: right)
        try Task.checkCancellation()

        let totalPages = max(leftPages.count, rightPages.count)
        if totalPages > 0 {
            progress?(0, totalPages)
        }

        var pageDiffs: [PDFPageDiff] = []
        pageDiffs.reserveCapacity(totalPages)
        var changedPageCount = 0
        var totalAddedLines = 0
        var totalRemovedLines = 0

        for index in 0..<totalPages {
            try Task.checkCancellation()
            let leftExists = index < leftPages.count
            let rightExists = index < rightPages.count
            let leftText = leftExists ? leftPages[index] : ""
            let rightText = rightExists ? rightPages[index] : ""

            let diff = diffLines(left: leftText, right: rightText)
            let addedCount = diff.count(where: { $0.kind == .added })
            let removedCount = diff.count(where: { $0.kind == .removed })
            let isChanged = addedCount > 0 || removedCount > 0 || leftExists != rightExists

            if isChanged { changedPageCount += 1 }
            totalAddedLines += addedCount
            totalRemovedLines += removedCount

            pageDiffs.append(
                PDFPageDiff(
                    id: index,
                    pageNumber: index + 1,
                    leftExists: leftExists,
                    rightExists: rightExists,
                    lines: diff,
                    addedCount: addedCount,
                    removedCount: removedCount,
                    isChanged: isChanged
                ))
            progress?(index + 1, totalPages)
        }

        return PDFComparisonReport(
            leftURL: left,
            rightURL: right,
            leftPageCount: leftPages.count,
            rightPageCount: rightPages.count,
            pages: pageDiffs,
            changedPageCount: changedPageCount,
            totalAddedLines: totalAddedLines,
            totalRemovedLines: totalRemovedLines
        )
    }

    private static func normalizedLines(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        let normalized =
            text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines = normalized.components(separatedBy: "\n")
        if lines.count > 1, lines.last == "" {
            lines.removeLast()
        }
        return lines
    }

    private static func extractPageTexts(from url: URL) throws -> [String] {
        try readCoordinated(url) { readable in
            try Task.checkCancellation()
            guard let document = PDFDocument(url: readable) else {
                throw PDFComparatorError.unreadablePDF(url.lastPathComponent)
            }
            if document.isLocked {
                throw PDFComparatorError.lockedPDF(url.lastPathComponent)
            }
            let count = document.pageCount
            var texts: [String] = []
            texts.reserveCapacity(count)
            for index in 0..<count {
                try Task.checkCancellation()
                texts.append(document.page(at: index)?.string ?? "")
            }
            return texts
        }
    }

    private static func readCoordinated<Value>(_ url: URL, _ body: (URL) throws -> Value) throws -> Value {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw PDFComparatorError.unreadablePDF(url.lastPathComponent)
        }
        var coordinationError: NSError?
        var outcome: Result<Value, any Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readable in
            outcome = Result { try body(readable) }
        }
        if let coordinationError { throw coordinationError }
        guard let outcome else { throw PDFComparatorError.unreadablePDF(url.lastPathComponent) }
        return try outcome.get()
    }
}
