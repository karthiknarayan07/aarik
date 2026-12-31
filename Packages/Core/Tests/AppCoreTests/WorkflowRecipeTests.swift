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

    @Test func newStepKindsExposeTitlesSymbolsSummariesAndRoundTripJSON() throws {
        let merge = WorkflowStepKind.mergePDFs
        #expect(merge.title == "Merge PDFs")
        #expect(merge.systemImage == "doc.on.doc")
        #expect(merge.id == "mergePDFs")
        #expect(!merge.summary.isEmpty)

        let images = WorkflowStepKind.imagesToPDF
        #expect(images.title == "Images to PDF")
        #expect(images.systemImage == "photo.on.rectangle.angled")
        #expect(images.id == "imagesToPDF")
        #expect(!images.summary.isEmpty)

        let convertMP3 = WorkflowStepKind.convertAudio(format: "mp3")
        #expect(convertMP3.title == "Convert Audio (MP3)")
        #expect(convertMP3.systemImage == "waveform.circle")
        #expect(convertMP3.id == "convertAudio-mp3")
        #expect(convertMP3.summary.contains("MP3"))

        let normalize = WorkflowStepKind.normalizeAudio
        #expect(normalize.title == "Normalize Audio Loudness")
        #expect(normalize.systemImage == "speaker.wave.3")
        #expect(normalize.id == "normalizeAudio")
        #expect(!normalize.summary.isEmpty)

        let allSteps: [WorkflowStepKind] = [
            .ocrPDF,
            .compressPDF(preset: "smallest"),
            .mergePDFs,
            .imagesToPDF,
            .stripMetadata,
            .shrinkVideo(shortSide: 720, bitrateMbps: 6),
            .transcribeAudio,
            .convertAudio(format: "wav"),
            .normalizeAudio,
            .createCleanZip,
        ]
        let recipe = WorkflowRecipe(name: "Full Pipeline", summary: "Every step", steps: allSteps, isBuiltIn: true)
        let data = try recipe.encodeJSON()
        let decoded = try WorkflowRecipe.decodeJSON(data)
        #expect(decoded.id == recipe.id)
        #expect(decoded.name == "Full Pipeline")
        #expect(decoded.summary == "Every step")
        #expect(decoded.steps == allSteps)
        #expect(!decoded.isBuiltIn)

        #expect(WorkflowStepKind.allTemplates.contains(.mergePDFs))
        #expect(WorkflowStepKind.allTemplates.contains(.imagesToPDF))
        #expect(WorkflowStepKind.allTemplates.contains(.normalizeAudio))
        #expect(WorkflowStepKind.allTemplates.contains { if case .convertAudio = $0 { true } else { false } })
    }

    @Test func builtInRecipesIncludePhotoPackAndPodcastReadyAudio() throws {
        let builtIns = WorkflowRecipe.builtInRecipes
        #expect(Set(builtIns.map(\.id)).count == builtIns.count)
        #expect(builtIns.allSatisfy(\.isBuiltIn))

        let photoPack = try #require(builtIns.first { $0.name == "Photo Pack to PDF" })
        #expect(photoPack.steps == [.imagesToPDF, .compressPDF(preset: "balanced"), .stripMetadata])
        #expect(!photoPack.summary.isEmpty)

        let podcast = try #require(builtIns.first { $0.name == "Podcast Ready Audio" })
        #expect(podcast.steps == [.normalizeAudio, .convertAudio(format: "mp3")])
        #expect(!podcast.summary.isEmpty)
    }

    @Test func pipelineSummaryFormatsOrderedStepChain() {
        let multi = WorkflowRecipe(
            name: "Podcast",
            summary: "Ready to publish",
            steps: [.normalizeAudio, .convertAudio(format: "mp3")]
        )
        #expect(multi.pipelineSummary == "Normalize Audio Loudness → Convert Audio (MP3)")

        let single = WorkflowRecipe(name: "Merge", summary: "Join PDFs", steps: [.mergePDFs])
        #expect(single.pipelineSummary == "Merge PDFs")

        let empty = WorkflowRecipe(name: "Empty", summary: "None", steps: [])
        #expect(empty.pipelineSummary.isEmpty)
    }

    @MainActor @Test func recipeStoreSaveUpdateAndDeleteCustomRecipes() throws {
        let suite = "RecipeStoreTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = RecipeStore(defaults: defaults)
        let builtInCount = WorkflowRecipe.builtInRecipes.count
        #expect(store.allRecipes().count == builtInCount)
        #expect(store.loadCustom().isEmpty)

        let first = WorkflowRecipe(
            name: "Scrub & Zip",
            summary: "Clean",
            steps: [.stripMetadata, .createCleanZip],
            isBuiltIn: true
        )
        let second = WorkflowRecipe(
            name: "Merge & OCR",
            summary: "Bundle PDFs",
            steps: [.mergePDFs, .ocrPDF]
        )
        store.saveCustom(first)
        store.saveCustom(second)
        #expect(store.allRecipes().count == builtInCount + 2)
        #expect(store.loadCustom().count == 2)
        #expect(store.loadCustom().allSatisfy { !$0.isBuiltIn })

        var updatedFirst = first
        updatedFirst.name = "Scrub, Compress & Zip"
        updatedFirst.steps = [.stripMetadata, .compressPDF(preset: "smallest"), .createCleanZip]
        store.saveCustom(updatedFirst)

        let afterUpdate = store.loadCustom()
        #expect(afterUpdate.count == 2)
        let fetched = try #require(afterUpdate.first { $0.id == first.id })
        #expect(fetched.name == "Scrub, Compress & Zip")
        #expect(fetched.steps == [.stripMetadata, .compressPDF(preset: "smallest"), .createCleanZip])
        #expect(!fetched.isBuiltIn)

        store.deleteCustom(id: first.id)
        #expect(store.loadCustom().map(\.id) == [second.id])
        #expect(store.allRecipes().count == builtInCount + 1)

        store.deleteCustom(id: second.id)
        #expect(store.loadCustom().isEmpty)
        #expect(store.allRecipes().count == builtInCount)
    }
}
