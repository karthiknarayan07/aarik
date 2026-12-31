import CoreGraphics
import Foundation
import Synchronization

/// Point-in-time telemetry snapshot for a `StudioLRUCache` or `StudioImageCache`.
public struct StudioCacheStats: Equatable, Sendable {
    public let entryCount: Int
    public let totalCostBytes: Int
    public let maxCostBytes: Int
    public let hits: Int
    public let misses: Int
    public let evictions: Int

    public init(
        entryCount: Int,
        totalCostBytes: Int,
        maxCostBytes: Int,
        hits: Int,
        misses: Int,
        evictions: Int
    ) {
        self.entryCount = entryCount
        self.totalCostBytes = totalCostBytes
        self.maxCostBytes = maxCostBytes
        self.hits = hits
        self.misses = misses
        self.evictions = evictions
    }

    /// Fraction of lookups satisfied from the cache (`0.0` when no lookups have occurred).
    public var hitRate: Double {
        let totalLookups = hits + misses
        return totalLookups > 0 ? Double(hits) / Double(totalLookups) : 0.0
    }
}

/// Memory pressure levels mapped to deterministic cache eviction fractions.
public enum StudioMemoryPressureLevel: Equatable, Sendable {
    /// Moderate pressure: evicts the least-recently-used half of cached entries and bytes.
    case warning
    /// Severe pressure: evicts every cached entry immediately.
    case critical

    /// Fraction of cached entries and bytes retained when handling this pressure level.
    public var retainedFraction: Double {
        switch self {
        case .warning: 0.5
        case .critical: 0.0
        }
    }
}

/// Thread-safe, cost-bounded, O(1) least-recently-used (LRU) cache.
///
/// Backed by `Synchronization.Mutex` over an index-based doubly-linked list so synchronous lookups and insertions
/// never hop actors or block on asynchronous tasks.
public final class StudioLRUCache<Key: Hashable & Sendable, Value: Sendable>: Sendable {
    public typealias Stats = StudioCacheStats

    private struct Node: Sendable {
        var key: Key
        var value: Value
        var costBytes: Int
        var previous: Int?
        var next: Int?
    }

    private struct State: Sendable {
        let maxCostBytes: Int
        let maxEntries: Int
        var nodes: [Node?] = []
        var freeIndices: [Int] = []
        var indexByKey: [Key: Int] = [:]
        var head: Int?
        var tail: Int?
        var totalCostBytes = 0
        var hits = 0
        var misses = 0
        var evictions = 0

        init(maxCostBytes: Int, maxEntries: Int) {
            self.maxCostBytes = max(0, maxCostBytes)
            self.maxEntries = max(0, maxEntries)
        }

        mutating func value(forKey key: Key) -> Value? {
            guard let index = indexByKey[key], let node = nodes[index] else {
                misses += 1
                return nil
            }
            hits += 1
            moveToHead(index)
            return node.value
        }

        mutating func insert(_ value: Value, forKey key: Key, costBytes: Int) {
            let cost = max(0, costBytes)
            guard maxEntries > 0, cost <= maxCostBytes else {
                if let existingIndex = indexByKey[key] {
                    removeNode(at: existingIndex, countAsEviction: false)
                }
                return
            }

            let availableBudget = maxCostBytes - cost

            if let existingIndex = indexByKey[key], var existing = nodes[existingIndex] {
                totalCostBytes = max(0, totalCostBytes - existing.costBytes)
                existing.value = value
                existing.costBytes = cost
                nodes[existingIndex] = existing
                moveToHead(existingIndex)

                while totalCostBytes > availableBudget || indexByKey.count > maxEntries {
                    guard let lruIndex = tail, lruIndex != existingIndex else { break }
                    removeNode(at: lruIndex, countAsEviction: true)
                }
                totalCostBytes += cost
                return
            }

            while totalCostBytes > availableBudget || indexByKey.count >= maxEntries {
                guard evictLeastRecentlyUsed() else { break }
            }

            let newNode = Node(key: key, value: value, costBytes: cost, previous: nil, next: nil)
            let index: Int
            if let recycled = freeIndices.popLast() {
                index = recycled
                nodes[index] = newNode
            } else {
                index = nodes.count
                nodes.append(newNode)
            }
            indexByKey[key] = index
            totalCostBytes += cost
            attachToHead(index)
        }

        mutating func removeValue(forKey key: Key) {
            guard let index = indexByKey[key] else { return }
            removeNode(at: index, countAsEviction: false)
        }

        mutating func removeValues(where shouldRemove: (Key) -> Bool) {
            let matchingIndices = indexByKey.compactMap { key, index in
                shouldRemove(key) ? index : nil
            }
            for index in matchingIndices {
                removeNode(at: index, countAsEviction: false)
            }
            if indexByKey.isEmpty {
                clearStorage()
            }
        }

        mutating func removeAll() {
            clearStorage()
        }

        mutating func trim(toFraction fraction: Double) {
            guard !indexByKey.isEmpty else { return }
            let clamped = fraction.isNaN ? 0.0 : min(max(fraction, 0.0), 1.0)
            if clamped >= 1.0 {
                return
            }
            if clamped <= 0.0 {
                evictions += indexByKey.count
                clearStorage()
                return
            }

            let targetBytes = Int((Double(totalCostBytes) * clamped).rounded(.down))
            let targetEntries = Int((Double(indexByKey.count) * clamped).rounded(.down))
            while indexByKey.count > targetEntries || totalCostBytes > targetBytes {
                guard evictLeastRecentlyUsed() else { break }
            }
            if indexByKey.isEmpty {
                clearStorage()
            }
        }

        func stats() -> Stats {
            Stats(
                entryCount: indexByKey.count,
                totalCostBytes: totalCostBytes,
                maxCostBytes: maxCostBytes,
                hits: hits,
                misses: misses,
                evictions: evictions
            )
        }

        private mutating func detach(_ index: Int) {
            guard var node = nodes[index] else { return }
            let previous = node.previous
            let next = node.next
            if let previous {
                nodes[previous]?.next = next
            } else {
                head = next
            }
            if let next {
                nodes[next]?.previous = previous
            } else {
                tail = previous
            }
            node.previous = nil
            node.next = nil
            nodes[index] = node
        }

        private mutating func attachToHead(_ index: Int) {
            guard var node = nodes[index] else { return }
            node.previous = nil
            node.next = head
            nodes[index] = node
            if let currentHead = head {
                nodes[currentHead]?.previous = index
            } else {
                tail = index
            }
            head = index
        }

        private mutating func moveToHead(_ index: Int) {
            guard head != index else { return }
            detach(index)
            attachToHead(index)
        }

        private mutating func removeNode(at index: Int, countAsEviction: Bool) {
            guard let node = nodes[index] else { return }
            detach(index)
            indexByKey.removeValue(forKey: node.key)
            totalCostBytes = max(0, totalCostBytes - node.costBytes)
            nodes[index] = nil
            freeIndices.append(index)
            if countAsEviction {
                evictions += 1
            }
        }

        @discardableResult
        private mutating func evictLeastRecentlyUsed() -> Bool {
            guard let lruIndex = tail else { return false }
            removeNode(at: lruIndex, countAsEviction: true)
            return true
        }

        private mutating func clearStorage() {
            nodes.removeAll(keepingCapacity: false)
            freeIndices.removeAll(keepingCapacity: false)
            indexByKey.removeAll(keepingCapacity: false)
            head = nil
            tail = nil
            totalCostBytes = 0
        }
    }

    private let state: Mutex<State>

    public init(maxCostBytes: Int = 64 * 1024 * 1024, maxEntries: Int = 256) {
        self.state = Mutex(State(maxCostBytes: maxCostBytes, maxEntries: maxEntries))
    }

    /// Returns the cached value for `key`, promoting it to most-recently-used and updating hit/miss telemetry.
    public func value(forKey key: Key) -> Value? {
        state.withLock { state in
            state.value(forKey: key)
        }
    }

    /// Inserts or updates `value` for `key`, evicting least-recently-used entries until byte and count limits hold.
    public func insert(_ value: Value, forKey key: Key, costBytes: Int) {
        state.withLock { state in
            state.insert(value, forKey: key, costBytes: costBytes)
        }
    }

    /// Removes the entry for `key`, if present.
    public func removeValue(forKey key: Key) {
        state.withLock { state in
            state.removeValue(forKey: key)
        }
    }

    /// Removes every entry whose key satisfies `shouldRemove`.
    public func removeValues(where shouldRemove: (Key) -> Bool) {
        state.withLock { state in
            state.removeValues(where: shouldRemove)
        }
    }

    /// Removes every cached entry and releases internal backing storage.
    public func removeAll() {
        state.withLock { state in
            state.removeAll()
        }
    }

    /// Evicts least-recently-used entries until remaining count and cost are at most `fraction` of current totals.
    public func trim(toFraction fraction: Double) {
        state.withLock { state in
            state.trim(toFraction: fraction)
        }
    }

    /// Applies the eviction policy for a memory pressure level (`.warning` trims 50%, `.critical` clears 100%).
    public func handleMemoryPressure(_ level: StudioMemoryPressureLevel) {
        trim(toFraction: level.retainedFraction)
    }

    /// Returns a point-in-time snapshot of occupancy, byte usage, hit/miss counts, and eviction count.
    public func stats() -> Stats {
        state.withLock { state in
            state.stats()
        }
    }
}

/// Unified cost-bounded `CGImage` cache with automatic pixel-byte accounting and `AppMemoryPressureBus` eviction.
public final class StudioImageCache: Sendable {
    public typealias Stats = StudioCacheStats

    #if os(macOS)
        public static let defaultMaxCostBytes = 64 * 1024 * 1024
    #else
        public static let defaultMaxCostBytes = 32 * 1024 * 1024
    #endif

    public static let shared = StudioImageCache()

    private let cache: StudioLRUCache<String, CGImage>
    private let memoryPressureToken: MemoryPressureToken

    public init(
        maxCostBytes: Int = StudioImageCache.defaultMaxCostBytes,
        maxEntries: Int = 256,
        notificationCenter: NotificationCenter = .default,
        lowMemoryPressureLevel: StudioMemoryPressureLevel = .critical
    ) {
        let storage = StudioLRUCache<String, CGImage>(maxCostBytes: maxCostBytes, maxEntries: maxEntries)
        self.cache = storage
        self.memoryPressureToken = AppMemoryPressureBus.observeLowMemory(center: notificationCenter) {
            storage.handleMemoryPressure(lowMemoryPressureLevel)
        }
    }

    deinit {
        memoryPressureToken.cancel()
    }

    /// Exact pixel buffer footprint in bytes (`image.bytesPerRow * image.height`).
    public static func pixelByteCost(of image: CGImage) -> Int {
        let bytesPerRow = max(0, image.bytesPerRow)
        let height = max(0, image.height)
        let (product, overflow) = bytesPerRow.multipliedReportingOverflow(by: height)
        return overflow ? Int.max : product
    }

    /// Returns the cached image for `key` and marks it most-recently-used.
    public func image(forKey key: String) -> CGImage? {
        cache.value(forKey: key)
    }

    /// Alias for `image(forKey:)` matching `StudioLRUCache`.
    public func value(forKey key: String) -> CGImage? {
        cache.value(forKey: key)
    }

    /// Inserts `image` under `key`, automatically accounting for its exact pixel byte cost.
    public func insert(_ image: CGImage, forKey key: String) {
        cache.insert(image, forKey: key, costBytes: Self.pixelByteCost(of: image))
    }

    /// Removes the cached image for `key`, if present.
    public func removeImage(forKey key: String) {
        cache.removeValue(forKey: key)
    }

    /// Alias for `removeImage(forKey:)` matching `StudioLRUCache`.
    public func removeValue(forKey key: String) {
        cache.removeValue(forKey: key)
    }

    /// Removes every cached image whose key satisfies `shouldRemove`.
    public func removeValues(where shouldRemove: (String) -> Bool) {
        cache.removeValues(where: shouldRemove)
    }

    /// Clears every cached image immediately.
    public func removeAll() {
        cache.removeAll()
    }

    /// Evicts least-recently-used images until remaining count and cost are at most `fraction` of current usage.
    public func trim(toFraction fraction: Double) {
        cache.trim(toFraction: fraction)
    }

    /// Evicts cached images according to `level` (`.warning` trims 50%, `.critical` clears 100%).
    public func handleMemoryPressure(_ level: StudioMemoryPressureLevel) {
        cache.handleMemoryPressure(level)
    }

    /// Returns current cache occupancy, byte usage, hit/miss telemetry, and eviction count.
    public func stats() -> Stats {
        cache.stats()
    }
}
