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
    @State private var fileImporter = FileImporterCoordinator()
    @State private var recipes: [WorkflowRecipe] = []
    @State private var runner = IOSRecipeRunController()
    @State private var pickingFilesForRecipe: WorkflowRecipe?
    @State private var isPickingInputFiles = false
    @State private var editorDraft: IOSRecipeEditorDraft?

    private var store: RecipeStore {
        RecipeStore(defaults: shell.services.defaults)
    }

    private var builtInRecipes: [WorkflowRecipe] {
        recipes.filter(\.isBuiltIn)
    }

    private var customRecipes: [WorkflowRecipe] {
        recipes.filter { !$0.isBuiltIn }
    }

    var body: some View {
        NavigationStack {
            List {
                builtInSection
                customSection
            }
            .listStyle(.insetGrouped)
            .safeAreaInset(edge: .top, spacing: 0) {
                if runner.showsBanner {
                    statusBanner
                }
            }
            .navigationTitle("Workflow Recipes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("New", systemImage: "plus") {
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
        .onAppear {
            reloadRecipes()
        }
        .onDisappear {
            runner.cancel()
        }
        .sheet(item: $editorDraft) { draft in
            IOSRecipeEditorSheet(defaults: shell.services.defaults, initialRecipe: draft.recipe) { _ in
                reloadRecipes()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recipes.root")
    }

    // MARK: - Sections

    private var builtInSection: some View {
        Section {
            ForEach(builtInRecipes) { recipe in
                recipeRow(for: recipe)
            }
        } header: {
            Text("Built-in Recipes")
        } footer: {
            Text("Pick one or more files to run an offline pipeline. Originals are never overwritten.")
        }
    }

    private var customSection: some View {
        Section {
            if customRecipes.isEmpty {
                emptyCustomRow
            } else {
                ForEach(customRecipes) { recipe in
                    recipeRow(for: recipe)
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
        }
    }

    private func recipeRow(for recipe: WorkflowRecipe) -> some View {
        IOSRecipeRowView(
            recipe: recipe,
            isActive: runner.isRunning && runner.activeRecipeID == recipe.id,
            isAnyRunning: runner.isRunning,
            onPickAndRun: {
                pickingFilesForRecipe = recipe
                isPickingInputFiles = true
            },
            onDuplicate: {
                duplicateRecipe(recipe)
            },
            onEdit: recipe.isBuiltIn
                ? nil
                : {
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
                editorDraft = IOSRecipeEditorDraft(recipe: nil)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(runner.isRunning)
            .accessibilityIdentifier("recipes.emptyNew")
        }
        .padding(.vertical, 4)
    }

    // MARK: - Status Banner

    private var statusBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            if runner.isRunning {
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
            } else if let result = runner.lastResult, !result.outputURLs.isEmpty {
                let count = result.outputURLs.count
                let outputLabel = count == 1 ? "1 verified output" : "\(count) verified outputs"
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Finished “\(runner.activeRecipeName ?? "Recipe")” · \(outputLabel)")
                                .font(.subheadline.weight(.semibold))
                            if let detail = runner.statusMessage, !detail.isEmpty {
                                Text(detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        Spacer(minLength: 6)
                        dismissBannerButton
                    }
                    ShareLink(items: result.outputURLs) {
                        Label("Share Outputs", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .accessibilityIdentifier("recipes.shareOutputs")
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
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Divider()
        }
    }

    private var dismissBannerButton: some View {
        Button {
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

    private func startRecipe(_ recipe: WorkflowRecipe, inputs: [URL]) {
        runner.run(
            recipe: recipe,
            inputs: inputs,
            services: shell.services,
            recentOutputs: shell.recentOutputs
        )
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
    }

    private func deleteCustomRecipe(_ recipe: WorkflowRecipe) {
        store.deleteCustom(id: recipe.id)
        reloadRecipes()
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
        recentOutputs: RecentOutputsStore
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
    let onPickAndRun: () -> Void
    let onDuplicate: () -> Void
    let onEdit: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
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

                if isActive {
                    ProgressView()
                        .controlSize(.small)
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
        .padding(.vertical, 4)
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
        case .ocrPDF, .compressPDF, .mergePDFs, .imagesToPDF: .orange
        case .stripMetadata: .green
        case .shrinkVideo: .blue
        case .transcribeAudio, .convertAudio, .normalizeAudio: .teal
        case .createCleanZip: .indigo
        }
    }
}
