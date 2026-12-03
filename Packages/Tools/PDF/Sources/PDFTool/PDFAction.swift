import AppCore
import SwiftUI

/// The actions the PDF tool does. Each is also a destination: a sidebar row on the Mac, a row of the overview
/// on the iPhone.
public enum PDFAction: String, CaseIterable, Identifiable, Sendable {
    case lock, unlock, merge, extract, rotate, compress, ocr, organize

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
        case .organize: "square.grid.2x2.fill"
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
        case .organize: "Reorder, remove and rotate pages in one PDF"
        }
    }

    /// The row this action has under the PDF group of the Mac sidebar.
    public var sidebarPage: ExtraToolPage {
        ExtraToolPage(id: id, title: title, systemImage: systemImage, tint: tint)
    }

    var usesPages: Bool { self == .extract || self == .rotate }
    public var takesSeveralFiles: Bool { self == .merge }

    /// "Choose a PDF" or "Choose PDFs".
    var emptyTitle: String { takesSeveralFiles ? "Choose PDFs" : "Choose a PDF" }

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
