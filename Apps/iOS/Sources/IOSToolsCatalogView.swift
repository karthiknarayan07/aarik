import AppCore
import AudioTool
import CleanerTool
import Convert
import FileLabTool
import Foundation
import MetadataTool
import PDFTool
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Intent-first iOS 26 flat 1-tap tool catalog: sticky Liquid Glass suite strip, instant inline filter,
/// pinned suite quick-access pills, and direct adaptive 2-column Bento action cards across every enabled suite.
struct IOSToolsCatalogView: View {
    @Bindable var shell: IOSShell
    let onOpen: (ToolRoute) -> Void

    @Environment(\.studioDensity) private var density
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Namespace private var suiteStripNamespace

    @State private var selectedSuiteID: String?
    @State private var searchText = ""
    @State private var isImporterPresented = false

    private struct CatalogAction: Identifiable, Sendable {
        let id: String
        let suiteID: String
        let suiteTitle: String
        let route: ToolRoute
        let title: String
        let subtitle: String
        let systemImage: String
        let tint: Color
        let badge: String?
        let isPinned: Bool
    }

    private struct CatalogSuiteGroup: Identifiable {
        let scene: AnyIOSToolScene
        let actions: [CatalogAction]
        var id: String { scene.id }
    }

    private var orderedScenes: [AnyIOSToolScene] {
        let active = shell.visibleScenes
        let byID = Dictionary(uniqueKeysWithValues: active.map { ($0.id, $0) })
        return shell.toolUsage.orderedToolIDs(from: active.map(\.id)).compactMap { byID[$0] }
    }

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var suiteGroups: [CatalogSuiteGroup] {
        orderedScenes.map { scene in
            CatalogSuiteGroup(scene: scene, actions: actions(for: scene))
        }
    }

    private var filteredActions: [CatalogAction] {
        let scoped: [CatalogAction]
        if let selectedSuiteID {
            scoped = suiteGroups.first(where: { $0.id == selectedSuiteID })?.actions ?? []
        } else {
            scoped = suiteGroups.flatMap(\.actions)
        }
        guard !trimmedQuery.isEmpty else { return scoped }
        return scoped.filter { action in
            action.title.localizedCaseInsensitiveContains(trimmedQuery)
                || action.subtitle.localizedCaseInsensitiveContains(trimmedQuery)
                || action.suiteTitle.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    private var gridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 158), spacing: density.gridSpacing)]
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: density.sectionSpacing, pinnedViews: [.sectionHeaders]) {
                Section {
                    VStack(alignment: .leading, spacing: density.sectionSpacing) {
                        filterBar

                        if selectedSuiteID == nil && trimmedQuery.isEmpty {
                            pinnedSuitesStrip
                            groupedCatalogSections
                        } else if filteredActions.isEmpty {
                            emptyFilterState
                        } else {
                            flatFilteredSection
                        }
                    }
                    .padding(.horizontal, density.cardPadding)
                    .padding(.bottom, 24)
                } header: {
                    stickySuiteStrip
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84), value: selectedSuiteID)
            .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: trimmedQuery)
        }
        .navigationTitle("Tools")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    StudioHaptics.selection()
                    shell.openSettings()
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                .accessibilityIdentifier("browse.settings")
            }

            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    StudioHaptics.selection()
                    shell.openRecipes()
                } label: {
                    Label("Recipes", systemImage: "flowchart")
                }
                .accessibilityIdentifier("browse.recipes")

                Button {
                    StudioHaptics.selection()
                    shell.openContinuityDrop()
                } label: {
                    Label("Continuity Drop", systemImage: "antenna.radiowaves.left.and.right")
                }
                .accessibilityIdentifier("browse.continuityDrop")

                Button {
                    StudioHaptics.lightImpact()
                    isImporterPresented = true
                } label: {
                    Label("Import", systemImage: "plus.circle.fill")
                }
                .accessibilityIdentifier("browse.quickImport")
            }
        }
        .studioFileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: [.movie, .image, .pdf, .audio, .data],
            allowsMultipleSelection: true
        ) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            Task { await shell.routeImportedFiles(urls) }
        }
        .onChange(of: shell.visibleScenes.map(\.id)) { _, enabledIDs in
            if let selectedSuiteID, !enabledIDs.contains(selectedSuiteID) {
                self.selectedSuiteID = nil
            }
        }
    }

    // MARK: - Sticky Liquid Glass Suite Strip

    private var stickySuiteStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    suiteStripPill(
                        id: nil,
                        title: "All",
                        systemImage: "square.grid.2x2.fill",
                        tint: .accentColor
                    )
                    .id("catalog.strip.all")

                    ForEach(orderedScenes) { scene in
                        suiteStripPill(
                            id: scene.id,
                            title: scene.tool.title,
                            systemImage: scene.tool.systemImage,
                            tint: IOSTint.color(for: scene.id)
                        )
                        .id("catalog.strip.\(scene.id)")
                    }
                }
                .padding(.horizontal, density.cardPadding - 4)
                .padding(.vertical, density.rowVerticalPadding)
            }
            .studioGlassSurface(cornerRadius: density.cardCornerRadius)
            .padding(.horizontal, density.cardPadding)
            .padding(.top, 4)
            .padding(.bottom, 6)
            .background {
                Rectangle()
                    .fill(
                        reduceTransparency
                            ? Color(uiColor: .systemBackground)
                            : Color(uiColor: .systemBackground).opacity(0.76)
                    )
            }
            .onChange(of: selectedSuiteID) { _, newValue in
                let targetID = newValue.map { "catalog.strip.\($0)" } ?? "catalog.strip.all"
                if reduceMotion {
                    proxy.scrollTo(targetID, anchor: .center)
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.84)) {
                        proxy.scrollTo(targetID, anchor: .center)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func suiteStripPill(
        id: String?,
        title: String,
        systemImage: String,
        tint: Color
    ) -> some View {
        let isSelected = selectedSuiteID == id
        Button {
            selectSuite(id)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isSelected ? tint : .secondary)
                    .accessibilityHidden(true)

                Text(title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, density.rowVerticalPadding + 1)
            .background {
                if isSelected {
                    Capsule()
                        .fill(tint.opacity(reduceTransparency ? 0.24 : 0.16))
                        .overlay {
                            Capsule().strokeBorder(tint.opacity(0.42), lineWidth: 1)
                        }
                        .matchedGeometryEffect(id: "catalog.suite.active", in: suiteStripNamespace)
                }
            }
        }
        .buttonStyle(.plain)
        .contentShape(Capsule())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(id.map { "catalog.suite.\($0)" } ?? "catalog.suite.all")
    }

    private func selectSuite(_ id: String?) {
        StudioHaptics.selection()
        if reduceMotion {
            selectedSuiteID = id
        } else {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                selectedSuiteID = id
            }
        }
    }

    // MARK: - Instant Inline Filter Bar

    private var filterBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField("Filter 40+ offline actions…", text: $searchText)
                .textFieldStyle(.plain)
                .font(.subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("catalog.filterField")

            if !searchText.isEmpty {
                Button {
                    StudioHaptics.selection()
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear filter")
                .accessibilityIdentifier("catalog.filterClear")
            }
        }
        .padding(.horizontal, density.cardPadding - 2)
        .padding(.vertical, density.rowVerticalPadding + 4)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    // MARK: - Quick-Access Pinned Suite Pills

    private var pinnedSuitesStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Suites")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Spacer()
                Text("\(orderedScenes.count)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(.quaternary.opacity(0.65), in: Capsule())
            }
            .padding(.horizontal, 2)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(orderedScenes) { scene in
                        pinnedSuitePill(for: scene)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func pinnedSuitePill(for scene: AnyIOSToolScene) -> some View {
        let isPinned = shell.toolUsage.isPinned(scene.id)
        let tint = IOSTint.color(for: scene.id)
        let queueBadge =
            scene.id == shell.convert.tool.id && shell.convert.activity.queue > 0
            ? "\(shell.convert.activity.queue)"
            : nil

        return Button {
            StudioHaptics.selection()
            onOpen(ToolRoute(toolID: scene.id))
        } label: {
            HStack(spacing: 7) {
                Image(systemName: scene.tool.systemImage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)

                Text(scene.tool.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if let queueBadge {
                    Text(queueBadge)
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(tint, in: Capsule())
                }

                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, density == .compact ? 11 : 13)
            .padding(.vertical, density == .compact ? 7 : 9)
            .studioGlassSurface(cornerRadius: 20, tint: tint, interactive: true)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                StudioHaptics.selection()
                onOpen(ToolRoute(toolID: scene.id))
            } label: {
                Label("Open Suite", systemImage: "arrow.up.right.square")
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

    // MARK: - 1-Tap Direct Action Grids

    private var groupedCatalogSections: some View {
        VStack(alignment: .leading, spacing: density.sectionSpacing + 4) {
            ForEach(suiteGroups) { group in
                VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
                    suiteSectionHeader(for: group)

                    LazyVGrid(columns: gridColumns, spacing: density.gridSpacing) {
                        ForEach(group.actions) { action in
                            actionCard(for: action)
                        }
                    }
                }
            }
        }
    }

    private func suiteSectionHeader(for group: CatalogSuiteGroup) -> some View {
        let tint = IOSTint.color(for: group.scene.id)
        return HStack(spacing: 8) {
            Image(systemName: group.scene.tool.systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)

            Text(group.scene.tool.title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            Text("\(group.actions.count)")
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(tint.opacity(0.14), in: Capsule())

            Spacer(minLength: 4)

            Button {
                StudioHaptics.selection()
                onOpen(ToolRoute(toolID: group.scene.id))
            } label: {
                Text("Overview")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 2)
    }

    private var flatFilteredSection: some View {
        let activeSuite = selectedSuiteID.flatMap { id in
            orderedScenes.first(where: { $0.id == id })
        }
        let headerTitle = activeSuite?.tool.title ?? "Matching Actions"

        return VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
            HStack(spacing: 8) {
                Text(headerTitle)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)

                Text("\(filteredActions.count)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(.quaternary.opacity(0.65), in: Capsule())

                Spacer()
            }
            .padding(.horizontal, 2)

            LazyVGrid(columns: gridColumns, spacing: density.gridSpacing) {
                ForEach(filteredActions) { action in
                    actionCard(for: action)
                }
            }
        }
    }

    private func actionCard(for action: CatalogAction) -> some View {
        Button {
            StudioHaptics.selection()
            onOpen(action.route)
        } label: {
            StudioBentoCard(
                title: action.title,
                subtitle: action.subtitle,
                systemImage: action.systemImage,
                tint: action.tint,
                badge: action.badge,
                isPinned: action.isPinned
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("catalog.action.\(action.route.toolID).\(action.route.page ?? "home")")
        .accessibilityLabel("\(action.title), \(action.suiteTitle)")
    }

    private var emptyFilterState: some View {
        VStack(spacing: 12) {
            ContentUnavailableView {
                Label("No Matching Actions", systemImage: "magnifyingglass")
            } description: {
                Text("Try another keyword or switch back to All suites.")
            } actions: {
                Button("Reset Filter") {
                    StudioHaptics.selection()
                    searchText = ""
                    selectedSuiteID = nil
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    // MARK: - Action Catalog Builders

    private func actions(for scene: AnyIOSToolScene) -> [CatalogAction] {
        let suiteID = scene.id
        let suiteTitle = scene.tool.title
        let isPinned = shell.toolUsage.isPinned(suiteID)

        if suiteID == shell.convert.tool.id {
            let queueCount = shell.convert.activity.queue
            return [
                CatalogAction(
                    id: "\(suiteID).\(IOSPage.photos.rawValue)",
                    suiteID: suiteID,
                    suiteTitle: suiteTitle,
                    route: ToolRoute(toolID: suiteID, page: IOSPage.photos.rawValue),
                    title: IOSPage.photos.title,
                    subtitle: "Browse 4K videos and photos from your Photos library",
                    systemImage: IOSPage.photos.systemImage,
                    tint: .blue,
                    badge: nil,
                    isPinned: isPinned
                ),
                CatalogAction(
                    id: "\(suiteID).\(IOSPage.files.rawValue)",
                    suiteID: suiteID,
                    suiteTitle: suiteTitle,
                    route: ToolRoute(toolID: suiteID, page: IOSPage.files.rawValue),
                    title: IOSPage.files.title,
                    subtitle: "Pick local videos and images straight from Files",
                    systemImage: IOSPage.files.systemImage,
                    tint: .cyan,
                    badge: nil,
                    isPinned: isPinned
                ),
                CatalogAction(
                    id: "\(suiteID).\(IOSPage.queue.rawValue)",
                    suiteID: suiteID,
                    suiteTitle: suiteTitle,
                    route: ToolRoute(toolID: suiteID, page: IOSPage.queue.rawValue),
                    title: IOSPage.queue.title,
                    subtitle: "Inspect, pause, and run queued media jobs offline",
                    systemImage: IOSPage.queue.systemImage,
                    tint: .indigo,
                    badge: queueCount > 0 ? "\(queueCount)" : nil,
                    isPinned: isPinned
                ),
            ]
        }

        if suiteID == DocumentTool().id {
            let scanAction = CatalogAction(
                id: "\(suiteID).scan",
                suiteID: suiteID,
                suiteTitle: suiteTitle,
                route: ToolRoute(toolID: suiteID, page: "scan"),
                title: "Scan Document",
                subtitle: "Capture paper pages into a crisp PDF with your camera",
                systemImage: "doc.viewfinder",
                tint: .orange,
                badge: "CAMERA",
                isPinned: isPinned
            )
            let pdfActions = PDFAction.allCases.map { action in
                CatalogAction(
                    id: "\(suiteID).\(action.id)",
                    suiteID: suiteID,
                    suiteTitle: suiteTitle,
                    route: ToolRoute(toolID: suiteID, page: action.id),
                    title: action.title,
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: color(for: action.tint),
                    badge: nil,
                    isPinned: false
                )
            }
            return [scanAction] + pdfActions
        }

        if suiteID == FileLabTool().id {
            return FileLabAction.allCases.map { action in
                CatalogAction(
                    id: "\(suiteID).\(action.id)",
                    suiteID: suiteID,
                    suiteTitle: suiteTitle,
                    route: ToolRoute(toolID: suiteID, page: action.id),
                    title: action.title,
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: action.color,
                    badge: nil,
                    isPinned: false
                )
            }
        }

        if suiteID == CleanerTool().id {
            return CleanerAction.allCases.map { action in
                CatalogAction(
                    id: "\(suiteID).\(action.id)",
                    suiteID: suiteID,
                    suiteTitle: suiteTitle,
                    route: ToolRoute(toolID: suiteID, page: action.id),
                    title: action.title,
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: action.color,
                    badge: nil,
                    isPinned: false
                )
            }
        }

        if suiteID == MetadataTool().id {
            return MetadataAction.allCases.map { action in
                CatalogAction(
                    id: "\(suiteID).\(action.id)",
                    suiteID: suiteID,
                    suiteTitle: suiteTitle,
                    route: ToolRoute(toolID: suiteID, page: action.id),
                    title: action.title,
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: action.color,
                    badge: nil,
                    isPinned: false
                )
            }
        }

        if suiteID == AudioTool().id {
            return AudioAction.allCases.map { action in
                CatalogAction(
                    id: "\(suiteID).\(action.id)",
                    suiteID: suiteID,
                    suiteTitle: suiteTitle,
                    route: ToolRoute(toolID: suiteID, page: action.id),
                    title: action.title,
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: color(for: action.tint),
                    badge: nil,
                    isPinned: false
                )
            }
        }

        return [
            CatalogAction(
                id: suiteID,
                suiteID: suiteID,
                suiteTitle: suiteTitle,
                route: ToolRoute(toolID: suiteID),
                title: suiteTitle,
                subtitle: IOSTint.subtitle(for: suiteID),
                systemImage: scene.tool.systemImage,
                tint: IOSTint.color(for: suiteID),
                badge: nil,
                isPinned: isPinned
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
