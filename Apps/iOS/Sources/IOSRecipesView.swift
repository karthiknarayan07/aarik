import AppCore
import AppServices
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Interactive iOS studio for running, creating, editing, and sharing offline multi-step workflow recipes.
struct IOSRecipesView: View {
    let shell: IOSShell
    var onDismiss: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var fileImporter = FileImporterCoordinator()
    @State private var recipes: [WorkflowRecipe] = []
    @State private var runner = IOSRecipeRunController()
    @State private var selectedCategory: WorkflowRecipeCategory = .all
    @State private var favoritesStore: StudioPresetFavoritesStore?
    @State private var pickingFilesForRecipe: WorkflowRecipe?
    @State private var isPickingInputFiles = false
    @State private var editorDraft: IOSRecipeEditorDraft?

    private var activeToast: StudioToastCenter {
        studioToast ?? shell.toast
    }

    private var outputChainAction: StudioOutputChainAction {
        let shell = self.shell
        return StudioOutputChainAction { [weak shell] urls, target in
            guard let shell else { return }
            shell.isShowingRecipes = false
            shell.chainOutputs(urls, to: target)
        }
    }

    private var store: RecipeStore {
        RecipeStore(defaults: shell.services.defaults)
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

    private var cardRowInsets: EdgeInsets {
        EdgeInsets(
            top: density.gridSpacing / 2,
            leading: density.cardPadding,
            bottom: density.gridSpacing / 2,
            trailing: density.cardPadding
        )
    }

    var body: some View {
        NavigationStack {
            List {
                if !filteredBuiltInRecipes.isEmpty || selectedCategory == .all {
                    builtInSection
                }
                customSection
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    categoryFilterBar
                        .padding(.horizontal, density.cardPadding)
                        .padding(.vertical, density.rowVerticalPadding)
                    if runner.showsBanner {
                        statusBanner
                            .padding(.horizontal, density.cardPadding)
                            .padding(.bottom, density.rowVerticalPadding)
                            .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    }
                }
            }
            .animation(
                reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84),
                value: runner.showsBanner
            )
            .navigationTitle("Workflow Recipes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("New", systemImage: "plus") {
                        StudioHaptics.selection()
                        editorDraft = IOSRecipeEditorDraft(recipe: nil)
                    }
                    .disabled(runner.isRunning)
                    .accessibilityIdentifier("recipes.new")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        close()
                    }
                    .accessibilityIdentifier("recipes.done")
                }
            }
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
                    if (error as? CocoaError)?.code != .userCancelled {
                        runner.reportError(error.localizedDescription, errorLog: shell.services.errorLog)
                    }
                default:
                    break
                }
            }
        }
        .studioFileImporterHost(fileImporter)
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
        .sheet(item: $editorDraft) { draft in
            IOSRecipeEditorSheet(defaults: shell.services.defaults, initialRecipe: draft.recipe) { saved in
                reloadRecipes()
                syncSavedPresetIfPresent(saved)
                StudioHaptics.success()
                showToast(
                    "Saved “\(saved.name)”",
                    systemImage: "checkmark.circle.fill",
                    tint: .purple
                )
            }
            .environment(\.studioDensity, shell.density)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recipes.root")
    }

    // MARK: - Category Filter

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
                        HStack(spacing: 5) {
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
                    .accessibilityIdentifier("recipes.category.\(category.rawValue)")
                }
            }
        }
    }

    // MARK: - Sections

    private var builtInSection: some View {
        Section {
            ForEach(filteredBuiltInRecipes) { recipe in
                recipeRow(for: recipe)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(cardRowInsets)
            }
        } header: {
            Text("Built-in Recipes")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(nil)
        } footer: {
            Text("Pick one or more files to run an offline pipeline. Originals are never overwritten.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var customSection: some View {
        Section {
            if customRecipes.isEmpty {
                emptyCustomRow
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(cardRowInsets)
            } else if filteredCustomRecipes.isEmpty {
                filteredEmptyCustomRow
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(cardRowInsets)
            } else {
                ForEach(filteredCustomRecipes) { recipe in
                    recipeRow(for: recipe)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(cardRowInsets)
                        .swipeActions(edge: .trailing, allowsFullSwipe: !runner.isRunning) {
                            Button(role: .destructive) {
                                deleteCustomRecipe(recipe)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .disabled(runner.isRunning)
                        }
                }
            }
        } header: {
            Text("Custom Recipes")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(nil)
        }
    }

    private func recipeRow(for recipe: WorkflowRecipe) -> some View {
        IOSRecipeRowView(
            recipe: recipe,
            isActive: runner.isRunning && runner.activeRecipeID == recipe.id,
            isAnyRunning: runner.isRunning,
            isPinned: isPinnedToHome(recipe),
            onPickAndRun: {
                StudioHaptics.lightImpact()
                pickingFilesForRecipe = recipe
                isPickingInputFiles = true
            },
            onTogglePin: {
                togglePinToHome(recipe)
            },
            onDuplicate: {
                duplicateRecipe(recipe)
            },
            onEdit: recipe.isBuiltIn
                ? nil
                : {
                    StudioHaptics.selection()
                    editorDraft = IOSRecipeEditorDraft(recipe: recipe)
                }
        )
    }

    private var emptyCustomRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "wand.and.stars")
                    .font(.title3)
                    .foregroundStyle(.purple)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Build Your Own Pipelines")
                        .font(.subheadline.weight(.semibold))
                    Text("Chain PDF, video, audio, metadata, and ZIP steps, or duplicate any built-in recipe.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Button("New Recipe", systemImage: "plus") {
                StudioHaptics.selection()
                editorDraft = IOSRecipeEditorDraft(recipe: nil)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(runner.isRunning)
            .accessibilityIdentifier("recipes.emptyNew")
        }
        .padding(density.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .purple)
    }

    private var filteredEmptyCustomRow: some View {
        HStack(spacing: 10) {
            Image(systemName: selectedCategory.systemImage)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("No custom recipes match \(selectedCategory.title).")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 6)
            Button("Show All") {
                StudioHaptics.selection()
                selectedCategory = .all
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(density.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    // MARK: - Status Banner

    @ViewBuilder
    private var statusBanner: some View {
        if runner.isRunning {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Running “\(runner.activeRecipeName ?? "Recipe")”")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(runner.statusMessage ?? "Preparing pipeline…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 8)
                    Button("Cancel", role: .cancel) {
                        StudioHaptics.selection()
                        runner.cancel()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("recipes.cancel")
                }
                if let fraction = runner.stepProgress {
                    ProgressView(value: fraction)
                        .progressViewStyle(.linear)
                }
            }
            .padding(.horizontal, density.cardPadding)
            .padding(.vertical, density.rowVerticalPadding + 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .purple)
        } else if let result = runner.lastResult, !result.outputURLs.isEmpty {
            let count = result.outputURLs.count
            let outputLabel = count == 1 ? "1 verified output" : "\(count) verified outputs"
            StudioResultBar(
                title: "Finished “\(runner.activeRecipeName ?? "Recipe")” · \(outputLabel)",
                subtitle: runner.statusMessage,
                tint: .green,
                outputURLs: result.outputURLs
            ) {
                ShareLink(items: result.outputURLs) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityIdentifier("recipes.shareOutputs")

                dismissBannerButton
            }
        } else if let errorText = runner.errorMessage {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
                Text(errorText)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                dismissBannerButton
            }
            .padding(.horizontal, density.cardPadding)
            .padding(.vertical, density.rowVerticalPadding + 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .red)
        } else if let infoText = runner.statusMessage {
            HStack(spacing: 10) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(infoText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                dismissBannerButton
            }
            .padding(.horizontal, density.cardPadding)
            .padding(.vertical, density.rowVerticalPadding + 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius)
        }
    }

    private var dismissBannerButton: some View {
        Button {
            StudioHaptics.selection()
            runner.clearStatus()
        } label: {
            Image(systemName: "xmark")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Dismiss status")
    }

    // MARK: - Actions

    private func close() {
        runner.cancel()
        if let onDismiss {
            onDismiss()
        } else {
            dismiss()
        }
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
        let toast = activeToast
        runner.run(
            recipe: recipe,
            inputs: inputs,
            services: shell.services,
            recentOutputs: shell.recentOutputs
        ) { outputURLs in
            StudioHaptics.success()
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
        StudioHaptics.selection()
        showToast(
            "Duplicated “\(recipe.name)”",
            systemImage: "doc.on.doc",
            tint: .purple
        )
    }

    private func deleteCustomRecipe(_ recipe: WorkflowRecipe) {
        store.deleteCustom(id: recipe.id)
        favoritesStore?.remove(id: recipe.homePresetID)
        reloadRecipes()
        StudioHaptics.selection()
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
}

private struct IOSRecipeEditorDraft: Identifiable {
    let id = UUID()
    let recipe: WorkflowRecipe?
}

// MARK: - Run Controller

@MainActor
@Observable
private final class IOSRecipeRunController {
    var isRunning = false
    var activeRecipeID: UUID?
    var activeRecipeName: String?
    var statusMessage: String?
    var stepProgress: Double?
    var lastResult: IOSRecipeRunResult?
    var errorMessage: String?

    @ObservationIgnored private var runTask: Task<Void, Never>?

    var showsBanner: Bool {
        isRunning || lastResult != nil || errorMessage != nil || statusMessage != nil
    }

    func run(
        recipe: WorkflowRecipe,
        inputs: [URL],
        services: AppServices,
        recentOutputs: RecentOutputsStore,
        onComplete: (@MainActor ([URL]) -> Void)? = nil
    ) {
        guard !isRunning, !inputs.isEmpty else { return }
        isRunning = true
        activeRecipeID = recipe.id
        activeRecipeName = recipe.name
        statusMessage = "Starting “\(recipe.name)”…"
        stepProgress = recipe.steps.isEmpty ? nil : 0
        lastResult = nil
        errorMessage = nil

        let totalSteps = max(1, recipe.steps.count)
        let workToken = services.relaunchGate.beginIndependentWork()
        let activityID = services.activityLog.begin(
            owner: "recipes",
            title: recipe.name,
            detail: inputs.count == 1 ? "1 file" : "\(inputs.count) files"
        )

        runTask = Task { [weak self] in
            defer {
                services.relaunchGate.endIndependentWork(workToken)
                self?.isRunning = false
                self?.activeRecipeID = nil
                self?.runTask = nil
            }
            do {
                let outputDirectory = IOSRecipeExecutor.defaultOutputDirectory()
                let outcome = try await IOSRecipeExecutor.run(
                    recipe: recipe,
                    inputs: inputs,
                    outputDirectory: outputDirectory
                ) { [weak self] message in
                    Task { @MainActor in
                        self?.handleProgress(message, totalSteps: totalSteps)
                    }
                }
                self?.lastResult = outcome
                self?.statusMessage = outcome.log.joined(separator: " · ")
                self?.stepProgress = 1
                let count = outcome.outputURLs.count
                let summary = count == 1 ? "Created 1 output" : "Created \(count) outputs"
                services.activityLog.complete(id: activityID, summary: summary)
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
                services.activityLog.fail(id: activityID, errorMessage: "Cancelled")
            } catch {
                let message = error.localizedDescription
                self?.errorMessage = message
                self?.statusMessage = nil
                self?.stepProgress = nil
                services.activityLog.fail(id: activityID, errorMessage: message)
                await services.errorLog.record(source: "recipes", message: "\(recipe.name): \(message)")
            }
        }
    }

    func cancel() {
        runTask?.cancel()
    }

    func clearStatus() {
        statusMessage = nil
        errorMessage = nil
        lastResult = nil
        stepProgress = nil
        if !isRunning {
            activeRecipeName = nil
        }
    }

    func reportError(_ message: String, errorLog: DiagnosticErrorLog) {
        errorMessage = message
        statusMessage = nil
        lastResult = nil
        Task {
            await errorLog.record(source: "recipes", message: message)
        }
    }

    private func handleProgress(_ message: String, totalSteps: Int) {
        statusMessage = message
        if let stepIndex = Self.parseStepIndex(from: message) {
            stepProgress = min(max(Double(stepIndex - 1) / Double(totalSteps), 0.05), 0.95)
        }
    }

    private static func parseStepIndex(from message: String) -> Int? {
        guard message.hasPrefix("Step ") else { return nil }
        let rest = message.dropFirst(5)
        let digits = rest.prefix { $0.isNumber }
        return Int(digits)
    }
}

// MARK: - Recipe Row

private struct IOSRecipeRowView: View {
    let recipe: WorkflowRecipe
    let isActive: Bool
    let isAnyRunning: Bool
    let isPinned: Bool
    let onPickAndRun: () -> Void
    let onTogglePin: () -> Void
    let onDuplicate: () -> Void
    let onEdit: (() -> Void)?

    @Environment(\.studioDensity) private var density
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)
        VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(recipe.name)
                            .font(.headline)
                        Text(recipe.isBuiltIn ? "Built-in" : "Custom")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(recipe.isBuiltIn ? Color.secondary : Color.purple)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                recipe.isBuiltIn ? Color.secondary.opacity(0.14) : Color.purple.opacity(0.14),
                                in: .capsule
                            )
                    }
                    Text(recipe.summary.isEmpty ? recipe.pipelineSummary : recipe.summary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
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
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            isPinned
                                ? Color.purple.opacity(reduceTransparency ? 0.22 : 0.14)
                                : Color.primary.opacity(reduceTransparency ? 0.12 : 0.06),
                            in: .capsule
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isPinned ? "Unpin \(recipe.name) from Home" : "Pin \(recipe.name) to Home")
                    .accessibilityIdentifier("recipes.pin.\(recipe.id.uuidString)")

                    if isActive {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
            }

            stepChainPills

            HStack(spacing: 8) {
                Button("Run on Files…", systemImage: "play.fill", action: onPickAndRun)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(isAnyRunning)
                    .accessibilityIdentifier("recipes.run.\(recipe.id.uuidString)")

                Button("Duplicate", action: onDuplicate)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isAnyRunning)

                if let onEdit {
                    Button("Edit", action: onEdit)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isAnyRunning)
                }
            }
        }
        .padding(density.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGlassSurface(
            cornerRadius: density.cardCornerRadius,
            tint: isActive ? .purple : nil,
            interactive: true
        )
        .overlay {
            if isActive {
                shape.strokeBorder(Color.purple.opacity(reduceTransparency ? 0.8 : 0.6), lineWidth: 1.5)
            }
        }
    }

    private var stepChainPills: some View {
        IOSRecipeStepFlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
            ForEach(Array(recipe.steps.enumerated()), id: \.offset) { index, step in
                HStack(spacing: 4) {
                    if index > 0 {
                        Image(systemName: "arrow.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    HStack(spacing: 4) {
                        Image(systemName: step.systemImage)
                            .font(.caption2.weight(.semibold))
                        Text(step.title)
                            .font(.caption2.weight(.medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(step.recipeTint)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(step.recipeTint.opacity(0.14), in: .capsule)
                }
            }
        }
    }
}

// MARK: - Recipe Builder / Editor Sheet

/// Modal sheet for creating or editing a custom `WorkflowRecipe` on iOS and persisting it via `RecipeStore`.
struct IOSRecipeEditorSheet: View {
    let defaults: UserDefaults
    let initialRecipe: WorkflowRecipe?
    let onSave: (WorkflowRecipe) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var summary: String
    @State private var steps: [IOSEditableRecipeStep]
    @State private var selectedTemplate: WorkflowStepKind = .ocrPDF

    init(
        defaults: UserDefaults = .standard,
        initialRecipe: WorkflowRecipe? = nil,
        onSave: @escaping (WorkflowRecipe) -> Void
    ) {
        self.defaults = defaults
        self.initialRecipe = initialRecipe
        self.onSave = onSave
        _name = State(initialValue: initialRecipe?.name ?? "")
        _summary = State(initialValue: initialRecipe?.summary ?? "")
        _steps = State(
            initialValue: (initialRecipe?.steps ?? []).map { IOSEditableRecipeStep(kind: $0) }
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
        NavigationStack {
            Form {
                detailsSection
                addStepSection
                stepsSection
                if !previewPipelineSummary.isEmpty {
                    Section("Pipeline Preview") {
                        Text(previewPipelineSummary)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(initialRecipe == nil ? "New Recipe" : "Edit Recipe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save()
                    }
                    .disabled(!canSave)
                    .accessibilityIdentifier("recipes.editor.save")
                }
            }
        }
    }

    private var detailsSection: some View {
        Section("Details") {
            TextField("Recipe name (e.g. Client PDF Pack)", text: $name)
                .accessibilityIdentifier("recipes.editor.name")
            TextField("Short summary (optional)", text: $summary)
                .accessibilityIdentifier("recipes.editor.summary")
        }
    }

    private var addStepSection: some View {
        Section {
            Picker("Step", selection: $selectedTemplate) {
                ForEach(WorkflowStepKind.allTemplates) { template in
                    Text(template.title).tag(template)
                }
            }
            Text(selectedTemplate.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Add Step", systemImage: "plus.circle.fill") {
                steps.append(IOSEditableRecipeStep(kind: selectedTemplate))
            }
            .accessibilityIdentifier("recipes.editor.addStep")
        } header: {
            Text("Add Pipeline Step")
        }
    }

    private var stepsSection: some View {
        Section {
            if steps.isEmpty {
                Text("Add at least one step above. Steps run in order from top to bottom.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(steps) { item in
                    if let index = steps.firstIndex(where: { $0.id == item.id }) {
                        stepRow(index: index, item: item)
                    }
                }
                .onMove(perform: moveSteps)
                .onDelete(perform: deleteSteps)
            }
        } header: {
            HStack {
                Text("Steps (\(steps.count))")
                Spacer()
                if steps.count > 1 {
                    EditButton()
                        .font(.footnote)
                        .textCase(nil)
                }
            }
        }
    }

    private func stepRow(index: Int, item: IOSEditableRecipeStep) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("\(index + 1)")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(item.kind.recipeTint.gradient, in: .circle)

                Image(systemName: item.kind.systemImage)
                    .foregroundStyle(item.kind.recipeTint)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text(item.kind.title)
                        .font(.subheadline.weight(.semibold))
                    Text(item.kind.summary)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button {
                    moveStep(from: index, offset: -1)
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(index == 0)
                .accessibilityLabel("Move step up")

                Button {
                    moveStep(from: index, offset: 1)
                } label: {
                    Image(systemName: "arrow.down")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(index == steps.count - 1)
                .accessibilityLabel("Move step down")
            }

            stepOptionsView(index: index, kind: item.kind)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func stepOptionsView(index: Int, kind: WorkflowStepKind) -> some View {
        switch kind {
        case .compressPDF(let preset):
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

        case .shrinkVideo(let shortSide, let bitrateMbps):
            VStack(alignment: .leading, spacing: 6) {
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

        default:
            EmptyView()
        }
    }

    private func moveStep(from index: Int, offset: Int) {
        let target = index + offset
        guard steps.indices.contains(index), steps.indices.contains(target) else { return }
        steps.swapAt(index, target)
    }

    private func moveSteps(from source: IndexSet, to destination: Int) {
        steps.move(fromOffsets: source, toOffset: destination)
    }

    private func deleteSteps(at offsets: IndexSet) {
        steps.remove(atOffsets: offsets)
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
        RecipeStore(defaults: defaults).saveCustom(draft)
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

private struct IOSEditableRecipeStep: Identifiable {
    let id = UUID()
    var kind: WorkflowStepKind
}

// MARK: - Step Badge Flow Layout

private struct IOSRecipeStepFlowLayout: Layout {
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
    fileprivate var recipeTint: Color {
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
