import AppCore
import Foundation
import Testing

@Suite("StudioPresetFavorites")
struct StudioPresetFavoritesTests {
    private func makeDefaults() throws -> (defaults: UserDefaults, suite: String) {
        let suite = "StudioPresetFavoritesTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    private func makePreset(
        id: String,
        title: String = "Preset",
        toolID: String = "pdf",
        page: String? = nil,
        isPinned: Bool = false,
        lastUsedAt: Date = Date(timeIntervalSince1970: 1_710_000_000),
        useCount: Int = 0
    ) -> StudioSavedPreset {
        StudioSavedPreset(
            id: id,
            title: title,
            subtitle: "Subtitle for \(title)",
            toolID: toolID,
            page: page,
            systemImage: "sparkles",
            tint: .blue,
            parameters: ["mode": "standard"],
            isPinned: isPinned,
            lastUsedAt: lastUsedAt,
            useCount: useCount
        )
    }

    @Test @MainActor func freshStoreSeedsCuratedStarterDefaults() {
        let store = StudioPresetFavoritesStore()

        #expect(store.presets.count == StudioSavedPreset.starterDefaults.count)
        #expect(store.presets.count >= 6)
        #expect(Set(store.presets.map(\.id)).count == store.presets.count)
        #expect(store.pinnedPresets.count == store.presets.count)
        #expect(store.presets.contains(where: { $0.id == "pdf.extractTables.csv" && $0.toolID == "pdf" }))
        #expect(store.presets.contains(where: { $0.id == "convert.shrink.sharing" && $0.toolID == "convert" }))
        #expect(store.presets.contains(where: { $0.id == "convert.exifGalleryFrame" && $0.page == "watermark-frame" }))
        #expect(store.presets.contains(where: { $0.id == "filelab.archivePeek.zip" && $0.page == "archive-peek" }))
        #expect(store.presets.contains(where: { $0.id == "metadata.stripGPSAndEXIF" && $0.toolID == "metadata" }))
        #expect(store.presets.contains(where: { $0.id == "cleaner.cleanDuplicates" && $0.toolID == "cleaner" }))
    }

    @Test @MainActor func saveUpsertsByIDAndEnforcesMaxPresetsCap() {
        let store = StudioPresetFavoritesStore()
        let initialCount = store.presets.count

        let custom = makePreset(
            id: "pdf.custom.tables",
            title: "Invoice Tables",
            toolID: "pdf",
            page: "extractTables",
            isPinned: false,
            lastUsedAt: Date(timeIntervalSince1970: 1_720_000_000),
            useCount: 2
        )
        store.save(custom)
        #expect(store.presets.count == initialCount + 1)
        #expect(store.presets.first(where: { $0.id == custom.id })?.title == "Invoice Tables")

        // Saving with the same ID updates in place rather than duplicating.
        var updated = custom
        updated.title = "Invoice Tables (TSV)"
        updated.parameters = ["format": "tsv"]
        store.save(updated)
        #expect(store.presets.count == initialCount + 1)
        #expect(store.presets.first(where: { $0.id == custom.id })?.title == "Invoice Tables (TSV)")
        #expect(store.presets.first(where: { $0.id == custom.id })?.parameters == ["format": "tsv"])

        // Adding beyond maxPresets caps total count and preserves pinned items.
        for index in 0..<50 {
            store.save(
                makePreset(
                    id: "bulk.\(index)",
                    title: "Bulk \(index)",
                    toolID: "filelab",
                    isPinned: false,
                    lastUsedAt: Date(timeIntervalSince1970: 1_720_001_000 + Double(index * 10))
                )
            )
        }
        #expect(store.presets.count == StudioPresetFavoritesStore.maxPresets)
        #expect(store.presets.contains(where: { $0.id == "bulk.49" }))
        #expect(store.presets.contains(where: { $0.id == "pdf.extractTables.csv" && $0.isPinned }))
    }

    @Test @MainActor func togglePinRespectsMaxPinnedLimit() {
        let store = StudioPresetFavoritesStore()
        // Seed unpinned candidates until we have room to exceed maxPinned.
        for index in 0..<15 {
            store.save(
                makePreset(
                    id: "pin.candidate.\(index)",
                    title: "Candidate \(index)",
                    isPinned: false,
                    lastUsedAt: Date(timeIntervalSince1970: 1_730_000_000 + Double(index))
                )
            )
        }

        for index in 0..<15 {
            store.togglePin(id: "pin.candidate.\(index)")
        }

        #expect(store.pinnedPresets.count == StudioPresetFavoritesStore.maxPinned)

        // Attempting to pin another unpinned preset is ignored while at capacity.
        let unpinnedCandidate = store.presets.first(where: { !$0.isPinned })
        #expect(unpinnedCandidate != nil)
        if let unpinnedCandidate {
            store.togglePin(id: unpinnedCandidate.id)
            #expect(store.pinnedPresets.count == StudioPresetFavoritesStore.maxPinned)
            #expect(store.presets.first(where: { $0.id == unpinnedCandidate.id })?.isPinned == false)

            // Unpinning one preset frees a slot so the candidate can be pinned.
            if let pinnedToDrop = store.pinnedPresets.last {
                store.togglePin(id: pinnedToDrop.id)
                #expect(store.pinnedPresets.count == StudioPresetFavoritesStore.maxPinned - 1)

                store.togglePin(id: unpinnedCandidate.id)
                #expect(store.pinnedPresets.count == StudioPresetFavoritesStore.maxPinned)
                #expect(store.presets.first(where: { $0.id == unpinnedCandidate.id })?.isPinned == true)
            }
        }
    }

    @Test @MainActor func recordUseIncrementsCountAndUpdatesRecencySorting() {
        let store = StudioPresetFavoritesStore()
        let targetID = "cleaner.cleanDuplicates"
        let before = store.presets.first(where: { $0.id == targetID })
        #expect(before?.useCount == 0)

        let t1 = Date(timeIntervalSince1970: 1_800_000_000)
        store.recordUse(id: targetID, now: t1)

        let afterFirst = store.presets.first(where: { $0.id == targetID })
        #expect(afterFirst?.useCount == 1)
        #expect(afterFirst?.lastUsedAt == t1)
        #expect(store.recentPresets.first?.id == targetID)
        #expect(store.pinnedPresets.first?.id == targetID)

        let secondID = "metadata.stripGPSAndEXIF"
        let t2 = Date(timeIntervalSince1970: 1_800_000_500)
        store.recordUse(id: secondID, now: t2)
        store.recordUse(id: secondID, now: t2.addingTimeInterval(30))

        #expect(store.presets.first(where: { $0.id == secondID })?.useCount == 2)
        #expect(store.recentPresets.prefix(2).map(\.id) == [secondID, targetID])
        #expect(store.pinnedPresets.prefix(2).map(\.id) == [secondID, targetID])
    }

    @Test @MainActor func removeAndResetToDefaultsWorkAndPersist() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = StudioPresetFavoritesStore(defaults: defaults)
        let removedID = "filelab.archivePeek.zip"
        store.remove(id: removedID)
        #expect(!store.presets.contains(where: { $0.id == removedID }))

        // Reloading respects removals.
        let afterRemove = StudioPresetFavoritesStore(defaults: defaults)
        #expect(!afterRemove.presets.contains(where: { $0.id == removedID }))

        // Removing every preset persists an intentional empty list rather than re-seeding defaults.
        for id in afterRemove.presets.map(\.id) {
            afterRemove.remove(id: id)
        }
        #expect(afterRemove.presets.isEmpty)

        let reloadedEmpty = StudioPresetFavoritesStore(defaults: defaults)
        #expect(reloadedEmpty.presets.isEmpty)

        // Resetting restores all curated defaults and persists them.
        reloadedEmpty.resetToDefaults()
        #expect(reloadedEmpty.presets == StudioSavedPreset.starterDefaults)

        let reloadedReset = StudioPresetFavoritesStore(defaults: defaults)
        #expect(reloadedReset.presets == StudioSavedPreset.starterDefaults)
    }

    @Test @MainActor func presetsForToolIDFiltersAndOrdersPinnedFirst() {
        let store = StudioPresetFavoritesStore()
        let unpinnedNewer = makePreset(
            id: "pdf.unpinned.newer",
            title: "Merge Contract",
            toolID: "pdf",
            page: "merge",
            isPinned: false,
            lastUsedAt: Date(timeIntervalSince1970: 1_900_000_000)
        )
        let pinnedNewer = makePreset(
            id: "pdf.pinned.newer",
            title: "OCR Receipts",
            toolID: "pdf",
            page: "ocr",
            isPinned: true,
            lastUsedAt: Date(timeIntervalSince1970: 1_850_000_000)
        )
        store.save(unpinnedNewer)
        store.save(pinnedNewer)

        let pdfPresets = store.presets(forToolID: "pdf")
        #expect(pdfPresets.allSatisfy { $0.toolID == "pdf" })
        #expect(pdfPresets.map(\.id) == ["pdf.pinned.newer", "pdf.extractTables.csv", "pdf.unpinned.newer"])
        #expect(store.presets(forToolID: "nonexistent").isEmpty)
    }

    @Test @MainActor func persistenceRoundTripAcrossStoreInstances() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let key = "studio.presetFavorites.customTest"
        let first = StudioPresetFavoritesStore(defaults: defaults, storageKey: key)
        let custom = makePreset(
            id: "convert.custom.4k",
            title: "4K Archive HEVC",
            toolID: "convert",
            page: nil,
            isPinned: true,
            lastUsedAt: Date(timeIntervalSince1970: 1_750_000_000),
            useCount: 3
        )
        first.save(custom)
        first.recordUse(id: custom.id, now: Date(timeIntervalSince1970: 1_750_000_999))

        let second = StudioPresetFavoritesStore(defaults: defaults, storageKey: key)
        #expect(second.storageKey == key)
        #expect(second.presets == first.presets)
        let restored = second.presets.first(where: { $0.id == custom.id })
        #expect(restored?.title == "4K Archive HEVC")
        #expect(restored?.useCount == 4)
        #expect(restored?.isPinned == true)
    }

    @Test @MainActor func corruptEntryFaultIsolationPreservesValidPresets() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let validOne = makePreset(
            id: "valid.one",
            title: "Valid One",
            toolID: "pdf",
            isPinned: true,
            lastUsedAt: Date(timeIntervalSince1970: 1_760_000_200)
        )
        let validTwo = makePreset(
            id: "valid.two",
            title: "Valid Two",
            toolID: "filelab",
            isPinned: false,
            lastUsedAt: Date(timeIntervalSince1970: 1_760_000_100)
        )

        let encoder = JSONEncoder()
        let firstJSON = String(decoding: try encoder.encode(validOne), as: UTF8.self)
        let secondJSON = String(decoding: try encoder.encode(validTwo), as: UTF8.self)
        let mixedPayload = """
            [
              \(firstJSON),
              {"id": 12345, "corrupt": true},
              null,
              "unexpected-string",
              \(secondJSON)
            ]
            """
        defaults.set(Data(mixedPayload.utf8), forKey: StudioPresetFavoritesStore.defaultStorageKey)

        let recovered = StudioPresetFavoritesStore(defaults: defaults)
        #expect(recovered.presets.map(\.id) == ["valid.one", "valid.two"])
        #expect(recovered.pinnedPresets.map(\.id) == ["valid.one"])

        // When every entry is corrupt, the store falls back cleanly to starter defaults.
        let allCorruptPayload = #"[{"broken": true}, null, 42]"#
        defaults.set(Data(allCorruptPayload.utf8), forKey: StudioPresetFavoritesStore.defaultStorageKey)
        let fallbackFromAllCorrupt = StudioPresetFavoritesStore(defaults: defaults)
        #expect(fallbackFromAllCorrupt.presets == StudioSavedPreset.starterDefaults)

        // Completely invalid JSON also falls back cleanly to starter defaults.
        defaults.set(Data("not-json".utf8), forKey: StudioPresetFavoritesStore.defaultStorageKey)
        let fallbackFromGarbage = StudioPresetFavoritesStore(defaults: defaults)
        #expect(fallbackFromGarbage.presets == StudioSavedPreset.starterDefaults)
    }
}
