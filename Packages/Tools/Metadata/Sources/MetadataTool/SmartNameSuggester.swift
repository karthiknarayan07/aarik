import Assistant
import Foundation
import ImageIO
import PDFKit
import Vision

/// Suggests descriptive offline filenames from PDF text, image OCR (Vision), and on-device `LanguageModelClient`.
public enum SmartNameSuggester {
    public static func suggestStems(
        for urls: [URL],
        using client: any LanguageModelClient
    ) async -> [String: String] {
        var result: [String: String] = [:]
        for url in urls {
            if Task.isCancelled { break }
            if let stem = await suggestStem(for: url, using: client) {
                result[url.standardizedFileURL.path] = stem
            }
        }
        return result
    }

    public static func suggestStem(
        for url: URL,
        using client: any LanguageModelClient
    ) async -> String? {
        let snippet = await extractSnippet(for: url)
        let capture = await CaptureDateFixer.detectCaptureDate(of: url).date
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "yyyy-MM-dd"
        let dateStr = dateFormatter.string(from: capture)

        guard let snippet, !snippet.isEmpty else {
            return nil
        }

        let prompt = """
            File: \(url.lastPathComponent)
            Date: \(dateStr)
            Extracted text:
            \(String(snippet.prefix(1000)))
            """
        let instructions = """
            Suggest one concise, descriptive filename stem (without extension) in the format YYYY-MM-DD_Short_Title.
            Use only letters, numbers, underscores, or hyphens. Keep it under 48 characters. Reply with only the stem.
            """
        guard let raw = try? await client.respond(to: prompt, instructions: instructions) else {
            return nil
        }
        let cleaned = sanitizeSuggestedStem(raw)
        return cleaned.isEmpty ? nil : cleaned
    }

    static func extractSnippet(for url: URL) async -> String? {
        await Task.detached(priority: .utility) {
            let ext = url.pathExtension.lowercased()
            if ext == "pdf" {
                guard let doc = PDFDocument(url: url), let page = doc.page(at: 0) else { return nil }
                let text = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return text.isEmpty ? nil : String(text.prefix(1200))
            }
            if ["txt", "md", "markdown", "log"].contains(ext) {
                guard let data = try? Data(contentsOf: url) else { return nil }
                let text = String(decoding: data.prefix(2048), as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : text
            }
            if MetadataTool.imageExtensions.contains(ext) {
                return recognizeImageText(at: url)
            }
            return nil
        }.value
    }

    private static func recognizeImageText(at url: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        guard (try? handler.perform([request])) != nil else { return nil }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? nil : String(joined.prefix(1200))
    }

    static func sanitizeSuggestedStem(_ raw: String) -> String {
        let firstLine =
            raw.components(separatedBy: .newlines).first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let unquoted = firstLine.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`"))
        let noExt =
            unquoted.lowercased().hasSuffix(".pdf") || unquoted.lowercased().hasSuffix(".jpg")
            ? URL(filePath: unquoted).deletingPathExtension().lastPathComponent
            : unquoted
        let replaced = noExt.replacingOccurrences(of: " ", with: "_")
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let filtered = String(
            replaced.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        let collapsed = filtered.replacingOccurrences(of: "_+", with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_-"))
        return String(collapsed.prefix(48))
    }
}
