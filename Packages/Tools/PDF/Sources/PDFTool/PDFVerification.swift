import PDFKit

/// Compare properties that must survive a rewrite before the copy becomes available.
enum PDFVerification {
    static func matches(_ expected: PDFDocument, _ actual: PDFDocument) -> Bool {
        mismatch(expected, actual) == nil
    }

    static func mismatch(_ expected: PDFDocument, _ actual: PDFDocument) -> String? {
        if let base = structuralMismatch(expected: expected, actual: actual) { return base }
        for index in 0..<expected.pageCount {
            guard let before = expected.page(at: index), let after = actual.page(at: index) else {
                return "page access"
            }
            guard before.string == after.string else { return "page text" }
        }
        return nil
    }

    static func mismatchCompressed(expected: PDFDocument, actual: PDFDocument) -> String? {
        structuralMismatch(expected: expected, actual: actual)
    }

    static func mismatchOCR(expected: PDFDocument, actual: PDFDocument, expectedNonEmptyText: Bool) -> String? {
        if let base = structuralMismatch(expected: expected, actual: actual) { return base }
        if expectedNonEmptyText {
            let hasAnyText = (0..<actual.pageCount).contains {
                let text = actual.page(at: $0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return !text.isEmpty
            }
            guard hasAnyText else { return "recognized text layer" }
        }
        return nil
    }

    private static func structuralMismatch(expected: PDFDocument, actual: PDFDocument) -> String? {
        guard expected.pageCount == actual.pageCount else { return "page count" }
        let attributes: [PDFDocumentAttribute] = [
            .titleAttribute, .authorAttribute, .subjectAttribute, .creatorAttribute, .keywordsAttribute,
        ]
        for key in attributes {
            guard let value = expected.documentAttributes?[key] as? NSObject else { continue }
            guard let copy = actual.documentAttributes?[key], value.isEqual(copy) else {
                return "document metadata: \(key.rawValue)"
            }
        }
        let boxes: [PDFDisplayBox] = [.mediaBox, .cropBox, .bleedBox, .trimBox, .artBox]
        for index in 0..<expected.pageCount {
            guard let before = expected.page(at: index), let after = actual.page(at: index) else {
                return "page access"
            }
            guard before.rotation == after.rotation else { return "page rotation" }
            for box in boxes {
                let a = before.bounds(for: box)
                let b = after.bounds(for: box)
                guard abs(a.minX - b.minX) < 0.01, abs(a.minY - b.minY) < 0.01,
                    abs(a.width - b.width) < 0.01, abs(a.height - b.height) < 0.01
                else { return "page dimensions" }
            }
        }
        return nil
    }
}
