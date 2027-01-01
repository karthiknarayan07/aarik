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
        #expect(builtIns.allSatisfy { $0.isBuiltIn })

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

    @Test func wave16StepKindsExposeMetadataCategoriesAndRoundTripJSON() throws {
        let extractCSV = WorkflowStepKind.extractPDFTablesCSV
        #expect(extractCSV.title == "Extract PDF Tables (CSV)")
        #expect(extractCSV.systemImage == "tablecells.fill")
        #expect(extractCSV.id == "extractPDFTablesCSV")
        #expect(extractCSV.categories == [.pdf])
        #expect(!extractCSV.summary.isEmpty)

        let splitChapters = WorkflowStepKind.splitPDFByChapters
        #expect(splitChapters.title == "Split PDF by Chapters")
        #expect(splitChapters.systemImage == "list.bullet.indent")
        #expect(splitChapters.id == "splitPDFByChapters")
        #expect(splitChapters.categories == [.pdf])
        #expect(!splitChapters.summary.isEmpty)

        let exifFrame = WorkflowStepKind.addEXIFFrame
        #expect(exifFrame.title == "Add Camera EXIF Frame")
        #expect(exifFrame.systemImage == "photo.artframe")
        #expect(exifFrame.id == "addEXIFFrame")
        #expect(exifFrame.categories == [.photosMedia])
        #expect(!exifFrame.summary.isEmpty)

        let checksum = WorkflowStepKind.checksumManifest
        #expect(checksum.title == "Write SHA-256 Checksum Manifest")
        #expect(checksum.systemImage == "checkmark.seal.fill")
        #expect(checksum.id == "checksumManifest")
        #expect(checksum.categories == [.deliveryPrivacy])
        #expect(!checksum.summary.isEmpty)

        #expect(WorkflowStepKind.allTemplates.count == 14)
        #expect(Set(WorkflowStepKind.allTemplates.map(\.id)).count == WorkflowStepKind.allTemplates.count)
        #expect(WorkflowStepKind.allTemplates.contains(.extractPDFTablesCSV))
        #expect(WorkflowStepKind.allTemplates.contains(.splitPDFByChapters))
        #expect(WorkflowStepKind.allTemplates.contains(.addEXIFFrame))
        #expect(WorkflowStepKind.allTemplates.contains(.checksumManifest))

        let allWave16Steps: [WorkflowStepKind] = [
            .ocrPDF,
            .compressPDF(preset: "balanced"),
            .extractPDFTablesCSV,
            .splitPDFByChapters,
            .mergePDFs,
            .imagesToPDF,
            .addEXIFFrame,
            .stripMetadata,
            .shrinkVideo(shortSide: 1080, bitrateMbps: 8),
            .transcribeAudio,
            .convertAudio(format: "m4a"),
            .normalizeAudio,
            .createCleanZip,
            .checksumManifest,
        ]
        let recipe = WorkflowRecipe(
            name: "Wave 16 Complete Pipeline",
            summary: "All step kinds",
            steps: allWave16Steps,
            isBuiltIn: true
        )
        let encoded = try recipe.encodeJSON()
        let decoded = try WorkflowRecipe.decodeJSON(encoded)
        #expect(decoded.id == recipe.id)
        #expect(decoded.name == recipe.name)
        #expect(decoded.steps == allWave16Steps)
        #expect(!decoded.isBuiltIn)
    }

    @Test func legacySavedRecipeJSONRemainsCodableBackwardsCompatible() throws {
        let legacyJSON = """
            {
              "id" : "B2222222-2222-2222-2222-222222222201",
              "isBuiltIn" : false,
              "name" : "Legacy Delivery",
              "steps" : [
                { "ocrPDF" : {} },
                { "compressPDF" : { "preset" : "balanced" } },
                { "stripMetadata" : {} },
                { "createCleanZip" : {} }
              ],
              "summary" : "Saved before Wave 16"
            }
            """
        let decoded = try WorkflowRecipe.decodeJSON(Data(legacyJSON.utf8))
        #expect(decoded.id == UUID(uuidString: "B2222222-2222-2222-2222-222222222201"))
        #expect(decoded.name == "Legacy Delivery")
        #expect(decoded.steps == [.ocrPDF, .compressPDF(preset: "balanced"), .stripMetadata, .createCleanZip])
        #expect(!decoded.isBuiltIn)
    }

    @Test func builtInRecipesIncludeFourCuratedWave16Pipelines() throws {
        let builtIns = WorkflowRecipe.builtInRecipes
        #expect(builtIns.count == 9)
        #expect(Set(builtIns.map(\.id)).count == 9)
        #expect(Set(builtIns.map(\.name)).count == 9)
        #expect(builtIns.allSatisfy { $0.isBuiltIn })

        let invoice = try #require(
            builtIns.first { $0.id == UUID(uuidString: "A1111111-1111-1111-1111-111111111106") }
        )
        #expect(invoice.name == "Invoice PDF → Clean CSV")
        #expect(invoice.steps == [.extractPDFTablesCSV])

        let book = try #require(
            builtIns.first { $0.id == UUID(uuidString: "A1111111-1111-1111-1111-111111111107") }
        )
        #expect(book.name == "Book PDF → Chapter Split")
        #expect(book.steps == [.splitPDFByChapters])

        let photoShoot = try #require(
            builtIns.first { $0.id == UUID(uuidString: "A1111111-1111-1111-1111-111111111108") }
        )
        #expect(photoShoot.name == "Photo Shoot → EXIF Gallery + Strip GPS")
        #expect(photoShoot.steps == [.addEXIFFrame, .stripMetadata])

        let delivery = try #require(
            builtIns.first { $0.id == UUID(uuidString: "A1111111-1111-1111-1111-111111111109") }
        )
        #expect(delivery.name == "Client Delivery → Clean Archive + Verify")
        #expect(delivery.steps == [.stripMetadata, .createCleanZip, .checksumManifest])
    }

    @Test func categoryFilteringGroupsRecipesAcrossAllStudioCategories() throws {
        #expect(WorkflowRecipeCategory.allCases.map(\.title) == ["All", "PDF", "Photos & Media", "Delivery & Privacy"])
        #expect(WorkflowRecipeCategory.allCases.allSatisfy { !$0.systemImage.isEmpty })

        let builtIns = WorkflowRecipe.builtInRecipes
        #expect(builtIns.filter { $0.matches(category: .all) }.count == builtIns.count)

        let pdfNames = Set(builtIns.filter { $0.matches(category: .pdf) }.map(\.name))
        #expect(pdfNames.contains("Invoice PDF → Clean CSV"))
        #expect(pdfNames.contains("Book PDF → Chapter Split"))
        #expect(pdfNames.contains("Client Delivery PDF"))
        #expect(!pdfNames.contains("Podcast Ready Audio"))

        let photoNames = Set(builtIns.filter { $0.matches(category: .photosMedia) }.map(\.name))
        #expect(photoNames.contains("Photo Shoot → EXIF Gallery + Strip GPS"))
        #expect(photoNames.contains("Share-Safe iPhone Clip"))
        #expect(photoNames.contains("Podcast Ready Audio"))
        #expect(!photoNames.contains("Invoice PDF → Clean CSV"))

        let deliveryNames = Set(builtIns.filter { $0.matches(category: .deliveryPrivacy) }.map(\.name))
        #expect(deliveryNames.contains("Client Delivery → Clean Archive + Verify"))
        #expect(deliveryNames.contains("Photo Shoot → EXIF Gallery + Strip GPS"))
        #expect(deliveryNames.contains("Clean Delivery Bundle"))
        #expect(!deliveryNames.contains("Book PDF → Chapter Split"))
    }

    @MainActor
    @Test func recipePinToHomeRoundTripsWithStudioPresetFavoritesStore() throws {
        let suite = "RecipePinHomeTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let recipe = try #require(
            WorkflowRecipe.builtInRecipes.first { $0.name == "Photo Shoot → EXIF Gallery + Strip GPS" }
        )
        let preset = recipe.asSavedPreset(isPinned: true)
        #expect(preset.id == recipe.homePresetID)
        #expect(preset.title == recipe.name)
        #expect(preset.toolID == "recipes")
        #expect(preset.page == recipe.id.uuidString)
        #expect(preset.isPinned)

        let store = StudioPresetFavoritesStore(defaults: defaults)
        store.save(preset)

        let reloaded = StudioPresetFavoritesStore(defaults: defaults)
        #expect(reloaded.pinnedPresets.contains { $0.id == recipe.homePresetID })

        reloaded.togglePin(id: recipe.homePresetID)
        let afterUnpin = StudioPresetFavoritesStore(defaults: defaults)
        #expect(!afterUnpin.pinnedPresets.contains { $0.id == recipe.homePresetID })
    }
}
