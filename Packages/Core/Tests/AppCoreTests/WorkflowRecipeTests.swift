import Foundation
import Testing

@testable import AppCore

@Suite struct WorkflowRecipeTests {
    @Test func recipeJSONRoundTripsAndMarksImportedAsCustom() throws {
        let recipe = WorkflowRecipe(
            name: "Portal PDF",
            summary: "OCR and compress",
            steps: [.ocrPDF, .compressPDF(preset: "smaller")],
            isBuiltIn: true
        )
        let data = try recipe.encodeJSON()
        let decoded = try WorkflowRecipe.decodeJSON(data)
        #expect(decoded.name == "Portal PDF")
        #expect(decoded.steps == [.ocrPDF, .compressPDF(preset: "smaller")])
        #expect(!decoded.isBuiltIn)
    }

    @MainActor @Test func recipeStorePersistsCustomRecipesAlongsideBuiltIns() throws {
        let suite = "RecipeStoreTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = RecipeStore(defaults: defaults)
        #expect(store.allRecipes().count == WorkflowRecipe.builtInRecipes.count)

        let custom = WorkflowRecipe(name: "Scrub & Zip", summary: "Clean", steps: [.stripMetadata, .createCleanZip])
        store.saveCustom(custom)
        #expect(store.allRecipes().count == WorkflowRecipe.builtInRecipes.count + 1)

        store.deleteCustom(id: custom.id)
        #expect(store.allRecipes().count == WorkflowRecipe.builtInRecipes.count)
    }
}
