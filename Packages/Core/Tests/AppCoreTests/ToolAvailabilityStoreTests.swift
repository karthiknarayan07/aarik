import AppCore
import Foundation
import Testing

private struct StubTool: Tool {
    let id: String
    let title: String
    let systemImage: String

    init(id: String) {
        self.id = id
        self.title = id.capitalized
        self.systemImage = "wrench"
    }
}

@MainActor
@Suite("ToolAvailabilityStore")
struct ToolAvailabilityStoreTests {
    private func makeDefaults() -> UserDefaults {
        let suite = "ToolAvailabilityStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test func defaultsEnableAllToolsAndProtectConvert() {
        let defaults = makeDefaults()
        let store = ToolAvailabilityStore(defaults: defaults)

        #expect(store.protectedToolIDs == ["convert"])
        #expect(store.disabledToolIDs.isEmpty)
        #expect(store.isProtected("convert"))
        #expect(!store.isProtected("pdf"))
        #expect(store.isEnabled("convert"))
        #expect(store.isEnabled("pdf"))
        #expect(store.isEnabled("audio"))
    }

    @Test func setEnabledAndTogglePersistSortedDisabledIDs() {
        let defaults = makeDefaults()
        let store = ToolAvailabilityStore(defaults: defaults)

        store.setEnabled(false, for: "pdf")
        store.setEnabled(false, for: "audio")
        store.setEnabled(false, for: "metadata")

        #expect(!store.isEnabled("pdf"))
        #expect(!store.isEnabled("audio"))
        #expect(!store.isEnabled("metadata"))
        #expect(store.isEnabled("cleaner"))
        #expect(
            defaults.stringArray(forKey: ToolAvailabilityStore.disabledKey)
                == ["audio", "metadata", "pdf"]
        )

        store.toggle("pdf")
        #expect(store.isEnabled("pdf"))
        #expect(
            defaults.stringArray(forKey: ToolAvailabilityStore.disabledKey)
                == ["audio", "metadata"]
        )

        let reloaded = ToolAvailabilityStore(defaults: defaults)
        #expect(reloaded.disabledToolIDs == ["audio", "metadata"])
        #expect(reloaded.isEnabled("pdf"))
        #expect(!reloaded.isEnabled("audio"))
    }

    @Test func protectedToolsCannotBeDisabledViaSetTogglePresetOrStoredDefaults() {
        let defaults = makeDefaults()
        defaults.set(["convert", "audio"], forKey: ToolAvailabilityStore.disabledKey)

        let store = ToolAvailabilityStore(defaults: defaults, protectedToolIDs: ["convert", "custom"])
        #expect(store.isEnabled("convert"))
        #expect(store.isEnabled("custom"))
        #expect(!store.isEnabled("audio"))
        #expect(store.disabledToolIDs == ["audio"])

        store.setEnabled(false, for: "convert")
        store.toggle("convert")
        #expect(store.isEnabled("convert"))
        #expect(!store.disabledToolIDs.contains("convert"))

        store.applyPreset(
            .essential,
            allToolIDs: ["convert", "pdf", "metadata", "custom", "audio", "cleaner"]
        )
        #expect(store.isEnabled("convert"))
        #expect(store.isEnabled("custom"))
        #expect(store.isEnabled("pdf"))
        #expect(store.isEnabled("metadata"))
        #expect(!store.isEnabled("audio"))
        #expect(!store.isEnabled("cleaner"))
    }

    @Test func applyPresetConfiguresExpectedToolSetsAndPresetMetadata() throws {
        let defaults = makeDefaults()
        let store = ToolAvailabilityStore(defaults: defaults)
        let allIDs = ["convert", "pdf", "metadata", "cleaner", "filelab", "audio"]

        #expect(ToolSetupPreset.allCases == [.essential, .creator, .allTools])
        #expect(ToolSetupPreset.essential.title == "Essential")
        #expect(ToolSetupPreset.essential.summary == "Media, PDF, and Privacy tools")
        #expect(ToolSetupPreset.essential.symbol == "star.fill")
        #expect(ToolSetupPreset.essential.enabledIDs == ["convert", "pdf", "metadata"])

        #expect(ToolSetupPreset.creator.title == "Creator & Files")
        #expect(ToolSetupPreset.creator.summary == "Media, PDF, Privacy, Cleaner, and File Lab")
        #expect(ToolSetupPreset.creator.symbol == "sparkles")
        #expect(ToolSetupPreset.creator.enabledIDs == ["convert", "pdf", "metadata", "cleaner", "filelab"])

        #expect(ToolSetupPreset.allTools.title == "All Tools")
        #expect(ToolSetupPreset.allTools.summary == "Enable every studio tool")
        #expect(ToolSetupPreset.allTools.symbol == "square.grid.2x2.fill")
        #expect(ToolSetupPreset.allTools.enabledIDs == nil)

        for preset in ToolSetupPreset.allCases {
            #expect(preset.id == preset.rawValue)
            let encoded = try JSONEncoder().encode(preset)
            let decoded = try JSONDecoder().decode(ToolSetupPreset.self, from: encoded)
            #expect(decoded == preset)
        }

        store.applyPreset(.essential, allToolIDs: allIDs)
        #expect(store.disabledToolIDs == ["audio", "cleaner", "filelab"])
        #expect(
            defaults.stringArray(forKey: ToolAvailabilityStore.disabledKey)
                == ["audio", "cleaner", "filelab"]
        )

        store.applyPreset(.creator, allToolIDs: allIDs)
        #expect(store.disabledToolIDs == ["audio"])
        #expect(defaults.stringArray(forKey: ToolAvailabilityStore.disabledKey) == ["audio"])

        store.applyPreset(.allTools, allToolIDs: allIDs)
        #expect(store.disabledToolIDs.isEmpty)
        #expect(defaults.stringArray(forKey: ToolAvailabilityStore.disabledKey) == [])
    }

    @Test func visibleToolsFiltersWhilePreservingOrder() {
        let defaults = makeDefaults()
        let store = ToolAvailabilityStore(defaults: defaults)
        let tools = [
            StubTool(id: "convert"),
            StubTool(id: "audio"),
            StubTool(id: "pdf"),
            StubTool(id: "cleaner"),
            StubTool(id: "filelab"),
        ]

        store.setEnabled(false, for: "audio")
        store.setEnabled(false, for: "cleaner")

        let visible = store.visibleTools(from: tools)
        #expect(visible.map(\.id) == ["convert", "pdf", "filelab"])
    }

    @Test func reloadFromDefaultsReflectsExternalImportAndReset() {
        let defaults = makeDefaults()
        let store = ToolAvailabilityStore(defaults: defaults)
        store.setEnabled(false, for: "pdf")
        #expect(store.disabledToolIDs == ["pdf"])

        defaults.set(["audio", "convert", "cleaner"], forKey: ToolAvailabilityStore.disabledKey)
        store.reloadFromDefaults()
        #expect(store.disabledToolIDs == ["audio", "cleaner"])
        #expect(store.isEnabled("pdf"))
        #expect(store.isEnabled("convert"))
        #expect(!store.isEnabled("audio"))
        #expect(!store.isEnabled("cleaner"))

        defaults.removeObject(forKey: ToolAvailabilityStore.disabledKey)
        store.reloadFromDefaults()
        #expect(store.disabledToolIDs.isEmpty)
    }
}
