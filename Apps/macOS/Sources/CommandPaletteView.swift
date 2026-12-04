import AppCore
import AppKit
import AudioTool
import CleanerTool
import ConvertUI
import FileLabTool
import MetadataTool
import PDFTool
import SwiftUI
import UniformTypeIdentifiers

struct CommandPaletteItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    let run: @MainActor () -> Void
}

/// Spotlight-style `⌘K` Command Palette + Workflow Recipes launcher across all 6 suites.
struct CommandPaletteView: View {
    let shell: MacShell
    @Binding var isPresented: Bool
    @State private var query = ""
    @State private var showingRecipes = false
    @FocusState private var searchFocused: Bool

    private var entries: [CommandPaletteItem] {
        var list: [CommandPaletteItem] = []

        list.append(
            CommandPaletteItem(
                id: "app.recipes",
                title: "Workflow Recipes…",
                subtitle: "Run or build multi-step pipelines across tools",
                systemImage: "flowchart.fill",
                tint: .purple
            ) {
                showingRecipes = true
            }
        )
        list.append(
            CommandPaletteItem(
                id: "app.dropShelf",
                title: "Toggle Floating Drop Shelf",
                subtitle: "Open always-on-top shelf for dragging files",
                systemImage: "tray.and.arrow.down.fill",
                tint: .blue
            ) {
                isPresented = false
                shell.toggleDropShelf()
            }
        )

        for action in PDFAction.allCases {
            list.append(
                CommandPaletteItem(
                    id: "pdf.\(action.id)",
                    title: "PDF: \(action.title)",
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: .orange
                ) {
                    isPresented = false
                    shell.requestedToolRoute = MacToolRoute(toolID: DocumentTool().id, page: action.id)
                }
            )
        }
        for action in AudioAction.allCases {
            list.append(
                CommandPaletteItem(
                    id: "audio.\(action.id)",
                    title: "Audio: \(action.title)",
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: .teal
                ) {
                    isPresented = false
                    shell.requestedToolRoute = MacToolRoute(toolID: AudioTool().id, page: action.id)
                }
            )
        }
        for action in MetadataAction.allCases {
            list.append(
                CommandPaletteItem(
                    id: "metadata.\(action.id)",
                    title: "Privacy & Files: \(action.title)",
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: .green
                ) {
                    isPresented = false
                    shell.requestedToolRoute = MacToolRoute(toolID: MetadataTool().id, page: action.id)
                }
            )
        }
        for action in CleanerAction.allCases {
            list.append(
                CommandPaletteItem(
                    id: "cleaner.\(action.id)",
                    title: "Clean & Dedupe: \(action.title)",
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: .pink
                ) {
                    isPresented = false
                    shell.requestedToolRoute = MacToolRoute(toolID: CleanerTool().id, page: action.id)
                }
            )
        }
        for action in FileLabAction.allCases {
            list.append(
                CommandPaletteItem(
                    id: "filelab.\(action.id)",
                    title: "File & Dev Lab: \(action.title)",
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: .indigo
                ) {
                    isPresented = false
                    shell.requestedToolRoute = MacToolRoute(toolID: FileLabTool().id, page: action.id)
                }
            )
        }
        return list
    }

    private var filtered: [CommandPaletteItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return entries }
        return entries.filter {
            $0.title.localizedCaseInsensitiveContains(trimmed)
                || $0.subtitle.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        Group {
            if showingRecipes {
                RecipesStudioView(onDismiss: { isPresented = false }, onBack: { showingRecipes = false })
            } else {
                paletteContent
            }
        }
        .frame(width: 560, height: 420)
    }

    private var paletteContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Jump to any tool, action, or workflow…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($searchFocused)
                    .onSubmit {
                        filtered.first?.run()
                    }
                Button("Esc") { isPresented = false }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(14)

            Divider()

            List(filtered) { item in
                Button {
                    item.run()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: item.systemImage)
                            .foregroundStyle(item.tint)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.headline)
                            Text(item.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
        }
        .onAppear { searchFocused = true }
    }
}

struct RecipesStudioView: View {
    let onDismiss: () -> Void
    let onBack: () -> Void

    @State private var store = RecipeStore()
    @State private var recipes: [WorkflowRecipe] = []
    @State private var selectedRecipe: WorkflowRecipe?
    @State private var pickedInputs: [URL] = []
    @State private var isPickingFiles = false
    @State private var isPickingOutput = false
    @State private var isRunning = false
    @State private var statusText: String?
    @State private var resultURLs: [URL] = []
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Back", systemImage: "chevron.left", action: onBack)
                    .buttonStyle(.borderless)
                Spacer()
                Text("Workflow Recipes").font(.headline)
                Spacer()
                Button("Done", action: onDismiss)
                    .buttonStyle(.borderless)
            }
            .padding(12)

            Divider()

            List(recipes, selection: $selectedRecipe.mapID) { recipe in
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
                        Text(
                            pickedInputs.isEmpty
                                ? "Choose files to run “\(selectedRecipe.name)”"
                                : "\(pickedInputs.count) file(s) ready for “\(selectedRecipe.name)”"
                        )
                        .font(.callout)
                        Spacer()
                        Button("Choose Files…") { isPickingFiles = true }
                        Button("Run & Save To…") { isPickingOutput = true }
                            .buttonStyle(.borderedProminent)
                            .disabled(pickedInputs.isEmpty || isRunning)
                    }
                } else {
                    Text("Select a recipe above to run it on local files.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if let statusText {
                    Text(statusText).font(.caption).foregroundStyle(.secondary)
                }
                if let errorMessage {
                    Text(errorMessage).font(.caption).foregroundStyle(.red)
                }
                if !resultURLs.isEmpty {
                    HStack {
                        Label("Created \(resultURLs.count) verified output(s).", systemImage: "checkmark.circle.fill")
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
            selectedRecipe = recipes.first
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
        let inputs = pickedInputs
        Task {
            let scoped = folder.startAccessingSecurityScopedResource()
            defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
            do {
                let outcome = try await RecipeExecutor.run(recipe: recipe, inputs: inputs, outputDirectory: folder) {
                    msg in
                    Task { @MainActor in statusText = msg }
                }
                await MainActor.run {
                    resultURLs = outcome.outputURLs
                    statusText = outcome.log.joined(separator: " · ")
                    isRunning = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isRunning = false
                }
            }
        }
    }
}

extension Binding where Value == WorkflowRecipe? {
    fileprivate var mapID: Binding<UUID?> {
        Binding<UUID?>(
            get: { wrappedValue?.id },
            set: { newID in
                if let newID {
                    wrappedValue = RecipeStore().allRecipes().first { $0.id == newID }
                } else {
                    wrappedValue = nil
                }
            }
        )
    }
}
