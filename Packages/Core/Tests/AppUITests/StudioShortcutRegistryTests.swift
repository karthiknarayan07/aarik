import Testing

@testable import AppUI

@Suite struct StudioShortcutRegistryTests {
    @Test func allDescriptorsHaveUniqueIDsAndNonEmptyMetadata() {
        let all = StudioShortcutRegistry.all
        #expect(!all.isEmpty)

        let ids = all.map(\.id)
        #expect(Set(ids).count == ids.count)

        for descriptor in all {
            #expect(!descriptor.id.isEmpty)
            #expect(!descriptor.title.isEmpty)
            #expect(!descriptor.detail.isEmpty)
            #expect(!descriptor.keyDisplay.isEmpty)
            #expect(!descriptor.keyCharacter.isEmpty)
        }
    }

    @Test func macOSShortcutsHaveNoDuplicateKeyDisplaysAndCoverExpectedCommands() {
        let macShortcuts = StudioShortcutRegistry.shortcuts(for: .macOS)
        let displays = macShortcuts.map(\.keyDisplay)
        #expect(Set(displays).count == displays.count)

        for descriptor in macShortcuts {
            #expect(descriptor.platform == .macOS || descriptor.platform == .both)
        }

        let expected: Set<String> = ["⌘K", "⇧⌘D", "⇧⌘E", "⇧⌘R", "⌃⌘S", "⌥⌘I", "⌥⌘P", "⌘,", "⌘/"]
        #expect(expected.isSubset(of: Set(displays)))
    }

    @Test func iOSShortcutsHaveNoDuplicateKeyDisplaysAndCoverExpectedCommands() {
        let iosShortcuts = StudioShortcutRegistry.shortcuts(for: .iOS)
        let displays = iosShortcuts.map(\.keyDisplay)
        #expect(Set(displays).count == displays.count)

        for descriptor in iosShortcuts {
            #expect(descriptor.platform == .iOS || descriptor.platform == .both)
        }

        let expected: Set<String> = ["⌘1", "⌘2", "⌘3", "⌘4", "⌘O", "⌘F", "⌥⌘P", "⌘,", "⌘/"]
        #expect(expected.isSubset(of: Set(displays)))
    }

    @Test func groupedPreservesCategoryCaseOrderAndOmitsEmptySections() {
        let caseOrder = StudioShortcutCategory.allCases

        for platform in [StudioShortcutPlatform.macOS, .iOS, .both] {
            let groups = StudioShortcutRegistry.grouped(for: platform)
            #expect(!groups.isEmpty)

            var previousIndex = -1
            for group in groups {
                #expect(!group.items.isEmpty)
                let index = caseOrder.firstIndex(of: group.category) ?? -1
                #expect(index > previousIndex)
                previousIndex = index
                for item in group.items {
                    #expect(item.category == group.category)
                }
            }

            let flattened = groups.flatMap(\.items)
            #expect(flattened.count == StudioShortcutRegistry.shortcuts(for: platform).count)
            #expect(Set(flattened.map(\.id)) == Set(StudioShortcutRegistry.shortcuts(for: platform).map(\.id)))
        }
    }

    @Test func bothPlatformReturnsFullRegistry() {
        #expect(StudioShortcutRegistry.shortcuts(for: .both) == StudioShortcutRegistry.all)
    }

    @Test func categoriesHaveNonEmptyTitlesAndUniqueIDs() {
        let categories = StudioShortcutCategory.allCases
        #expect(Set(categories.map(\.id)).count == categories.count)
        for category in categories {
            #expect(!category.title.isEmpty)
        }
    }
}
