import AppCore
import Foundation
import SwiftUI
import UniformTypeIdentifiers

public struct AudioTool: Tool {
    public init() {}
    public let id = "audio"
    public let title = "Audio"
    public let systemImage = "waveform"

    static let supportedExtensions: Set<String> = [
        "m4a", "mp3", "wav", "aiff", "aif", "caf", "flac", "aac", "mov", "mp4", "m4v",
    ]

    public func accepts(_ input: MediaInput) -> Bool {
        if case .file(let url) = input {
            return Self.supportedExtensions.contains(url.pathExtension.lowercased())
        }
        return false
    }
}

public enum AudioAction: String, CaseIterable, Identifiable, Sendable {
    case transcribe
    case convert
    case trim

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .transcribe: "Transcribe & Subtitles"
        case .convert: "Convert Audio"
        case .trim: "Trim & Clean"
        }
    }

    public var systemImage: String {
        switch self {
        case .transcribe: "captions.bubble.fill"
        case .convert: "arrow.triangle.2.circlepath"
        case .trim: "scissors"
        }
    }

    public var tint: SidebarTint {
        switch self {
        case .transcribe: .teal
        case .convert: .blue
        case .trim: .orange
        }
    }

    public var summary: String {
        switch self {
        case .transcribe: "Turn speech in audio or video into text and subtitles offline"
        case .convert: "Convert audio or extract soundtracks to M4A, Lossless or WAV"
        case .trim: "Cut a time range or trim long silences from recordings"
        }
    }

    public var sidebarPage: ExtraToolPage {
        ExtraToolPage(id: id, title: title, systemImage: systemImage, tint: tint)
    }

    var emptyTitle: String { "Choose Audio or Video" }

    var emptyDetail: String {
        switch self {
        case .transcribe: "Pick an audio or video recording to transcribe on your device."
        case .convert: "Pick an audio or video file to convert into a new copy."
        case .trim: "Pick an audio or video file to trim or clean silence into a new copy."
        }
    }

    var primaryTitle: String {
        switch self {
        case .transcribe: "Transcribe"
        case .convert: "Convert Audio"
        case .trim: "Create Trimmed Copy"
        }
    }

    var resultSentence: String {
        switch self {
        case .transcribe: "Transcript ready. Processed offline on your device."
        case .convert: "Converted copy ready. The original is unchanged."
        case .trim: "Trimmed copy ready. The original is unchanged."
        }
    }

    static var allowedContentTypes: [UTType] {
        [.audio, .mpeg4Audio, .mp3, .wav, .aiff, .movie, .mpeg4Movie, .quickTimeMovie]
    }
}

extension SidebarTint {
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

extension AudioAction {
    var color: Color { tint.color }
}
