import Foundation
import UniformTypeIdentifiers

/// High-level categories for files dropped on a universal drop target across tools.
public enum DropItemCategory: String, CaseIterable, Codable, Sendable {
    case video
    case image
    case pdf
    case audio
    case unsupported
}

/// Partitioned file URLs grouped by the kind of tool that can act on them.
public struct UniversalDropPartition: Equatable, Sendable {
    public let videos: [URL]
    public let images: [URL]
    public let pdfs: [URL]
    public let audio: [URL]
    public let unsupported: [URL]

    public init(
        videos: [URL] = [],
        images: [URL] = [],
        pdfs: [URL] = [],
        audio: [URL] = [],
        unsupported: [URL] = []
    ) {
        self.videos = videos
        self.images = images
        self.pdfs = pdfs
        self.audio = audio
        self.unsupported = unsupported
    }

    /// Video and image URLs handled directly by the media converter.
    public var convertibleMedia: [URL] { videos + images }

    /// Audio and video URLs that audio transcription, conversion or trimming can read.
    public var audioCapable: [URL] { audio + videos }

    /// Whether at least one dropped URL matched a supported tool input.
    public var hasAnySupported: Bool {
        !videos.isEmpty || !images.isEmpty || !pdfs.isEmpty || !audio.isEmpty
    }

    /// True when all supported files are videos or images and no PDFs or pure audio were dropped.
    public var isMediaOnly: Bool {
        !convertibleMedia.isEmpty && pdfs.isEmpty && audio.isEmpty
    }

    /// True when only PDF files were matched among supported inputs.
    public var isPDFOnly: Bool {
        !pdfs.isEmpty && videos.isEmpty && images.isEmpty && audio.isEmpty
    }

    /// True when only audio files were matched among supported inputs.
    public var isAudioOnly: Bool {
        !audio.isEmpty && videos.isEmpty && images.isEmpty && pdfs.isEmpty
    }

    /// Concise human-readable summary of supported item counts.
    public var summaryText: String {
        var parts: [String] = []
        if !videos.isEmpty { parts.append(countText(videos.count, singular: "Video")) }
        if !images.isEmpty { parts.append(countText(images.count, singular: "Image")) }
        if !pdfs.isEmpty { parts.append(countText(pdfs.count, singular: "PDF")) }
        if !audio.isEmpty { parts.append(countText(audio.count, singular: "Audio File")) }
        if parts.isEmpty { return "No supported files" }
        return parts.joined(separator: ", ")
    }

    private func countText(_ count: Int, singular: String) -> String {
        count == 1 ? "1 \(singular)" : "\(count) \(singular)s"
    }
}

/// Fast hover checks and disk-verified classification for universal file drops across tools.
public enum UniversalDropClassifier {
    private static let knownAudioExtensions: Set<String> = [
        "m4a", "mp3", "wav", "aiff", "aif", "caf", "flac", "aac", "opus", "ogg",
    ]

    /// Categorizes a `UTType` and directory/package flags without assuming tool internals.
    public static func category(contentType: UTType?, isDirectory: Bool, isPackage: Bool) -> DropItemCategory {
        guard !isDirectory, !isPackage, let contentType else { return .unsupported }
        if contentType.conforms(to: .pdf) { return .pdf }
        if contentType.conforms(to: .movie) { return .video }
        if contentType.conforms(to: .image) { return .image }
        if contentType.conforms(to: .audio) { return .audio }
        return .unsupported
    }

    /// Fast filename-only check used during drag hover without reading the disk.
    public static func looksSupported(_ url: URL) -> Bool {
        guard url.isFileURL, !url.hasDirectoryPath else { return false }
        let ext = url.pathExtension.lowercased()
        if knownAudioExtensions.contains(ext) { return true }
        guard let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .movie) || type.conforms(to: .image)
            || type.conforms(to: .pdf) || type.conforms(to: .audio)
    }

    /// Drag-hover check for provider type identifiers before any file promises resolve.
    public static func providersMightHoldSupportedFiles(_ typeIdentifiers: [[String]]) -> Bool {
        let uninformative: [UTType] = [.fileURL, .url, .item, .data, .content]
        return typeIdentifiers.contains { identifiers in
            let types = identifiers.compactMap { UTType($0) }
            if types.contains(where: {
                $0.conforms(to: .movie) || $0.conforms(to: .image)
                    || $0.conforms(to: .pdf) || $0.conforms(to: .audio)
            }) {
                return true
            }
            return types.allSatisfy { $0.isDynamic || uninformative.contains($0) }
        }
    }

    /// Checks up to `maxLookups` extensionless URLs on disk so dragging many files stays responsive.
    public static func mightContainSupportedFiles(
        _ urls: [URL], maxLookups: Int = 20, contentType: (URL) -> UTType? = diskContentType
    ) -> Bool {
        var lookups = 0
        for url in urls {
            if looksSupported(url) { return true }
            guard url.isFileURL, !url.hasDirectoryPath,
                UTType(filenameExtension: url.pathExtension) == nil, lookups < maxLookups
            else { continue }
            lookups += 1
            if let type = contentType(url),
                category(contentType: type, isDirectory: false, isPackage: false) != .unsupported
            {
                return true
            }
        }
        return false
    }

    /// Reads disk content type, returning nil for directories, packages, or unreadable URLs.
    public static func diskContentType(of url: URL) -> UTType? {
        guard let values = try? url.resourceValues(forKeys: [.contentTypeKey, .isDirectoryKey, .isPackageKey]),
            values.isDirectory != true, values.isPackage != true
        else { return nil }
        return values.contentType
    }

    /// Partitions `urls` using disk resource values. Call off the main actor.
    public static func partition(_ urls: [URL]) -> UniversalDropPartition {
        var videos: [URL] = []
        var images: [URL] = []
        var pdfs: [URL] = []
        var audio: [URL] = []
        var unsupported: [URL] = []

        for url in urls {
            guard url.isFileURL,
                let values = try? url.resourceValues(forKeys: [.contentTypeKey, .isDirectoryKey, .isPackageKey])
            else {
                unsupported.append(url)
                continue
            }
            var detected = category(
                contentType: values.contentType, isDirectory: values.isDirectory ?? false,
                isPackage: values.isPackage ?? false)
            if detected == .unsupported,
                values.isDirectory != true, values.isPackage != true,
                knownAudioExtensions.contains(url.pathExtension.lowercased())
            {
                detected = .audio
            }
            switch detected {
            case .video: videos.append(url)
            case .image: images.append(url)
            case .pdf: pdfs.append(url)
            case .audio: audio.append(url)
            case .unsupported: unsupported.append(url)
            }
        }
        return UniversalDropPartition(
            videos: videos, images: images, pdfs: pdfs, audio: audio, unsupported: unsupported)
    }
}
