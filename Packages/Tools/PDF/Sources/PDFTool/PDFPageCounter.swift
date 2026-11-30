import Foundation
import PDFKit

enum PDFPageCounter {
    /// Reads a page count with security-scoped access and file coordination. Call off the main actor.
    static func pageCount(of url: URL) throws -> Int {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var outcome: Result<Int, any Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readable in
            outcome = Result { try count(at: readable) }
        }
        if let coordinationError { throw coordinationError }
        guard let outcome else { throw PDFError.invalidInput }
        return try outcome.get()
    }

    static func count(at url: URL) throws -> Int {
        guard let document = PDFDocument(url: url) else { throw PDFError.invalidInput }
        if document.isLocked { throw PDFError.password }
        guard document.pageCount > 0 else { throw PDFError.invalidInput }
        return document.pageCount
    }

    /// Keeps both steppers inside the document and the first page at or before the last.
    static func clamp(first: Int, last: Int, count: Int, changedFirst: Bool) -> (first: Int, last: Int) {
        let upper = max(count, 1)
        var first = min(max(first, 1), upper)
        var last = min(max(last, 1), upper)
        if first > last { if changedFirst { last = first } else { first = last } }
        return (first, last)
    }
}
