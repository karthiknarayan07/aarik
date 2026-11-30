import CoreGraphics
import PDFKit

/// Features PDFKit may not carry faithfully when rewriting or copying pages.
enum PDFStructuralSafety {
    static func supportsRewrite(_ document: PDFDocument) -> Bool {
        guard let catalog = document.documentRef?.catalog else { return false }
        var object: CGPDFObjectRef?
        if CGPDFDictionaryGetObject(catalog, "AcroForm", &object)
            || CGPDFDictionaryGetObject(catalog, "Perms", &object)
        {
            return false
        }
        var names: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(catalog, "Names", &names), let names,
            CGPDFDictionaryGetObject(names, "EmbeddedFiles", &object)
                || CGPDFDictionaryGetObject(names, "JavaScript", &object)
        {
            return false
        }
        return true
    }
}
