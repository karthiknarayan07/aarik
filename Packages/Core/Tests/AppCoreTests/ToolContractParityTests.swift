import AppCore
import Foundation
import Testing

@Suite("ToolContractParity")
struct ToolContractParityTests {
    private static let representativeToolIDs = [
        "convert",
        "pdf",
        "metadata",
        "cleaner",
        "filelab",
        "audio",
    ]

    private func makeDefaults() throws -> (defaults: UserDefaults, suite: String) {
        let suite = "ToolContractParityTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    @Test func settingsBackupKeySetsAreNonEmptyAndStrictlyDisjoint() {
        let portable = SettingsBackupRegistry.portableKeys
        let machineLocal = SettingsBackupRegistry.machineLocalKeys

        #expect(!portable.isEmpty)
        #expect(!machineLocal.isEmpty)
        #expect(portable.isDisjoint(with: machineLocal))
        #expect(portable.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        #expect(machineLocal.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
    }

    @MainActor
    @Test(arguments: ToolSetupPreset.allCases)
    func toolSetupPresetNeverDisablesProtectedCoreTool(preset: ToolSetupPreset) throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(!preset.id.isEmpty)
        #expect(!preset.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(!preset.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(!preset.symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

        if let enabledIDs = preset.enabledIDs {
            #expect(enabledIDs.contains("convert"))
        }

        let store = ToolAvailabilityStore(defaults: defaults)
        store.applyPreset(preset, allToolIDs: Self.representativeToolIDs)
        #expect(store.isEnabled("convert"))
        #expect(!store.disabledToolIDs.contains("convert"))
    }

    @MainActor
    @Test func allToolsPresetEnablesEveryRegisteredToolID() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(ToolSetupPreset.allTools.enabledIDs == nil)

        let store = ToolAvailabilityStore(defaults: defaults)
        store.applyPreset(.essential, allToolIDs: Self.representativeToolIDs)
        store.applyPreset(.allTools, allToolIDs: Self.representativeToolIDs)

        #expect(store.disabledToolIDs.isEmpty)
        for toolID in Self.representativeToolIDs {
            #expect(store.isEnabled(toolID))
        }
    }

    @Test func releaseHighlightsHaveUniqueIDsAndExpectedEntries() {
        let highlights = ReleaseHighlightsCatalog.currentHighlights

        #expect(!highlights.isEmpty)
        #expect(Set(highlights.map(\.id)).count == highlights.count)
    }

    @Test(arguments: ReleaseHighlightsCatalog.currentHighlights)
    func releaseHighlightEntryHasNonEmptyCopyAndNoThreeDots(item: ReleaseHighlightItem) {
        let threeDots = String(repeating: ".", count: 3)

        #expect(!item.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(!item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(!item.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(!item.systemImage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(!item.title.contains(threeDots))
        #expect(!item.summary.contains(threeDots))
    }

    @Test func builtInWorkflowRecipesHaveUniqueIDs() {
        let recipes = WorkflowRecipe.builtInRecipes

        #expect(!recipes.isEmpty)
        #expect(Set(recipes.map(\.id)).count == recipes.count)
        #expect(Set(recipes.map(\.name)).count == recipes.count)
    }

    @Test(arguments: WorkflowRecipe.builtInRecipes)
    func builtInWorkflowRecipeHasValidNameSummaryAndSteps(recipe: WorkflowRecipe) {
        #expect(recipe.isBuiltIn)
        #expect(!recipe.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(!recipe.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(!recipe.steps.isEmpty)
    }

    @MainActor
    @Test func recipeStoreExposesAllBuiltInRecipesWithUniqueIDs() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = RecipeStore(defaults: defaults)
        let recipes = store.allRecipes()

        #expect(recipes.count == WorkflowRecipe.builtInRecipes.count)
        #expect(Set(recipes.map(\.id)).count == recipes.count)
        #expect(recipes.allSatisfy { !$0.name.isEmpty && !$0.steps.isEmpty })
    }

    @Test func appearanceSpeedAndMigrationRegistriesHaveUniqueIdentifiers() {
        let appearances = AppAppearance.allCases
        #expect(!appearances.isEmpty)
        #expect(Set(appearances.map(\.id)).count == appearances.count)
        #expect(Set(appearances.map(\.rawValue)).count == appearances.count)
        #expect(appearances.allSatisfy { $0.id == $0.rawValue && !$0.title.isEmpty })

        let speeds = SpeedSetting.allCases
        #expect(!speeds.isEmpty)
        #expect(Set(speeds.map(\.id)).count == speeds.count)
        #expect(Set(speeds.map(\.rawValue)).count == speeds.count)
        #expect(speeds.allSatisfy { $0.id == $0.rawValue && !$0.title.isEmpty })

        let migrationSteps = SettingsMigrationRunner.defaultSteps
        #expect(!migrationSteps.isEmpty)
        #expect(Set(migrationSteps.map(\.id)).count == migrationSteps.count)
        #expect(migrationSteps.allSatisfy { !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
    }
}
