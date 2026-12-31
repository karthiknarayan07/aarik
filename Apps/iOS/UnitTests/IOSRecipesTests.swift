import AppCore
import Foundation
import Synchronization
import Testing

@testable import iOSApp

/// Verifies iOS workflow recipe validation, custom store persistence, and non-overwriting output publishing.
@Suite struct IOSRecipesTests {
    private func makeTempDirectory() throws -> URL {
        let dir = URL.temporaryDirectory.appending(
            path: "ios-recipes-tests-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func emptyInputsThrowsEmptyInputsError() async throws {
        let outDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: outDir) }

        let recipe = WorkflowRecipe(
            name: "Clean Pack",
            summary: "Bundle files",
            steps: [.createCleanZip]
        )

        await #expect(throws: IOSRecipeExecutionError.emptyInputs) {
            try await IOSRecipeExecutor.run(recipe: recipe, inputs: [], outputDirectory: outDir)
        }
        let description = try #require(IOSRecipeExecutionError.emptyInputs.errorDescription)
        #expect(!description.isEmpty)
    }

    @Test func emptyStepsThrowsEmptyStepsError() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let input = root.appending(path: "sample.txt")
        try Data("hello".utf8).write(to: input)
        let outDir = root.appending(path: "out", directoryHint: .isDirectory)

        let emptyRecipe = WorkflowRecipe(name: "No Steps", summary: "Empty pipeline", steps: [])

        await #expect(throws: IOSRecipeExecutionError.emptySteps) {
            try await IOSRecipeExecutor.run(recipe: emptyRecipe, inputs: [input], outputDirectory: outDir)
        }
        let description = try #require(IOSRecipeExecutionError.emptySteps.errorDescription)
        #expect(!description.isEmpty)
    }

    @Test func nonMatchingInputsThrowsNoMatchingOutputsError() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let textFile = root.appending(path: "plain.txt")
        try Data("not a pdf".utf8).write(to: textFile)
        let outDir = root.appending(path: "out", directoryHint: .isDirectory)

        let pdfRecipe = WorkflowRecipe(name: "PDF OCR Only", summary: "OCR PDFs", steps: [.ocrPDF])

        await #expect(throws: IOSRecipeExecutionError.noMatchingOutputs("PDF OCR Only")) {
            try await IOSRecipeExecutor.run(recipe: pdfRecipe, inputs: [textFile], outputDirectory: outDir)
        }
        let description = try #require(IOSRecipeExecutionError.noMatchingOutputs("PDF OCR Only").errorDescription)
        #expect(description.contains("PDF OCR Only"))
    }

    @MainActor
    @Test func recipeStoreCustomCRUDRoundTripWithIsolatedDefaults() throws {
        let suite = "IOSRecipesTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = RecipeStore(defaults: defaults)
        let builtInCount = WorkflowRecipe.builtInRecipes.count
        #expect(store.loadCustom().isEmpty)
        #expect(store.allRecipes().count == builtInCount)

        let first = WorkflowRecipe(
            name: "Field Report Pack",
            summary: "Images to PDF then scrub",
            steps: [.imagesToPDF, .stripMetadata],
            isBuiltIn: true
        )
        let second = WorkflowRecipe(
            name: "Voice Memo Cleanup",
            summary: "Normalize and convert",
            steps: [.normalizeAudio, .convertAudio(format: "m4a")]
        )

        store.saveCustom(first)
        store.saveCustom(second)

        let reloadedStore = RecipeStore(defaults: defaults)
        #expect(reloadedStore.loadCustom().count == 2)
        #expect(reloadedStore.allRecipes().count == builtInCount + 2)
        #expect(reloadedStore.loadCustom().allSatisfy { !$0.isBuiltIn })

        var edited = first
        edited.name = "Field Report Pack v2"
        edited.summary = "Images to compressed clean PDF"
        edited.steps = [.imagesToPDF, .compressPDF(preset: "smallest"), .stripMetadata]
        reloadedStore.saveCustom(edited)

        let afterUpdate = RecipeStore(defaults: defaults).loadCustom()
        #expect(afterUpdate.count == 2)
        let fetched = try #require(afterUpdate.first { $0.id == first.id })
        #expect(fetched.name == "Field Report Pack v2")
        #expect(fetched.summary == "Images to compressed clean PDF")
        #expect(fetched.steps == [.imagesToPDF, .compressPDF(preset: "smallest"), .stripMetadata])
        #expect(!fetched.isBuiltIn)

        reloadedStore.deleteCustom(id: first.id)
        #expect(RecipeStore(defaults: defaults).loadCustom().map(\.id) == [second.id])
        #expect(RecipeStore(defaults: defaults).allRecipes().count == builtInCount + 1)

        reloadedStore.deleteCustom(id: second.id)
        #expect(RecipeStore(defaults: defaults).loadCustom().isEmpty)
        #expect(RecipeStore(defaults: defaults).allRecipes().count == builtInCount)
    }

    @Test func uniqueURLNeverCollidesWithExistingFiles() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let first = IOSRecipeExecutor.uniqueURL(stem: "export", ext: "pdf", in: dir)
        #expect(first.lastPathComponent == "export.pdf")
        try Data("v1".utf8).write(to: first)

        let second = IOSRecipeExecutor.uniqueURL(stem: "export", ext: "pdf", in: dir)
        #expect(second.lastPathComponent == "export-2.pdf")
        try Data("v2".utf8).write(to: second)

        let third = IOSRecipeExecutor.uniqueURL(stem: "export", ext: "pdf", in: dir)
        #expect(third.lastPathComponent == "export-3.pdf")

        let noExtFirst = IOSRecipeExecutor.uniqueURL(stem: "bundle", ext: "", in: dir)
        #expect(noExtFirst.lastPathComponent == "bundle")
        try Data("raw".utf8).write(to: noExtFirst)

        let noExtSecond = IOSRecipeExecutor.uniqueURL(stem: "bundle", ext: "", in: dir)
        #expect(noExtSecond.lastPathComponent == "bundle-2")
    }

    @Test func publishAtomicallyNeverOverwritesExistingOutputs() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let stageA = root.appending(path: "stageA", directoryHint: .isDirectory)
        let stageB = root.appending(path: "stageB", directoryHint: .isDirectory)
        let outDir = root.appending(path: "outputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: stageA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: stageB, withIntermediateDirectories: true)

        let sourceA = stageA.appending(path: "deliverable.txt")
        let sourceB = stageB.appending(path: "deliverable.txt")
        try Data("first-version".utf8).write(to: sourceA)
        try Data("second-version".utf8).write(to: sourceB)

        let firstPublished = try IOSRecipeExecutor.publishAtomically(sourceA, into: outDir)
        let secondPublished = try IOSRecipeExecutor.publishAtomically(sourceB, into: outDir)

        #expect(firstPublished.lastPathComponent == "deliverable.txt")
        #expect(secondPublished.lastPathComponent == "deliverable-2.txt")
        #expect(try String(contentsOf: firstPublished, encoding: .utf8) == "first-version")
        #expect(try String(contentsOf: secondPublished, encoding: .utf8) == "second-version")

        let directoryEntries = try FileManager.default.contentsOfDirectory(atPath: outDir.path)
        #expect(!directoryEntries.contains { $0.contains(".partial-") })
    }

    @Test func runCleanZipReportsProgressAndAvoidsOverwritingOnRepeatedRuns() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let input = root.appending(path: "notes.txt")
        try Data("offline recipe payload".utf8).write(to: input)
        let outDir = root.appending(path: "outputs", directoryHint: .isDirectory)

        let recipe = WorkflowRecipe(
            name: "Clean Delivery ZIP",
            summary: "Pack clean archive",
            steps: [.createCleanZip]
        )
        let progressMessages = Mutex<[String]>([])

        let firstRun = try await IOSRecipeExecutor.run(
            recipe: recipe,
            inputs: [input],
            outputDirectory: outDir
        ) { message in
            progressMessages.withLock { $0.append(message) }
        }
        let secondRun = try await IOSRecipeExecutor.run(
            recipe: recipe,
            inputs: [input],
            outputDirectory: outDir
        )

        #expect(firstRun.outputURLs.count == 1)
        #expect(secondRun.outputURLs.count == 1)
        let firstZip = try #require(firstRun.outputURLs.first)
        let secondZip = try #require(secondRun.outputURLs.first)
        #expect(firstZip.lastPathComponent == "notes.zip")
        #expect(secondZip.lastPathComponent == "notes-2.zip")
        #expect(FileManager.default.fileExists(atPath: firstZip.path))
        #expect(FileManager.default.fileExists(atPath: secondZip.path))
        #expect(firstRun.log == ["Packed clean ZIP"])

        let recordedProgress = progressMessages.withLock { $0 }
        #expect(recordedProgress == ["Step 1 of 1: Create Clean ZIP"])
    }

    @Test func builtInRecipesExposeWave16CuratedPipelinesAndCategories() throws {
        let builtIns = WorkflowRecipe.builtInRecipes
        #expect(builtIns.count == 9)
        #expect(Set(builtIns.map(\.id)).count == 9)

        let invoice = try #require(
            builtIns.first { $0.id == UUID(uuidString: "A1111111-1111-1111-1111-111111111106") }
        )
        #expect(invoice.name == "Invoice PDF → Clean CSV")
        #expect(invoice.matches(category: .pdf))

        let book = try #require(
            builtIns.first { $0.id == UUID(uuidString: "A1111111-1111-1111-1111-111111111107") }
        )
        #expect(book.name == "Book PDF → Chapter Split")
        #expect(book.matches(category: .pdf))

        let photoShoot = try #require(
            builtIns.first { $0.id == UUID(uuidString: "A1111111-1111-1111-1111-111111111108") }
        )
        #expect(photoShoot.name == "Photo Shoot → EXIF Gallery + Strip GPS")
        #expect(photoShoot.matches(category: .photosMedia))
        #expect(photoShoot.matches(category: .deliveryPrivacy))

        let delivery = try #require(
            builtIns.first { $0.id == UUID(uuidString: "A1111111-1111-1111-1111-111111111109") }
        )
        #expect(delivery.name == "Client Delivery → Clean Archive + Verify")
        #expect(delivery.matches(category: .deliveryPrivacy))
    }

    @Test func runChecksumManifestStandaloneWritesDigestWithoutDuplicatingInput() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let input = root.appending(path: "report.txt")
        try Data("verify-me".utf8).write(to: input)
        let outDir = root.appending(path: "outputs", directoryHint: .isDirectory)

        let recipe = WorkflowRecipe(
            name: "Verify Only",
            summary: "Write SHA-256 manifest",
            steps: [.checksumManifest]
        )

        let result = try await IOSRecipeExecutor.run(
            recipe: recipe,
            inputs: [input],
            outputDirectory: outDir
        )

        #expect(result.outputURLs.count == 1)
        let manifestURL = try #require(result.outputURLs.first)
        #expect(manifestURL.lastPathComponent == "report (SHA-256).txt")
        let manifestText = try String(contentsOf: manifestURL, encoding: .utf8)
        #expect(manifestText.contains("  report.txt"))
        let firstToken = try #require(manifestText.split(separator: " ").first)
        #expect(firstToken.count == 64)
        #expect(result.log == ["Wrote SHA-256 manifest for 1 file"])
    }

    @Test func runCleanZipAndChecksumManifestPublishesArchiveAndVerificationManifest() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let input = root.appending(path: "deliverable.txt")
        try Data("client-delivery-payload".utf8).write(to: input)
        let outDir = root.appending(path: "outputs", directoryHint: .isDirectory)

        let recipe = WorkflowRecipe(
            name: "Clean Archive + Verify",
            summary: "Pack clean ZIP and SHA-256 manifest",
            steps: [.createCleanZip, .checksumManifest]
        )

        let result = try await IOSRecipeExecutor.run(
            recipe: recipe,
            inputs: [input],
            outputDirectory: outDir
        )

        #expect(result.outputURLs.count == 2)
        let fileNames = result.outputURLs.map(\.lastPathComponent)
        #expect(fileNames.contains("deliverable.zip"))
        #expect(fileNames.contains("deliverable (SHA-256).txt"))

        let manifestURL = try #require(result.outputURLs.first { $0.pathExtension == "txt" })
        let manifestText = try String(contentsOf: manifestURL, encoding: .utf8)
        #expect(manifestText.contains("  deliverable.zip"))
        #expect(result.log == ["Packed clean ZIP", "Wrote SHA-256 manifest for 1 file"])
    }

    @Test func nonMatchingInputsForWave16StepsThrowsNoMatchingOutputs() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let textFile = root.appending(path: "notes.txt")
        try Data("plain text".utf8).write(to: textFile)
        let outDir = root.appending(path: "outputs", directoryHint: .isDirectory)

        let cases: [(String, WorkflowStepKind)] = [
            ("CSV Only", .extractPDFTablesCSV),
            ("Chapters Only", .splitPDFByChapters),
            ("EXIF Frame Only", .addEXIFFrame),
        ]

        for (name, step) in cases {
            let recipe = WorkflowRecipe(name: name, summary: name, steps: [step])
            await #expect(throws: IOSRecipeExecutionError.noMatchingOutputs(name)) {
                try await IOSRecipeExecutor.run(recipe: recipe, inputs: [textFile], outputDirectory: outDir)
            }
        }
    }

    @MainActor
    @Test func pinRecipeToHomePersistsInPresetFavoritesStore() throws {
        let suite = "IOSRecipesPinTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let recipe = try #require(
            WorkflowRecipe.builtInRecipes.first { $0.name == "Invoice PDF → Clean CSV" }
        )
        let favorites = StudioPresetFavoritesStore(defaults: defaults)
        favorites.save(recipe.asSavedPreset(isPinned: true))

        let reloaded = StudioPresetFavoritesStore(defaults: defaults)
        #expect(reloaded.pinnedPresets.contains { $0.id == recipe.homePresetID })

        reloaded.togglePin(id: recipe.homePresetID)
        let afterUnpin = StudioPresetFavoritesStore(defaults: defaults)
        #expect(!afterUnpin.pinnedPresets.contains { $0.id == recipe.homePresetID })
    }
}
