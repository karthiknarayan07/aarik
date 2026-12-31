import AppCore
import CoreGraphics
import Foundation
import Testing

@Suite("StudioImageCache")
struct StudioImageCacheTests {
    private static func makeTestImage(width: Int, height: Int) throws -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let context = try #require(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
        )
        return try #require(context.makeImage())
    }

    @Test func lruEvictionOrderKeepsRecentlyAccessedKeyAlive() {
        let cache = StudioLRUCache<String, Int>(maxCostBytes: 200, maxEntries: 10)
        cache.insert(1, forKey: "a", costBytes: 100)
        cache.insert(2, forKey: "b", costBytes: 100)

        // Touching "a" promotes it ahead of "b", making "b" the least-recently-used key.
        #expect(cache.value(forKey: "a") == 1)

        cache.insert(3, forKey: "c", costBytes: 100)

        #expect(cache.value(forKey: "b") == nil)
        #expect(cache.value(forKey: "a") == 1)
        #expect(cache.value(forKey: "c") == 3)

        let stats = cache.stats()
        #expect(stats.entryCount == 2)
        #expect(stats.totalCostBytes == 200)
        #expect(stats.maxCostBytes == 200)
        #expect(stats.evictions == 1)
    }

    @Test func byteBudgetEnforcementAndOversizedItemHandling() {
        let cache = StudioLRUCache<String, String>(maxCostBytes: 100, maxEntries: 10)
        cache.insert("first", forKey: "a", costBytes: 40)
        cache.insert("second", forKey: "b", costBytes: 40)
        #expect(cache.stats().totalCostBytes == 80)

        cache.insert("third", forKey: "c", costBytes: 50)
        #expect(cache.value(forKey: "a") == nil)
        #expect(cache.value(forKey: "b") == "second")
        #expect(cache.value(forKey: "c") == "third")
        #expect(cache.stats().totalCostBytes == 90)

        // Oversized single entry is ignored without evicting valid cached entries.
        cache.insert("too-large", forKey: "huge", costBytes: 150)
        #expect(cache.value(forKey: "huge") == nil)
        #expect(cache.value(forKey: "b") == "second")
        #expect(cache.value(forKey: "c") == "third")
        #expect(cache.stats().totalCostBytes == 90)

        // Replacing an existing entry with an oversized value removes the stale entry cleanly.
        cache.insert("oversized-update", forKey: "b", costBytes: 150)
        #expect(cache.value(forKey: "b") == nil)
        #expect(cache.value(forKey: "c") == "third")
        #expect(cache.stats().totalCostBytes == 50)

        // Updating an existing entry within budget refreshes its value and cost.
        cache.insert("updated-third", forKey: "c", costBytes: 60)
        #expect(cache.value(forKey: "c") == "updated-third")
        #expect(cache.stats().entryCount == 1)
        #expect(cache.stats().totalCostBytes == 60)
    }

    @Test func maxEntriesCapEvictsOldestWithinByteBudget() {
        let cache = StudioLRUCache<String, Int>(maxCostBytes: 10_000, maxEntries: 2)
        cache.insert(10, forKey: "first", costBytes: 16)
        cache.insert(20, forKey: "second", costBytes: 16)
        cache.insert(30, forKey: "third", costBytes: 16)

        #expect(cache.value(forKey: "first") == nil)
        #expect(cache.value(forKey: "second") == 20)
        #expect(cache.value(forKey: "third") == 30)

        let stats = cache.stats()
        #expect(stats.entryCount == 2)
        #expect(stats.totalCostBytes == 32)
        #expect(stats.evictions == 1)
    }

    @Test func statsTrackHitsMissesEvictionsAndHitRate() {
        let cache = StudioLRUCache<String, Int>(maxCostBytes: 100, maxEntries: 4)
        let initial = cache.stats()
        #expect(initial.entryCount == 0)
        #expect(initial.totalCostBytes == 0)
        #expect(initial.maxCostBytes == 100)
        #expect(initial.hits == 0)
        #expect(initial.misses == 0)
        #expect(initial.evictions == 0)
        #expect(initial.hitRate == 0.0)

        #expect(cache.value(forKey: "missing") == nil)
        cache.insert(1, forKey: "a", costBytes: 60)
        cache.insert(2, forKey: "b", costBytes: 60)

        #expect(cache.value(forKey: "b") == 2)
        #expect(cache.value(forKey: "b") == 2)
        #expect(cache.value(forKey: "b") == 2)

        let populated = cache.stats()
        #expect(populated.entryCount == 1)
        #expect(populated.totalCostBytes == 60)
        #expect(populated.hits == 3)
        #expect(populated.misses == 1)
        #expect(populated.evictions == 1)
        #expect(populated.hitRate == 0.75)

        cache.removeValue(forKey: "b")
        let cleared = cache.stats()
        #expect(cleared.entryCount == 0)
        #expect(cleared.totalCostBytes == 0)
        #expect(cleared.evictions == 1)
    }

    @Test func trimToHalfEvictsOldestHalfAndTrimToZeroClearsAll() {
        let cache = StudioLRUCache<String, Int>(maxCostBytes: 1_000, maxEntries: 10)
        cache.insert(1, forKey: "a", costBytes: 100)
        cache.insert(2, forKey: "b", costBytes: 100)
        cache.insert(3, forKey: "c", costBytes: 100)
        cache.insert(4, forKey: "d", costBytes: 100)

        // Recency order (MRU -> LRU) becomes: a, d, c, b.
        #expect(cache.value(forKey: "a") == 1)

        cache.trim(toFraction: 0.5)
        let afterHalfTrim = cache.stats()
        #expect(afterHalfTrim.entryCount == 2)
        #expect(afterHalfTrim.totalCostBytes == 200)
        #expect(afterHalfTrim.evictions == 2)
        #expect(cache.value(forKey: "b") == nil)
        #expect(cache.value(forKey: "c") == nil)
        #expect(cache.value(forKey: "a") == 1)
        #expect(cache.value(forKey: "d") == 4)

        cache.trim(toFraction: 0.0)
        let afterFullTrim = cache.stats()
        #expect(afterFullTrim.entryCount == 0)
        #expect(afterFullTrim.totalCostBytes == 0)
        #expect(afterFullTrim.evictions == 4)
    }

    @Test func handleMemoryPressureLevelsApplyExpectedFractions() {
        let cache = StudioLRUCache<String, Int>(maxCostBytes: 1_000, maxEntries: 10)
        cache.insert(1, forKey: "k1", costBytes: 100)
        cache.insert(2, forKey: "k2", costBytes: 100)
        cache.insert(3, forKey: "k3", costBytes: 100)
        cache.insert(4, forKey: "k4", costBytes: 100)

        cache.handleMemoryPressure(.warning)
        #expect(cache.stats().entryCount == 2)
        #expect(cache.value(forKey: "k1") == nil)
        #expect(cache.value(forKey: "k2") == nil)
        #expect(cache.value(forKey: "k3") == 3)
        #expect(cache.value(forKey: "k4") == 4)

        cache.handleMemoryPressure(.critical)
        #expect(cache.stats().entryCount == 0)
        #expect(cache.stats().totalCostBytes == 0)
    }

    @Test func removeValuesPredicateAndRemoveAllUpdateOccupancy() {
        let cache = StudioLRUCache<String, Int>(maxCostBytes: 1_000, maxEntries: 10)
        cache.insert(1, forKey: "docA#0", costBytes: 50)
        cache.insert(2, forKey: "docA#1", costBytes: 75)
        cache.insert(3, forKey: "docB#0", costBytes: 100)

        cache.removeValues { $0.hasPrefix("docA#") }
        #expect(cache.stats().entryCount == 1)
        #expect(cache.stats().totalCostBytes == 100)
        #expect(cache.value(forKey: "docA#0") == nil)
        #expect(cache.value(forKey: "docA#1") == nil)
        #expect(cache.value(forKey: "docB#0") == 3)

        cache.removeAll()
        #expect(cache.stats().entryCount == 0)
        #expect(cache.stats().totalCostBytes == 0)
    }

    @Test func imageCacheComputesExactPixelCostAndEnforcesByteBudget() throws {
        let imageA = try Self.makeTestImage(width: 16, height: 16)
        let imageB = try Self.makeTestImage(width: 16, height: 16)
        let expectedCost = imageA.bytesPerRow * imageA.height
        #expect(expectedCost > 0)
        #expect(StudioImageCache.pixelByteCost(of: imageA) == expectedCost)

        let cache = StudioImageCache(
            maxCostBytes: expectedCost,
            maxEntries: 10,
            notificationCenter: NotificationCenter()
        )
        cache.insert(imageA, forKey: "page-0")
        #expect(cache.stats().entryCount == 1)
        #expect(cache.stats().totalCostBytes == expectedCost)
        #expect(cache.image(forKey: "page-0") != nil)

        cache.insert(imageB, forKey: "page-1")
        #expect(cache.stats().entryCount == 1)
        #expect(cache.stats().totalCostBytes == expectedCost)
        #expect(cache.stats().evictions == 1)
        #expect(cache.image(forKey: "page-0") == nil)
        #expect(cache.image(forKey: "page-1") != nil)
    }

    @Test func imageCacheEvictsOnAppMemoryPressureBusAndDeregistersOnDeinit() throws {
        let center = NotificationCenter()
        let otherCenter = NotificationCenter()
        let sample = try Self.makeTestImage(width: 16, height: 16)
        let singleCost = StudioImageCache.pixelByteCost(of: sample)

        let criticalCache = StudioImageCache(
            maxCostBytes: singleCost * 10,
            maxEntries: 10,
            notificationCenter: center,
            lowMemoryPressureLevel: .critical
        )
        let warningCache = StudioImageCache(
            maxCostBytes: singleCost * 10,
            maxEntries: 10,
            notificationCenter: center,
            lowMemoryPressureLevel: .warning
        )
        let unrelatedCache = StudioImageCache(
            maxCostBytes: singleCost * 10,
            maxEntries: 10,
            notificationCenter: otherCenter
        )

        for index in 0..<4 {
            criticalCache.insert(sample, forKey: "c-\(index)")
            warningCache.insert(sample, forKey: "w-\(index)")
            unrelatedCache.insert(sample, forKey: "u-\(index)")
        }

        AppMemoryPressureBus.postLowMemory(center: center)

        #expect(criticalCache.stats().entryCount == 0)
        #expect(criticalCache.stats().totalCostBytes == 0)
        #expect(criticalCache.stats().evictions == 4)

        #expect(warningCache.stats().entryCount == 2)
        #expect(warningCache.stats().totalCostBytes == singleCost * 2)
        #expect(warningCache.stats().evictions == 2)
        #expect(warningCache.image(forKey: "w-0") == nil)
        #expect(warningCache.image(forKey: "w-1") == nil)
        #expect(warningCache.image(forKey: "w-2") != nil)
        #expect(warningCache.image(forKey: "w-3") != nil)

        #expect(unrelatedCache.stats().entryCount == 4)

        // Verify deinit cancels the observer token cleanly so subsequent posts remain safe.
        var transientCache: StudioImageCache? = StudioImageCache(
            maxCostBytes: singleCost * 4,
            maxEntries: 4,
            notificationCenter: center
        )
        transientCache?.insert(sample, forKey: "temp")
        #expect(transientCache?.stats().entryCount == 1)
        transientCache = nil
        #expect(transientCache == nil)

        AppMemoryPressureBus.postLowMemory(center: center)
        #expect(unrelatedCache.stats().entryCount == 4)
    }

    @Test func concurrentReadsWritesAndTrimsPreserveInvariants() async {
        let maxCostBytes = 500
        let maxEntries = 10
        let cache = StudioLRUCache<String, Int>(maxCostBytes: maxCostBytes, maxEntries: maxEntries)

        await withTaskGroup(of: Void.self) { group in
            for worker in 0..<8 {
                group.addTask {
                    for step in 0..<60 {
                        let key = "item-\((worker * 7 + step) % 24)"
                        cache.insert(step, forKey: key, costBytes: 64)
                        _ = cache.value(forKey: key)
                        if step % 15 == 0 {
                            cache.trim(toFraction: 0.5)
                        }
                    }
                }
            }
        }

        let stats = cache.stats()
        #expect(stats.entryCount <= maxEntries)
        #expect(stats.totalCostBytes <= maxCostBytes)
        #expect(stats.totalCostBytes >= 0)
    }
}
