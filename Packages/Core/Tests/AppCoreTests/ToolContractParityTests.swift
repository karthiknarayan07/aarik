import AppCore
import CoreGraphics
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

    // MARK: - Wave 17-21 Core Contract Parity

    private static let knownLensSuiteIDs: Set<String> = [
        "downscale-video",
        "filelab",
        "pdf",
        "metadata",
        "continuity",
        "shelf",
    ]

    struct LensRoutingCase: Sendable {
        let label: String
        let url: URL
        let expectedCategory: StudioLensInputCategory
        let expectedPrimaryKind: StudioLensActionKind
        let expectedContainedKinds: [StudioLensActionKind]
    }

    static let lensRoutingCases: [LensRoutingCase] = [
        LensRoutingCase(
            label: "zip",
            url: URL(filePath: "/tmp/bundle.zip"),
            expectedCategory: .zipArchive,
            expectedPrimaryKind: .archivePeek,
            expectedContainedKinds: [.archivePeek, .checksum, .cleanArchive]
        ),
        LensRoutingCase(
            label: "pdf",
            url: URL(filePath: "/tmp/report.pdf"),
            expectedCategory: .pdf,
            expectedPrimaryKind: .pdfCompress,
            expectedContainedKinds: [.pdfCompress, .extractPDFTables, .editPDFOutline]
        ),
        LensRoutingCase(
            label: "image",
            url: URL(filePath: "/tmp/photo.heic"),
            expectedCategory: .image,
            expectedPrimaryKind: .imageStudio,
            expectedContainedKinds: [.imageStudio, .batchResize, .exifFrameWatermark]
        ),
        LensRoutingCase(
            label: "video",
            url: URL(filePath: "/tmp/clip.mov"),
            expectedCategory: .video,
            expectedPrimaryKind: .mediaOptimize,
            expectedContainedKinds: [.mediaOptimize, .videoCrop, .videoStoryboard]
        ),
        LensRoutingCase(
            label: "folder",
            url: URL(filePath: "/tmp/project-folder", directoryHint: .isDirectory),
            expectedCategory: .other,
            expectedPrimaryKind: .cleanArchive,
            expectedContainedKinds: [.cleanArchive, .stripMetadata, .continuityDrop]
        ),
    ]

    @Test(arguments: ToolContractParityTests.lensRoutingCases)
    func universalActionLensRoutesEveryInputKindToValidKnownSuites(testCase: LensRoutingCase) {
        #expect(StudioUniversalActionLensEngine.classify(testCase.url) == testCase.expectedCategory)

        for includeMacShelf in [false, true] {
            let plan = StudioUniversalActionLensEngine.plan(
                for: [testCase.url],
                includeMacShelf: includeMacShelf
            )
            #expect(plan.fileCount == 1)
            #expect(!plan.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            #expect(!plan.suggestions.isEmpty)
            #expect(Set(plan.suggestions.map(\.id)).count == plan.suggestions.count)
            #expect(plan.suggestions.first?.kind == testCase.expectedPrimaryKind)

            let kinds = Set(plan.suggestions.map(\.kind))
            for expected in testCase.expectedContainedKinds {
                #expect(kinds.contains(expected))
            }
            if includeMacShelf {
                #expect(kinds.contains(.dropShelf))
            }

            for suggestion in plan.suggestions {
                #expect(!suggestion.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                #expect(!suggestion.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                #expect(!suggestion.systemImage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                #expect(Self.knownLensSuiteIDs.contains(suggestion.kind.toolID))
            }
        }
    }

    struct OutputChainCase: Sendable {
        let label: String
        let urls: [URL]
        let mustInclude: [StudioOutputChainTarget]
        let mustExclude: [StudioOutputChainTarget]
    }

    static let outputChainCases: [OutputChainCase] = [
        OutputChainCase(
            label: "zip",
            urls: [URL(filePath: "/tmp/release.zip")],
            mustInclude: [.archivePeek, .stripMetadata, .cleanArchive],
            mustExclude: [.extractTables, .outlineEditor, .watermarkFrame]
        ),
        OutputChainCase(
            label: "pdf",
            urls: [URL(filePath: "/tmp/invoice.pdf")],
            mustInclude: [.extractTables, .outlineEditor, .stripMetadata],
            mustExclude: [.archivePeek, .watermarkFrame]
        ),
        OutputChainCase(
            label: "image",
            urls: [URL(filePath: "/tmp/frame.png")],
            mustInclude: [.watermarkFrame, .stripMetadata, .mediaStudio],
            mustExclude: [.archivePeek, .extractTables, .outlineEditor]
        ),
        OutputChainCase(
            label: "video",
            urls: [URL(filePath: "/tmp/clip.mp4")],
            mustInclude: [.stripMetadata, .mediaStudio, .cleanArchive, .continuityDrop],
            mustExclude: [.archivePeek, .extractTables, .outlineEditor, .watermarkFrame]
        ),
    ]

    @Test(arguments: ToolContractParityTests.outputChainCases)
    func outputChainTargetsDynamicallySurfaceRelevantToolsAndExcludeIrrelevantOnes(testCase: OutputChainCase) {
        let targets = StudioOutputChainTarget.targets(for: testCase.urls)
        let targetSet = Set(targets)

        #expect(!targets.isEmpty)
        #expect(targetSet.count == targets.count)
        #expect(targetSet.isSubset(of: Set(StudioOutputChainTarget.availableTargets)))

        for required in testCase.mustInclude {
            #expect(targetSet.contains(required))
        }
        for excluded in testCase.mustExclude {
            #expect(!targetSet.contains(excluded))
        }
        for target in targets {
            #expect(!target.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            #expect(!target.systemImage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    @Test func presetFavoritesStarterDefaultsHaveUniqueIDsAndValidContracts() {
        let defaults = StudioSavedPreset.starterDefaults
        #expect(!defaults.isEmpty)
        #expect(Set(defaults.map(\.id)).count == defaults.count)
    }

    @Test(arguments: StudioSavedPreset.starterDefaults)
    func presetFavoritesStarterDefaultEntryHasValidMetadataAndToolID(preset: StudioSavedPreset) {
        let threeDots = String(repeating: ".", count: 3)
        let knownToolIDs = Set(Self.representativeToolIDs)

        #expect(!preset.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(!preset.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(!preset.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(!preset.systemImage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(knownToolIDs.contains(preset.toolID))
        #expect(!preset.title.contains(threeDots))
        #expect(!preset.subtitle.contains(threeDots))
    }

    @MainActor
    @Test func presetFavoritesStoreSeedsStarterDefaultsOnFreshState() {
        let store = StudioPresetFavoritesStore(defaults: nil)
        #expect(store.presets == StudioSavedPreset.starterDefaults)
        #expect(Set(store.presets.map(\.id)).count == store.presets.count)
    }

    @Test(arguments: SpeedSetting.allCases)
    func batchPolicyAlwaysGuaranteesPositiveConcurrencyAndThrottlesUnderPressure(speed: SpeedSetting) {
        let thermalStates: [ProcessInfo.ThermalState] = [.nominal, .fair, .serious, .critical]
        let processorCounts = [0, 1, 2, 4, 8, 16]

        for thermal in thermalStates {
            for isLowPower in [false, true] {
                for cores in processorCounts {
                    let policy = StudioBatchPolicy.recommended(
                        speed: speed,
                        thermalState: thermal,
                        isLowPowerMode: isLowPower,
                        processorCount: cores
                    )
                    #expect(policy.maxConcurrency >= 1)
                    if thermal == .critical || isLowPower || speed == .quiet {
                        #expect(policy.maxConcurrency == 1)
                    }
                }
            }
        }
    }

    @Test func catalogSearchIndexRanksExactPrefixAheadOfFuzzyAndPreservesEmptyQueryOrder() {
        let entries = [
            StudioCatalogEntry(
                id: "fuzzy-subsequence",
                title: "Automatic Reorder Clean",
                subtitle: "Organize pages offline",
                keywords: ["sort"],
                category: "Files"
            ),
            StudioCatalogEntry(
                id: "exact-prefix",
                title: "Archive Peek",
                subtitle: "Inspect archive contents safely",
                keywords: ["zip"],
                category: "Files"
            ),
            StudioCatalogEntry(
                id: "exact-title",
                title: "Arc",
                subtitle: "Geometry utility",
                keywords: [],
                category: "Utility"
            ),
            StudioCatalogEntry(
                id: "unrelated",
                title: "Watermark Stamp",
                subtitle: "Overlay translucent text",
                keywords: ["draft"],
                category: "Utility"
            ),
        ]
        let index = StudioCatalogSearchIndex(entries: entries)
        let originalOrder = entries.map(\.id)

        #expect(index.search("") == originalOrder)
        #expect(index.search("   \n\t  ") == originalOrder)
        #expect(index.search("", category: "Files") == ["fuzzy-subsequence", "exact-prefix"])

        let ranked = index.search("arc")
        #expect(ranked == ["exact-title", "exact-prefix", "fuzzy-subsequence"])

        let filteredRanked = index.search("arc", category: "Files")
        #expect(filteredRanked == ["exact-prefix", "fuzzy-subsequence"])
    }

    struct BeforeAfterDragCase: Sendable {
        let label: String
        let dragX: CGFloat
        let totalWidth: CGFloat
    }

    static let beforeAfterDragCases: [BeforeAfterDragCase] = [
        BeforeAfterDragCase(label: "leading-edge", dragX: 0, totalWidth: 200),
        BeforeAfterDragCase(label: "midpoint", dragX: 100, totalWidth: 200),
        BeforeAfterDragCase(label: "trailing-edge", dragX: 200, totalWidth: 200),
        BeforeAfterDragCase(label: "negative-drag", dragX: -500, totalWidth: 200),
        BeforeAfterDragCase(label: "overflow-drag", dragX: 500, totalWidth: 200),
        BeforeAfterDragCase(label: "nan-drag", dragX: .nan, totalWidth: 200),
        BeforeAfterDragCase(label: "pos-inf-drag", dragX: .infinity, totalWidth: 200),
        BeforeAfterDragCase(label: "neg-inf-drag", dragX: -.infinity, totalWidth: 200),
        BeforeAfterDragCase(label: "zero-width", dragX: 100, totalWidth: 0),
        BeforeAfterDragCase(label: "negative-width", dragX: 100, totalWidth: -200),
        BeforeAfterDragCase(label: "nan-width", dragX: 100, totalWidth: .nan),
        BeforeAfterDragCase(label: "pos-inf-width", dragX: 100, totalWidth: .infinity),
        BeforeAfterDragCase(label: "neg-inf-width", dragX: 100, totalWidth: -.infinity),
        BeforeAfterDragCase(label: "both-nan", dragX: .nan, totalWidth: .nan),
        BeforeAfterDragCase(label: "both-neg-inf", dragX: -.infinity, totalWidth: -.infinity),
    ]

    @Test(arguments: ToolContractParityTests.beforeAfterDragCases)
    func beforeAfterMathStrictlyClampsDragFractionsAcrossEdgeInputs(testCase: BeforeAfterDragCase) {
        let fraction = StudioBeforeAfterMath.fraction(
            forDragX: testCase.dragX,
            totalWidth: testCase.totalWidth
        )
        #expect(fraction.isFinite)
        #expect((0.04...0.96).contains(fraction))
        #expect(fraction >= StudioBeforeAfterMath.defaultMinFraction)
        #expect(fraction <= StudioBeforeAfterMath.defaultMaxFraction)
    }

    @Test(arguments: [
        CGFloat(-100), -0.5, 0, 0.039, 0.04, 0.5, 0.96, 0.961, 1.0, 100, .nan, .infinity, -.infinity,
    ])
    func beforeAfterMathClampedFractionAlwaysStaysWithinValidBounds(rawValue: CGFloat) {
        let clamped = StudioBeforeAfterMath.clampedFraction(rawValue)
        #expect(clamped.isFinite)
        #expect((0.04...0.96).contains(clamped))
    }
}
