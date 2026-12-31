import AppCore
import AppServices
import AppUI
import Convert
import SwiftUI
import UniformTypeIdentifiers

/// The iOS root: one native tab bar (Liquid Glass) with Home, Browse, Ask and Search. The tab bar folds away as a
/// list scrolls, and an accessory over it shows the job converting now. The shell knows only `Tool` and
/// `IOSToolScene` (ADR 0006): a tool fills Home with its numbers, is opened from a card in Browse (pushed on the
/// Browse tab's stack, with no tab bar of its own) and answers Search. The tab and the open tool are kept in
/// `SceneStorage`, so a relaunch lands in the same place, and a first launch shows the short onboarding once.
struct IOSRootView: View {
    @Bindable var shell: IOSShell
    @SceneStorage("rootTab") private var storedTab = ""
    @SceneStorage("openTool") private var storedTool = ""
    @AppStorage(IOSOnboarding.completedKey) private var hasOnboarded = false
    @State private var tab = IOSTab.home
    @State private var toolsPath: [ToolRoute] = []
    @State private var hasRestored = false

    private var tabs: some View {
        TabView(selection: $tab) {
            Tab("Home", systemImage: "house.fill", value: IOSTab.home) {
                NavigationStack {
                    IOSStudioHomeView(shell: shell, onOpen: open)
                        .navigationTitle("Home")
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button {
                                    shell.openSettings()
                                } label: {
                                    Label("Settings", systemImage: "gearshape")
                                }
                                .accessibilityIdentifier("home.settings")
                            }
                            ToolbarItem(placement: .topBarTrailing) {
                                Button {
                                    StudioHaptics.selection()
                                    shell.openContinuityDrop()
                                } label: {
                                    Label("Continuity Drop", systemImage: "antenna.radiowaves.left.and.right")
                                }
                                .accessibilityIdentifier("home.continuityDrop")
                            }
                        }
                }
            }
            Tab("Browse", systemImage: "square.grid.2x2.fill", value: IOSTab.browse) {
                NavigationStack(path: $toolsPath) {
                    IOSToolsGrid(shell: shell, onOpen: open)
                        .routeDestinations(shell.scenes)
                }
            }
            // Without Apple Intelligence there is no Ask tab at all; it comes back when the model becomes available.
            if shell.services.assistantAvailability.isAvailable {
                Tab("Ask", systemImage: "sparkles", value: IOSTab.ask) {
                    AssistantTabRoot(services: shell.services)
                }
            }
            Tab(value: IOSTab.search, role: .search) {
                IOSSearchTab(shell: shell)
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .modifier(
            IOSJobAccessoryModifier(
                model: shell.convert,
                isHidden: (tab == .browse && toolsPath.last?.page == IOSPage.queue.rawValue)
                    || shell.convert.isSelecting
            ) {
                open(ToolRoute(toolID: shell.convert.tool.id, page: IOSPage.queue.rawValue))
            }
        )
        .environment(\.openToolRoute) { open($0) }
        .sensoryFeedback(.success, trigger: shell.convert.activity.completed)
        .sensoryFeedback(trigger: shell.convert.queuePause.automatic) { old, new in
            new != nil && old != new ? .warning : nil
        }
    }

    /// The first launch shows the introduction in place of the tabs (a cover over charts that are still loading
    /// would resize them under their feet); afterwards the tabs.
    var body: some View {
        Group {
            if hasOnboarded {
                tabs.accessibilityIdentifier("root")
            } else {
                // A container, so the identifier names the screen and doesn't replace its buttons' own.
                IOSOnboardingView(shell: shell) {
                    hasOnboarded = true
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("root")
            }
        }
        .animation(.smooth, value: hasOnboarded)
        .preferredColorScheme(shell.appearance.preferredColorScheme)
        .environment(\.studioDensity, shell.density)
        .studioFileImporterHost(shell.fileImporter)
        .modifier(SheetsModifier(scenes: shell.scenes))
        .background {
            IOSKeyboardShortcutsOverlay(
                shell: shell,
                tab: $tab,
                onTriggerQuickImport: { tab = .browse }
            )
        }
        .sheet(isPresented: $shell.isShowingSettings) {
            IOSSettingsSheet(shell: shell) {
                shell.isShowingSettings = false
            }
            .preferredColorScheme(shell.appearance.preferredColorScheme)
        }
        .sheet(isPresented: $shell.isShowingWhatsNew) {
            IOSWhatsNewView {
                shell.isShowingWhatsNew = false
            }
            .preferredColorScheme(shell.appearance.preferredColorScheme)
        }
        .sheet(isPresented: $shell.isShowingRecipes) {
            IOSRecipesView(shell: shell) {
                shell.isShowingRecipes = false
            }
            .preferredColorScheme(shell.appearance.preferredColorScheme)
        }
        .sheet(isPresented: $shell.isShowingDiagnostics) {
            DiagnosticsConsoleView(
                errorLog: shell.services.errorLog,
                activityLog: shell.services.activityLog,
                buildReport: { redact in
                    await shell.buildDiagnosticsReport(redactUserPaths: redact)
                }
            ) {
                shell.isShowingDiagnostics = false
            }
            .preferredColorScheme(shell.appearance.preferredColorScheme)
        }
        .sheet(isPresented: $shell.isShowingContinuityDrop) {
            NavigationStack {
                LocalContinuityDropView(model: shell.continuityDrop) {
                    shell.isShowingContinuityDrop = false
                }
                .navigationTitle("Continuity Drop")
                .navigationBarTitleDisplayMode(.inline)
            }
            .preferredColorScheme(shell.appearance.preferredColorScheme)
        }
        .overlay(alignment: .top) {
            StudioActivityDrawerPill(
                model: shell.globalActivity,
                fallbackEntry: shell.services.activityLog.activeBannerEntry,
                onTogglePause: { shell.services.toggleQueuePaused() },
                onOpenQueue: {
                    open(ToolRoute(toolID: shell.convert.tool.id, page: IOSPage.queue.rawValue))
                },
                onOpenDiagnostics: { shell.openDiagnostics() }
            )
            .padding(.top, 8)
            .padding(.horizontal, 16)
        }
        .overlay(alignment: .top) {
            StudioToastOverlay(center: shell.toast)
                .allowsHitTesting(shell.toast.currentToast?.actionLabel != nil)
        }
        .environment(\.studioToast, shell.toast)
        .environment(\.studioChainOutput, outputChainAction)
        .task {
            restore()
            routePending()
        }
        .onOpenURL { url in
            shell.handleQuickLaunchURL(url)
        }
        .onChange(of: shell.handoff) { routePending() }
        .onChange(of: hasOnboarded) { routePending() }
        .onChange(of: tab) { storedTab = tab.rawValue }
        .onChange(of: shell.convert.assistant.isAvailable) {
            // The selection moves only when the tab it is on disappears.
            if tab == .ask && !shell.convert.assistant.isAvailable { tab = .home }
        }
        .onChange(of: toolsPath) { oldPath, newPath in
            storedTool = newPath.first?.toolID ?? ""
            if newPath.count > oldPath.count, let pushed = newPath.last {
                shell.toolUsage.recordLaunch(toolID: pushed.toolID, page: pushed.page)
            }
        }
    }

    private var outputChainAction: StudioOutputChainAction {
        let shell = self.shell
        return StudioOutputChainAction { [weak shell] urls, target in
            shell?.chainOutputs(urls, to: target)
        }
    }

    /// Shows a tool's home or page in the Browse tab, whichever tab asked.
    private func open(_ route: ToolRoute) {
        let home = ToolRoute(toolID: route.toolID)
        toolsPath = route.page == nil ? [home] : [home, route]
        tab = .browse
        shell.toolUsage.recordLaunch(toolID: route.toolID, page: route.page)
    }

    /// Brings a staged hand-off to Convert's Queue (Browse tab, Convert pushed, Queue on top). It waits for the
    /// onboarding to finish and for the restored tab and stack, which would otherwise replace it on a cold launch.
    private func routePending() {
        if let route = shell.handoff.take(hasOnboarded: hasOnboarded, hasRestored: hasRestored) { open(route) }
    }

    private func restore() {
        guard !hasRestored else { return }
        hasRestored = true
        if let restored = IOSTab(rawValue: storedTab),
            restored != .ask || shell.services.assistantAvailability.isAvailable
        {
            tab = restored
        }
        #if DEBUG
            // The demo launch (a scripted assistant, for screenshots) opens on Ask.
            if CommandLine.arguments.contains("-AssistantDemo") { tab = .ask }
        #endif
        if shell.visibleScenes.contains(where: { $0.id == storedTool }) {
            toolsPath = [ToolRoute(toolID: storedTool)]
        }
    }
}

enum IOSTab: String, Hashable {
    case home, browse, ask, search
}

/// The Browse tab: a launchpad with recent quick-jump pills, pinned-first Bento tool cards, and universal file import.
private struct IOSToolsGrid: View {
    let shell: IOSShell
    let onOpen: (ToolRoute) -> Void
    @Environment(\.studioDensity) private var density
    @State private var isImporterPresented = false

    private var orderedScenes: [AnyIOSToolScene] {
        let active = shell.visibleScenes
        let byID = Dictionary(uniqueKeysWithValues: active.map { ($0.id, $0) })
        return shell.toolUsage.orderedToolIDs(from: active.map(\.id)).compactMap { byID[$0] }
    }

    private var recentPills: [(entry: ToolLaunchRecord, scene: AnyIOSToolScene)] {
        let byID = Dictionary(uniqueKeysWithValues: shell.visibleScenes.map { ($0.id, $0) })
        return shell.toolUsage.recentEntries.prefix(6).compactMap { entry in
            guard let scene = byID[entry.toolID] else { return nil }
            return (entry, scene)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: density.sectionSpacing) {
                if !recentPills.isEmpty {
                    recentBar
                }
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 155), spacing: density.gridSpacing)],
                    spacing: density.gridSpacing
                ) {
                    ForEach(orderedScenes) { scene in
                        toolCard(for: scene)
                    }
                }
                if !shell.recentOutputs.entries.isEmpty {
                    recentOutputsSection
                }
            }
            .padding(density.cardPadding)
        }
        .navigationTitle("Browse")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    shell.openSettings()
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                .accessibilityIdentifier("browse.settings")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    shell.openRecipes()
                } label: {
                    Label("Recipes", systemImage: "flowchart")
                }
                .accessibilityIdentifier("browse.recipes")

                Button {
                    shell.openContinuityDrop()
                } label: {
                    Label("Continuity Drop", systemImage: "antenna.radiowaves.left.and.right")
                }
                .accessibilityIdentifier("browse.continuityDrop")

                Button {
                    isImporterPresented = true
                } label: {
                    Label("Import", systemImage: "plus.circle.fill")
                }
                .accessibilityIdentifier("browse.quickImport")
            }
        }
        .studioFileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: [.movie, .image, .pdf, .audio],
            allowsMultipleSelection: true
        ) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            Task { await shell.routeImportedFiles(urls) }
        }
    }

    private var recentBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recent")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(recentPills, id: \.entry.id) { item in
                        let route = ToolRoute(toolID: item.entry.toolID, page: item.entry.page)
                        Button {
                            StudioHaptics.selection()
                            onOpen(route)
                        } label: {
                            Label(
                                recentTitle(for: item.entry, scene: item.scene),
                                systemImage: item.scene.tool.systemImage
                            )
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, density.rowVerticalPadding + 2)
                            .studioGlassSurface(
                                cornerRadius: 18,
                                tint: IOSTint.color(for: item.scene.id),
                                interactive: true
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("recent.\(item.entry.id)")
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func toolCard(for scene: AnyIOSToolScene) -> some View {
        let isPinned = shell.toolUsage.isPinned(scene.id)
        let badge =
            scene.id == shell.convert.tool.id && shell.convert.activity.queue > 0
            ? "\(shell.convert.activity.queue)"
            : nil
        return NavigationLink(value: ToolRoute(toolID: scene.id)) {
            StudioBentoCard(
                title: scene.tool.title,
                subtitle: IOSTint.subtitle(for: scene.id),
                systemImage: scene.tool.systemImage,
                tint: IOSTint.color(for: scene.id),
                badge: badge,
                isPinned: isPinned
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                StudioHaptics.selection()
                onOpen(ToolRoute(toolID: scene.id))
            } label: {
                Label("Open", systemImage: "arrow.up.right.square")
            }
            Button {
                StudioHaptics.selection()
                shell.toolUsage.togglePin(toolID: scene.id)
            } label: {
                Label(
                    isPinned ? "Unpin" : "Pin to Top",
                    systemImage: isPinned ? "pin.slash" : "pin"
                )
            }
        }
        .accessibilityIdentifier("tool.\(scene.id)")
        .accessibilityLabel(scene.tool.title)
    }

    private func recentTitle(for entry: ToolLaunchRecord, scene: AnyIOSToolScene) -> String {
        guard let page = entry.page, !page.isEmpty else { return scene.tool.title }
        return "\(scene.tool.title) · \(page.localizedCapitalized)"
    }

    private var recentOutputsSection: some View {
        let items = Array(shell.recentOutputs.entries.prefix(4))
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Recent Outputs")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Clear") {
                    shell.recentOutputs.clear()
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)

            VStack(spacing: density == .compact ? 6 : 8) {
                ForEach(items) { record in
                    let existing = shell.recentOutputs.existingURLs(for: record)
                    HStack(spacing: 12) {
                        Image(systemName: existing.isEmpty ? "doc.questionmark" : "doc.fill")
                            .font(.body)
                            .foregroundStyle(
                                existing.isEmpty ? Color.secondary : IOSTint.color(for: record.toolID)
                            )
                            .frame(width: 28, height: 28)
                            .background(
                                IOSTint.color(for: record.toolID).opacity(0.14), in: .circle
                            )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.actionTitle)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                            Text(
                                record.bytesSaved > 0
                                    ? "Saved \(ByteFormat.string(record.bytesSaved))"
                                    : "\(record.outputPaths.count) file(s)"
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        if let first = existing.first {
                            ShareLink(items: existing) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.subheadline.weight(.medium))
                            }
                            .accessibilityLabel("Share \(first.lastPathComponent)")
                        } else {
                            Text("Moved")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.horizontal, density.cardPadding - 2)
                    .padding(.vertical, density.rowVerticalPadding + 2)
                    .studioGlassSurface(cornerRadius: density.cardCornerRadius)
                }
            }
        }
    }
}

/// System tints and concise descriptions per tool, aligned with the Mac sidebar and free of hash collisions.
enum IOSTint {
    static func color(for id: String) -> Color {
        switch id {
        case "pdf": .orange
        case "audio": .teal
        case "metadata": .green
        case "cleaner": .pink
        case "filelab": .indigo
        default: .blue
        }
    }

    static func subtitle(for id: String) -> String {
        switch id {
        case "pdf": "Merge, organize, OCR & compare"
        case "audio": "Transcribe, trim & export audio"
        case "metadata": "Audit, scrub & batch rename"
        case "cleaner": "Storage audit, diff & duplicates"
        case "filelab": "Image studio, archives & utilities"
        default: "Video & photo media optimization"
        }
    }
}

/// Search across every enabled tool and the primary library; a result pushes in the Search tab's own stack.
private struct IOSSearchTab: View {
    let shell: IOSShell
    @State private var query = ""

    private var matchingTools: [AnyIOSToolScene] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let matched = shell.visibleScenes.filter { $0.tool.title.localizedCaseInsensitiveContains(trimmed) }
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
        NavigationStack {
            VStack(spacing: 0) {
                if !matchingTools.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(matchingTools) { scene in
                                NavigationLink(value: ToolRoute(toolID: scene.id)) {
                                    Label(scene.tool.title, systemImage: scene.tool.systemImage)
                                        .font(.callout.weight(.semibold))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(IOSTint.color(for: scene.id).opacity(0.16), in: .capsule)
                                }
                                .buttonStyle(.plain)
                                .simultaneousGesture(
                                    TapGesture().onEnded {
                                        shell.queryMemory.record(query: query, id: scene.id)
                                    }
                                )
                            }
                        }
                        .padding(.horizontal)
                        .padding(.vertical, 8)
                    }
                }
                Group {
                    if let scene = shell.scenes.first {
                        scene.search(query: query)
                    } else {
                        ContentUnavailableView.search(text: query)
                    }
                }
            }
            .navigationTitle("Search")
            .searchable(text: $query, prompt: "Search tools and library")
            .routeDestinations(shell.scenes)
        }
    }
}

extension View {
    /// Pushes a tool's home or page for a `ToolRoute`.
    fileprivate func routeDestinations(_ scenes: [AnyIOSToolScene]) -> some View {
        navigationDestination(for: ToolRoute.self) { route in
            if let scene = scenes.first(where: { $0.id == route.toolID }) {
                scene.destination(page: route.page)
            }
        }
    }
}

/// Every tool's sheets, importers and alerts, around the whole root, so none is dismissed by choosing another tab.
private struct SheetsModifier: ViewModifier {
    let scenes: [AnyIOSToolScene]

    func body(content: Content) -> some View {
        scenes.reduce(AnyView(content)) { $1.sheets(around: $0) }
    }
}

/// Hardware keyboard shortcuts for iPadOS and iOS external keyboards (`⌘1–⌘4`, `⌘,`, `⌘O`, `⌥⌘P`, `⌘F`).
private struct IOSKeyboardShortcutsOverlay: View {
    let shell: IOSShell
    @Binding var tab: IOSTab
    let onTriggerQuickImport: () -> Void

    var body: some View {
        ZStack {
            Button("Home") { tab = .home }
                .keyboardShortcut("1", modifiers: .command)
            Button("Browse") { tab = .browse }
                .keyboardShortcut("2", modifiers: .command)
            if shell.services.assistantAvailability.isAvailable {
                Button("Ask") { tab = .ask }
                    .keyboardShortcut("3", modifiers: .command)
            }
            Button("Search") { tab = .search }
                .keyboardShortcut("4", modifiers: .command)
            Button("Find") { tab = .search }
                .keyboardShortcut("f", modifiers: .command)
            Button("Settings") { shell.openSettings() }
                .keyboardShortcut(",", modifiers: .command)
            Button("Browse Files") { onTriggerQuickImport() }
                .keyboardShortcut("o", modifiers: .command)
            Button("Workflow Recipes") { shell.openRecipes() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Button("Pause or Resume Queue") { shell.services.toggleQueuePaused() }
                .keyboardShortcut("p", modifiers: [.command, .option])
        }
        .labelsHidden()
        .frame(width: 0, height: 0)
        .opacity(0.001)
        .accessibilityHidden(true)
    }
}
