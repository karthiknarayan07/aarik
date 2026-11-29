import AppCore
import CoreGraphics
import Foundation
import LocalLibrary
import PhotosLibrary

/// Where a grid item's poster comes from: a frame of the file, or the thumbnail Photos has on this Mac. Both are
/// kept in one `ThumbnailCache`; nothing is downloaded from iCloud.
public struct ThumbnailSource: Sendable {
    /// The longer side asked of a grid poster: about 3x a phone's tile, 2x a Mac's. The prefetch uses the same size,
    /// so what Photos prepared is what a tile asks for.
    public static let posterPixels = 480

    public let cache: ThumbnailCache
    public let photos: any PhotoStore
    /// Keeps Photos' images ready for the tiles about to scroll in, and says which assets are on screen.
    public let prefetcher: ThumbnailPrefetcher

    @MainActor
    public init(cache: ThumbnailCache, photos: any PhotoStore) {
        self.cache = cache
        self.photos = photos
        self.prefetcher = ThumbnailPrefetcher(store: photos)
    }

    public func image(for item: LibraryItem, maxPixel: Int) async -> CGImage? {
        switch item.source {
        case .file(let url):
            return await cache.thumbnail(for: url, maxPixel: maxPixel)
        case .photos(let identifier):
            let size = Self.size(for: item.pixelSize, maxPixel: maxPixel)
            let photos = photos
            // The identifier and modification date are the key (an edited video gets a fresh poster); no string is built.
            return await cache.thumbnail(forKey: identifier, modified: item.modifiedDate, maxPixel: maxPixel) {
                await photos.thumbnail(for: identifier, size: size)
            }
        }
    }

    /// The poster as it improves: for a Photos item the quick, blurry image the moment Photos has one, then the
    /// sharp one (kept for next time); for a file, its frame. Ends after the last image; cancelling stops the work.
    /// A poster already in memory is the only element, at once.
    public func images(for item: LibraryItem, maxPixel: Int) -> AsyncStream<CGImage> {
        guard case .photos(let identifier) = item.source else {
            return AsyncStream { continuation in
                let task = Task {
                    if let image = await image(for: item, maxPixel: maxPixel) { continuation.yield(image) }
                    continuation.finish()
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
        if let cached = cache.cachedImage(forKey: identifier, modified: item.modifiedDate, maxPixel: maxPixel) {
            return AsyncStream { continuation in
                continuation.yield(cached)
                continuation.finish()
            }
        }
        let size = Self.size(for: item.pixelSize, maxPixel: maxPixel)
        let modified = item.modifiedDate
        let (cache, photos) = (cache, photos)
        return AsyncStream { continuation in
            let task = Task {
                let timer = BrowseMetrics.beginThumbnail()
                var isFirst = true
                var last: CGImage?
                for await image in photos.thumbnails(for: identifier, size: size) {
                    if isFirst {
                        isFirst = false
                        BrowseMetrics.endThumbnail(timer)
                    }
                    last = image
                    continuation.yield(image)
                }
                // Only a stream that ran to its end has the final image; a cancelled one stops part way.
                if !Task.isCancelled, let last {
                    cache.store(last, forKey: identifier, modified: modified, maxPixel: maxPixel)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Poster for a queued or finished job URL (either a file URL or an `x-photos-asset:` address).
    public func image(forJobURL url: URL, maxPixel: Int) async -> CGImage? {
        if url.isFileURL {
            return await cache.thumbnail(for: url, maxPixel: maxPixel)
        }
        guard let identifier = PhotoAssetURL.identifier(from: url) else { return nil }
        let size = CGSize(width: maxPixel, height: maxPixel)
        let photos = photos
        return await cache.thumbnail(forKey: identifier, modified: nil, maxPixel: maxPixel) {
            await photos.thumbnail(for: identifier, size: size)
        }
    }

    /// The poster when it is already in memory, without waiting: a tile that scrolls back in shows it at once.
    /// Only Photos videos are kept under a key that needs no file access, so a file's poster is nil here.
    public func cachedImage(for item: LibraryItem, maxPixel: Int) -> CGImage? {
        guard case .photos(let identifier) = item.source else { return nil }
        return cache.cachedImage(forKey: identifier, modified: item.modifiedDate, maxPixel: maxPixel)
    }

    /// The video's shape with its longer side at `maxPixel`; a square when its size isn't known.
    public static func size(for pixelSize: CGSize, maxPixel: Int) -> CGSize {
        let longer = max(pixelSize.width, pixelSize.height)
        guard longer > 0 else { return CGSize(width: maxPixel, height: maxPixel) }
        let scale = Double(maxPixel) / longer
        return CGSize(width: (pixelSize.width * scale).rounded(), height: (pixelSize.height * scale).rounded())
    }
}

/// Follows which Photos tiles are on screen and keeps a window of them (the visible ones and `margin` on each side)
/// prepared by the store, so a tile that scrolls in already has its image. The window slides as tiles appear and
/// disappear; leaving the page empties it.
@MainActor
public final class ThumbnailPrefetcher {
    /// What to prefetch, in grid order (an id and the size its tile asks for). Read when a tile appears.
    public var order: (@MainActor () -> [ThumbnailTarget])?
    /// Called with the ids on screen, in grid order, whenever they change (to read their file sizes first).
    public var onVisibleChange: (@MainActor ([String]) -> Void)?

    private let store: any PhotoStore
    private let margin: Int
    private var visible: Set<String> = []
    private var cachedOrder: [ThumbnailTarget] = []
    private var positions: [String: Int] = [:]
    private(set) var window: Range<Int> = 0..<0

    public init(store: any PhotoStore, margin: Int = 48) {
        self.store = store
        self.margin = margin
    }

    public func tileAppeared(id: String) {
        guard visible.insert(id).inserted else { return }
        update()
    }

    public func tileDisappeared(id: String) {
        guard visible.remove(id) != nil else { return }
        update()
    }

    private func update() {
        refreshOrder()
        let indexes = visible.compactMap { positions[$0] }
        let range = PrefetchWindow.range(
            visible: indexes.min().flatMap { low in indexes.max().map { low...$0 } }, count: cachedOrder.count,
            margin: margin)
        guard range != window else { return }
        window = range
        store.prefetchThumbnails(Array(cachedOrder[range]))
        if let onVisibleChange {
            onVisibleChange(indexes.sorted().map { cachedOrder[$0].id })
        }
    }

    /// Picks up a new grid order (a different sort, filter or library) and indexes it.
    private func refreshOrder() {
        guard let next = order?() else { return }
        guard next != cachedOrder else { return }
        cachedOrder = next
        positions = Dictionary(next.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        window = 0..<0
    }
}
