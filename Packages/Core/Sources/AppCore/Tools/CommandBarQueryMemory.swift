import CryptoKit
import Foundation
import Observation

/// Privacy-safe prefix frecency tie-breaker for command bar search results.
public struct CommandBarQueryMemory: Equatable, Sendable {
    public static let queryLimit = 60
    public static let idsPerQuery = 4
    public static let longestPrefix = 12
    public static let maximumBoost = 3

    private static let maximumCount = 99

    private struct Entry: Equatable, Sendable {
        var count: Int
        var lastStep: Int
    }

    private var entriesByPrefix: [String: [String: Entry]] = [:]

    public init() {}

    /// Whether no prefix observations are currently stored.
    public var isEmpty: Bool { entriesByPrefix.isEmpty }

    /// The number of distinct normalized prefixes currently tracked.
    public var prefixCount: Int { entriesByPrefix.count }

    var highestStep: Int {
        entriesByPrefix.values.lazy.flatMap(\.values).map(\.lastStep).max() ?? 0
    }

    /// Normalizes a query by folding diacritics and case and trimming surrounding whitespace.
    public static func normalized(_ query: String) -> String {
        query
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Returns the leading normalized prefixes of `query`, capped at `longestPrefix` characters.
    public static func prefixes(of query: String) -> [String] {
        let normalizedQuery = normalized(query)
        guard !normalizedQuery.isEmpty else { return [] }
        let limit = min(normalizedQuery.count, longestPrefix)
        var result: [String] = []
        result.reserveCapacity(limit)
        var endIndex = normalizedQuery.startIndex
        for _ in 0..<limit {
            endIndex = normalizedQuery.index(after: endIndex)
            result.append(String(normalizedQuery[..<endIndex]))
        }
        return result
    }

    /// Records a selection of `id` for `query` at logical clock `step`, enforcing per-prefix and total limits.
    public mutating func record(query: String, id: String, step: Int) {
        guard !id.isEmpty else { return }
        let queryPrefixes = Self.prefixes(of: query)
        guard !queryPrefixes.isEmpty else { return }

        for prefix in queryPrefixes {
            var bucket = entriesByPrefix[prefix] ?? [:]
            var entry = bucket[id] ?? Entry(count: 0, lastStep: step)
            entry.count = min(Self.maximumCount, entry.count + 1)
            entry.lastStep = step
            bucket[id] = entry

            if bucket.count > Self.idsPerQuery {
                bucket = Self.trimmedBucket(bucket)
            }
            entriesByPrefix[prefix] = bucket
        }

        if entriesByPrefix.count > Self.queryLimit {
            evictStalePrefixes()
        }
    }

    /// Returns the frecency boost (`0...maximumBoost`) for `id` given a raw user `query`.
    public func boost(query: String, id: String) -> Int {
        boost(normalizedQuery: Self.normalized(query), id: id)
    }

    /// Returns the frecency boost (`0...maximumBoost`) for `id` given an already-normalized query.
    public func boost(normalizedQuery: String, id: String) -> Int {
        guard !normalizedQuery.isEmpty, !id.isEmpty else { return 0 }
        let key =
            normalizedQuery.count <= Self.longestPrefix
            ? normalizedQuery
            : String(normalizedQuery.prefix(Self.longestPrefix))
        guard let entry = entriesByPrefix[key]?[id] else { return 0 }
        return max(0, min(entry.count, Self.maximumBoost))
    }

    /// Removes every remembered entry for `id` and prunes prefixes that become empty.
    public mutating func forget(id: String) {
        guard !id.isEmpty else { return }
        var emptyPrefixes: [String] = []
        for (prefix, bucket) in entriesByPrefix where bucket[id] != nil {
            var updated = bucket
            updated.removeValue(forKey: id)
            if updated.isEmpty {
                emptyPrefixes.append(prefix)
            } else {
                entriesByPrefix[prefix] = updated
            }
        }
        for prefix in emptyPrefixes {
            entriesByPrefix.removeValue(forKey: prefix)
        }
    }

    /// Clears all remembered prefixes and selection counts.
    public mutating func clear() {
        entriesByPrefix.removeAll()
    }

    /// Returns a keyed HMAC-SHA256 snapshot of prefix counts so persisted state never contains raw query text.
    public func digestSnapshot(salt: Data) -> [String: [String: Int]] {
        let key = SymmetricKey(data: salt)
        var snapshot: [String: [String: Int]] = [:]
        snapshot.reserveCapacity(entriesByPrefix.count)
        for (prefix, bucket) in entriesByPrefix {
            let digest = Self.digestHex(for: prefix, using: key)
            var counts: [String: Int] = [:]
            counts.reserveCapacity(bucket.count)
            for (id, entry) in bucket {
                counts[id] = entry.count
            }
            snapshot[digest] = counts
        }
        return snapshot
    }

    private static func digestHex(for prefix: String, using key: SymmetricKey) -> String {
        let code = HMAC<SHA256>.authenticationCode(for: Data(prefix.utf8), using: key)
        return code.map { String(format: "%02x", $0) }.joined()
    }

    private static func trimmedBucket(_ bucket: [String: Entry]) -> [String: Entry] {
        let sorted = bucket.sorted { lhs, rhs in
            if lhs.value.lastStep != rhs.value.lastStep {
                return lhs.value.lastStep > rhs.value.lastStep
            }
            if lhs.value.count != rhs.value.count {
                return lhs.value.count > rhs.value.count
            }
            return lhs.key < rhs.key
        }
        return Dictionary(uniqueKeysWithValues: sorted.prefix(idsPerQuery).map { ($0.key, $0.value) })
    }

    private mutating func evictStalePrefixes() {
        let summaries = entriesByPrefix.map { prefix, bucket -> (prefix: String, latestStep: Int, totalCount: Int) in
            let latestStep = bucket.values.map(\.lastStep).max() ?? Int.min
            let totalCount = bucket.values.reduce(0) { $0 + $1.count }
            return (prefix, latestStep, totalCount)
        }
        let ranked = summaries.sorted { lhs, rhs in
            if lhs.latestStep != rhs.latestStep {
                return lhs.latestStep > rhs.latestStep
            }
            if lhs.totalCount != rhs.totalCount {
                return lhs.totalCount > rhs.totalCount
            }
            return lhs.prefix < rhs.prefix
        }

        let surviving = Set(ranked.prefix(Self.queryLimit).map(\.prefix))
        entriesByPrefix = entriesByPrefix.filter { surviving.contains($0.key) }
    }
}

/// Main-actor observable wrapper holding `CommandBarQueryMemory` in memory for the current session.
@MainActor
@Observable
public final class CommandBarQueryMemoryStore {
    public private(set) var memory: CommandBarQueryMemory
    private var nextStep: Int

    public init(memory: CommandBarQueryMemory = CommandBarQueryMemory()) {
        self.memory = memory
        self.nextStep = memory.highestStep
    }

    public func record(query: String, id: String) {
        nextStep += 1
        memory.record(query: query, id: id, step: nextStep)
    }

    public func boost(query: String, id: String) -> Int {
        memory.boost(query: query, id: id)
    }

    public func boost(normalizedQuery: String, id: String) -> Int {
        memory.boost(normalizedQuery: normalizedQuery, id: id)
    }

    public func forget(id: String) {
        memory.forget(id: id)
    }

    public func clear() {
        memory.clear()
        nextStep = 0
    }

    public func digestSnapshot(salt: Data) -> [String: [String: Int]] {
        memory.digestSnapshot(salt: salt)
    }
}
