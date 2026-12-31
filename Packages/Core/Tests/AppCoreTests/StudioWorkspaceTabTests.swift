import AppCore
import Foundation
import Testing

@Suite("StudioWorkspaceTabs")
struct StudioWorkspaceTabTests {
    private func makeDefaults() throws -> (defaults: UserDefaults, suite: String) {
        let suite = "StudioWorkspaceTabTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    @Test @MainActor func initialStoreSeedsPinnedHomeTab() {
        let store = StudioWorkspaceTabStore()

        #expect(store.tabs.count == 1)
        let home = store.tabs[0]
        #expect(home.destination == .home)
        #expect(home.title == "Studio")
        #expect(home.systemImage == "sparkles.rectangle.stack.fill")
        #expect(home.tint == .blue)
        #expect(home.isPinned == true)
        #expect(store.activeTabID == home.id)
        #expect(store.activeTab == home)
    }

    @Test @MainActor func openOrFocusDeduplicatesExistingDestination() {
        let store = StudioWorkspaceTabStore()
        let homeID = store.activeTabID

        let pdfTab = store.openOrFocus(
            destination: .suite(toolID: "pdf", page: nil),
            title: "PDF",
            systemImage: "doc.richtext",
            tint: .orange
        )
        #expect(store.tabs.count == 2)
        #expect(store.activeTabID == pdfTab.id)

        let mediaTab = store.openOrFocus(
            destination: .media(page: "trim"),
            title: "Media",
            systemImage: "film",
            tint: .blue
        )
        #expect(store.tabs.count == 3)
        #expect(store.activeTabID == mediaTab.id)

        let refocusedPDF = store.openOrFocus(
            destination: .suite(toolID: "pdf", page: nil),
            title: "PDF",
            systemImage: "doc.richtext",
            tint: .orange
        )
        #expect(store.tabs.count == 3)
        #expect(refocusedPDF.id == pdfTab.id)
        #expect(store.activeTabID == pdfTab.id)

        let refocusedHome = store.openOrFocus(
            destination: .home,
            title: "Studio",
            systemImage: "sparkles.rectangle.stack.fill",
            tint: .blue
        )
        #expect(store.tabs.count == 3)
        #expect(refocusedHome.id == homeID)
        #expect(store.activeTabID == homeID)
    }

    @Test @MainActor func openInNewTabCreatesDistinctTabsForSameDestination() {
        let store = StudioWorkspaceTabStore()

        let first = store.openInNewTab(
            destination: .suite(toolID: "pdf", page: "merge"),
            title: "Merge PDFs",
            systemImage: "doc.on.doc",
            tint: .orange
        )
        let second = store.openInNewTab(
            destination: .suite(toolID: "pdf", page: "merge"),
            title: "Merge PDFs",
            systemImage: "doc.on.doc",
            tint: .orange
        )

        #expect(store.tabs.count == 3)
        #expect(first.id != second.id)
        #expect(store.activeTabID == second.id)
    }

    @Test @MainActor func maxTabsEvictsOldestUnpinnedInactiveTab() {
        let store = StudioWorkspaceTabStore()
        var opened: [StudioWorkspaceTab] = []

        for index in 1..<StudioWorkspaceTabStore.maxTabs {
            let tab = store.openInNewTab(
                destination: .suite(toolID: "tool-\(index)", page: nil),
                title: "Tool \(index)",
                systemImage: "wrench",
                tint: .indigo
            )
            opened.append(tab)
        }

        #expect(store.tabs.count == StudioWorkspaceTabStore.maxTabs)

        // Pin the first non-home tab so the second becomes the oldest unpinned inactive tab.
        store.togglePin(id: opened[0].id)

        let overflow = store.openInNewTab(
            destination: .suite(toolID: "tool-overflow", page: nil),
            title: "Overflow",
            systemImage: "plus.square",
            tint: .teal
        )

        #expect(store.tabs.count == StudioWorkspaceTabStore.maxTabs)
        #expect(store.activeTabID == overflow.id)
        #expect(store.tabs.contains(where: { $0.destination == .home }))
        #expect(store.tabs.contains(where: { $0.id == opened[0].id }))
        #expect(!store.tabs.contains(where: { $0.id == opened[1].id }))
        #expect(store.tabs.contains(where: { $0.id == opened[2].id }))

        // Make the next oldest unpinned tab active so eviction skips it and evicts the next inactive tab.
        store.selectTab(id: opened[2].id)
        let overflow2 = store.openInNewTab(
            destination: .suite(toolID: "tool-overflow-2", page: nil),
            title: "Overflow 2",
            systemImage: "plus.square",
            tint: .purple
        )

        #expect(store.tabs.count == StudioWorkspaceTabStore.maxTabs)
        #expect(store.activeTabID == overflow2.id)
        #expect(store.tabs.contains(where: { $0.id == opened[2].id }))
        #expect(!store.tabs.contains(where: { $0.id == opened[3].id }))
    }

    @Test @MainActor func closeTabProtectsPinnedHomeAndSelectsNearestNeighbor() {
        let store = StudioWorkspaceTabStore()
        let homeID = store.tabs[0].id

        // Closing the pinned Home tab or last tab is ignored.
        store.closeTab(id: homeID)
        store.closeActiveTab()
        #expect(store.tabs.count == 1)
        #expect(store.activeTabID == homeID)

        let tabA = store.openInNewTab(
            destination: .suite(toolID: "pdf", page: nil),
            title: "PDF",
            systemImage: "doc.richtext",
            tint: .orange
        )
        let tabB = store.openInNewTab(
            destination: .suite(toolID: "audio", page: nil),
            title: "Audio",
            systemImage: "waveform",
            tint: .teal
        )
        let tabC = store.openInNewTab(
            destination: .suite(toolID: "privacy", page: nil),
            title: "Privacy",
            systemImage: "shield.checkered",
            tint: .green
        )

        // Home still cannot be closed while other tabs exist.
        store.closeTab(id: homeID)
        #expect(store.tabs.count == 4)

        // Closing a middle active tab selects its right neighbor.
        store.selectTab(id: tabB.id)
        store.closeActiveTab()
        #expect(store.tabs.map(\.id) == [homeID, tabA.id, tabC.id])
        #expect(store.activeTabID == tabC.id)

        // Closing the rightmost active tab selects its left neighbor.
        store.closeTab(id: tabC.id)
        #expect(store.tabs.map(\.id) == [homeID, tabA.id])
        #expect(store.activeTabID == tabA.id)

        // Closing an inactive tab keeps active selection intact.
        let tabD = store.openInNewTab(
            destination: .ask,
            title: "Ask",
            systemImage: "sparkles",
            tint: .purple
        )
        store.closeTab(id: tabA.id)
        #expect(store.tabs.map(\.id) == [homeID, tabD.id])
        #expect(store.activeTabID == tabD.id)
    }

    @Test @MainActor func selectNextAndPreviousTabWrapAround() {
        let store = StudioWorkspaceTabStore()
        let homeID = store.tabs[0].id
        let tabA = store.openInNewTab(
            destination: .media(page: nil),
            title: "Media",
            systemImage: "film",
            tint: .blue
        )
        let tabB = store.openInNewTab(
            destination: .suite(toolID: "pdf", page: nil),
            title: "PDF",
            systemImage: "doc.richtext",
            tint: .orange
        )

        store.selectTab(at: 0)
        #expect(store.activeTabID == homeID)

        store.selectNextTab()
        #expect(store.activeTabID == tabA.id)
        store.selectNextTab()
        #expect(store.activeTabID == tabB.id)
        store.selectNextTab()
        #expect(store.activeTabID == homeID)

        store.selectPreviousTab()
        #expect(store.activeTabID == tabB.id)
        store.selectPreviousTab()
        #expect(store.activeTabID == tabA.id)
        store.selectPreviousTab()
        #expect(store.activeTabID == homeID)

        // Out-of-bounds index requests are ignored cleanly.
        store.selectTab(at: -1)
        store.selectTab(at: 99)
        #expect(store.activeTabID == homeID)
    }

    @Test @MainActor func updateActiveDestinationRespectsPinnedHome() {
        let store = StudioWorkspaceTabStore()
        let homeID = store.tabs[0].id

        // Updating from pinned Home opens a dedicated tab instead of mutating Home.
        store.updateActiveDestination(
            .media(page: nil),
            title: "Media",
            systemImage: "film",
            tint: .blue
        )
        #expect(store.tabs.count == 2)
        #expect(store.tabs[0].id == homeID)
        #expect(store.tabs[0].destination == .home)
        let mediaTabID = store.activeTabID
        #expect(mediaTabID != homeID)

        // Updating from a non-home tab mutates that tab in place.
        store.updateActiveDestination(
            .media(page: "storyboard"),
            title: "Storyboard",
            systemImage: "rectangle.split.3x3",
            tint: .purple
        )
        #expect(store.tabs.count == 2)
        #expect(store.activeTabID == mediaTabID)
        #expect(store.activeTab.destination == .media(page: "storyboard"))
        #expect(store.activeTab.title == "Storyboard")
        #expect(store.activeTab.tint == .purple)
    }

    @Test @MainActor func togglePinAndCloseOtherTabs() {
        let store = StudioWorkspaceTabStore()
        let homeID = store.tabs[0].id

        // Home stays pinned.
        store.togglePin(id: homeID)
        #expect(store.tabs[0].isPinned == true)

        let tabA = store.openInNewTab(
            destination: .suite(toolID: "pdf", page: nil),
            title: "PDF",
            systemImage: "doc.richtext",
            tint: .orange
        )
        let tabB = store.openInNewTab(
            destination: .suite(toolID: "filelab", page: nil),
            title: "File Lab",
            systemImage: "folder.badge.gearshape",
            tint: .indigo
        )
        let tabC = store.openInNewTab(
            destination: .ask,
            title: "Ask",
            systemImage: "sparkles",
            tint: .purple
        )

        store.togglePin(id: tabA.id)
        #expect(store.tabs.first(where: { $0.id == tabA.id })?.isPinned == true)

        store.closeOtherTabs(keeping: tabB.id)
        #expect(store.tabs.map(\.id) == [homeID, tabA.id, tabB.id])
        #expect(store.activeTabID == tabB.id)
        #expect(!store.tabs.contains(where: { $0.id == tabC.id }))

        store.togglePin(id: tabA.id)
        #expect(store.tabs.first(where: { $0.id == tabA.id })?.isPinned == false)
    }

    @Test @MainActor func userDefaultsPersistenceRoundTrip() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = StudioWorkspaceTabStore(defaults: defaults)
        let pdfTab = store.openOrFocus(
            destination: .suite(toolID: "pdf", page: "organize"),
            title: "Organize Pages",
            systemImage: "rectangle.grid.2x2",
            tint: .orange
        )
        store.togglePin(id: pdfTab.id)
        let mediaTab = store.openOrFocus(
            destination: .media(page: "trim"),
            title: "Video Trim",
            systemImage: "scissors",
            tint: .blue
        )
        let askTab = store.openOrFocus(
            destination: .ask,
            title: "Ask",
            systemImage: "sparkles",
            tint: .purple
        )
        store.selectTab(id: mediaTab.id)
        store.persist()

        let restored = StudioWorkspaceTabStore(defaults: defaults)
        #expect(restored.tabs == store.tabs)
        #expect(restored.activeTabID == mediaTab.id)
        #expect(restored.tabs.contains(where: { $0.id == pdfTab.id && $0.isPinned }))
        #expect(restored.tabs.contains(where: { $0.id == askTab.id }))

        // Corrupt persisted data falls back cleanly to a seeded Home tab.
        defaults.set(Data("corrupt-payload".utf8), forKey: StudioWorkspaceTabStore.defaultsKey)
        let recovered = StudioWorkspaceTabStore(defaults: defaults)
        #expect(recovered.tabs.count == 1)
        #expect(recovered.tabs[0].destination == .home)
        #expect(recovered.tabs[0].isPinned == true)
    }

    @Test @MainActor func customStorageKeyPersistsAutomaticallyAcrossInstances() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let key = "custom.workspace.tabs.test"
        let first = StudioWorkspaceTabStore(defaults: defaults, storageKey: key)
        let pdfTab = first.openInNewTab(
            destination: .suite(toolID: "pdf", page: "extractTables"),
            title: "Extract Tables",
            systemImage: "tablecells",
            tint: .orange
        )
        let fileLabTab = first.openInNewTab(
            destination: .suite(toolID: "filelab", page: "archive-peek"),
            title: "Archive Peek",
            systemImage: "archivebox",
            tint: .purple
        )
        first.moveTab(id: fileLabTab.id, toIndex: 1)
        first.selectTab(id: pdfTab.id)

        // Second store restores exact order and active selection without a manual persist() call.
        let second = StudioWorkspaceTabStore(defaults: defaults, storageKey: key)
        #expect(second.storageKey == key)
        #expect(second.tabs.map(\.id) == first.tabs.map(\.id))
        #expect(second.tabs[1].id == fileLabTab.id)
        #expect(second.activeTabID == pdfTab.id)

        // Default storage key remains untouched.
        let defaultKeyStore = StudioWorkspaceTabStore(defaults: defaults)
        #expect(defaultKeyStore.tabs.count == 1)
        #expect(defaultKeyStore.tabs[0].destination == .home)
    }

    @Test @MainActor func partialCorruptTabEntryPreservesValidTabs() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let homeTab = StudioWorkspaceTab(
            destination: .home,
            title: "Studio",
            systemImage: "sparkles.rectangle.stack.fill",
            tint: .blue,
            isPinned: true
        )
        let pdfTab = StudioWorkspaceTab(
            destination: .suite(toolID: "pdf", page: "merge"),
            title: "Merge PDF",
            systemImage: "doc.on.doc",
            tint: .orange,
            isPinned: false
        )

        let encoder = JSONEncoder()
        let homeJSON = String(decoding: try encoder.encode(homeTab), as: UTF8.self)
        let pdfJSON = String(decoding: try encoder.encode(pdfTab), as: UTF8.self)
        let payload = """
            {
              "tabs": [
                \(homeJSON),
                {"id": "not-a-valid-uuid", "title": 42},
                null,
                \(pdfJSON)
              ],
              "activeTabID": "\(pdfTab.id.uuidString)"
            }
            """
        defaults.set(Data(payload.utf8), forKey: StudioWorkspaceTabStore.defaultsKey)

        let restored = StudioWorkspaceTabStore(defaults: defaults)
        #expect(restored.tabs.count == 2)
        #expect(restored.tabs[0].id == homeTab.id)
        #expect(restored.tabs[1].id == pdfTab.id)
        #expect(restored.activeTabID == pdfTab.id)
    }

    @Test @MainActor func reopenLastClosedTabRestoresLIFOAndRespectsBounds() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = StudioWorkspaceTabStore(defaults: defaults)
        #expect(store.canReopenClosedTab == false)
        #expect(store.reopenLastClosedTab() == nil)

        let tabA = store.openInNewTab(
            destination: .suite(toolID: "pdf", page: "ocr"),
            title: "OCR",
            systemImage: "doc.text.viewfinder",
            tint: .orange
        )
        let tabB = store.openInNewTab(
            destination: .suite(toolID: "cleaner", page: "duplicates"),
            title: "Duplicates",
            systemImage: "doc.on.doc",
            tint: .teal
        )
        let tabC = store.openInNewTab(
            destination: .suite(toolID: "metadata", page: "scrub"),
            title: "Metadata",
            systemImage: "shield.checkered",
            tint: .green
        )

        store.closeTab(id: tabA.id)
        store.closeTab(id: tabB.id)
        store.closeTab(id: tabC.id)

        #expect(store.canReopenClosedTab == true)
        #expect(store.recentlyClosedTabs.map(\.id) == [tabA.id, tabB.id, tabC.id])

        // Reopening pops in strict LIFO order, activates the restored tab, and persists.
        let firstReopened = store.reopenLastClosedTab()
        #expect(firstReopened?.id == tabC.id)
        #expect(store.activeTabID == tabC.id)
        #expect(store.tabs.contains(where: { $0.id == tabC.id }))

        let persistedAfterReopen = StudioWorkspaceTabStore(defaults: defaults)
        #expect(persistedAfterReopen.activeTabID == tabC.id)
        #expect(persistedAfterReopen.tabs.contains(where: { $0.id == tabC.id }))

        let secondReopened = store.reopenLastClosedTab()
        #expect(secondReopened?.id == tabB.id)
        #expect(store.activeTabID == tabB.id)

        let thirdReopened = store.reopenLastClosedTab()
        #expect(thirdReopened?.id == tabA.id)
        #expect(store.activeTabID == tabA.id)
        #expect(store.canReopenClosedTab == false)
        #expect(store.reopenLastClosedTab() == nil)
    }

    @Test @MainActor func recentlyClosedTabsStackCapsAtMaxAndReopenRespectsMaxTabs() {
        let store = StudioWorkspaceTabStore()
        var closedIDs: [UUID] = []

        for index in 1...14 {
            let tab = store.openInNewTab(
                destination: .suite(toolID: "tool-\(index)", page: nil),
                title: "Tool \(index)",
                systemImage: "wrench",
                tint: .blue
            )
            store.closeTab(id: tab.id)
            closedIDs.append(tab.id)
        }

        let maxHistory = StudioWorkspaceTabStore.maxRecentlyClosedTabs
        #expect(store.recentlyClosedTabs.count == maxHistory)
        #expect(store.recentlyClosedTabs.map(\.id) == Array(closedIDs.suffix(maxHistory)))

        // Fill the strip to maxTabs, then reopen a closed tab and verify maxTabs is respected.
        for index in 1..<StudioWorkspaceTabStore.maxTabs {
            store.openInNewTab(
                destination: .suite(toolID: "active-\(index)", page: nil),
                title: "Active \(index)",
                systemImage: "square",
                tint: .indigo
            )
        }
        #expect(store.tabs.count == StudioWorkspaceTabStore.maxTabs)

        let reopened = store.reopenLastClosedTab()
        #expect(reopened?.id == closedIDs.last)
        #expect(store.tabs.count == StudioWorkspaceTabStore.maxTabs)
        #expect(store.activeTabID == closedIDs.last)
    }

    @Test @MainActor func closeOtherTabsPushesClosedUnpinnedTabsToHistoryAndPreservesPinned() {
        let store = StudioWorkspaceTabStore()
        let homeID = store.tabs[0].id

        let pinnedTab = store.openInNewTab(
            destination: .suite(toolID: "pdf", page: nil),
            title: "PDF",
            systemImage: "doc.richtext",
            tint: .orange
        )
        store.togglePin(id: pinnedTab.id)

        let keptTab = store.openInNewTab(
            destination: .media(page: nil),
            title: "Media",
            systemImage: "film",
            tint: .blue
        )
        let closedOne = store.openInNewTab(
            destination: .suite(toolID: "filelab", page: nil),
            title: "File Lab",
            systemImage: "archivebox",
            tint: .purple
        )
        let closedTwo = store.openInNewTab(
            destination: .ask,
            title: "Ask",
            systemImage: "sparkles",
            tint: .indigo
        )

        store.closeOtherTabs(keeping: keptTab.id)

        #expect(store.tabs.map(\.id) == [homeID, pinnedTab.id, keptTab.id])
        #expect(store.activeTabID == keptTab.id)
        #expect(store.canReopenClosedTab == true)
        #expect(store.recentlyClosedTabs.map(\.id) == [closedOne.id, closedTwo.id])

        let reopened = store.reopenLastClosedTab()
        #expect(reopened?.id == closedTwo.id)
    }

    @Test @MainActor func selectTabAtIndexAndSelectLastTabHandleBounds() {
        let store = StudioWorkspaceTabStore()
        let homeID = store.tabs[0].id

        let tabA = store.openInNewTab(
            destination: .suite(toolID: "pdf", page: nil),
            title: "PDF",
            systemImage: "doc.richtext",
            tint: .orange
        )
        let tabB = store.openInNewTab(
            destination: .suite(toolID: "filelab", page: nil),
            title: "File Lab",
            systemImage: "archivebox",
            tint: .purple
        )

        store.selectTab(atIndex: 0)
        #expect(store.activeTabID == homeID)

        store.selectTab(atIndex: 1)
        #expect(store.activeTabID == tabA.id)

        store.selectTab(atIndex: 2)
        #expect(store.activeTabID == tabB.id)

        // Out-of-bounds indices are safely ignored.
        store.selectTab(atIndex: -1)
        store.selectTab(atIndex: 8)
        store.selectTab(atIndex: 99)
        #expect(store.activeTabID == tabB.id)

        // selectLastTab always jumps to the final tab.
        store.selectTab(atIndex: 0)
        #expect(store.activeTabID == homeID)
        store.selectLastTab()
        #expect(store.activeTabID == tabB.id)
    }
}
