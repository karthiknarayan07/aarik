import Foundation
import SwiftUI
import UniformTypeIdentifiers

public struct TranscriptSegment: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let startSeconds: Double
    public let endSeconds: Double
    public let text: String

    public init(id: UUID = UUID(), startSeconds: Double, endSeconds: Double, text: String) {
        self.id = id
        self.startSeconds = max(0, startSeconds)
        self.endSeconds = max(startSeconds, endSeconds)
        self.text = text
    }
}

public struct TranscriptDocument: Equatable, Sendable {
    public let segments: [TranscriptSegment]
    public let plainText: String
    public let localeIdentifier: String

    public init(segments: [TranscriptSegment], localeIdentifier: String = Locale.current.identifier) {
        self.segments = segments
        self.plainText = segments.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n")
        self.localeIdentifier = localeIdentifier
    }

    public var wordCount: Int {
        plainText.split(whereSeparator: \.isWhitespace).count
    }

    public var isEmpty: Bool {
        plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public enum TranscriptExportFormat: String, CaseIterable, Identifiable, Sendable {
    case txt
    case markdown
    case srt
    case vtt

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .txt: "Plain Text (.txt)"
        case .markdown: "Markdown (.md)"
        case .srt: "SubRip Subtitles (.srt)"
        case .vtt: "WebVTT (.vtt)"
        }
    }

    public var fileExtension: String {
        switch self {
        case .txt: "txt"
        case .markdown: "md"
        case .srt: "srt"
        case .vtt: "vtt"
        }
    }

    public var contentType: UTType {
        switch self {
        case .txt: .plainText
        case .markdown: UTType(filenameExtension: "md") ?? .plainText
        case .srt: UTType(filenameExtension: "srt") ?? .plainText
        case .vtt: UTType(filenameExtension: "vtt") ?? .plainText
        }
    }
}

public enum TranscriptExporter {
    public static func render(_ document: TranscriptDocument, as format: TranscriptExportFormat) -> String {
        switch format {
        case .txt:
            return document.plainText
        case .markdown:
            return document.segments.map { segment in
                "[\(formatShortTimestamp(segment.startSeconds))] \(segment.text)"
            }.joined(separator: "\n\n")
        case .srt:
            return document.segments.enumerated().map { index, segment in
                let start = formatSubtitleTimestamp(segment.startSeconds, decimalSeparator: ",")
                let end = formatSubtitleTimestamp(
                    max(segment.endSeconds, segment.startSeconds + 0.1), decimalSeparator: ",")
                return "\(index + 1)\n\(start) --> \(end)\n\(segment.text)"
            }.joined(separator: "\n\n")
        case .vtt:
            let body = document.segments.map { segment in
                let start = formatSubtitleTimestamp(segment.startSeconds, decimalSeparator: ".")
                let end = formatSubtitleTimestamp(
                    max(segment.endSeconds, segment.startSeconds + 0.1), decimalSeparator: ".")
                return "\(start) --> \(end)\n\(segment.text)"
            }.joined(separator: "\n\n")
            return body.isEmpty ? "WEBVTT\n" : "WEBVTT\n\n\(body)"
        }
    }

    static func formatShortTimestamp(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let totalSeconds = Int(clamped)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let secs = totalSeconds % 60
        if hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    static func formatSubtitleTimestamp(_ seconds: Double, decimalSeparator: String) -> String {
        let clamped = max(0, seconds)
        let totalMillis = Int((clamped * 1000).rounded())
        let hours = totalMillis / 3_600_000
        let minutes = (totalMillis % 3_600_000) / 60_000
        let secs = (totalMillis % 60_000) / 1000
        let millis = totalMillis % 1000
        return String(format: "%02d:%02d:%02d%@%03d", hours, minutes, secs, decimalSeparator, millis)
    }
}

struct TranscriptTextDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    let text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        if let data = configuration.file.regularFileContents, let string = String(data: data, encoding: .utf8) {
            self.text = string
        } else {
            self.text = ""
        }
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

struct AudioCopyDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.audio, .movie] }
    let url: URL?

    init(url: URL?) {
        self.url = url
    }

    init(configuration: ReadConfiguration) throws {
        self.url = nil
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        guard let url else { throw CocoaError(.fileNoSuchFile) }
        return try FileWrapper(url: url, options: [])
    }
}
