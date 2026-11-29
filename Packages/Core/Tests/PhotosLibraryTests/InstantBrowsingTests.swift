import CoreGraphics
import Foundation
import Testing

@testable import PhotosLibrary

/// Opens once, however many wait: holds a fake's reads until the test lets them go.
private actor Gate {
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

private func pending(_ count: Int) -> [PhotoAsset] {
    (0..<count).map { PhotoAsset(id: "a\($0)", pixelSize: CGSize(width: 1920, height: 1080), originalFileName: "") }
}

private func details(for assets: [PhotoAsset]) -> [String: PhotoResourceDetails] {
    Dictionary(
        uniqueKeysWithValues: assets.enumerated().map {
            ($1.id, PhotoResourceDetails(originalFileName: "IMG_\($0).MOV", originalByteSize: Int64(1_000 + $0)))
        })
}

@MainActor
private func waitUntil(_ condition: () -> Bool) async {
    for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
}

@MainActor
@Suite struct InstantListTests {
    @Test func theListShowsBeforeAnyResourceIsRead() async {
        let assets = pending(5)
        let store = FakePhotoStore(assets: assets)
        store.resourceDetails = details(for: assets)
        let gate = Gate()
        store.beforeResourceDetails = { _ in await gate.wait() }
        let library = PhotosLibrary(store: store, loadIndex: { ([:], .notFound) })

        await library.start()

        // The list is there and has been read, while the resource read is still held.
        #expect(library.hasLoaded)
        #expect(library.items.count == 5)
        #expect(library.items.allSatisfy { $0.isSizePending && $0.byteSize == 0 })

        await gate.open()
        await waitUntil { library.items.allSatisfy { !$0.isSizePending } }
        #expect(library.items.map(\.byteSize) == [1_000, 1_001, 1_002, 1_003, 1_004])
        #expect(library.items.first?.name == "IMG_0.MOV")
        library.stop()
    }

    @Test func tilesOnScreenAreReadFirst() async {
        let assets = pending(200)
        let store = FakePhotoStore(assets: assets)
        store.resourceDetails = details(for: assets)
        let gate = Gate()
        store.beforeResourceDetails = { _ in await gate.wait() }
        let library = PhotosLibrary(store: store, loadIndex: { ([:], .notFound) })
        library.prioritizeDetails(["a199", "a150"])

        await library.start()
        await waitUntil { !store.resourceDetailRequests.isEmpty }

        let first = store.resourceDetailRequests.first ?? []
        #expect(Set(first.prefix(2)) == ["a199", "a150"])
        #expect(first.count == 96)
        await gate.open()
        await waitUntil { library.items.allSatisfy { !$0.isSizePending } }
        #expect(library.items.allSatisfy { !$0.isSizePending })
        library.stop()
    }

    @Test func assetsThatAlreadyHaveTheirFieldsAreNotReadAgain() async {
        let assets = [
            PhotoAsset(id: "known", pixelSize: .zero, originalFileName: "IMG_1.MOV", originalByteSize: 5)
        ]
        let store = FakePhotoStore(assets: assets)
        let library = PhotosLibrary(store: store, loadIndex: { ([:], .notFound) })
        await library.start()
        #expect(store.resourceDetailRequests.isEmpty)
        #expect(library.items.first?.isSizePending == false)
        library.stop()
    }
}

@Suite struct PhotoDetailsCacheTests {
    private static func temporaryFile() -> URL {
        URL.temporaryDirectory.appending(path: "details-\(UUID().uuidString)/cache.json")
    }

    @Test func remembersByIdentifierAndModificationDate() {
        let cache = PhotoDetailsCache(fileURL: nil)
        let modified = Date(timeIntervalSince1970: 1_000)
        let value = PhotoResourceDetails(originalFileName: "A.MOV", originalByteSize: 9)
        cache.set(value, for: "a", modified: modified)
        #expect(cache.details(for: "a", modified: modified) == value)
        #expect(cache.details(for: "a", modified: Date(timeIntervalSince1970: 2_000)) == nil)
        #expect(cache.details(for: "b", modified: modified) == nil)
    }

    @Test func survivesALaunch() {
        let file = Self.temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let value = PhotoResourceDetails(originalFileName: "A.MOV", originalByteSize: 9, isLocallyAvailable: true)
        let first = PhotoDetailsCache(fileURL: file)
        first.set(value, for: "a", modified: nil)
        first.save()

        let second = PhotoDetailsCache(fileURL: file)
        #expect(second.count == 1)
        #expect(second.details(for: "a", modified: nil) == value)
    }

    @Test func aMissingOrBrokenFileIsJustEmpty() throws {
        let file = Self.temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        #expect(PhotoDetailsCache(fileURL: file).count == 0)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: file)
        #expect(PhotoDetailsCache(fileURL: file).count == 0)
    }

    @Test func filledAssetsStopNeedingDetails() {
        let asset = PhotoAsset(id: "a", pixelSize: .zero, originalFileName: "")
        #expect(asset.needsResourceDetails)
        let filled = asset.applying(PhotoResourceDetails(originalFileName: "A.HEIC", originalByteSize: 3, isRAW: true))
        #expect(!filled.needsResourceDetails)
        #expect(filled.originalByteSize == 3)
    }
}

@Suite struct PrefetchWindowTests {
    private static func targets(_ range: Range<Int>) -> [ThumbnailTarget] {
        range.map { ThumbnailTarget(id: "a\($0)", size: CGSize(width: 480, height: 270)) }
    }

    @Test func movingTheWindowStartsTheNewAndStopsTheOld() {
        var window = PrefetchWindow()
        let first = window.move(to: Self.targets(0..<10))
        #expect(first.start.count == 10)
        #expect(first.stop.isEmpty)

        let second = window.move(to: Self.targets(4..<14))
        #expect(second.start.map(\.id) == ["a10", "a11", "a12", "a13"])
        #expect(second.stop.map(\.id) == ["a0", "a1", "a2", "a3"])

        let same = window.move(to: Self.targets(4..<14))
        #expect(same.start.isEmpty && same.stop.isEmpty)

        let empty = window.move(to: [])
        #expect(empty.stop.count == 10)
    }

    @Test func aTileAskingForAnotherSizeIsANewTarget() {
        var window = PrefetchWindow()
        _ = window.move(to: [ThumbnailTarget(id: "a", size: CGSize(width: 480, height: 270))])
        let moved = window.move(to: [ThumbnailTarget(id: "a", size: CGSize(width: 960, height: 540))])
        #expect(moved.start.count == 1 && moved.stop.count == 1)
    }

    @Test func theRangeIsTheVisibleTilesPlusAMarginWithinTheList() {
        #expect(PrefetchWindow.range(visible: 10...12, count: 100, margin: 5) == 5..<18)
        #expect(PrefetchWindow.range(visible: 0...3, count: 100, margin: 5) == 0..<9)
        #expect(PrefetchWindow.range(visible: 96...99, count: 100, margin: 5) == 91..<100)
        #expect(PrefetchWindow.range(visible: nil, count: 100, margin: 5) == 0..<0)
        #expect(PrefetchWindow.range(visible: 0...1, count: 0, margin: 5) == 0..<0)
    }
}
