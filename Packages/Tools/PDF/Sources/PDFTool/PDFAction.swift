import AppCore
import SwiftUI

/// The actions the PDF tool does. Each is also a destination: a sidebar row on the Mac, a row of the overview
/// on the iPhone.
public enum PDFAction: String, CaseIterable, Identifiable, Sendable {
    case lock, unlock, merge, extract, rotate, compress, ocr, organize
    case split, imagesToPDF, pdfToImages, docToPDF, watermark, pageNumbers, sign, redact, compare, fillForm, batchOCR
    case extractTables, outlineEditor, pageLayout

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .lock: "Lock"
        case .unlock: "Unlock"
        case .merge: "Merge"
        case .extract: "Extract Pages"
        case .rotate: "Rotate Pages"
        case .compress: "Compress"
        case .ocr: "OCR & Text"
        case .organize: "Organize Pages"
        case .split: "Split PDF"
        case .imagesToPDF: "Images to PDF"
        case .pdfToImages: "PDF to Images"
        case .docToPDF: "Docs to PDF"
        case .watermark: "Watermark"
        case .pageNumbers: "Page Numbers"
        case .sign: "Sign & Stamp"
        case .redact: "Redact Text"
        case .compare: "Compare PDFs"
        case .fillForm: "Fill Form"
        case .batchOCR: "Batch Vision OCR"
        case .extractTables: "Extract Tables"
        case .outlineEditor: "Outline & Chapters"
        case .pageLayout: "N-Up & Auto-Crop"
        }
    }

    public var systemImage: String {
        switch self {
        case .lock: "lock.fill"
        case .unlock: "lock.open.fill"
        case .merge: "doc.on.doc.fill"
        case .extract: "doc.badge.plus"
        case .rotate: "rotate.right.fill"
        case .compress: "arrow.down.circle.fill"
        case .ocr: "doc.text.viewfinder"
        case .organize: "rectangle.grid.2x2"
        case .split: "rectangle.split.2x1.fill"
        case .imagesToPDF: "photo.on.rectangle.angled"
        case .pdfToImages: "photo.stack.fill"
        case .docToPDF: "doc.richtext.fill"
        case .watermark: "drop.triangle.fill"
        case .pageNumbers: "number.square.fill"
        case .sign: "signature"
        case .redact: "eye.slash.fill"
        case .compare: "doc.on.doc.fill"
        case .fillForm: "list.bullet.clipboard.fill"
        case .batchOCR: "text.viewfinder"
        case .extractTables: "tablecells.fill"
        case .outlineEditor: "list.bullet.indent"
        case .pageLayout: "rectangle.grid.2x2.fill"
        }
    }

    public var tint: SidebarTint {
        switch self {
        case .lock: .blue
        case .unlock: .green
        case .merge: .orange
        case .extract: .purple
        case .rotate: .pink
        case .compress: .teal
        case .ocr: .indigo
        case .organize: .red
        case .split: .yellow
        case .imagesToPDF: .blue
        case .pdfToImages: .teal
        case .docToPDF: .indigo
        case .watermark: .purple
        case .pageNumbers: .blue
        case .sign: .green
        case .redact: .red
        case .compare: .indigo
        case .fillForm: .teal
        case .batchOCR: .indigo
        case .extractTables: .teal
        case .outlineEditor: .purple
        case .pageLayout: .orange
        }
    }

    public var summary: String {
        switch self {
        case .lock: "Add a password to open the PDF"
        case .unlock: "Remove a password you know"
        case .merge: "Combine PDFs in the order you choose"
        case .extract: "Make a new PDF from selected pages"
        case .rotate: "Turn pages that are sideways or upside down"
        case .compress: "Shrink large or scanned PDFs for email and uploads"
        case .ocr: "Make scanned PDFs searchable and copy their text"
        case .organize: "Reorder, rotate, delete, or extract pages visually"
        case .split: "Split a PDF by page count or custom page ranges"
        case .imagesToPDF: "Combine images into one multi-page PDF with Fit, A4 or Letter sizing"
        case .pdfToImages: "Export PDF pages as PNG or JPEG images"
        case .docToPDF: "Convert Markdown, HTML, RTF or plain text files into clean PDFs"
        case .watermark: "Stamp a translucent diagonal watermark across every page"
        case .pageNumbers: "Add page numbers or Bates stamps across every page"
        case .sign: "Sign, initial or date-stamp a PDF locally and flatten it"
        case .redact: "Permanently black out matching text so nothing hidden can be copied"
        case .compare: "Spot text and page changes between two PDFs offline"
        case .fillForm: "Fill interactive PDF form fields and optionally flatten offline"
        case .batchOCR: "Batch-OCR up to 50 images & PDFs with entity extraction and export"
        case .extractTables: "Extract structured tables & invoices from PDFs to CSV, Excel TSV, JSON or Markdown"
        case .outlineEditor: "Edit PDF bookmarks, auto-detect headings, copy Markdown TOC, or split by chapter"
        case .pageLayout: "Compose 2-Up/4-Up/6-Up sheets, auto-crop white margins & stamp headers or footers"
        }
    }

    /// The row this action has under the PDF group of the Mac sidebar.
    public var sidebarPage: ExtraToolPage {
        ExtraToolPage(id: id, title: title, systemImage: systemImage, tint: tint)
    }

    var usesPages: Bool { self == .extract || self == .rotate }
    public var takesSeveralFiles: Bool {
        self == .merge || self == .imagesToPDF || self == .compare || self == .batchOCR
    }

    /// "Choose a PDF" or "Choose PDFs".
    var emptyTitle: String {
        switch self {
        case .imagesToPDF: "Choose Images"
        case .docToPDF: "Choose a Document"
        case .batchOCR: "Choose Images or PDFs"
        case .merge, .compare: "Choose PDFs"
        default: "Choose a PDF"
        }
    }

    var emptyDetail: String {
        switch self {
        case .lock: "Pick the PDF to protect with a password. A new copy is made."
        case .unlock: "Pick a locked PDF and enter its password. A new copy is made."
        case .merge: "Pick two or more PDFs, then put them in order."
        case .extract: "Pick a PDF, then choose the pages to keep."
        case .rotate: "Pick a PDF, then turn the pages that need it."
        case .compress: "Pick a PDF to shrink its file size. A new copy is made."
        case .ocr: "Pick a PDF to recognize text on your device. A searchable copy is made."
        case .organize: "Pick a PDF, then reorder, remove or turn its pages."
        case .split: "Pick a PDF to split into smaller verified PDFs."
        case .imagesToPDF: "Pick one or more images, put them in order and save one PDF."
        case .pdfToImages: "Pick a PDF to render each page as an image."
        case .docToPDF: "Pick a Markdown, HTML, RTF or text file to turn into a PDF."
        case .watermark: "Pick a PDF and enter watermark text to stamp across each page."
        case .pageNumbers: "Pick a PDF and configure page numbering or Bates stamp formatting."
        case .sign: "Pick a PDF, draw or type your signature, and place it on the pages you want."
        case .redact: "Pick a PDF and list words or patterns to permanently erase."
        case .compare: "Pick two PDFs to compare their pages and text changes side by side."
        case .fillForm: "Pick a PDF with interactive form fields to fill out locally and save a new copy."
        case .batchOCR: "Pick up to 50 images or PDFs to recognize text, extract entities, and export offline."
        case .extractTables: "Pick a PDF with tables or invoices to detect, edit, and export offline."
        case .outlineEditor: "Pick a PDF to inspect bookmarks, auto-detect headings, or split into chapters offline."
        case .pageLayout: "Pick a PDF to arrange N-Up sheets, auto-crop white margins, or add headers & footers."
        }
    }

    /// The prominent button's title, for what is chosen now.
    func primaryTitle(documents: Int, pages: Int) -> String {
        switch self {
        case .lock: "Lock PDF"
        case .unlock: "Unlock PDF"
        case .merge: "Merge \(max(documents, 2)) PDFs"
        case .extract: "Extract \(pages) \(pages == 1 ? "Page" : "Pages")"
        case .rotate: "Rotate \(pages) \(pages == 1 ? "Page" : "Pages")"
        case .compress: "Compress PDF"
        case .ocr: "Run OCR"
        case .organize: "Save \(pages) \(pages == 1 ? "Page" : "Pages")"
        case .split: "Split PDF"
        case .imagesToPDF: "Make PDF from \(max(documents, 1)) \(documents == 1 ? "Image" : "Images")"
        case .pdfToImages: "Export Images"
        case .docToPDF: "Convert to PDF"
        case .watermark: "Add Watermark"
        case .pageNumbers: "Add Page Numbers"
        case .sign: "Apply Signature"
        case .redact: "Redact PDF"
        case .compare: "Compare PDFs"
        case .fillForm: "Fill Form"
        case .batchOCR: "Run Batch OCR"
        case .extractTables: "Extract Tables"
        case .outlineEditor: "Save Outline"
        case .pageLayout: "Export Layout PDF"
        }
    }

    /// What the result card says was made.
    var resultSentence: String {
        switch self {
        case .lock: "Locked copy ready. The original is unchanged."
        case .unlock: "Unlocked copy ready. The original is unchanged."
        case .merge: "Merged copy ready. The originals are unchanged."
        case .extract: "Extracted copy ready. The original is unchanged."
        case .rotate: "Rotated copy ready. The original is unchanged."
        case .compress: "Compressed copy ready. The original is unchanged."
        case .ocr: "Searchable copy ready. The original is unchanged."
        case .organize: "Organized copy ready. The original is unchanged."
        case .split: "Split PDFs ready. The original is unchanged."
        case .imagesToPDF: "PDF created from images. The originals are unchanged."
        case .pdfToImages: "Page images ready. The original PDF is unchanged."
        case .docToPDF: "PDF created from your document. The original is unchanged."
        case .watermark: "Watermarked copy ready. The original is unchanged."
        case .pageNumbers: "Numbered copy ready. The original is unchanged."
        case .sign: "Signed copy ready. The original is unchanged."
        case .redact: "Redacted copy verified. Hidden text in redacted areas cannot be recovered."
        case .compare: "Comparison complete. Neither PDF was modified."
        case .fillForm: "Filled copy ready. The original is unchanged."
        case .batchOCR: "Batch OCR vault ready. The originals are unchanged."
        case .extractTables: "Extracted tables ready. The original is unchanged."
        case .outlineEditor: "Outline copy ready. The original is unchanged."
        case .pageLayout: "Layout copy ready. The original is unchanged."
        }
    }
}

extension SidebarTint {
    /// The system colour for the name.
    var color: Color {
        switch self {
        case .blue: .blue
        case .green: .green
        case .orange: .orange
        case .red: .red
        case .purple: .purple
        case .pink: .pink
        case .teal: .teal
        case .indigo: .indigo
        case .yellow: .yellow
        case .gray: .gray
        }
    }
}

extension PDFAction {
    var color: Color { tint.color }
}
