import AppCore
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Tool module for stripping private metadata, inspecting/comparing tags, fixing capture dates, and batch renaming.
public struct MetadataTool: Tool {
    public init() {}

    public let id = "metadata"
    public let title = "Privacy & Files"
    public let systemImage = "shield.lefthalf.filled"

    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tiff", "tif", "webp", "gif"]
    static let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]
    static let audioExtensions: Set<String> = ["m4a", "mp3", "wav", "aiff", "aif", "caf", "aac", "flac"]
    static let pdfExtensions: Set<String> = ["pdf"]

    public static let supportedExtensions: Set<String> =
        imageExtensions.union(videoExtensions).union(audioExtensions).union(pdfExtensions)

    public func accepts(_ input: MediaInput) -> Bool {
        if case .file(let url) = input {
            return Self.supportedExtensions.contains(url.pathExtension.lowercased())
        }
        return false
    }
}

/// Supported file kind inside the Metadata suite.
public enum MetadataFileKind: String, Sendable, Equatable, Hashable {
    case image
    case video
    case audio
    case pdf
    case other

    public static func detect(for url: URL) -> MetadataFileKind {
        let ext = url.pathExtension.lowercased()
        if MetadataTool.pdfExtensions.contains(ext) { return .pdf }
        if MetadataTool.imageExtensions.contains(ext) { return .image }
        if MetadataTool.videoExtensions.contains(ext) { return .video }
        if MetadataTool.audioExtensions.contains(ext) { return .audio }
        if let type = UTType(filenameExtension: ext) {
            if type.conforms(to: .pdf) { return .pdf }
            if type.conforms(to: .image) { return .image }
            if type.conforms(to: .movie) { return .video }
            if type.conforms(to: .audio) { return .audio }
        }
        return .other
    }
}

/// Actions offered inside the Privacy & Files sidebar / overview.
public enum MetadataAction: String, CaseIterable, Identifiable, Sendable {
    case scrub
    case inspect
    case specMatrix
    case fixDates
    case rename

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .scrub: "Clean Metadata"
        case .inspect: "Inspect & Compare"
        case .specMatrix: "Spec Matrix"
        case .fixDates: "Fix Capture Dates"
        case .rename: "Batch Rename"
        }
    }

    public var systemImage: String {
        switch self {
        case .scrub: "shield.checkered"
        case .inspect: "info.circle.fill"
        case .specMatrix: "tablecells"
        case .fixDates: "calendar.badge.clock"
        case .rename: "textformat.abc"
        }
    }

    public var tint: SidebarTint {
        switch self {
        case .scrub: .green
        case .inspect: .blue
        case .specMatrix: .teal
        case .fixDates: .orange
        case .rename: .purple
        }
    }

    public var color: Color {
        switch tint {
        case .green: .green
        case .blue: .blue
        case .orange: .orange
        case .purple: .purple
        case .teal: .teal
        case .pink: .pink
        case .indigo: .indigo
        case .red: .red
        case .yellow: .yellow
        case .gray: .gray
        }
    }

    public var summary: String {
        switch self {
        case .scrub: "Strip GPS location, camera serials, author names and device tags into verified copies"
        case .inspect: "Inspect hidden GPS, camera and document tags or compare two files side by side"
        case .specMatrix: "Compare up to 10 videos, photos, audio files, or PDFs side by side and export specs"
        case .fixDates: "Sync file timestamps to embedded capture dates or shift timezones cleanly"
        case .rename: "Rename files with date, resolution and counter tokens with dry-run preview and Undo"
        }
    }

    public var sidebarPage: ExtraToolPage {
        ExtraToolPage(id: id, title: title, systemImage: systemImage, tint: tint)
    }

    public static var allowedContentTypes: [UTType] {
        [.image, .movie, .audio, .pdf]
    }
}
