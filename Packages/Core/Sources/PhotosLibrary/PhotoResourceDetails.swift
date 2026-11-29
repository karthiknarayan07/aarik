import CoreGraphics
import Foundation
import Synchronization

/// What only an asset's resources know: the original file's name and size, a Live Photo's paired video, whether the
/// original is on this device, and whether it is RAW. Reading them costs far more than the rest of a listing, so a
/// listing returns without them and they arrive later (`PhotoStore.resourceDetails`), or at once from the cache.
public struct PhotoResourceDetails: Sendable, Equatable, Codable {
    public let originalFileName: String
    public let originalByteSize: Int64?
    public let pairedVideoByteSize: Int64?
    public let isLocallyAvailable: Bool?
    public let isRAW: Bool

    public init(
        originalFileName: String, originalByteSize: Int64? = nil, pairedVideoByteSize: Int64? = nil,
        isLocallyAvailable: Bool? = nil, isRAW: Bool = false
    ) {
        self.originalFileName = originalFileName
        self.originalByteSize = originalByteSize
        self.pairedVideoByteSize = pairedVideoByteSize
        self.isLocallyAvailable = isLocallyAvailable
        self.isRAW = isRAW
    }
}

extension PhotoAsset {
    /// True while the resource-derived fields haven't been read (a real original always has a file name).
    public var needsResourceDetails: Bool { originalFileName.isEmpty && originalByteSize == nil }

    /// The same asset with its resource-derived fields filled in.
    public func applying(_ details: PhotoResourceDetails) -> PhotoAsset {
        var subtypes = subtypes
        if details.isRAW, mediaKind == .image { subtypes.insert(.rawPhoto) }
        return PhotoAsset(
            id: id, mediaKind: mediaKind, creationDate: creationDate, location: location, pixelSize: pixelSize,
            duration: duration, isFavorite: isFavorite, isHidden: isHidden, hasAdjustments: hasAdjustments,
            subtypes: subtypes, originalFileName: details.originalFileName,
            originalByteSize: details.originalByteSize, pairedVideoByteSize: details.pairedVideoByteSize,
            isLocallyAvailable: details.isLocallyAvailable, modificationDate: modificationDate, caption: caption)
    }
}

/// The resource-derived fields kept by local identifier and modification date, in a small JSON file, so a later
/// launch lists everything with its sizes at once. An edited asset (new modification date) is read again.
public final class PhotoDetailsCache: Sendable {
    private struct Entry: Codable {
        var modified: Double?
        var details: PhotoResourceDetails
    }

    private struct State {
        var entries: [String: Entry] = [:]
        var isLoaded = false
        var unsaved = 0
    }

    private let fileURL: URL?
    private let state = Mutex(State())

    /// `fileURL` nil keeps the cache in memory only.
    public init(fileURL: URL?) {
        self.fileURL = fileURL
    }

    /// The app's cache: a file in the caches folder (it can always be rebuilt).
    public static let standard = PhotoDetailsCache(fileURL: defaultURL())

    private static func defaultURL() -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let folder = Bundle.main.bundleIdentifier ?? "Core"
        return caches.appending(path: folder, directoryHint: .isDirectory)
            .appending(path: "photo-resource-details-v1.json", directoryHint: .notDirectory)
    }

    public var count: Int {
        loadIfNeeded()
        return state.withLock { $0.entries.count }
    }

    /// What is known for `id` as of `modified`; nil when nothing is, or the asset changed since.
    public func details(for id: String, modified: Date?) -> PhotoResourceDetails? {
        loadIfNeeded()
        let stamp = modified?.timeIntervalSince1970
        return state.withLock { state in
            guard let entry = state.entries[id], entry.modified == stamp else { return nil }
            return entry.details
        }
    }

    public func set(_ details: PhotoResourceDetails, for id: String, modified: Date?) {
        loadIfNeeded()
        state.withLock { state in
            state.entries[id] = Entry(modified: modified?.timeIntervalSince1970, details: details)
            state.unsaved += 1
        }
    }

    /// Writes the file when something changed since the last write (atomically; a failure only costs a re-read).
    public func save() {
        guard let fileURL else { return }
        let entries: [String: Entry]? = state.withLock { state in
            guard state.unsaved > 0 else { return nil }
            state.unsaved = 0
            return state.entries
        }
        guard let entries, let data = try? JSONEncoder().encode(entries) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    private func loadIfNeeded() {
        let needsLoad = state.withLock { state in
            defer { state.isLoaded = true }
            return !state.isLoaded
        }
        guard needsLoad, let fileURL, let data = try? Data(contentsOf: fileURL),
            let entries = try? JSONDecoder().decode([String: Entry].self, from: data)
        else { return }
        state.withLock { state in
            // Anything set while loading wins.
            state.entries.merge(entries) { current, _ in current }
        }
    }
}

/// One tile's image to prefetch: the asset and the pixel size the tile will ask for.
public struct ThumbnailTarget: Sendable, Hashable {
    public let id: String
    public let size: CGSize

    public init(id: String, size: CGSize) {
        self.id = id
        self.size = size
    }
}

/// The set of thumbnails Photos is asked to keep ready. Moving it says what to start and what to stop, so the
/// window around the visible tiles can slide without ever being cached twice or left cached.
public struct PrefetchWindow: Sendable, Equatable {
    public private(set) var targets: [ThumbnailTarget] = []

    public init() {}

    /// Makes `next` the window; returns the targets that joined it and those that left, each in order.
    public mutating func move(to next: [ThumbnailTarget]) -> (start: [ThumbnailTarget], stop: [ThumbnailTarget]) {
        let old = Set(targets)
        let new = Set(next)
        let start = next.filter { !old.contains($0) }
        let stop = targets.filter { !new.contains($0) }
        targets = next
        return (start, stop)
    }

    /// The index range to keep ready: the visible tiles plus `margin` on each side, within `count` items. Empty
    /// when nothing is visible.
    public static func range(visible: ClosedRange<Int>?, count: Int, margin: Int) -> Range<Int> {
        guard let visible, count > 0 else { return 0..<0 }
        let lower = max(0, visible.lowerBound - margin)
        let upper = min(count, visible.upperBound + margin + 1)
        return lower < upper ? lower..<upper : 0..<0
    }
}
