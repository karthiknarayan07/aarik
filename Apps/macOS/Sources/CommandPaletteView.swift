import AppCore
import AppKit
import AudioTool
import CleanerTool
import Convert
import ConvertUI
import FileLabTool
import MetadataTool
import PDFTool
import SwiftUI
import UniformTypeIdentifiers

struct CommandPaletteItem: Identifiable {
    let id: String
    let category: String
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    let run: @MainActor () -> Void
}

/// Spotlight-style `⌘K` Command Palette + Workflow Recipes launcher across all tools and app surfaces.
struct CommandPaletteView: View {
    let shell: MacShell
    @Binding var isPresented: Bool
    @State private var query = ""
    @State private var selectedIndex = 0
    @State private var showingRecipes = false
    @State private var initialRecipeID: UUID?
    @State private var cachedRecipes: [WorkflowRecipe] = []
    @FocusState private var searchFocused: Bool

    private var entries: [CommandPaletteItem] {
        var list: [CommandPaletteItem] = []

        // Core app navigation & quick actions
        list.append(
            CommandPaletteItem(
                id: "app.home", category: "Go", title: "Home", subtitle: "Open studio overview",
                systemImage: "house.fill", tint: .blue
            ) {
                isPresented = false
                shell.openPrimaryPage(.home)
            })
        list.append(
            CommandPaletteItem(
                id: "convert.photos", category: "Media", title: "Photos Library",
                subtitle: "Browse and shrink videos from Apple Photos",
                systemImage: "photo.on.rectangle.angled", tint: .blue
            ) {
                isPresented = false
                shell.openPrimaryPage(.page(.photosVideos))
            })
        list.append(
            CommandPaletteItem(
                id: "convert.local", category: "Media", title: "Local Files",
                subtitle: "Shrink and edit videos and images from Finder",
                systemImage: "folder.fill", tint: .blue
            ) {
                isPresented = false
                shell.openPrimaryPage(.page(.localFiles))
            })
        list.append(
            CommandPaletteItem(
                id: "convert.queue", category: "Media", title: "Conversion Queue",
                subtitle: "Inspect running, waiting, and completed jobs",
                systemImage: "list.bullet.rectangle", tint: .blue
            ) {
                isPresented = false
                shell.openPrimaryPage(.page(.queue))
            })
        if shell.services.assistantAvailability.isAvailable {
            list.append(
                CommandPaletteItem(
                    id: "app.ask", category: "Go", title: "Ask On-Device Assistant",
                    subtitle: "Search and organize your media with Apple Intelligence",
                    systemImage: "sparkles", tint: .purple
                ) {
                    isPresented = false
                    shell.openPrimaryPage(.ask)
                })
        }
        list.append(
            CommandPaletteItem(
                id: "app.recipes", category: "Workflows", title: "Workflow Recipes…",
                subtitle: "Run chained multi-step pipelines across tools",
                systemImage: "flowchart.fill", tint: .purple
            ) {
                initialRecipeID = nil
                showingRecipes = true
            })
        list.append(
            CommandPaletteItem(
                id: "app.dropShelf", category: "Quick Access",
                title: shell.isDropShelfVisible ? "Hide Floating Drop Shelf" : "Show Floating Drop Shelf",
                subtitle: "Toggle always-on-top shelf for dragging files (⇧⌘D)",
                systemImage: "tray.and.arrow.down.fill", tint: .blue
            ) {
                isPresented = false
                shell.toggleDropShelf()
            })
        list.append(
            CommandPaletteItem(
                id: "app.clipShrink", category: "Clipboard", title: "Shrink Clipboard Image",
                subtitle: "Optimize the current clipboard screenshot or photo",
                systemImage: "sparkles.rectangle.stack", tint: .green
            ) {
                isPresented = false
                Task { await shell.clipboardGuard.optimizeCurrentClipboard(automatic: false) }
            })
        list.append(
            CommandPaletteItem(
                id: "app.clipOCR", category: "Clipboard", title: "Extract Text from Clipboard Image",
                subtitle: "Run offline Vision OCR on the copied image",
                systemImage: "text.viewfinder", tint: .green
            ) {
                isPresented = false
                Task { await shell.clipboardGuard.extractTextToClipboard() }
            })
        list.append(
            CommandPaletteItem(
                id: "app.settings", category: "App", title: "Settings…",
                subtitle: "Configure presets, output folders, and Autopilot (⌘,)",
                systemImage: "gearshape.fill", tint: .gray
            ) {
                isPresented = false
                shell.openSettings()
            })

        // Individual Workflow Recipes searchable directly by name
        for recipe in cachedRecipes {
            list.append(
                CommandPaletteItem(
                    id: "recipe.\(recipe.id.uuidString)", category: "Recipe",
                    title: recipe.name, subtitle: recipe.summary,
                    systemImage: "flowchart", tint: .purple
                ) {
                    initialRecipeID = recipe.id
                    showingRecipes = true
                })
        }

        for action in PDFAction.allCases {
            list.append(
                CommandPaletteItem(
                    id: "pdf.\(action.id)", category: "PDF", title: action.title, subtitle: action.summary,
                    systemImage: action.systemImage, tint: .orange
                ) {
                    isPresented = false
                    shell.openTool(id: DocumentTool().id, page: action.id)
                })
        }
        for action in AudioAction.allCases {
            list.append(
                CommandPaletteItem(
                    id: "audio.\(action.id)", category: "Audio", title: action.title, subtitle: action.summary,
                    systemImage: action.systemImage, tint: .teal
                ) {
                    isPresented = false
                    shell.openTool(id: AudioTool().id, page: action.id)
                })
        }
        for action in MetadataAction.allCases {
            list.append(
                CommandPaletteItem(
                    id: "metadata.\(action.id)", category: "Privacy", title: action.title, subtitle: action.summary,
                    systemImage: action.systemImage, tint: .green
                ) {
                    isPresented = false
                    shell.openTool(id: MetadataTool().id, page: action.id)
                })
        }
        for action in CleanerAction.allCases {
            list.append(
                CommandPaletteItem(
                    id: "cleaner.\(action.id)", category: "Cleaner", title: action.title, subtitle: action.summary,
                    systemImage: action.systemImage, tint: .pink
                ) {
                    isPresented = false
                    shell.openTool(id: CleanerTool().id, page: action.id)
                })
        }
        for action in FileLabAction.allCases {
            list.append(
                CommandPaletteItem(
                    id: "filelab.\(action.id)", category: "File Lab", title: action.title, subtitle: action.summary,
                    systemImage: action.systemImage, tint: .indigo
                ) {
                    isPresented = false
                    shell.openTool(id: FileLabTool().id, page: action.id)
                })
        }
        return list
    }

    private var filtered: [CommandPaletteItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return entries }
        return entries.filter {
            $0.title.localizedCaseInsensitiveContains(trimmed)
                || $0.subtitle.localizedCaseInsensitiveContains(trimmed)
                || $0.category.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        Group {
            if showingRecipes {
                RecipesStudioView(
                    relaunchGate: shell.services.relaunchGate,
                    initialRecipeID: initialRecipeID,
                    onDismiss: { isPresented = false },
                    onBack: { showingRecipes = false }
                )
            } else {
                paletteContent
            }
        }
        .frame(width: 560, height: 440)
        .onAppear {
            cachedRecipes = RecipeStore().allRecipes()
            searchFocused = true
        }
    }

    private var paletteContent: some View {
        let items = filtered
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Jump to any tool, action, or recipe…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($searchFocused)
                    .onSubmit { runSelected(in: items) }
                Button("Esc") { isPresented = false }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(14)

            Divider()

            if items.isEmpty {
                ContentUnavailableView.search(text: query)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                let isSelected = index == selectedIndex
                                Button {
                                    item.run()
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: item.systemImage)
                                            .font(.body.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .frame(width: 28, height: 28)
                                            .background(item.tint.gradient, in: .rect(cornerRadius: 7))
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(item.title)
                                                .font(.callout.weight(.semibold))
                                                .foregroundStyle(.primary)
                                            Text(item.subtitle)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Text(item.category)
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .background(.quaternary.opacity(0.6), in: .capsule)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(
                                        isSelected ? Color.accentColor.opacity(0.16) : Color.clear,
                                        in: .rect(cornerRadius: 8)
                                    )
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                                .id(item.id)
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: selectedIndex) { _, newIndex in
                        guard items.indices.contains(newIndex) else { return }
                        proxy.scrollTo(items[newIndex].id, anchor: .center)
                    }
                }
            }
        }
        .onChange(of: query) { _, _ in selectedIndex = 0 }
        .onKeyPress(.downArrow) {
            guard !items.isEmpty else { return .ignored }
            selectedIndex = min(selectedIndex + 1, items.count - 1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            guard !items.isEmpty else { return .ignored }
            selectedIndex = max(selectedIndex - 1, 0)
            return .handled
        }
    }

    private func runSelected(in items: [CommandPaletteItem]) {
        guard !items.isEmpty else { return }
        let idx = min(max(0, selectedIndex), items.count - 1)
        items[idx].run()
    }
}

struct RecipesStudioView: View {
    let relaunchGate: RelaunchGate?
    let initialRecipeID: UUID?
    let onDismiss: @MainActor () -> Void
    let onBack: @MainActor () -> Void

    @State private var store = RecipeStore()
    @State private var recipes: [WorkflowRecipe] = []
    @State private var selectedRecipeID: UUID?
    @State private var pickedInputs: [URL] = []
    @State private var isPickingFiles = false
    @State private var isPickingOutput = false
    @State private var isRunning = false
    @State private var statusText: String?
    @State private var resultURLs: [URL] = []
    @State private var errorMessage: String?
    @State private var runTask: Task<Void, Never>?

    private var selectedRecipe: WorkflowRecipe? {
        recipes.first { $0.id == selectedRecipeID }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Back", systemImage: "chevron.left", action: onBack)
                    .buttonStyle(.borderless)
                    .disabled(isRunning)
                Spacer()
                Text("Workflow Recipes").font(.headline)
                Spacer()
                Button("Done") {
                    runTask?.cancel()
                    onDismiss()
                }
                .buttonStyle(.borderless)
            }
            .padding(12)

            Divider()

            List(recipes, selection: $selectedRecipeID) { recipe in
                VStack(alignment: .leading, spacing: 4) {
                    Text(recipe.name).font(.headline)
                    Text(recipe.summary).font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        ForEach(recipe.steps) { step in
                            Label(step.title, systemImage: step.systemImage)
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.quaternary.opacity(0.6), in: .capsule)
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                if let selectedRecipe {
                    HStack {
                        let count = pickedInputs.count
                        let filesText = count == 1 ? "1 file" : "\(count) files"
                        Text(
                            pickedInputs.isEmpty
                                ? "Choose files to run “\(selectedRecipe.name)”"
                                : "\(filesText) ready for “\(selectedRecipe.name)”"
                        )
                        .font(.callout)
                        .lineLimit(1)
                        Spacer()
                        Button("Choose Files…") { isPickingFiles = true }
                            .disabled(isRunning)
                        if isRunning {
                            Button("Cancel", role: .cancel) {
                                runTask?.cancel()
                            }
                        } else {
                            Button("Run & Save To…") { isPickingOutput = true }
                                .buttonStyle(.borderedProminent)
                                .disabled(pickedInputs.isEmpty)
                        }
                    }
                } else {
                    Text("Select a recipe above to run it on local files.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if isRunning {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(statusText ?? "Running recipe…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if let statusText {
                    Text(statusText).font(.caption).foregroundStyle(.secondary)
                }
                if let errorMessage {
                    Text(errorMessage).font(.caption).foregroundStyle(.red)
                }
                if !resultURLs.isEmpty {
                    let count = resultURLs.count
                    let outText = count == 1 ? "1 verified output" : "\(count) verified outputs"
                    HStack {
                        Label("Created \(outText).", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.caption)
                        Spacer()
                        Button("Reveal in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting(resultURLs)
                        }
                        .font(.caption)
                    }
                }
            }
            .padding(12)
        }
        .onAppear {
            recipes = store.allRecipes()
            selectedRecipeID = initialRecipeID ?? recipes.first?.id
        }
        .onDisappear {
            runTask?.cancel()
        }
        .fileImporter(isPresented: $isPickingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) {
            res in
            if case .success(let urls) = res {
                pickedInputs = urls
                resultURLs = []
                errorMessage = nil
            }
        }
        .fileImporter(isPresented: $isPickingOutput, allowedContentTypes: [.folder], allowsMultipleSelection: false) {
            res in
            guard case .success(let folders) = res, let folder = folders.first, let recipe = selectedRecipe else {
                return
            }
            runRecipe(recipe, to: folder)
        }
    }

    private func runRecipe(_ recipe: WorkflowRecipe, to folder: URL) {
        isRunning = true
        errorMessage = nil
        resultURLs = []
        statusText = "Starting “\(recipe.name)”…"
        let inputs = pickedInputs
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()
        runTask = Task {
            let scopedFolder = folder.startAccessingSecurityScopedResource()
            let scopedInputs = inputs.map { ($0, $0.startAccessingSecurityScopedResource()) }
            defer {
                if scopedFolder { folder.stopAccessingSecurityScopedResource() }
                for (url, started) in scopedInputs where started {
                    url.stopAccessingSecurityScopedResource()
                }
                if let token { gate?.endIndependentWork(token) }
            }
            do {
                let outcome = try await RecipeExecutor.run(recipe: recipe, inputs: inputs, outputDirectory: folder) {
                    msg in
                    Task { @MainActor in statusText = msg }
                }
                resultURLs = outcome.outputURLs
                statusText = outcome.log.joined(separator: " · ")
                isRunning = false
            } catch is CancellationError {
                statusText = "Recipe cancelled."
                isRunning = false
            } catch {
                errorMessage = error.localizedDescription
                isRunning = false
            }
        }
    }
}
