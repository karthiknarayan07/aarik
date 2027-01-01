import Foundation

/// What a Finder Services item for the PDF tool asks for: one action and the PDFs to start it with. The Mac app
/// builds it from the service pasteboard's file URLs and the item's `NSUserData` (the action's raw value), so the
/// decision is testable without a pasteboard or a window.
public struct PDFServiceRequest: Equatable, Sendable {
    public let action: PDFAction
    public let urls: [URL]

    public init(action: PDFAction, urls: [URL]) {
        self.action = action
        self.urls = urls
    }

    /// Why a service call can't be used, in the words the Services menu shows.
    public enum Failure: Error, Equatable, Sendable {
        case unknownAction
        case noPDFs

        public var message: String {
            switch self {
            case .unknownAction: "This PDF action isn’t available."
            case .noPDFs: "No PDFs were selected."
            }
        }
    }

    /// The action named by `userData`, with the PDFs among `urls` in their order. Folders, packages and other kinds of
    /// file are left out; with none left the call fails. Actions that take one file keep only the first PDF.
    public static func make(urls: [URL], userData: String?) -> Result<PDFServiceRequest, Failure> {
        guard let userData, let action = PDFAction(rawValue: userData) else { return .failure(.unknownAction) }
        if action == .imagesToPDF {
            let images = images(in: urls)
            guard !images.isEmpty else { return .failure(.noPDFs) }
            return .success(PDFServiceRequest(action: action, urls: images))
        }
        if action == .docToPDF {
            let docs = documents(in: urls)
            guard !docs.isEmpty else { return .failure(.noPDFs) }
            return .success(PDFServiceRequest(action: action, urls: [docs[0]]))
        }
        if action == .batchOCR {
            let supported = urls.filter { url in
                guard url.isFileURL else { return false }
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                if values?.isDirectory == true || values?.isPackage == true { return false }
                return BatchVisionOCRService.isSupportedInput(url)
            }
            guard !supported.isEmpty else { return .failure(.noPDFs) }
            return .success(PDFServiceRequest(action: action, urls: supported))
        }
        let pdfs = pdfs(in: urls)
        guard !pdfs.isEmpty else { return .failure(.noPDFs) }
        return .success(PDFServiceRequest(action: action, urls: action.takesSeveralFiles ? pdfs : [pdfs[0]]))
    }

    /// The file URLs among `urls` that are supported images (not folders or packages), in order.
    public static func images(in urls: [URL]) -> [URL] {
        urls.filter { url in
            guard url.isFileURL else { return false }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            if values?.isDirectory == true || values?.isPackage == true { return false }
            return PDFImageConverter.isSupportedImage(url)
        }
    }

    /// The file URLs among `urls` that are supported text/Markdown/HTML/RTF files, in order.
    public static func documents(in urls: [URL]) -> [URL] {
        urls.filter { url in
            guard url.isFileURL else { return false }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            if values?.isDirectory == true || values?.isPackage == true { return false }
            return PDFDocumentConverter.isSupportedDocument(url)
        }
    }

    /// The file URLs among `urls` that are PDF documents (not folders or packages), in order.
    public static func pdfs(in urls: [URL]) -> [URL] {
        urls.filter { url in
            guard url.isFileURL else { return false }
            let values = try? url.resourceValues(forKeys: [.contentTypeKey, .isDirectoryKey, .isPackageKey])
            if values?.isDirectory == true || values?.isPackage == true { return false }
            if let type = values?.contentType, type.conforms(to: .pdf) { return true }
            return url.pathExtension.lowercased() == "pdf"
        }
    }
}

extension PDFAction {
    /// The title of this action's Services menu item in Finder.
    public var serviceTitle: String {
        switch self {
        case .lock: "Lock PDF"
        case .unlock: "Unlock PDF"
        case .merge: "Merge PDFs"
        case .extract: "Extract PDF Pages"
        case .rotate: "Rotate PDF Pages"
        case .compress: "Compress PDF"
        case .ocr: "OCR PDF"
        case .organize: "Organize PDF Pages"
        case .split: "Split PDF"
        case .imagesToPDF: "Images to PDF"
        case .pdfToImages: "Export PDF Pages as Images"
        case .docToPDF: "Convert Document to PDF"
        case .watermark: "Watermark PDF"
        case .pageNumbers: "Number PDF Pages"
        case .sign: "Sign PDF"
        case .redact: "Redact PDF"
        case .compare: "Compare PDFs"
        case .fillForm: "Fill PDF Form"
        case .batchOCR: "Batch Vision OCR"
        case .extractTables: "Extract PDF Tables"
        case .outlineEditor: "Edit PDF Outline"
        case .pageLayout: "PDF N-Up & Auto-Crop"
        }
    }
}
