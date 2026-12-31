import AppCore
import CryptoKit
import Foundation
import Testing

@Suite("CommandBarQueryMemory")
struct CommandBarQueryMemoryTests {
    @Test func normalizedFoldsDiacriticsCaseAndTrimsWhitespace() {
        #expect(CommandBarQueryMemory.normalized("  Café  ") == "cafe")
        #expect(CommandBarQueryMemory.normalized("RÉSUMÉ\n\t") == "resume")
        #expect(CommandBarQueryMemory.normalized("Export Metadata") == "export metadata")
        #expect(CommandBarQueryMemory.normalized("   \t\n ") == "")
        #expect(CommandBarQueryMemory.normalized("") == "")
    }

    @Test func prefixesGeneratesBoundedNormalizedPrefixes() {
        #expect(CommandBarQueryMemory.prefixes(of: "") == [])
        #expect(CommandBarQueryMemory.prefixes(of: "   ") == [])
        #expect(CommandBarQueryMemory.prefixes(of: "Café") == ["c", "ca", "caf", "cafe"])

        let longPrefixes = CommandBarQueryMemory.prefixes(of: "abcdefghijklmnopqrst")
        #expect(longPrefixes.count == CommandBarQueryMemory.longestPrefix)
        #expect(longPrefixes.first == "a")
        #expect(longPrefixes.last == "abcdefghijkl")
    }

    @Test func recordBoostsPrefixesCapsAtMaximumBoostAndCapsCountAtNinetyNine() {
        var memory = CommandBarQueryMemory()
        #expect(memory.isEmpty)
        #expect(memory.boost(query: "export", id: "tool.export") == 0)

        memory.record(query: "Export Metadata", id: "tool.export", step: 1)
        #expect(!memory.isEmpty)
        #expect(memory.boost(query: "e", id: "tool.export") == 1)
        #expect(memory.boost(query: "EXP", id: "tool.export") == 1)
        #expect(memory.boost(query: "export metadata", id: "tool.export") == 1)
        #expect(memory.boost(query: "export metadata extra", id: "tool.export") == 1)
        #expect(memory.boost(normalizedQuery: "exp", id: "tool.export") == 1)
        #expect(memory.boost(query: "exp", id: "tool.other") == 0)

        memory.record(query: "export", id: "tool.export", step: 2)
        #expect(memory.boost(query: "ex", id: "tool.export") == 2)

        memory.record(query: "export", id: "tool.export", step: 3)
        #expect(memory.boost(query: "ex", id: "tool.export") == CommandBarQueryMemory.maximumBoost)

        for step in 4...120 {
            memory.record(query: "ex", id: "tool.export", step: step)
        }
        #expect(memory.boost(query: "ex", id: "tool.export") == CommandBarQueryMemory.maximumBoost)

        let salt = Data("cap-check".utf8)
        let snapshot = memory.digestSnapshot(salt: salt)
        let key = SymmetricKey(data: salt)
        let exDigest = HMAC<SHA256>
            .authenticationCode(for: Data("ex".utf8), using: key)
            .map { String(format: "%02x", $0) }
            .joined()
        #expect(snapshot[exDigest]?["tool.export"] == 99)
    }

    @Test func recordEvictsSurplusIDsPerPrefix() {
        var memory = CommandBarQueryMemory()
        for step in 1...(CommandBarQueryMemory.idsPerQuery + 2) {
            memory.record(query: "ex", id: "id-\(step)", step: step)
        }

        #expect(memory.boost(query: "ex", id: "id-1") == 0)
        #expect(memory.boost(query: "ex", id: "id-2") == 0)
        #expect(memory.boost(query: "ex", id: "id-3") == 1)
        #expect(memory.boost(query: "ex", id: "id-4") == 1)
        #expect(memory.boost(query: "ex", id: "id-5") == 1)
        #expect(memory.boost(query: "ex", id: "id-6") == 1)
    }

    @Test func recordEvictsStalePrefixesPastQueryLimit() {
        var memory = CommandBarQueryMemory()
        for index in 0..<70 {
            let query = String(format: "q%02d", index)
            memory.record(query: query, id: "item-\(index)", step: index + 1)
        }

        #expect(memory.prefixCount == CommandBarQueryMemory.queryLimit)
        #expect(memory.boost(query: "q00", id: "item-0") == 0)
        #expect(memory.boost(query: "q69", id: "item-69") == 1)
    }

    @Test func forgetRemovesTargetIDAcrossPrefixesAndClearResetsMemory() {
        var memory = CommandBarQueryMemory()
        memory.record(query: "alpha", id: "id.a", step: 1)
        memory.record(query: "alpha", id: "id.b", step: 2)

        memory.forget(id: "id.a")
        #expect(memory.boost(query: "a", id: "id.a") == 0)
        #expect(memory.boost(query: "alpha", id: "id.a") == 0)
        #expect(memory.boost(query: "a", id: "id.b") == 1)
        #expect(memory.boost(query: "alpha", id: "id.b") == 1)

        memory.forget(id: "id.b")
        #expect(memory.isEmpty)
        #expect(memory.prefixCount == 0)

        memory.record(query: "beta", id: "id.c", step: 3)
        #expect(!memory.isEmpty)

        memory.clear()
        #expect(memory.isEmpty)
        #expect(memory.boost(query: "beta", id: "id.c") == 0)
        #expect(memory.digestSnapshot(salt: Data("salt".utf8)).isEmpty)
    }

    @Test func digestSnapshotUsesKeyedHMACAndNeverStoresRawQueryStrings() {
        let rawQuery = "secret phrase"
        var memory = CommandBarQueryMemory()
        memory.record(query: rawQuery, id: "tool.secret", step: 1)
        memory.record(query: rawQuery, id: "tool.secret", step: 2)

        let saltA = Data("salt-alpha".utf8)
        let saltB = Data("salt-beta".utf8)
        let snapshotA = memory.digestSnapshot(salt: saltA)
        let snapshotA2 = memory.digestSnapshot(salt: saltA)
        let snapshotB = memory.digestSnapshot(salt: saltB)

        let expectedPrefixes = CommandBarQueryMemory.prefixes(of: rawQuery)
        #expect(snapshotA.count == expectedPrefixes.count)
        #expect(snapshotA == snapshotA2)
        #expect(Set(snapshotA.keys) != Set(snapshotB.keys))

        let hexCharacters = CharacterSet(charactersIn: "0123456789abcdef")
        for (digest, counts) in snapshotA {
            #expect(digest.count == 64)
            #expect(digest.unicodeScalars.allSatisfy { hexCharacters.contains($0) })
            #expect(!digest.contains("secret"))
            #expect(!digest.contains("phrase"))
            #expect(counts == ["tool.secret": 2])
        }

        let keyA = SymmetricKey(data: saltA)
        let expectedLongestDigest = HMAC<SHA256>
            .authenticationCode(for: Data("secret phras".utf8), using: keyA)
            .map { String(format: "%02x", $0) }
            .joined()
        #expect(snapshotA[expectedLongestDigest] == ["tool.secret": 2])
    }

    @Test @MainActor func storeTracksStepsAndWrapsMemoryOperations() {
        let store = CommandBarQueryMemoryStore()
        #expect(store.boost(query: "trim", id: "tool.trim") == 0)

        store.record(query: "Trim", id: "tool.trim")
        store.record(query: "trim", id: "tool.trim")
        #expect(store.boost(query: "tr", id: "tool.trim") == 2)
        #expect(store.boost(normalizedQuery: "tr", id: "tool.trim") == 2)

        store.forget(id: "tool.trim")
        #expect(store.boost(query: "tr", id: "tool.trim") == 0)

        store.record(query: "meta", id: "tool.meta")
        #expect(!store.digestSnapshot(salt: Data("store-salt".utf8)).isEmpty)

        store.clear()
        #expect(store.boost(query: "meta", id: "tool.meta") == 0)
        #expect(store.memory.isEmpty)
    }
}
