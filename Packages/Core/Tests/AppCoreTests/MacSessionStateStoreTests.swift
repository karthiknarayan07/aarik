import AppCore
import Foundation
import Testing

@Suite("MacSessionStateStore")
struct MacSessionStateStoreTests {
    private func makeDefaults() -> (defaults: UserDefaults, suite: String) {
        let suite = "MacSessionStateStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    @Test func loadReturnsDefaultStateOnEmptyDefaults() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let loaded = MacSessionStateStore.load(from: defaults)
        #expect(loaded == MacSessionState())
        #expect(loaded.activeToolID == nil)
        #expect(loaded.activePage == nil)
        #expect(loaded.isSidebarHidden == false)
    }

    @Test func saveAndLoadRoundTrip() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let expected = MacSessionState(
            activeToolID: "pdf",
            activePage: "merge",
            isSidebarHidden: true
        )
        MacSessionStateStore.save(expected, to: defaults)

        let loaded = MacSessionStateStore.load(from: defaults)
        #expect(loaded == expected)

        let homeHidden = MacSessionState(
            activeToolID: nil,
            activePage: nil,
            isSidebarHidden: false
        )
        MacSessionStateStore.save(homeHidden, to: defaults)
        #expect(MacSessionStateStore.load(from: defaults) == homeHidden)
    }

    @Test func loadFallsBackGracefullyOnCorruptData() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(Data("not-valid-json".utf8), forKey: MacSessionStateStore.defaultsKey)
        #expect(MacSessionStateStore.load(from: defaults) == MacSessionState())

        defaults.set("wrong-type", forKey: MacSessionStateStore.defaultsKey)
        #expect(MacSessionStateStore.load(from: defaults) == MacSessionState())
    }

    @Test func clearRemovesPersistedState() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let state = MacSessionState(
            activeToolID: "filelab",
            activePage: "archive",
            isSidebarHidden: true
        )
        MacSessionStateStore.save(state, to: defaults)
        #expect(MacSessionStateStore.load(from: defaults) == state)

        MacSessionStateStore.clear(in: defaults)
        #expect(defaults.object(forKey: MacSessionStateStore.defaultsKey) == nil)
        #expect(MacSessionStateStore.load(from: defaults) == MacSessionState())
    }

    @Test func validatedPrunesDisabledToolWhilePreservingSidebarState() {
        let enabled: Set<String> = ["pdf", "audio"]

        let disabledToolState = MacSessionState(
            activeToolID: "cleaner",
            activePage: "duplicates",
            isSidebarHidden: true
        )
        let pruned = MacSessionStateStore.validated(disabledToolState, enabledToolIDs: enabled)
        #expect(pruned.activeToolID == nil)
        #expect(pruned.activePage == nil)
        #expect(pruned.isSidebarHidden == true)

        let enabledToolState = MacSessionState(
            activeToolID: "pdf",
            activePage: "organize",
            isSidebarHidden: false
        )
        let preserved = MacSessionStateStore.validated(enabledToolState, enabledToolIDs: enabled)
        #expect(preserved == enabledToolState)

        let homeState = MacSessionState(
            activeToolID: nil,
            activePage: nil,
            isSidebarHidden: true
        )
        #expect(MacSessionStateStore.validated(homeState, enabledToolIDs: enabled) == homeState)
    }
}
