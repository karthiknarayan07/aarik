import Foundation

/// File names for verified copies: derived from the input, safe on every file system, never hidden.
enum PDFOutputName {
    static let maxStemCharacters = 80
    static let marker = ".pdf-tool-owned"

    static func make(inputs: [URL], operation: PDFOperation) -> String {
        let stem = sanitizedStem(inputs.first?.deletingPathExtension().lastPathComponent ?? "")
        return "\(stem) (\(suffix(for: operation))).pdf"
    }

    static func suffix(for operation: PDFOperation) -> String {
        switch operation {
        case .protect: "Locked"
        case .unlock: "Unlocked"
        case .merge: "Merged"
        case .rotate: "Rotated"
        case .extract(let pages): extractSuffix(pages)
        case .compress: "Compressed"
        case .ocr: "Searchable"
        case .organize: "Organized"
        case .watermark: "Watermarked"
        case .pageNumbers: "Numbered"
        case .sign: "Signed"
        case .redact: "Redacted"
        }
    }

    /// "Page 3", "Pages 2–5" for a run of pages, "Pages 1, 3, 7" for a few, else "Selected Pages".
    static func extractSuffix(_ zeroBased: [Int]) -> String {
        let pages = Array(Set(zeroBased.map { $0 + 1 })).sorted()
        guard let first = pages.first, let last = pages.last else { return "Pages" }
        if pages.count == 1 { return "Page \(first)" }
        if last - first + 1 == pages.count { return "Pages \(first)–\(last)" }
        if pages.count <= 4 { return "Pages " + pages.map(String.init).joined(separator: ", ") }
        return "Selected Pages"
    }

    static func sanitizedStem(_ raw: String) -> String {
        var text = String(
            String.UnicodeScalarView(
                raw.unicodeScalars.compactMap { scalar in
                    if scalar == "/" || scalar == ":" || scalar == "\\" { return "-" }
                    return scalar.properties.generalCategory == .control ? nil : scalar
                }))
        func trimmed(_ value: String) -> String {
            String(
                value.drop(while: { $0 == "." || $0.isWhitespace }).reversed().drop(while: \.isWhitespace).reversed())
        }
        text = trimmed(text)
        if text.count > maxStemCharacters { text = trimmed(String(text.prefix(maxStemCharacters))) }
        return text.isEmpty ? "Document" : text
    }

    /// A name the store accepts as its one output: a visible `.pdf` that is a single safe path component.
    static func isValid(_ name: String) -> Bool {
        guard name.hasSuffix(".pdf"), name.count > ".pdf".count, !name.hasPrefix("."), name.utf8.count <= 255 else {
            return false
        }
        return !name.unicodeScalars.contains {
            $0 == "/" || $0 == ":" || $0 == "\0" || $0.properties.generalCategory == .control
        }
    }
}
