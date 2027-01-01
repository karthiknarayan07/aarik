import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Tracks an active in-app drag of tool output file(s) so destination surfaces can highlight supported tools and
/// gray out incompatible ones in real time.
@MainActor
@Observable
public final class StudioDragSession {
    public private(set) var activeURLs: [URL] = []

    public var isActive: Bool { !activeURLs.isEmpty }

    public var primaryFileName: String {
        activeURLs.first?.lastPathComponent ?? ""
    }

    @ObservationIgnored
    private var autoExpireTask: Task<Void, Never>?

    public init() {}

    /// Marks the start of a drag carrying `urls`, starting a safety expiration timer in case the OS cancels the drag
    /// outside our drop targets.
    public func begin(urls: [URL]) {
        let valid = urls.filter(\.isFileURL)
        guard !valid.isEmpty else { return }
        activeURLs = valid
        scheduleAutoExpire(seconds: 25)
    }

    /// Refreshes the active drag timer while the user hovers over drop targets.
    public func touch() {
        guard isActive else { return }
        scheduleAutoExpire(seconds: 15)
    }

    /// Ends the drag session and restores all tool cards to normal appearance.
    public func end() {
        autoExpireTask?.cancel()
        autoExpireTask = nil
        if !activeURLs.isEmpty {
            activeURLs = []
        }
    }

    private func scheduleAutoExpire(seconds: Int) {
        autoExpireTask?.cancel()
        autoExpireTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.end()
        }
    }
}

extension EnvironmentValues {
    @Entry public var studioDragSession: StudioDragSession? = nil
}

/// Deterministic compatibility rules determining whether a set of dragged/output files can be dropped onto a given
/// studio tool or sub-action.
public enum StudioToolInputCompatibility: Sendable {
    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "webp", "tiff", "tif",
        "gif", "bmp", "avif", "dng", "cr2", "cr3", "nef", "arw",
    ]
    private static let videoExtensions: Set<String> = [
        "mov", "mp4", "m4v", "mkv", "webm", "avi", "ts", "mts", "m2ts", "3gp",
    ]
    private static let audioExtensions: Set<String> = [
        "m4a", "mp3", "wav", "aiff", "aif", "caf", "flac", "aac", "opus", "ogg", "m4r",
    ]
    private static let documentExtensions: Set<String> = [
        "md", "markdown", "txt", "rtf", "html", "htm",
    ]
    private static let tabularExtensions: Set<String> = [
        "csv", "tsv", "json",
    ]
    private static let manifestExtensions: Set<String> = [
        "sha256", "sha512",
    ]

    /// Returns `true` when at least one URL in `urls` is supported by the target `(toolID, page)`.
    public static func supports(urls: [URL], toolID: String, page: String?) -> Bool {
        let valid = urls.filter(\.isFileURL)
        guard !valid.isEmpty else { return false }
        return valid.contains { supportsSingleFile($0, toolID: toolID, page: page) }
    }

    /// Returns `true` when at least one route in a suite supports the dragged `urls`.
    public static func supportsAny(urls: [URL], toolID: String, pages: [String?]) -> Bool {
        pages.contains { supports(urls: urls, toolID: toolID, page: $0) }
    }

    private static func supportsSingleFile(_ url: URL, toolID: String, page: String?) -> Bool {
        let isFolder = isDirectory(url)
        let ext = url.pathExtension.lowercased()
        let isPDF = !isFolder && ext == "pdf"
        let isImage = !isFolder && isImageFile(ext: ext)
        let isVideo = !isFolder && isVideoFile(ext: ext)
        let isAudio = !isFolder && isAudioFile(ext: ext)
        let isZip = !isFolder && ext == "zip"
        let isDoc = !isFolder && documentExtensions.contains(ext)
        let isTabular = !isFolder && tabularExtensions.contains(ext)
        let isManifest = !isFolder && manifestExtensions.contains(ext)

        switch toolID {
        case "downscale-video":
            switch page {
            case "files", "queue", nil:
                return isVideo || isImage
            case "photos", "completed":
                return false
            default:
                return isVideo || isImage
            }

        case "pdf":
            switch page {
            case "scan":
                return false
            case "imagesToPDF":
                return isImage
            case "docToPDF":
                return isDoc
            case "batchOCR":
                return isPDF || isImage
            case nil:
                return isPDF || isImage || isDoc
            default:
                return isPDF
            }

        case "audio":
            return isAudio || isVideo

        case "metadata":
            switch page {
            case "rename":
                return !isFolder
            default:
                return isImage || isVideo || isPDF || isAudio
            }

        case "cleaner":
            switch page {
            case "photosAudit", "photosDeepHygiene":
                return false
            case "folderDiff", "organizeFolder":
                return isFolder
            case "duplicates", "clutter", nil:
                return true
            default:
                return true
            }

        case "filelab":
            switch page {
            case "image-studio", "batch-resize", "watermark-frame", "color-palette", "photo-collage", "qrStudio":
                return isImage
            case "video-storyboard", "video-crop", "video-trim", "video-gif":
                return isVideo
            case "archive-peek":
                return isZip
            case "data-table":
                return isTabular
            case "checksum-manifest":
                return isFolder || isManifest
            case "dev-utils":
                return !isFolder && (isTabular || ext == "txt" || ext == "jwt" || ext == "xml")
            case "checksum":
                return !isFolder
            case "archive", nil:
                return true
            default:
                return true
            }

        default:
            return false
        }
    }

    private static func isDirectory(_ url: URL) -> Bool {
        if url.hasDirectoryPath { return true }
        return (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    private static func isImageFile(ext: String) -> Bool {
        if imageExtensions.contains(ext) { return true }
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .image)
    }

    private static func isVideoFile(ext: String) -> Bool {
        if videoExtensions.contains(ext) { return true }
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .movie) || type.conforms(to: .video)
    }

    private static func isAudioFile(ext: String) -> Bool {
        if audioExtensions.contains(ext) { return true }
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .audio)
    }
}
