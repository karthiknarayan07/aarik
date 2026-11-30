import Foundation
import PDFKit

/// What the screens show about a chosen PDF, read once when it is chosen.
struct PDFDocumentInfo: Sendable, Equatable {
    /// Zero while the file is locked: a locked PDF doesn't reveal its pages.
    let pageCount: Int
    let byteSize: Int64
    let isLocked: Bool
    let isEncrypted: Bool
    let unsupported: [PDFFeature]

    var isUsable: Bool { !isLocked && unsupported.isEmpty }
}

/// Reads a PDF's facts with security-scoped access and file coordination. Call off the main actor.
enum PDFDocumentInspector {
    static func inspect(_ url: URL) throws -> PDFDocumentInfo {
        try coordinatedRead(url) { try info(at: $0) }
    }

    /// Whether the password opens the file. Nothing about the password is kept.
    static func accepts(password: String, for url: URL) throws -> Bool {
        try coordinatedRead(url) { readable in
            guard let document = PDFDocument(url: readable) else { throw PDFError.invalidInput }
            return !document.isLocked || document.unlock(withPassword: password)
        }
    }

    static func info(at url: URL) throws -> PDFDocumentInfo {
        guard let document = PDFDocument(url: url) else { throw PDFError.invalidInput }
        let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        if document.isLocked {
            return PDFDocumentInfo(pageCount: 0, byteSize: size, isLocked: true, isEncrypted: true, unsupported: [])
        }
        guard document.pageCount > 0 else { throw PDFError.invalidInput }
        return PDFDocumentInfo(
            pageCount: document.pageCount, byteSize: size, isLocked: false, isEncrypted: document.isEncrypted,
            unsupported: PDFStructuralSafety.unsupportedFeatures(document))
    }

    static func coordinatedRead<Value>(_ url: URL, _ body: (URL) throws -> Value) throws -> Value {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var outcome: Result<Value, any Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readable in
            outcome = Result { try body(readable) }
        }
        if let coordinationError { throw coordinationError }
        guard let outcome else { throw PDFError.invalidInput }
        return try outcome.get()
    }
}
