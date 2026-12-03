import AppCore
import Foundation
import ImageIO

/// Clutter category identified by `FolderClutterScanner`.
public enum ClutterCategory: String, CaseIterable, Identifiable, Sendable {
    case largeFile
    case screenRecording
    case oldScreenshot

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .largeFile: "Large File"
        case .screenRecording: "Screen Recording"
        case .oldScreenshot: "Screenshot"
        }
    }

    public var systemImage: String {
        switch self {
        case .largeFile: "externaldrive.fill"
        case .screenRecording: "record.circle"
        case .oldScreenshot: "camera.viewfinder"
        }
    }
}

/// Configurable thresholds for spotting large or stale clutter files.
public enum ClutterSizeThreshold: Int64, CaseIterable, Identifiable, Sendable {
    case mb1 = 1_000_000
    case mb10 = 10_000_000
    case mb25 = 25_000_000
    case mb100 = 100_000_000
    case mb500 = 500_000_000

    public var id: Int64 { rawValue }

    public var title: String {
        ByteCountFormatter.string(fromByteCount: rawValue, countStyle: .file)
    }

    public static let primaryCases: [ClutterSizeThreshold] = [.mb10, .mb25, .mb100, .mb500]
}

/// One scanned clutter item with category, byte size, and creation/modification date.
public struct ClutterItem: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { url.standardizedFileURL.path }
    public let url: URL
    public let category: ClutterCategory
    public let fileSize: Int64
    public let date: Date?

    public var name: String { url.lastPathComponent }

    public init(url: URL, category: ClutterCategory, fileSize: Int64, date: Date?) {
        self.url = url
        self.category = category
        self.fileSize = fileSize
        self.date = date
    }
}

/// Scans folders for oversized files, screen recordings, and screenshots without modifying or deleting anything.
public enum FolderClutterScanner {
    private static let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff"]

    public static func scan(
        urls: [URL],
        minLargeFileBytes: Int64 = ClutterSizeThreshold.mb25.rawValue,
        includeScreenshots: Bool = true,
        includeScreenRecordings: Bool = true,
        screenshotMinAgeDays: Int = 0,
        now: Date = Date(),
        checkpoint: @escaping @Sendable () throws -> Void = { try Task.checkCancellation() }
    ) async throws -> [ClutterItem] {
        try await Task.detached(priority: .userInitiated) {
            try scanSync(
                urls: urls,
                minLargeFileBytes: minLargeFileBytes,
                includeScreenshots: includeScreenshots,
                includeScreenRecordings: includeScreenRecordings,
                screenshotMinAgeDays: screenshotMinAgeDays,
                now: now,
                checkpoint: checkpoint)
        }.value
    }

    private static func scanSync(
        urls: [URL],
        minLargeFileBytes: Int64,
        includeScreenshots: Bool,
        includeScreenRecordings: Bool,
        screenshotMinAgeDays: Int,
        now: Date,
        checkpoint: () throws -> Void
    ) throws -> [ClutterItem] {
        let files = DuplicateFinder.expandFiles(urls)
        let ageCutoff = now.addingTimeInterval(-Double(max(0, screenshotMinAgeDays)) * 86_400)
        var findings: [ClutterItem] = []

        for url in files {
            try checkpoint()
            let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey, .contentModificationDateKey])
            let size = Int64(vals?.fileSize ?? 0)
            guard size > 0 else { continue }
            let date = vals?.creationDate ?? vals?.contentModificationDate
            let name = url.lastPathComponent.lowercased()
            let ext = url.pathExtension.lowercased()

            if includeScreenRecordings, videoExtensions.contains(ext),
                name.contains("screen recording") || name.contains("screen-recording")
                    || name.contains("screenrecording")
            {
                findings.append(ClutterItem(url: url, category: .screenRecording, fileSize: size, date: date))
                continue
            }

            if includeScreenshots, imageExtensions.contains(ext), isScreenshot(url: url, lowercasedName: name) {
                if screenshotMinAgeDays == 0 || (date ?? now) <= ageCutoff {
                    findings.append(ClutterItem(url: url, category: .oldScreenshot, fileSize: size, date: date))
                    continue
                }
            }

            if size >= minLargeFileBytes {
                findings.append(ClutterItem(url: url, category: .largeFile, fileSize: size, date: date))
            }
        }

        return findings.sorted { $0.fileSize > $1.fileSize }
    }

    private static func isScreenshot(url: URL, lowercasedName: String) -> Bool {
        if lowercasedName.hasPrefix("screenshot") || lowercasedName.hasPrefix("screen shot")
            || lowercasedName.contains("_screenshot")
        {
            return true
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
            let comment = exif[kCGImagePropertyExifUserComment] as? String
        else { return false }
        return comment.lowercased().contains("screenshot")
    }
}

/// Moves confirmed local files safely to Trash via `FileTrasher` — never calls permanent deletion.
public enum CleanerTrashService {
    public static func moveToTrash(
        urls: [URL],
        trasher: any FileTrasher = SystemFileTrasher()
    ) async throws -> TrashBatchSummary {
        try await Task.detached(priority: .userInitiated) {
            var destinations: [URL] = []
            var totalBytes: Int64 = 0
            for url in urls {
                try Task.checkCancellation()
                let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                let moved = try trasher.moveToTrash(url)
                destinations.append(moved)
                totalBytes += size
            }
            return TrashBatchSummary(
                movedCount: destinations.count,
                reclaimedBytes: totalBytes,
                destinationURLs: destinations)
        }.value
    }
}
