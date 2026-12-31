import AppCore
import Foundation
import Testing

@MainActor
struct ToolUsageStoreTests {
    private func makeDefaults() -> UserDefaults {
        let suite = "ToolUsageStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test func togglePinPersistsAndOrdersFirst() {
        let defaults = makeDefaults()
        let store = ToolUsageStore(defaults: defaults)
        #expect(store.isPinned("pdf") == false)

        store.togglePin(toolID: "pdf")
        store.togglePin(toolID: "filelab")
        #expect(store.isPinned("pdf") == true)
        #expect(store.pinnedToolIDs == ["pdf", "filelab"])

        let reloaded = ToolUsageStore(defaults: defaults)
        #expect(reloaded.pinnedToolIDs == ["pdf", "filelab"])
        #expect(
            reloaded.orderedToolIDs(from: ["convert", "pdf", "audio", "filelab"])
                == ["pdf", "filelab", "convert", "audio"]
        )

        reloaded.togglePin(toolID: "pdf")
        #expect(reloaded.isPinned("pdf") == false)
        #expect(reloaded.pinnedToolIDs == ["filelab"])
    }

    @Test func recordLaunchDeduplicatesCapsAndRanksAfterPins() {
        let defaults = makeDefaults()
        let store = ToolUsageStore(defaults: defaults)
        store.togglePin(toolID: "cleaner")

        let base = Date(timeIntervalSince1970: 1_765_000_000)
        for index in 0..<15 {
            store.recordLaunch(toolID: "tool-\(index)", page: "p\(index)", at: base.addingTimeInterval(Double(index)))
        }
        #expect(store.recentEntries.count == ToolUsageStore.maxRecentCount)
        #expect(store.recentEntries.first?.toolID == "tool-14")

        store.recordLaunch(toolID: "audio", page: "transcribe", at: base.addingTimeInterval(100))
        store.recordLaunch(toolID: "pdf", page: "merge", at: base.addingTimeInterval(101))
        store.recordLaunch(toolID: "audio", page: "transcribe", at: base.addingTimeInterval(102))

        #expect(store.recentEntries[0].toolID == "audio")
        #expect(store.recentEntries[0].page == "transcribe")
        #expect(store.recentEntries[1].toolID == "pdf")
        #expect(store.recentEntries.filter { $0.id == "audio.transcribe" }.count == 1)

        let ordered = store.orderedToolIDs(from: ["convert", "pdf", "audio", "metadata", "cleaner"])
        #expect(ordered == ["cleaner", "audio", "pdf", "convert", "metadata"])

        let reloaded = ToolUsageStore(defaults: defaults)
        #expect(reloaded.recentEntries.first?.id == "audio.transcribe")

        reloaded.clearRecents()
        #expect(reloaded.recentEntries.isEmpty)
    }
}
