import AppCore
import AppKit
import AppServices
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Visual studio for running, dropping files onto, creating, editing, and sharing multi-step workflow recipes.
struct RecipesStudioView: View {
    let shell: MacShell
    var onClose: (() -> Void)?

    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var store = RecipeStore()
    @State private var recipes: [WorkflowRecipe] = []
    @State private var runner = RecipeRunController()
    @State private var selectedCategory: WorkflowRecipeCategory = .all
    @State private var favoritesStore: StudioPresetFavoritesStore?

    @State private var pickingFilesForRecipe: WorkflowRecipe?
    @State private var isPickingInputFiles = false
    @State private var isImportingJSON = false
    @State private var isExportingJSON = false
    @State private var exportDocument: RecipeJSONDocument?
    @State private var exportFilename = "Recipe"

    @State private var editorDraft: EditorDraft?
    @State private var importErrorMessage: String?

    private var activeToast: StudioToastCenter {
        studioToast ?? shell.toast
    }

    private var outputChainAction: StudioOutputChainAction {
        let shell = self.shell
        return StudioOutputChainAction { [weak shell] urls, target in
            guard let shell else { return }
            if target != .dropShelf {
                shell.isShowingRecipesStudio = false
            }
            shell.chainOutputs(urls, to: target)
        }
    }

    private var builtInRecipes: [WorkflowRecipe] {
        recipes.filter(\.isBuiltIn)
    }

    private var customRecipes: [WorkflowRecipe] {
        recipes.filter { !$0.isBuiltIn }
    }

    private var filteredBuiltInRecipes: [WorkflowRecipe] {
        builtInRecipes.filter { $0.matches(category: selectedCategory) }
    }

    private var filteredCustomRecipes: [WorkflowRecipe] {
        customRecipes.filter { $0.matches(category: selectedCategory) }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, density.cardPadding)
                .padding(.top, density.cardPadding)
                .padding(.bottom, density.rowVerticalPadding)
                .studioFileImporter(
                    isPresented: $isImportingJSON,
                    allowedContentTypes: [.json],
                    allowsMultipleSelection: false
                ) { result in
                    switch result {
                    case .success(let urls):
                        if let url = urls.first {
                            importRecipe(from: url)
                        }
                    case .failure(let error):
                        importErrorMessage = error.localizedDescription
                    }
                }
            categoryFilterBar
                .padding(.horizontal, density.cardPadding)
                .padding(.bottom, density.rowVerticalPadding)
            if runner.showsBanner || importErrorMessage != nil {
                statusBanner
                    .padding(.horizontal, density.cardPadding)
                    .padding(.bottom, density.rowVerticalPadding)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
            recipeGridContent
                .studioFileImporter(
                    isPresented: $isPickingInputFiles,
                    allowedContentTypes: [.item],
                    allowsMultipleSelection: true
                ) { result in
                    guard let recipe = pickingFilesForRecipe else { return }
                    pickingFilesForRecipe = nil
                    switch result {
                    case .success(let urls) where !urls.isEmpty:
                        startRecipe(recipe, inputs: urls)
                    case .failure(let error):
                        runner.reportError(error.localizedDescription)
                    default:
                        break
                    }
                }
        }
        .animation(
            reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84),
            value: runner.showsBanner || importErrorMessage != nil
        )
        .frame(minWidth: 680, minHeight: 500)
        .environment(\.studioDensity, shell.density)
        .environment(\.studioToast, activeToast)
        .environment(\.studioChainOutput, outputChainAction)
        .overlay(alignment: .top) {
            StudioToastOverlay(center: activeToast)
                .allowsHitTesting(activeToast.currentToast?.actionLabel != nil)
        }
        .onAppear {
            if favoritesStore == nil {
                favoritesStore = StudioPresetFavoritesStore(defaults: shell.services.defaults)
            }
            reloadRecipes()
        }
        .onDisappear {
            runner.cancel()
        }
        .fileExporter(
            isPresented: $isExportingJSON,
            document: exportDocument,
            contentType: .json,
            defaultFilename: exportFilename
        ) { result in
            switch result {
            case .success(let url):
                showToast(
                    "Exported “\(url.lastPathComponent)”",
                    systemImage: "square.and.arrow.up",
                    tint: .purple
                )
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    importErrorMessage = "Could not export recipe: \(error.localizedDescription)"
                }
            }
        }
        .sheet(item: $editorDraft) { draft in
            RecipeEditorSheet(initialRecipe: draft.recipe) { saved in
                reloadRecipes()
                syncSavedPresetIfPresent(saved)
                showToast(
                    "Saved “\(saved.name)”",
                    systemImage: "checkmark.circle.fill",
                    tint: .purple
                )
            }
            .environment(\.studioDensity, shell.density)
        }
    }

    private var topBar: some View {
        let iconSize: CGFloat = density == .compact ? 30 : 34
        return HStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "flowchart.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: iconSize, height: iconSize)
                    .background(Color.purple.gradient, in: .rect(cornerRadius: density == .compact ? 8 : 10))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Workflow Recipes")
                        .font(.title3.weight(.semibold))
                    Text("Drop files onto any recipe card to run an offline multi-step pipeline.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            Button("Import JSON…", systemImage: "square.and.arrow.down") {
                importErrorMessage = nil
                isImportingJSON = true
            }
            .disabled(runner.isRunning)

            Button("New Recipe", systemImage: "plus") {
                editorDraft = EditorDraft(recipe: nil)
            }
            .buttonStyle(.borderedProminent)
            .disabled(runner.isRunning)

            if let onClose {
                Button("Done") {
                    runner.cancel()
                    onClose()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 4)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .purple)
    }

    @ViewBuilder
    private var statusBanner: some View {
        if runner.isRunning {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Running “\(runner.activeRecipeName ?? "Recipe")”")
                            .font(.callout.weight(.semibold))
                        Text(runner.statusMessage ?? "Preparing pipeline…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button("Cancel", role: .cancel) {
                        runner.cancel()
                    }
                    .controlSize(.small)
                }
                if let fraction = runner.stepProgress {
                    ProgressView(value: fraction)
                        .progressViewStyle(.linear)
                }
            }
            .padding(.horizontal, density.cardPadding)
            .padding(.vertical, density.rowVerticalPadding + 4)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .purple)
        } else if !runner.lastOutputURLs.isEmpty {
            let count = runner.lastOutputURLs.count
            let outputLabel = count == 1 ? "1 verified output" : "\(count) verified outputs"
            StudioResultBar(
                title: "Finished “\(runner.activeRecipeName ?? "Recipe")” · \(outputLabel)",
                subtitle: runner.statusMessage,
                tint: .green,
                outputURLs: runner.lastOutputURLs
            ) {
                Button("Reveal in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting(runner.lastOutputURLs)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                dismissBannerButton
            }
        } else if let errorText = runner.errorMessage ?? importErrorMessage {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
                Text(errorText)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .lineLimit(2)
                Spacer()
                dismissBannerButton
            }
            .padding(.horizontal, density.cardPadding)
            .padding(.vertical, density.rowVerticalPadding + 4)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .red)
        } else if let infoText = runner.statusMessage {
            HStack(spacing: 10) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(infoText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                dismissBannerButton
            }
            .padding(.horizontal, density.cardPadding)
            .padding(.vertical, density.rowVerticalPadding + 4)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius)
        }
    }

    private var dismissBannerButton: some View {
        Button {
            runner.clearStatus()
            importErrorMessage = nil
        } label: {
            Image(systemName: "xmark")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .help("Dismiss status")
        .accessibilityLabel("Dismiss status")
    }

    private var categoryFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(WorkflowRecipeCategory.allCases) { category in
                    let isSelected = selectedCategory == category
                    let count = recipes.count { $0.matches(category: category) }
                    Button {
                        StudioHaptics.selection()
                        if reduceMotion {
                            selectedCategory = category
                        } else {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                                selectedCategory = category
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: category.systemImage)
                                .font(.caption.weight(.semibold))
                            Text(category.title)
                                .font(.caption.weight(.semibold))
                            Text("\(count)")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(
                                    isSelected
                                        ? Color.white.opacity(0.22)
                                        : Color.primary.opacity(reduceTransparency ? 0.14 : 0.08),
                                    in: .capsule
                                )
                        }
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(
                            isSelected
                                ? AnyShapeStyle(Color.purple.gradient)
                                : AnyShapeStyle(Color.primary.opacity(reduceTransparency ? 0.12 : 0.06)),
                            in: .capsule
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var recipeGridContent: some View {
        let columns = [GridItem(.adaptive(minimum: 300, maximum: 440), spacing: density.gridSpacing)]
        return ScrollView {
            VStack(alignment: .leading, spacing: density.sectionSpacing) {
                if !filteredBuiltInRecipes.isEmpty || selectedCategory == .all {
                    recipeSection(title: "Built-in Recipes", items: filteredBuiltInRecipes, columns: columns)
                }

                VStack(alignment: .leading, spacing: density.rowVerticalPadding + 2) {
                    HStack {
                        Text("Custom Recipes")
                            .font(.headline)
                        Text("\(filteredCustomRecipes.count)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                Color.primary.opacity(reduceTransparency ? 0.12 : 0.08),
                                in: .capsule
                            )
                        Spacer()
                    }
                    if customRecipes.isEmpty {
                        emptyCustomRecipesCard
                    } else if filteredCustomRecipes.isEmpty {
                        filteredEmptyCustomCard
                    } else {
                        LazyVGrid(columns: columns, alignment: .leading, spacing: density.gridSpacing) {
                            ForEach(filteredCustomRecipes) { recipe in
                                recipeCard(for: recipe)
                            }
                        }
                    }
                }
            }
            .padding(density.cardPadding)
        }
    }

    private func recipeSection(title: String, items: [WorkflowRecipe], columns: [GridItem]) -> some View {
        VStack(alignment: .leading, spacing: density.rowVerticalPadding + 2) {
            HStack {
                Text(title)
                    .font(.headline)
                Text("\(items.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        Color.primary.opacity(reduceTransparency ? 0.12 : 0.08),
                        in: .capsule
                    )
                Spacer()
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: density.gridSpacing) {
                ForEach(items) { recipe in
                    recipeCard(for: recipe)
                }
            }
        }
    }

    private func recipeCard(for recipe: WorkflowRecipe) -> some View {
        RecipeCardView(
            recipe: recipe,
            isActive: runner.isRunning && runner.activeRecipeID == recipe.id,
            isAnyRunning: runner.isRunning,
            isPinned: isPinnedToHome(recipe),
            onDropFiles: { urls in
                startRecipe(recipe, inputs: urls)
            },
            onPickAndRun: {
                pickingFilesForRecipe = recipe
                isPickingInputFiles = true
            },
            onTogglePin: {
                togglePinToHome(recipe)
            },
            onDuplicate: {
                duplicateRecipe(recipe)
            },
            onExportJSON: {
                exportRecipe(recipe)
            },
            onEdit: recipe.isBuiltIn
                ? nil
                : {
                    editorDraft = EditorDraft(recipe: recipe)
                },
            onDelete: recipe.isBuiltIn
                ? nil
                : {
                    store.deleteCustom(id: recipe.id)
                    favoritesStore?.remove(id: recipe.homePresetID)
                    reloadRecipes()
                }
        )
    }

    private var emptyCustomRecipesCard: some View {
        HStack(spacing: 14) {
            Image(systemName: "wand.and.stars")
                .font(.title2)
                .foregroundStyle(.purple)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Build Your Own Pipelines")
                    .font(.callout.weight(.semibold))
                Text("Chain PDF, video, audio, metadata, and ZIP steps, or duplicate any built-in recipe.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("New Recipe", systemImage: "plus") {
                editorDraft = EditorDraft(recipe: nil)
            }
            .controlSize(.small)
        }
        .padding(density.cardPadding)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .purple)
    }

    private var filteredEmptyCustomCard: some View {
        HStack(spacing: 12) {
            Image(systemName: selectedCategory.systemImage)
                .font(.title3)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("No custom recipes match \(selectedCategory.title).")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Show All") {
                StudioHaptics.selection()
                selectedCategory = .all
            }
            .controlSize(.small)
        }
        .padding(density.cardPadding)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private func reloadRecipes() {
        recipes = store.allRecipes()
    }

    private func isPinnedToHome(_ recipe: WorkflowRecipe) -> Bool {
        favoritesStore?.presets.contains(where: { $0.id == recipe.homePresetID && $0.isPinned }) ?? false
    }

    private func togglePinToHome(_ recipe: WorkflowRecipe) {
        let favorites = favoritesStore ?? StudioPresetFavoritesStore(defaults: shell.services.defaults)
        if favoritesStore == nil {
            favoritesStore = favorites
        }
        StudioHaptics.selection()

        let presetID = recipe.homePresetID
        let wasPinned = favorites.presets.contains(where: { $0.id == presetID && $0.isPinned })
        if wasPinned {
            favorites.togglePin(id: presetID)
            showToast(
                "Unpinned “\(recipe.name)” from Home",
                systemImage: "pin.slash",
                tint: .secondary
            )
            return
        }

        if favorites.presets.contains(where: { $0.id == presetID }) {
            favorites.togglePin(id: presetID)
        } else {
            favorites.save(recipe.asSavedPreset(isPinned: true))
        }

        let nowPinned = favorites.presets.contains(where: { $0.id == presetID && $0.isPinned })
        if nowPinned {
            showToast(
                "Pinned “\(recipe.name)” to Home",
                systemImage: "pin.fill",
                tint: .purple
            )
        } else {
            showToast(
                "Pin limit reached (\(StudioPresetFavoritesStore.maxPinned) max)",
                systemImage: "pin.slash",
                tint: .orange
            )
        }
    }

    private func syncSavedPresetIfPresent(_ recipe: WorkflowRecipe) {
        guard let favorites = favoritesStore,
            let existing = favorites.presets.first(where: { $0.id == recipe.homePresetID })
        else { return }
        var updated = recipe.asSavedPreset(isPinned: existing.isPinned)
        updated.lastUsedAt = existing.lastUsedAt
        updated.useCount = existing.useCount
        favorites.save(updated)
    }

    private func startRecipe(_ recipe: WorkflowRecipe, inputs: [URL]) {
        importErrorMessage = nil
        let toast = activeToast
        runner.run(
            recipe: recipe,
            inputs: inputs,
            relaunchGate: shell.services.relaunchGate,
            recentOutputs: shell.recentOutputs
        ) { outputURLs in
            let count = outputURLs.count
            let message =
                if count == 0 {
                    "Finished “\(recipe.name)”"
                } else if count == 1 {
                    "Finished “\(recipe.name)” · 1 output ready"
                } else {
                    "Finished “\(recipe.name)” · \(count) outputs ready"
                }
            toast.show(message, systemImage: "checkmark.circle.fill", tint: .green)
        }
    }

    private func duplicateRecipe(_ recipe: WorkflowRecipe) {
        let copy = WorkflowRecipe(
            id: UUID(),
            name: "\(recipe.name) Copy",
            summary: recipe.summary,
            steps: recipe.steps,
            isBuiltIn: false
        )
        store.saveCustom(copy)
        reloadRecipes()
        showToast(
            "Duplicated “\(recipe.name)”",
            systemImage: "doc.on.doc",
            tint: .purple
        )
    }

    private func exportRecipe(_ recipe: WorkflowRecipe) {
        do {
            let data = try recipe.encodeJSON()
            exportDocument = RecipeJSONDocument(data: data)
            exportFilename = sanitizedFilename(recipe.name)
            isExportingJSON = true
        } catch {
            importErrorMessage = "Could not encode recipe: \(error.localizedDescription)"
        }
    }

    private func importRecipe(from url: URL) {
        importErrorMessage = nil
        let existingIDs = Set(recipes.map(\.id))
        Task {
            do {
                let decoded = try await Task.detached(priority: .userInitiated) {
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    let data = try Data(contentsOf: url)
                    return try WorkflowRecipe.decodeJSON(data)
                }.value
                let imported =
                    existingIDs.contains(decoded.id)
                    ? WorkflowRecipe(
                        id: UUID(),
                        name: decoded.name,
                        summary: decoded.summary,
                        steps: decoded.steps,
                        isBuiltIn: false)
                    : decoded
                store.saveCustom(imported)
                reloadRecipes()
                runner.reportInfo("Imported recipe “\(imported.name)”.")
                showToast(
                    "Imported recipe “\(imported.name)”",
                    systemImage: "square.and.arrow.down",
                    tint: .purple
                )
            } catch {
                importErrorMessage = "Could not import recipe JSON: \(error.localizedDescription)"
            }
        }
    }

    private func showToast(
        _ title: String,
        systemImage: String = "checkmark.circle.fill",
        tint: Color = .green
    ) {
        if let studioToast {
            studioToast.show(title, systemImage: systemImage, tint: tint)
        } else {
            shell.toast.show(title, systemImage: systemImage, tint: tint)
        }
    }

    private func sanitizedFilename(_ name: String) -> String {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        return cleaned.isEmpty ? "Recipe" : cleaned
    }
}

private struct EditorDraft: Identifiable {
    let id = UUID()
    let recipe: WorkflowRecipe?
}

@MainActor
@Observable
private final class RecipeRunController {
    var isRunning = false
    var activeRecipeID: UUID?
    var activeRecipeName: String?
    var statusMessage: String?
    var stepProgress: Double?
    var lastOutputURLs: [URL] = []
    var errorMessage: String?

    @ObservationIgnored private var runTask: Task<Void, Never>?

    var showsBanner: Bool {
        isRunning || !lastOutputURLs.isEmpty || errorMessage != nil || statusMessage != nil
    }

    func run(
        recipe: WorkflowRecipe,
        inputs: [URL],
        relaunchGate: RelaunchGate,
        recentOutputs: RecentOutputsStore,
        onComplete: (@MainActor ([URL]) -> Void)? = nil
    ) {
        guard !isRunning, !inputs.isEmpty else { return }
        isRunning = true
        activeRecipeID = recipe.id
        activeRecipeName = recipe.name
        statusMessage = "Starting “\(recipe.name)”…"
        stepProgress = recipe.steps.isEmpty ? nil : 0
        lastOutputURLs = []
        errorMessage = nil

        let totalSteps = max(1, recipe.steps.count)
        let token = relaunchGate.beginIndependentWork()

        runTask = Task { [weak self] in
            defer {
                relaunchGate.endIndependentWork(token)
                self?.isRunning = false
                self?.activeRecipeID = nil
                self?.runTask = nil
            }
            do {
                let outputDirectory = await Task.detached(priority: .userInitiated) {
                    Self.resolveOutputDirectory(for: inputs)
                }.value
                let outcome = try await RecipeExecutor.run(
                    recipe: recipe,
                    inputs: inputs,
                    outputDirectory: outputDirectory
                ) { [weak self] message in
                    Task { @MainActor in
                        self?.handleProgress(message, totalSteps: totalSteps)
                    }
                }
                self?.lastOutputURLs = outcome.outputURLs
                self?.statusMessage = outcome.log.joined(separator: " · ")
                self?.stepProgress = 1
                if !outcome.outputURLs.isEmpty {
                    recentOutputs.record(
                        toolID: "recipes",
                        actionTitle: recipe.name,
                        outputs: outcome.outputURLs,
                        inputCount: inputs.count
                    )
                }
                onComplete?(outcome.outputURLs)
            } catch is CancellationError {
                self?.statusMessage = "Cancelled “\(recipe.name)”."
                self?.stepProgress = nil
            } catch {
                self?.errorMessage = error.localizedDescription
                self?.statusMessage = nil
                self?.stepProgress = nil
            }
        }
    }

    func cancel() {
        runTask?.cancel()
    }

    func clearStatus() {
        statusMessage = nil
        errorMessage = nil
        lastOutputURLs = []
        stepProgress = nil
        if !isRunning {
            activeRecipeName = nil
        }
    }

    func reportError(_ message: String) {
        errorMessage = message
        statusMessage = nil
        lastOutputURLs = []
    }

    func reportInfo(_ message: String) {
        statusMessage = message
        errorMessage = nil
        lastOutputURLs = []
    }

    private func handleProgress(_ message: String, totalSteps: Int) {
        statusMessage = message
        if let stepIndex = Self.parseStepIndex(from: message) {
            stepProgress = min(max(Double(stepIndex - 1) / Double(totalSteps), 0.05), 0.95)
        }
    }

    nonisolated private static func resolveOutputDirectory(for inputs: [URL]) -> URL {
        if let first = inputs.first {
            let parent = first.deletingLastPathComponent()
            if FileManager.default.isWritableFile(atPath: parent.path) {
                return parent
            }
        }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL.temporaryDirectory
    }

    private static func parseStepIndex(from message: String) -> Int? {
        guard message.hasPrefix("Step ") else { return nil }
        let rest = message.dropFirst(5)
        let digits = rest.prefix { $0.isNumber }
        return Int(digits)
    }
}

private struct RecipeCardView: View {
    let recipe: WorkflowRecipe
    let isActive: Bool
    let isAnyRunning: Bool
    let isPinned: Bool
    let onDropFiles: ([URL]) -> Void
    let onPickAndRun: () -> Void
    let onTogglePin: () -> Void
    let onDuplicate: () -> Void
    let onExportJSON: () -> Void
    let onEdit: (() -> Void)?
    let onDelete: (() -> Void)?

    @Environment(\.studioDensity) private var density
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var isDropTargeted = false

    private var cardTint: Color? {
        if isDropTargeted {
            return .accentColor
        }
        if isActive {
            return .purple
        }
        return nil
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)
        VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(recipe.name)
                            .font(.headline)
                            .lineLimit(1)
                        Text(recipe.isBuiltIn ? "Built-in" : "Custom")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(recipe.isBuiltIn ? Color.secondary : Color.purple)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                recipe.isBuiltIn ? Color.secondary.opacity(0.14) : Color.purple.opacity(0.14),
                                in: .capsule
                            )
                    }
                    Text(recipe.summary.isEmpty ? recipe.pipelineSummary : recipe.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                HStack(spacing: 6) {
                    Button(action: onTogglePin) {
                        Label(
                            isPinned ? "Pinned" : "Pin to Home",
                            systemImage: isPinned ? "pin.fill" : "pin"
                        )
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(isPinned ? Color.purple : Color.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            isPinned
                                ? Color.purple.opacity(reduceTransparency ? 0.22 : 0.14)
                                : Color.primary.opacity(reduceTransparency ? 0.12 : 0.06),
                            in: .capsule
                        )
                    }
                    .buttonStyle(.plain)
                    .help(isPinned ? "Unpin from Studio Home" : "Pin to Studio Home")
                    .accessibilityLabel(isPinned ? "Unpin \(recipe.name) from Home" : "Pin \(recipe.name) to Home")

                    if isActive {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
            }

            stepChainPills

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Image(systemName: isDropTargeted ? "arrow.down.circle.fill" : "arrow.down.doc")
                    .font(.caption)
                    .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)
                Text(isDropTargeted ? "Release to run immediately" : "Drop files here to run")
                    .font(.caption)
                    .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isDropTargeted
                    ? Color.accentColor.opacity(reduceTransparency ? 0.2 : 0.14)
                    : Color.secondary.opacity(reduceTransparency ? 0.12 : 0.08),
                in: .rect(cornerRadius: 7)
            )

            Divider()

            actionRow
        }
        .padding(density.cardPadding)
        .frame(maxWidth: .infinity, minHeight: density == .compact ? 176 : 196, alignment: .topLeading)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: cardTint, interactive: true)
        .overlay {
            if isDropTargeted {
                shape.strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            } else if isActive {
                shape.strokeBorder(Color.purple.opacity(reduceTransparency ? 0.8 : 0.6), lineWidth: 1.5)
            }
        }
        .scaleEffect(isDropTargeted && !reduceMotion ? 1.01 : 1.0)
        .animation(
            reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.8),
            value: isDropTargeted
        )
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty, !isAnyRunning else { return false }
            onDropFiles(urls)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
    }

    private var stepChainPills: some View {
        RecipeStepFlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
            ForEach(Array(recipe.steps.enumerated()), id: \.offset) { index, step in
                HStack(spacing: 4) {
                    if index > 0 {
                        Image(systemName: "arrow.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    HStack(spacing: 4) {
                        Image(systemName: step.systemImage)
                            .font(.caption2.weight(.semibold))
                        Text(step.title)
                            .font(.caption2.weight(.medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(step.studioTint)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(step.studioTint.opacity(0.14), in: .capsule)
                }
            }
        }
    }

    private var actionRow: some View {
        HStack(spacing: 6) {
            Button("Run…", systemImage: "play.fill", action: onPickAndRun)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isAnyRunning)

            Button("Duplicate", action: onDuplicate)
                .controlSize(.small)
                .disabled(isAnyRunning)

            Button("Export JSON…", action: onExportJSON)
                .controlSize(.small)

            Spacer(minLength: 0)

            if let onEdit {
                Button("Edit", action: onEdit)
                    .controlSize(.small)
                    .disabled(isAnyRunning)
            }

            if let onDelete {
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                }
                .controlSize(.small)
                .disabled(isAnyRunning)
                .help("Delete custom recipe")
                .accessibilityLabel("Delete \(recipe.name)")
            }
        }
    }
}

/// Modal sheet for creating or editing a custom `WorkflowRecipe` and persisting it via `RecipeStore`.
struct RecipeEditorSheet: View {
    let initialRecipe: WorkflowRecipe?
    let onSave: (WorkflowRecipe) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var summary: String
    @State private var steps: [EditableRecipeStep]
    @State private var selectedTemplate: WorkflowStepKind = .ocrPDF

    init(initialRecipe: WorkflowRecipe? = nil, onSave: @escaping (WorkflowRecipe) -> Void) {
        self.initialRecipe = initialRecipe
        self.onSave = onSave
        _name = State(initialValue: initialRecipe?.name ?? "")
        _summary = State(initialValue: initialRecipe?.summary ?? "")
        _steps = State(
            initialValue: (initialRecipe?.steps ?? []).map { EditableRecipeStep(kind: $0) }
        )
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        !trimmedName.isEmpty && !steps.isEmpty
    }

    private var previewPipelineSummary: String {
        WorkflowRecipe(name: trimmedName, summary: summary, steps: steps.map(\.kind)).pipelineSummary
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(initialRecipe == nil ? "New Workflow Recipe" : "Edit Workflow Recipe")
                    .font(.headline)
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    detailsSection
                    addStepSection
                    stepsListSection
                }
                .padding(16)
            }

            Divider()

            HStack {
                if !previewPipelineSummary.isEmpty {
                    Text(previewPipelineSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button("Save Recipe") {
                    save()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
            .padding(16)
        }
        .frame(width: 540, height: 520)
    }

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Details")
                .font(.subheadline.weight(.semibold))
            TextField("Recipe name (e.g. Client PDF Pack)", text: $name)
                .textFieldStyle(.roundedBorder)
            TextField("Short summary (optional)", text: $summary)
                .textFieldStyle(.roundedBorder)
        }
    }

    private var addStepSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Add Pipeline Step")
                .font(.subheadline.weight(.semibold))
            HStack(spacing: 8) {
                Picker("Step template", selection: $selectedTemplate) {
                    ForEach(WorkflowStepKind.allTemplates) { template in
                        Text(template.title).tag(template)
                    }
                }
                .labelsHidden()
                Button("Add Step", systemImage: "plus.circle.fill") {
                    steps.append(EditableRecipeStep(kind: selectedTemplate))
                }
                .buttonStyle(.bordered)
            }
            Text(selectedTemplate.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var stepsListSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Steps (\(steps.count))")
                    .font(.subheadline.weight(.semibold))
                Spacer()
            }

            if steps.isEmpty {
                Text("Add at least one step above. Steps run sequentially from top to bottom.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 8))
            } else {
                VStack(spacing: 8) {
                    ForEach(Array(steps.enumerated()), id: \.element.id) { index, item in
                        stepEditorRow(index: index, item: item)
                    }
                }
            }
        }
    }

    private func stepEditorRow(index: Int, item: EditableRecipeStep) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("\(index + 1)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(item.kind.studioTint.gradient, in: .circle)

                Image(systemName: item.kind.systemImage)
                    .foregroundStyle(item.kind.studioTint)

                VStack(alignment: .leading, spacing: 1) {
                    Text(item.kind.title)
                        .font(.callout.weight(.semibold))
                    Text(item.kind.summary)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Button {
                    moveStep(from: index, offset: -1)
                } label: {
                    Text("↑")
                        .font(.callout.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(index == 0)
                .accessibilityLabel("Move step up")

                Button {
                    moveStep(from: index, offset: 1)
                } label: {
                    Text("↓")
                        .font(.callout.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(index == steps.count - 1)
                .accessibilityLabel("Move step down")

                Button(role: .destructive) {
                    steps.remove(at: index)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove step")
            }

            stepOptionsView(index: index, kind: item.kind)
        }
        .padding(10)
        .background(.quaternary.opacity(0.32), in: .rect(cornerRadius: 10))
    }

    @ViewBuilder
    private func stepOptionsView(index: Int, kind: WorkflowStepKind) -> some View {
        switch kind {
        case .compressPDF(let preset):
            HStack(spacing: 10) {
                Text("PDF Preset")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker(
                    "PDF Preset",
                    selection: Binding(
                        get: { Self.normalizedPDFPresetOption(preset) },
                        set: { value in
                            guard steps.indices.contains(index) else { return }
                            steps[index].kind = .compressPDF(preset: value)
                        }
                    )
                ) {
                    Text("High").tag("high")
                    Text("Balanced").tag("balanced")
                    Text("Smallest").tag("smallest")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

        case .shrinkVideo(let shortSide, let bitrateMbps):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Text("Resolution")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker(
                        "Resolution",
                        selection: Binding(
                            get: { shortSide == 720 ? 720 : 1080 },
                            set: { value in
                                guard steps.indices.contains(index) else { return }
                                steps[index].kind = .shrinkVideo(shortSide: value, bitrateMbps: bitrateMbps)
                            }
                        )
                    ) {
                        Text("1080p").tag(1080)
                        Text("720p").tag(720)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 180)
                }
                Stepper(
                    value: Binding(
                        get: { min(max(bitrateMbps, 2), 25) },
                        set: { value in
                            guard steps.indices.contains(index) else { return }
                            steps[index].kind = .shrinkVideo(shortSide: shortSide, bitrateMbps: value)
                        }
                    ),
                    in: 2...25
                ) {
                    Text("Target Bitrate: \(min(max(bitrateMbps, 2), 25)) Mbps")
                        .font(.caption)
                }
            }

        case .convertAudio(let format):
            HStack(spacing: 10) {
                Text("Audio Format")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker(
                    "Audio Format",
                    selection: Binding(
                        get: { Self.normalizedAudioFormatOption(format) },
                        set: { value in
                            guard steps.indices.contains(index) else { return }
                            steps[index].kind = .convertAudio(format: value)
                        }
                    )
                ) {
                    Text("MP3").tag("mp3")
                    Text("M4A").tag("m4a")
                    Text("WAV").tag("wav")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 220)
            }

        default:
            EmptyView()
        }
    }

    private func moveStep(from index: Int, offset: Int) {
        let target = index + offset
        guard steps.indices.contains(index), steps.indices.contains(target) else { return }
        steps.swapAt(index, target)
    }

    private func save() {
        guard canSave else { return }
        let finalSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let stepKinds = steps.map(\.kind)
        let draft = WorkflowRecipe(
            id: initialRecipe?.id ?? UUID(),
            name: trimmedName,
            summary: finalSummary.isEmpty ? stepKinds.map(\.title).joined(separator: " → ") : finalSummary,
            steps: stepKinds,
            isBuiltIn: false
        )
        RecipeStore().saveCustom(draft)
        onSave(draft)
        dismiss()
    }

    private static func normalizedPDFPresetOption(_ preset: String) -> String {
        switch preset.lowercased() {
        case "high": "high"
        case "smallest", "smaller": "smallest"
        default: "balanced"
        }
    }

    private static func normalizedAudioFormatOption(_ format: String) -> String {
        switch format.lowercased() {
        case "mp3": "mp3"
        case "wav": "wav"
        default: "m4a"
        }
    }
}

private struct EditableRecipeStep: Identifiable {
    let id = UUID()
    var kind: WorkflowStepKind
}

private struct RecipeJSONDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct RecipeStepFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var measuredWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            measuredWidth = max(measuredWidth, x + size.width)
            rowHeight = max(rowHeight, size.height)
            x += size.width + horizontalSpacing
        }
        return CGSize(width: measuredWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            rowHeight = max(rowHeight, size.height)
            x += size.width + horizontalSpacing
        }
    }
}

extension WorkflowStepKind {
    fileprivate var studioTint: Color {
        switch self {
        case .ocrPDF, .compressPDF, .mergePDFs, .imagesToPDF, .extractPDFTablesCSV, .splitPDFByChapters: .orange
        case .stripMetadata: .green
        case .shrinkVideo: .blue
        case .addEXIFFrame: .pink
        case .transcribeAudio, .convertAudio, .normalizeAudio: .teal
        case .createCleanZip, .checksumManifest: .indigo
        }
    }
}
