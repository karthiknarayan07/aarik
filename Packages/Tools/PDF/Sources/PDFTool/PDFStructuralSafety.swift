import CoreGraphics
import PDFKit

/// A document feature a rewrite could lose, named so the refusal can say what was found.
public enum PDFFeature: String, CaseIterable, Sendable {
    case forms, signatures, comments, bookmarks, attachments, scripts

    var label: String {
        switch self {
        case .forms: "forms"
        case .signatures: "signatures or permissions"
        case .comments: "comments or links"
        case .bookmarks: "bookmarks"
        case .attachments: "attachments"
        case .scripts: "scripts"
        }
    }

    static func sentence(_ features: [PDFFeature]) -> String {
        let labels = features.map(\.label)
        guard let last = labels.last else { return "features" }
        return labels.count == 1 ? last : labels.dropLast().joined(separator: ", ") + " and " + last
    }
}

/// Features PDFKit may not carry faithfully when rewriting or copying pages.
enum PDFStructuralSafety {
    /// Every feature found, in `PDFFeature.allCases` order. Empty means a rewrite is safe.
    static func unsupportedFeatures(_ document: PDFDocument) -> [PDFFeature] {
        guard let catalog = document.documentRef?.catalog else { return [.forms] }
        var found: Set<PDFFeature> = []
        var object: CGPDFObjectRef?
        if CGPDFDictionaryGetObject(catalog, "AcroForm", &object) { found.insert(.forms) }
        if CGPDFDictionaryGetObject(catalog, "Perms", &object) { found.insert(.signatures) }
        var names: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(catalog, "Names", &names), let names {
            if CGPDFDictionaryGetObject(names, "EmbeddedFiles", &object) { found.insert(.attachments) }
            if CGPDFDictionaryGetObject(names, "JavaScript", &object) { found.insert(.scripts) }
        }
        if document.outlineRoot != nil { found.insert(.bookmarks) }
        if (0..<document.pageCount).contains(where: { document.page(at: $0)?.annotations.isEmpty == false }) {
            found.insert(.comments)
        }
        return PDFFeature.allCases.filter(found.contains)
    }
}
