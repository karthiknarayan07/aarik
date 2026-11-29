import CoreGraphics
import Foundation
import LocalLibrary
import PhotosLibrary
import Testing

@testable import AppServices

private func image(side: Int) -> CGImage {
    CGContext(
        data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        .makeImage()!
}

private actor Latch {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        for waiter in waiters { waiter.resume() }
        waiters = []
    }
}

/// The first image of a stream, or nil when none comes within a few seconds (so a regression fails, not hangs).
private func firstImage(of stream: AsyncStream<CGImage>) async -> CGImage? {
    await withTaskGroup(of: CGImage?.self) { group in
        group.addTask {
            var iterator = stream.makeAsyncIterator()
            return await iterator.next()
        }
        group.addTask {
            try? await Task.sleep(for: .seconds(5))
            return nil
        }
        let first = await group.next() ?? nil
        group.cancelAll()
        return first
    }
}

@MainActor
@Suite struct InstantThumbnailTests {
    private static func fixture() -> (FakePhotoStore, ThumbnailSource, LibraryItem) {
        let asset = PhotoAsset(
            id: "a", pixelSize: CGSize(width: 1920, height: 1080), originalFileName: "IMG_1.MOV", originalByteSize: 5)
        let store = FakePhotoStore(assets: [asset])
        store.degradedThumbnails = ["a": image(side: 2)]
        store.thumbnails = ["a": image(side: 8)]
        let source = ThumbnailSource(cache: ThumbnailCache(), photos: store)
        return (store, source, PhotoItemBuilder.build(asset))
    }

    @Test func theBlurryImageArrivesBeforeTheSharpOneIsReady() async {
        let (store, source, item) = Self.fixture()
        let latch = Latch()
        store.beforeFinalThumbnail = { await latch.wait() }

        let first = await firstImage(of: source.images(for: item, maxPixel: 480))

        // The sharp image is still held back, so this is the degraded one.
        #expect(first?.width == 2)
        await latch.open()
    }

    @Test func theSharpImageFollowsAndIsKept() async {
        let (store, source, item) = Self.fixture()

        var widths: [Int] = []
        for await next in source.images(for: item, maxPixel: 480) { widths.append(next.width) }
        #expect(widths == [2, 8])
        #expect(source.cachedImage(for: item, maxPixel: 480)?.width == 8)

        // A second request is a cache hit: one image, nothing asked of the store again.
        var again: [Int] = []
        for await next in source.images(for: item, maxPixel: 480) { again.append(next.width) }
        #expect(again == [8])
        #expect(store.thumbnailRequests == ["a"])
    }

    @Test func aCancelledRequestKeepsNothing() async {
        let (store, source, item) = Self.fixture()
        let latch = Latch()
        store.beforeFinalThumbnail = { await latch.wait() }

        let task = Task { () -> Int in
            var count = 0
            for await _ in source.images(for: item, maxPixel: 480) { count += 1 }
            return count
        }
        for _ in 0..<200 where store.thumbnailRequests.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        task.cancel()
        _ = await task.value
        await latch.open()
        try? await Task.sleep(for: .milliseconds(20))

        #expect(source.cachedImage(for: item, maxPixel: 480) == nil)
    }

    @Test func aMissingThumbnailJustEnds() async {
        let asset = PhotoAsset(id: "none", pixelSize: .zero, originalFileName: "IMG_2.MOV", originalByteSize: 5)
        let source = ThumbnailSource(cache: ThumbnailCache(), photos: FakePhotoStore(assets: [asset]))
        var count = 0
        for await _ in source.images(for: PhotoItemBuilder.build(asset), maxPixel: 480) { count += 1 }
        #expect(count == 0)
    }
}

@MainActor
@Suite struct ThumbnailPrefetcherTests {
    private static func targets(_ count: Int) -> [ThumbnailTarget] {
        (0..<count).map { ThumbnailTarget(id: "a\($0)", size: CGSize(width: 480, height: 270)) }
    }

    @Test func theWindowFollowsTheVisibleTiles() {
        let store = FakePhotoStore()
        let prefetcher = ThumbnailPrefetcher(store: store, margin: 2)
        let order = Self.targets(100)
        prefetcher.order = { order }
        var visibleReports: [[String]] = []
        prefetcher.onVisibleChange = { visibleReports.append($0) }

        prefetcher.tileAppeared(id: "a10")
        prefetcher.tileAppeared(id: "a11")
        #expect(store.prefetchCalls.last?.map(\.id) == (8...13).map { "a\($0)" })

        // Scrolling on: 10 leaves, 12 arrives.
        prefetcher.tileDisappeared(id: "a10")
        prefetcher.tileAppeared(id: "a12")
        #expect(store.prefetchCalls.last?.map(\.id) == (9...14).map { "a\($0)" })
        #expect(visibleReports.last == ["a11", "a12"])

        // Leaving the page lets everything go.
        prefetcher.tileDisappeared(id: "a11")
        prefetcher.tileDisappeared(id: "a12")
        #expect(store.prefetchCalls.last?.isEmpty == true)
    }

    @Test func aWindowThatDidNotMoveIsNotSentAgain() {
        let store = FakePhotoStore()
        let prefetcher = ThumbnailPrefetcher(store: store, margin: 2)
        let order = Self.targets(100)
        prefetcher.order = { order }

        prefetcher.tileAppeared(id: "a10")
        prefetcher.tileAppeared(id: "a10")
        prefetcher.tileAppeared(id: "a11")
        prefetcher.tileDisappeared(id: "a11")
        prefetcher.tileAppeared(id: "a11")

        // Appearing at 10, 11, then 11 leaving and returning: only moves of the range count, never repeats.
        let calls = store.prefetchCalls
        #expect(calls.count == 4)
        #expect(calls.first?.map(\.id) == (8...12).map { "a\($0)" })
    }

    @Test func aNewOrderStartsTheWindowOver() {
        let store = FakePhotoStore()
        let prefetcher = ThumbnailPrefetcher(store: store, margin: 1)
        var order = Self.targets(10)
        prefetcher.order = { order }
        prefetcher.tileAppeared(id: "a5")
        #expect(store.prefetchCalls.last?.map(\.id) == ["a4", "a5", "a6"])

        // A filter reorders the grid: the same tile now sits at the front.
        order = [order[5]] + order.filter { $0.id != "a5" }
        prefetcher.tileAppeared(id: "a3")
        #expect(store.prefetchCalls.last?.map(\.id).first == "a5")
    }
}
