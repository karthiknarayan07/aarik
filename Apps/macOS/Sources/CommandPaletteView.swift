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

struct CommandPaletteItem: Identifiable {
    let id: String
    let category: String
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    let run: @MainActor () -> Void
}

private let commandPaletteScrollSpace = "commandPaletteScroll"

/// Spotlight-style `⌘K` Command Palette + Workflow Recipes launcher across all tools and app surfaces.
struct CommandPaletteView: View {
    let shell: MacShell
    @Binding var isPresented: Bool
    @State private var query = ""
    @State private var selectedIndex = 0
    @State private var cachedRecipes: [WorkflowRecipe] = []
    @State private var scrollViewportHeight: CGFloat = 0
    @State private var rowFrames: [String: CGRect] = [:]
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
                id: "app.recipes", category: "Workflows", title: "Workflow Recipes Studio…",
                subtitle: "Run, build, and share multi-step pipelines across tools (⇧⌘R)",
                systemImage: "flowchart.fill", tint: .purple
            ) {
                isPresented = false
                shell.openRecipesStudio()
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
                id: "app.instantHUD", category: "Quick Access",
                title: "Instant Action HUD…",
                subtitle: "Convert images, compress PDFs, or scrub files without opening the main window (⇧⌘E)",
                systemImage: "bolt.fill", tint: .orange
            ) {
                isPresented = false
                shell.toggleInstantHUD()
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
                subtitle: "Configure presets, global shortcut, output folders, and Autopilot (⌘,)",
                systemImage: "gearshape.fill", tint: .gray
            ) {
                isPresented = false
                shell.openSettings()
            })
        list.append(
            CommandPaletteItem(
                id: "app.shortcuts", category: "App", title: "Keyboard Shortcuts…",
                subtitle: "View all global and window shortcuts (⌘/)",
                systemImage: "keyboard", tint: .gray
            ) {
                isPresented = false
                shell.openKeyboardShortcuts()
            })
        list.append(
            CommandPaletteItem(
                id: "app.continuityDrop", category: "App", title: "Continuity Drop…",
                subtitle: "Send or receive verified files with nearby Mac, iPhone, or iPad offline",
                systemImage: "antenna.radiowaves.left.and.right", tint: .teal
            ) {
                isPresented = false
                shell.openContinuityDrop()
            })

        // Individual Workflow Recipes searchable directly by name
        for recipe in cachedRecipes {
            list.append(
                CommandPaletteItem(
                    id: "recipe.\(recipe.id.uuidString)", category: "Recipe",
                    title: recipe.name, subtitle: recipe.summary,
                    systemImage: "flowchart", tint: .purple
                ) {
                    isPresented = false
                    shell.openRecipesStudio()
                })
        }

        if shell.toolAvailability.isEnabled(DocumentTool().id) {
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
        }
        if shell.toolAvailability.isEnabled(AudioTool().id) {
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
        }
        if shell.toolAvailability.isEnabled(MetadataTool().id) {
            for action in MetadataAction.allCases {
                list.append(
                    CommandPaletteItem(
                        id: "metadata.\(action.id)", category: "Privacy", title: action.title,
                        subtitle: action.summary,
                        systemImage: action.systemImage, tint: .green
                    ) {
                        isPresented = false
                        shell.openTool(id: MetadataTool().id, page: action.id)
                    })
            }
        }
        if shell.toolAvailability.isEnabled(CleanerTool().id) {
            for action in CleanerAction.allCases {
                list.append(
                    CommandPaletteItem(
                        id: "cleaner.\(action.id)", category: "Cleaner", title: action.title,
                        subtitle: action.summary,
                        systemImage: action.systemImage, tint: .pink
                    ) {
                        isPresented = false
                        shell.openTool(id: CleanerTool().id, page: action.id)
                    })
            }
        }
        if shell.toolAvailability.isEnabled(FileLabTool().id) {
            for action in FileLabAction.allCases {
                list.append(
                    CommandPaletteItem(
                        id: "filelab.\(action.id)", category: "File Lab", title: action.title,
                        subtitle: action.summary,
                        systemImage: action.systemImage, tint: .indigo
                    ) {
                        isPresented = false
                        shell.openTool(id: FileLabTool().id, page: action.id)
                    })
            }
        }
        return list
    }

    private var filtered: [CommandPaletteItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return entries }
        let matched = entries.filter {
            $0.title.localizedCaseInsensitiveContains(trimmed)
                || $0.subtitle.localizedCaseInsensitiveContains(trimmed)
                || $0.category.localizedCaseInsensitiveContains(trimmed)
        }
        let normalized = CommandBarQueryMemory.normalized(trimmed)
        guard !normalized.isEmpty else { return matched }
        return matched.enumerated().sorted { lhs, rhs in
            let leftBoost = shell.queryMemory.boost(normalizedQuery: normalized, id: lhs.element.id)
            let rightBoost = shell.queryMemory.boost(normalizedQuery: normalized, id: rhs.element.id)
            if leftBoost != rightBoost {
                return leftBoost > rightBoost
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    var body: some View {
        paletteContent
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
                                    execute(item)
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
                                .onGeometryChange(for: CGRect.self) { geometry in
                                    geometry.frame(in: .named(commandPaletteScrollSpace))
                                } action: { newFrame in
                                    rowFrames[item.id] = newFrame
                                }
                                .onDisappear {
                                    rowFrames.removeValue(forKey: item.id)
                                }
                            }
                        }
                        .padding(8)
                    }
                    .coordinateSpace(.named(commandPaletteScrollSpace))
                    .onGeometryChange(for: CGRect.self) { geometry in
                        geometry.frame(in: .local)
                    } action: { newFrame in
                        scrollViewportHeight = newFrame.height
                    }
                    .onChange(of: selectedIndex) { oldIndex, newIndex in
                        guard items.indices.contains(newIndex) else { return }
                        scrollRowIntoViewIfNeeded(
                            proxy: proxy,
                            itemID: items[newIndex].id,
                            movingDown: newIndex >= oldIndex
                        )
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

    private func scrollRowIntoViewIfNeeded(proxy: ScrollViewProxy, itemID: String, movingDown: Bool) {
        guard scrollViewportHeight > 0 else { return }
        guard let rowFrame = rowFrames[itemID] else {
            proxy.scrollTo(itemID, anchor: movingDown ? .bottom : .top)
            return
        }
        if rowFrame.minY < 0 {
            proxy.scrollTo(itemID, anchor: .top)
        } else if rowFrame.maxY > scrollViewportHeight {
            proxy.scrollTo(itemID, anchor: .bottom)
        }
    }

    private func runSelected(in items: [CommandPaletteItem]) {
        guard !items.isEmpty else { return }
        let idx = min(max(0, selectedIndex), items.count - 1)
        execute(items[idx])
    }

    private func execute(_ item: CommandPaletteItem) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            shell.queryMemory.record(query: trimmed, id: item.id)
        }
        item.run()
    }
}
