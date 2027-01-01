import AppCore
import AppServices
import AppUI
import AudioTool
import CleanerTool
import Convert
import FileLabTool
import Foundation
import MetadataTool
import PDFTool
import SwiftUI

/// The iOS 26 intent-first Liquid Glass root: Studio command center, flat 1-tap Tools catalog, unified Outputs
/// vault, optional Ask tab, and Search across actions, recipes, outputs, and the media library.
struct IOSRootView: View {
    @Bindable var shell: IOSShell
    @SceneStorage("rootTab") private var storedTab = ""
    @SceneStorage("openTool") private var storedTool = ""
    @AppStorage(IOSOnboarding.completedKey) private var hasOnboarded = false
    @State private var tab = IOSTab.home
    @State private var toolsPath: [ToolRoute] = []
    @State private var outputsPath: [ToolRoute] = []
    @State private var selectedCatalogSuiteID: String?
    @State private var hasRestored = false
    @State private var settingsImporter = FileImporterCoordinator()
    @State private var recipesImporter = FileImporterCoordinator()

    private var outputsBadgeCount: Int {
        let nearbyPaths = Set(
            shell.continuityDrop.receivedFiles.map {
                $0.url.standardizedFileURL.path(percentEncoded: false)
            }
        )
        let exportCount = shell.recentOutputs.entries.reduce(into: 0) { count, record in
            if record.toolID == "continuity",
                let firstPath = record.outputURLs.first?.standardizedFileURL.path(percentEncoded: false),
                nearbyPaths.contains(firstPath)
            {
                return
            }
            count += 1
        }
        return shell.continuityDrop.receivedFiles.count + exportCount
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            Tab("Studio", systemImage: "sparkles.rectangle.stack.fill", value: IOSTab.home) {
                NavigationStack {
                    IOSStudioHomeView(
                        shell: shell,
                        onOpen: open,
                        onBrowseTools: { tab = .browse }
                    )
                    .navigationTitle("Studio")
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

            Tab("Tools", systemImage: "square.grid.2x2.fill", value: IOSTab.browse) {
                NavigationStack(path: $toolsPath) {
                    IOSToolsCatalogView(
                        shell: shell,
                        selectedSuiteID: $selectedCatalogSuiteID,
                        onOpen: open
                    )
                    .routeDestinations(shell.scenes)
                }
            }

            Tab("Outputs", systemImage: "tray.full.fill", value: IOSTab.outputs) {
                NavigationStack(path: $outputsPath) {
                    IOSOutputsVaultView(shell: shell, onOpen: open)
                        .routeDestinations(shell.scenes)
                }
            }
            .badge(outputsBadgeCount)

            // Without Apple Intelligence there is no Ask tab at all; it comes back when the model becomes available.
            if shell.services.assistantAvailability.isAvailable {
                Tab("Ask", systemImage: "sparkles", value: IOSTab.ask) {
                    AssistantTabRoot(services: shell.services)
                }
            }

            Tab(value: IOSTab.search, role: .search) {
                IOSSearchTab(shell: shell, onOpen: open)
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .modifier(
            IOSJobAccessoryModifier(
                model: shell.convert,
                isHidden: isViewingQueue || shell.convert.isSelecting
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
        .sheet(
            isPresented: Binding(
                get: { shell.pendingActionLens != nil },
                set: { if !$0 { shell.pendingActionLens = nil } }
            )
        ) {
            Group {
                if let pending = shell.pendingActionLens {
                    IOSUniversalActionLensSheet(
                        pending: pending,
                        onSelect: { kind in
                            shell.executeActionLens(kind)
                        },
                        onDismiss: {
                            shell.pendingActionLens = nil
                        }
                    )
                }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .preferredColorScheme(shell.appearance.preferredColorScheme)
        }
        .sheet(isPresented: $shell.isShowingSettings) {
            IOSSettingsSheet(shell: shell) {
                shell.isShowingSettings = false
            }
            .studioFileImporterHost(settingsImporter)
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
            .onAppear {
                recipesImporter.recentOutputsProvider = shell.fileImporter.recentOutputsProvider
            }
            .studioFileImporterHost(recipesImporter)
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
        .overlay(alignment: .bottom) {
            if hasOnboarded && shouldShowActivityPill {
                StudioActivityDrawerPill(
                    model: shell.globalActivity,
                    fallbackEntry: shell.services.activityLog.activeBannerEntry,
                    onTogglePause: { shell.services.toggleQueuePaused() },
                    onOpenQueue: {
                        open(ToolRoute(toolID: shell.convert.tool.id, page: IOSPage.queue.rawValue))
                    },
                    onOpenDiagnostics: { shell.openDiagnostics() }
                )
                .padding(.horizontal, 16)
                .padding(.bottom, activityPillBottomPadding)
            }
        }
        .overlay(alignment: .top) {
            VStack(spacing: 6) {
                StudioToastOverlay(center: shell.toast)
                    .allowsHitTesting(shell.toast.currentToast?.actionLabel != nil)

                if shell.dragSession.isActive {
                    activeDragBanner
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .padding(.top, 4)
        }
        .environment(\.studioToast, shell.toast)
        .environment(\.studioChainOutput, outputChainAction)
        .environment(\.studioDragSession, shell.dragSession)
        .task {
            restore()
            routePending()
            shell.syncWorkspaceActivity()
        }
        .onOpenURL { url in
            shell.handleQuickLaunchURL(url)
        }
        .onChange(of: shell.handoff) { routePending() }
        .onChange(of: shell.routeRevision) { routePending() }
        .onChange(of: shell.workspaceActivitySnapshot) { shell.syncWorkspaceActivity() }
        .onChange(of: hasOnboarded) { routePending() }
        .onChange(of: tab) { storedTab = tab.rawValue }
        .onChange(of: shell.convert.assistant.isAvailable) {
            // The selection moves only when the tab it is on disappears.
            if tab == .ask && !shell.convert.assistant.isAvailable { tab = .home }
        }
        .onChange(of: selectedCatalogSuiteID) { _, newValue in
            storedTool = toolsPath.first?.toolID ?? newValue ?? ""
        }
        .onChange(of: toolsPath) { oldPath, newPath in
            storedTool = newPath.first?.toolID ?? selectedCatalogSuiteID ?? ""
            if newPath.count > oldPath.count, let pushed = newPath.last {
                shell.toolUsage.recordLaunch(toolID: pushed.toolID, page: pushed.page)
            }
            let remaining = Set(newPath)
            for popped in oldPath where !remaining.contains(popped) && popped.page != nil {
                shell.resetToolPage(popped)
            }
        }
        .onChange(of: outputsPath) { oldPath, newPath in
            let remaining = Set(newPath)
            for popped in oldPath where !remaining.contains(popped) && popped.page != nil {
                shell.resetToolPage(popped)
            }
        }
    }

    private var activeDragBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.draw.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.blue)
                .accessibilityHidden(true)

            Text("Drop “\(shell.dragSession.primaryFileName)” onto a highlighted tool")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)

            Button {
                StudioHaptics.selection()
                shell.dragSession.end()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel drag")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .studioGlassSurface(cornerRadius: 18, tint: .blue)
        .padding(.horizontal, 16)
    }

    private var isViewingQueue: Bool {
        tab == .browse && toolsPath.last?.page == IOSPage.queue.rawValue
    }

    private var isJobAccessoryVisible: Bool {
        shell.convert.activity.queue > 0 && !isViewingQueue && !shell.convert.isSelecting
    }

    private var hasNonQueueActivity: Bool {
        shell.globalActivity.activeTasks.contains { $0.source != StudioGlobalActivityModel.queueSource }
            || shell.services.activityLog.activeBannerEntry != nil
    }

    private var shouldShowActivityPill: Bool {
        if shell.globalActivity.isDrawerPresented || hasNonQueueActivity { return true }
        // While media queue items are pending, IOSJobAccessory (or Queue itself) surfaces live queue progress.
        if shell.convert.activity.queue > 0 { return false }
        return shell.globalActivity.shouldShowPill
    }

    private var activityPillBottomPadding: CGFloat {
        isJobAccessoryVisible ? 120 : 68
    }

    private var outputChainAction: StudioOutputChainAction {
        let shell = self.shell
        return StudioOutputChainAction { [weak shell] urls, target in
            shell?.chainOutputs(urls, to: target)
        }
    }

    /// Shows a tool's sub-item directly over the single cards catalog, or filters the catalog to that suite.
    private func open(_ route: ToolRoute) {
        selectedCatalogSuiteID = route.toolID
        if let page = route.page, !page.isEmpty {
            let targetPath = [route]
            if toolsPath != targetPath {
                toolsPath = targetPath
            }
        } else if !toolsPath.isEmpty {
            toolsPath = []
        }
        if tab != .browse {
            tab = .browse
        }
        shell.toolUsage.recordLaunch(toolID: route.toolID, page: route.page)
    }

    /// Brings a staged hand-off to the destination screen in Tools. Waits for onboarding and state restore.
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
            selectedCatalogSuiteID = storedTool
        }
    }
}

enum IOSTab: String, Hashable {
    case home, browse, outputs, ask, search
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

/// Contextual Liquid Glass sheet presented when files are imported via Studio Home, suggesting 1-tap offline actions.
private struct IOSUniversalActionLensSheet: View {
    let pending: IOSPendingActionLens
    let onSelect: (StudioLensActionKind) -> Void
    let onDismiss: () -> Void

    @Environment(\.studioDensity) private var density
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var columns: [GridItem] {
        [
            GridItem(.flexible(), spacing: density.gridSpacing),
            GridItem(.flexible(), spacing: density.gridSpacing),
        ]
    }

    private var fileNamesPreview: String {
        let names = pending.urls.map(\.lastPathComponent).filter { !$0.isEmpty }
        guard let first = names.first else {
            return "Offline · Originals stay untouched"
        }
        if names.count == 1 {
            return first
        }
        return "\(first) +\(names.count - 1) more"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: density.sectionSpacing) {
                    headerCard

                    LazyVGrid(columns: columns, spacing: density.gridSpacing) {
                        ForEach(pending.plan.suggestions) { suggestion in
                            actionTile(for: suggestion)
                        }
                    }
                }
                .padding(density.cardPadding)
                .padding(.bottom, 12)
            }
            .navigationTitle("Action Lens")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        StudioHaptics.selection()
                        onDismiss()
                    }
                    .accessibilityIdentifier("actionLens.cancel")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("actionLens.sheet")
    }

    private var headerCard: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [.blue, .indigo.opacity(0.85)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "sparkles.rectangle.stack.fill")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 40, height: 40)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(pending.plan.summary)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(fileNamesPreview)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 6)

            Text("\(pending.plan.fileCount)")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.blue)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.blue.opacity(reduceTransparency ? 0.24 : 0.14), in: Capsule())
                .accessibilityLabel("\(pending.plan.fileCount) files ready")
        }
        .padding(density.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .blue)
    }

    private func actionTile(for suggestion: StudioLensSuggestion) -> some View {
        Button {
            StudioHaptics.lightImpact()
            onSelect(suggestion.kind)
        } label: {
            VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
                Image(systemName: suggestion.systemImage)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(suggestion.tint)
                    .frame(width: 34, height: 34)
                    .background(
                        suggestion.tint.opacity(reduceTransparency ? 0.24 : 0.16),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(suggestion.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Text(suggestion.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 0)
            }
            .padding(density.cardPadding)
            .frame(maxWidth: .infinity, minHeight: density == .compact ? 108 : 120, alignment: .topLeading)
            .studioGlassSurface(
                cornerRadius: density.cardCornerRadius,
                tint: suggestion.tint,
                interactive: true
            )
            .contentShape(RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("actionLens.option.\(suggestion.kind.rawValue)")
        .accessibilityLabel(suggestion.title)
        .accessibilityHint(suggestion.subtitle)
    }
}

/// Unified Search across all 40+ offline actions, Workflow Recipes, Recent Outputs, and the media library.
private struct IOSSearchTab: View {
    let shell: IOSShell
    let onOpen: (ToolRoute) -> Void

    @Environment(\.studioDensity) private var density
    @State private var query = ""

    private struct SearchActionItem: Identifiable, Sendable {
        let id: String
        let suiteTitle: String
        let title: String
        let subtitle: String
        let systemImage: String
        let tint: Color
        let route: ToolRoute
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var allActions: [SearchActionItem] {
        shell.visibleScenes.flatMap { actions(for: $0) }
    }

    private var matchingActions: [SearchActionItem] {
        guard !trimmedQuery.isEmpty else { return [] }
        let matched = allActions.filter { item in
            item.title.localizedCaseInsensitiveContains(trimmedQuery)
                || item.subtitle.localizedCaseInsensitiveContains(trimmedQuery)
                || item.suiteTitle.localizedCaseInsensitiveContains(trimmedQuery)
        }
        let normalized = CommandBarQueryMemory.normalized(trimmedQuery)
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

    private var matchingRecipes: [WorkflowRecipe] {
        guard !trimmedQuery.isEmpty else { return [] }
        let store = RecipeStore(defaults: shell.services.defaults)
        return store.allRecipes().filter { recipe in
            recipe.name.localizedCaseInsensitiveContains(trimmedQuery)
                || recipe.summary.localizedCaseInsensitiveContains(trimmedQuery)
                || recipe.pipelineSummary.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    private var matchingOutputs: [RecentOutputRecord] {
        guard !trimmedQuery.isEmpty else { return [] }
        return shell.recentOutputs.entries.filter { record in
            if record.actionTitle.localizedCaseInsensitiveContains(trimmedQuery)
                || record.toolID.localizedCaseInsensitiveContains(trimmedQuery)
            {
                return true
            }
            return record.outputURLs.contains { url in
                url.lastPathComponent.localizedCaseInsensitiveContains(trimmedQuery)
            }
        }
    }

    private var hasStudioMatches: Bool {
        !matchingActions.isEmpty || !matchingRecipes.isEmpty || !matchingOutputs.isEmpty
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if hasStudioMatches {
                    studioMatchesTray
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
            .searchable(text: $query, prompt: "Search actions, recipes, outputs & library")
            .routeDestinations(shell.scenes)
        }
    }

    private var studioMatchesTray: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !matchingActions.isEmpty {
                searchTrayHeader("Actions", count: matchingActions.count)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(matchingActions.prefix(16)) { item in
                            NavigationLink(value: item.route) {
                                HStack(spacing: 8) {
                                    Image(systemName: item.systemImage)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(item.tint)
                                        .accessibilityHidden(true)

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(item.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)

                                        Text(item.suiteTitle)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .studioGlassSurface(cornerRadius: 16, tint: item.tint, interactive: true)
                            }
                            .buttonStyle(.plain)
                            .simultaneousGesture(
                                TapGesture().onEnded {
                                    StudioHaptics.selection()
                                    shell.queryMemory.record(query: query, id: item.id)
                                }
                            )
                            .accessibilityIdentifier("search.action.\(item.id)")
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 2)
                }
            }

            if !matchingRecipes.isEmpty {
                searchTrayHeader("Recipes", count: matchingRecipes.count)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(matchingRecipes.prefix(8)) { recipe in
                            Button {
                                StudioHaptics.selection()
                                shell.openRecipes()
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "flowchart")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.purple)
                                        .accessibilityHidden(true)

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(recipe.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)

                                        Text("\(recipe.steps.count) steps")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .studioGlassSurface(cornerRadius: 16, tint: .purple, interactive: true)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("search.recipe.\(recipe.id.uuidString)")
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 2)
                }
            }

            if !matchingOutputs.isEmpty {
                searchTrayHeader("Recent Outputs", count: matchingOutputs.count)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(matchingOutputs.prefix(8)) { record in
                            searchOutputCard(for: record)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    private func searchTrayHeader(_ title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            Text("\(count)")
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(.quaternary.opacity(0.65), in: Capsule())

            Spacer()
        }
        .padding(.horizontal)
    }

    private func searchOutputCard(for record: RecentOutputRecord) -> some View {
        let existing = shell.recentOutputs.existingURLs(for: record)
        let tint = IOSTint.color(for: record.toolID)
        let primaryName = existing.first?.lastPathComponent
            ?? record.outputURLs.first?.lastPathComponent
            ?? record.actionTitle
        let hasTool = shell.visibleScenes.contains(where: { $0.id == record.toolID })

        return HStack(spacing: 8) {
            Button {
                guard hasTool else { return }
                StudioHaptics.selection()
                onOpen(ToolRoute(toolID: record.toolID))
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: existing.isEmpty ? "doc.questionmark" : "doc.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(existing.isEmpty ? Color.secondary : tint)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(primaryName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Text(
                            record.bytesSaved > 0
                                ? "Saved \(ByteFormat.string(record.bytesSaved))"
                                : record.actionTitle
                        )
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(!hasTool)

            if let first = existing.first {
                ShareLink(items: existing) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .accessibilityLabel("Share \(first.lastPathComponent)")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: density == .compact ? 220 : 250, alignment: .leading)
        .studioGlassSurface(cornerRadius: 16, tint: existing.isEmpty ? nil : tint, interactive: true)
        .onDrag {
            guard let first = existing.first else { return NSItemProvider() }
            shell.dragSession.begin(urls: existing)
            return DragOut.itemProvider(for: first)
        }
    }

    private func actions(for scene: AnyIOSToolScene) -> [SearchActionItem] {
        let suiteID = scene.id
        let suiteTitle = scene.tool.title

        if suiteID == shell.convert.tool.id {
            return [
                SearchActionItem(
                    id: "\(suiteID).\(IOSPage.photos.rawValue)",
                    suiteTitle: suiteTitle,
                    title: IOSPage.photos.title,
                    subtitle: "Browse 4K videos and photos from your library",
                    systemImage: IOSPage.photos.systemImage,
                    tint: .blue,
                    route: ToolRoute(toolID: suiteID, page: IOSPage.photos.rawValue)
                ),
                SearchActionItem(
                    id: "\(suiteID).\(IOSPage.files.rawValue)",
                    suiteTitle: suiteTitle,
                    title: IOSPage.files.title,
                    subtitle: "Pick local videos and images straight from Files",
                    systemImage: IOSPage.files.systemImage,
                    tint: .cyan,
                    route: ToolRoute(toolID: suiteID, page: IOSPage.files.rawValue)
                ),
                SearchActionItem(
                    id: "\(suiteID).\(IOSPage.queue.rawValue)",
                    suiteTitle: suiteTitle,
                    title: IOSPage.queue.title,
                    subtitle: "Inspect, pause, and run queued media jobs offline",
                    systemImage: IOSPage.queue.systemImage,
                    tint: .indigo,
                    route: ToolRoute(toolID: suiteID, page: IOSPage.queue.rawValue)
                ),
                SearchActionItem(
                    id: "\(suiteID).\(IOSPage.completed.rawValue)",
                    suiteTitle: suiteTitle,
                    title: IOSPage.completed.title,
                    subtitle: "Review finished media jobs and storage saved",
                    systemImage: IOSPage.completed.systemImage,
                    tint: .green,
                    route: ToolRoute(toolID: suiteID, page: IOSPage.completed.rawValue)
                ),
            ]
        }

        if suiteID == DocumentTool().id {
            let scan = SearchActionItem(
                id: "\(suiteID).scan",
                suiteTitle: suiteTitle,
                title: "Scan Document",
                subtitle: "Capture paper pages into a crisp PDF",
                systemImage: "doc.viewfinder",
                tint: .orange,
                route: ToolRoute(toolID: suiteID, page: "scan")
            )
            let items = PDFAction.allCases.map { action in
                SearchActionItem(
                    id: "\(suiteID).\(action.id)",
                    suiteTitle: suiteTitle,
                    title: action.title,
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: color(for: action.tint),
                    route: ToolRoute(toolID: suiteID, page: action.id)
                )
            }
            return [scan] + items
        }

        if suiteID == FileLabTool().id {
            return FileLabAction.allCases.map { action in
                SearchActionItem(
                    id: "\(suiteID).\(action.id)",
                    suiteTitle: suiteTitle,
                    title: action.title,
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: action.color,
                    route: ToolRoute(toolID: suiteID, page: action.id)
                )
            }
        }

        if suiteID == CleanerTool().id {
            return CleanerAction.allCases.map { action in
                SearchActionItem(
                    id: "\(suiteID).\(action.id)",
                    suiteTitle: suiteTitle,
                    title: action.title,
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: action.color,
                    route: ToolRoute(toolID: suiteID, page: action.id)
                )
            }
        }

        if suiteID == MetadataTool().id {
            return MetadataAction.allCases.map { action in
                SearchActionItem(
                    id: "\(suiteID).\(action.id)",
                    suiteTitle: suiteTitle,
                    title: action.title,
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: action.color,
                    route: ToolRoute(toolID: suiteID, page: action.id)
                )
            }
        }

        if suiteID == AudioTool().id {
            return AudioAction.allCases.map { action in
                SearchActionItem(
                    id: "\(suiteID).\(action.id)",
                    suiteTitle: suiteTitle,
                    title: action.title,
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: color(for: action.tint),
                    route: ToolRoute(toolID: suiteID, page: action.id)
                )
            }
        }

        return [
            SearchActionItem(
                id: suiteID,
                suiteTitle: suiteTitle,
                title: suiteTitle,
                subtitle: IOSTint.subtitle(for: suiteID),
                systemImage: scene.tool.systemImage,
                tint: IOSTint.color(for: suiteID),
                route: ToolRoute(toolID: suiteID)
            )
        ]
    }

    private func color(for tint: SidebarTint) -> Color {
        switch tint {
        case .blue: .blue
        case .green: .green
        case .orange: .orange
        case .red: .red
        case .purple: .purple
        case .pink: .pink
        case .teal: .teal
        case .indigo: .indigo
        case .yellow: .yellow
        case .gray: .gray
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

/// Hardware keyboard shortcuts for iPadOS and iOS external keyboards (`⌘1–⌘5`, `⌘,`, `⌘O`, `⌥⌘P`, `⌘F`).
private struct IOSKeyboardShortcutsOverlay: View {
    let shell: IOSShell
    @Binding var tab: IOSTab
    let onTriggerQuickImport: () -> Void

    var body: some View {
        ZStack {
            Button("Studio") { tab = .home }
                .keyboardShortcut("1", modifiers: .command)
            Button("Tools") { tab = .browse }
                .keyboardShortcut("2", modifiers: .command)
            Button("Outputs") { tab = .outputs }
                .keyboardShortcut("3", modifiers: .command)
            if shell.services.assistantAvailability.isAvailable {
                Button("Ask") { tab = .ask }
                    .keyboardShortcut("4", modifiers: .command)
                Button("Search") { tab = .search }
                    .keyboardShortcut("5", modifiers: .command)
            } else {
                Button("Search") { tab = .search }
                    .keyboardShortcut("4", modifiers: .command)
            }
            Button("Find") { tab = .search }
                .keyboardShortcut("f", modifiers: .command)
            Button("Settings") { shell.openSettings() }
                .keyboardShortcut(",", modifiers: .command)
            Button("Import Files") { onTriggerQuickImport() }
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
