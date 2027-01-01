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
    @Binding var selectedSuiteID: String?
    let onOpen: (ToolRoute) -> Void

    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Namespace private var suiteStripNamespace

    @State private var searchText = ""
    @State private var isImporterPresented = false
    @State private var targetedActionID: String?
    @State private var targetedSuiteID: String?
    @State private var targetedFavoriteID: String?

    private struct CatalogAction: Identifiable, Sendable {
        let id: String
        let suiteID: String
        let suiteTitle: String
        let route: ToolRoute
        let title: String
        let subtitle: String
        let systemImage: String
        let tint: Color
        let sidebarTint: SidebarTint
        let badge: String?
        let isPinned: Bool
        let keywords: [String]
        let searchIndex: String

        init(
            id: String,
            suiteID: String,
            suiteTitle: String,
            route: ToolRoute,
            title: String,
            subtitle: String,
            systemImage: String,
            tint: Color,
            sidebarTint: SidebarTint,
            badge: String?,
            isPinned: Bool,
            keywords: [String] = []
        ) {
            self.id = id
            self.suiteID = suiteID
            self.suiteTitle = suiteTitle
            self.route = route
            self.title = title
            self.subtitle = subtitle
            self.systemImage = systemImage
            self.tint = tint
            self.sidebarTint = sidebarTint
            self.badge = badge
            self.isPinned = isPinned
            self.keywords = keywords
            let parts = [title, subtitle, suiteTitle, route.page ?? ""] + keywords
            self.searchIndex = parts.joined(separator: " ").lowercased()
        }
    }

    private struct CatalogSuiteGroup: Identifiable {
        let id: String
        let scene: AnyIOSToolScene
        let actions: [CatalogAction]
    }

    private var orderedScenes: [AnyIOSToolScene] {
        let active = shell.visibleScenes
        let byID = Dictionary(uniqueKeysWithValues: active.map { ($0.id, $0) })
        return shell.toolUsage.orderedToolIDs(from: active.map(\.id)).compactMap { byID[$0] }
    }

    private var visiblePinnedFavorites: [StudioSavedPreset] {
        let enabledIDs = Set(shell.visibleScenes.map(\.id))
        return shell.presetFavorites.pinnedPresets.filter { preset in
            enabledIDs.contains(shell.route(for: preset).toolID)
        }
    }

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var suiteGroups: [CatalogSuiteGroup] {
        orderedScenes.map { scene in
            CatalogSuiteGroup(id: scene.id, scene: scene, actions: actions(for: scene))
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
        let tokens =
            trimmedQuery
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard !tokens.isEmpty else { return scoped }
        return scoped.filter { action in
            tokens.allSatisfy { action.searchIndex.contains($0) }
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
                            if !visiblePinnedFavorites.isEmpty {
                                pinnedFavoritesSection
                            }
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
            .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: visiblePinnedFavorites.map(\.id))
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
                        tint: .accentColor,
                        isSupportedForDrag: true
                    )
                    .id("catalog.strip.all")

                    ForEach(orderedScenes) { scene in
                        suiteStripPill(
                            id: scene.id,
                            title: scene.tool.title,
                            systemImage: scene.tool.systemImage,
                            tint: IOSTint.color(for: scene.id),
                            isSupportedForDrag: suiteSupportsDrag(scene)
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
        tint: Color,
        isSupportedForDrag: Bool
    ) -> some View {
        let isSelected = selectedSuiteID == id
        let dragActive = shell.dragSession.isActive
        let pillKey = id ?? "all"
        let isTargeted = targetedSuiteID == pillKey && isSupportedForDrag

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
                } else if isTargeted {
                    Capsule()
                        .fill(tint.opacity(0.18))
                        .overlay {
                            Capsule().strokeBorder(tint, lineWidth: 1.5)
                        }
                }
            }
        }
        .buttonStyle(.plain)
        .contentShape(Capsule())
        .saturation(dragActive && !isSupportedForDrag ? 0 : 1)
        .opacity(dragActive && !isSupportedForDrag ? 0.35 : 1)
        .dropDestination(for: URL.self) { items, _ in
            targetedSuiteID = nil
            guard let id else { return false }
            return shell.deliverDroppedFiles(resolvedDropURLs(from: items), to: ToolRoute(toolID: id))
        } isTargeted: { targeted in
            if targeted {
                shell.dragSession.touch()
                if isSupportedForDrag {
                    targetedSuiteID = pillKey
                    if selectedSuiteID != id {
                        selectSuite(id)
                    }
                }
            } else if targetedSuiteID == pillKey {
                targetedSuiteID = nil
            }
        }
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

    private func resolvedDropURLs(from urls: [URL]) -> [URL] {
        let active = shell.dragSession.activeURLs
        if urls.count == 1, active.count > 1, let first = urls.first, active.contains(first) {
            return active
        }
        return urls
    }

    private func suiteSupportsDrag(_ scene: AnyIOSToolScene) -> Bool {
        guard shell.dragSession.isActive else { return true }
        let pages = actions(for: scene).map(\.route.page)
        return StudioToolInputCompatibility.supportsAny(
            urls: shell.dragSession.activeURLs,
            toolID: scene.id,
            pages: pages
        )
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

    // MARK: - Pinned Favorites Section

    private var pinnedFavoritesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "star.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.yellow)
                    .accessibilityHidden(true)

                Text("Pinned Favorites")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)

                Spacer()

                Text("\(visiblePinnedFavorites.count)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(.quaternary.opacity(0.65), in: Capsule())
            }
            .padding(.horizontal, 2)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: density.gridSpacing) {
                    ForEach(visiblePinnedFavorites) { preset in
                        pinnedFavoriteCard(for: preset)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func pinnedFavoriteCard(for preset: StudioSavedPreset) -> some View {
        let tint = color(for: preset.tint)
        let route = shell.route(for: preset)
        let dragActive = shell.dragSession.isActive
        let isSupportedForDrag =
            !dragActive
            || StudioToolInputCompatibility.supports(
                urls: shell.dragSession.activeURLs,
                toolID: route.toolID,
                page: route.page
            )
        let isTargeted = targetedFavoriteID == preset.id && isSupportedForDrag

        return Button {
            StudioHaptics.selection()
            shell.openPreset(preset)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: preset.systemImage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(
                        tint.opacity(reduceTransparency ? 0.24 : 0.15),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(preset.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if !preset.subtitle.isEmpty {
                        Text(preset.subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, density == .compact ? 10 : 12)
            .padding(.vertical, density == .compact ? 8 : 10)
            .frame(maxWidth: 224, alignment: .leading)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: tint, interactive: true)
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)
                        .strokeBorder(tint, lineWidth: 2)
                } else if dragActive && isSupportedForDrag {
                    RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)
                        .strokeBorder(
                            tint.opacity(0.45),
                            style: StrokeStyle(lineWidth: 1.25, dash: [5, 4])
                        )
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .saturation(dragActive && !isSupportedForDrag ? 0 : 1)
        .opacity(dragActive && !isSupportedForDrag ? 0.32 : 1)
        .dropDestination(for: URL.self) { items, _ in
            targetedFavoriteID = nil
            return shell.deliverDroppedFiles(resolvedDropURLs(from: items), to: route)
        } isTargeted: { targeted in
            if targeted {
                shell.dragSession.touch()
                targetedFavoriteID = isSupportedForDrag ? preset.id : nil
            } else if targetedFavoriteID == preset.id {
                targetedFavoriteID = nil
            }
        }
        .contextMenu {
            Button {
                StudioHaptics.selection()
                shell.openPreset(preset)
            } label: {
                Label("Open", systemImage: "arrow.up.right.square")
            }

            Button {
                StudioHaptics.selection()
                shell.presetFavorites.togglePin(id: preset.id)
                studioToast?.show("Unpinned from Studio Home", systemImage: "star.slash", tint: .secondary)
            } label: {
                Label("Unpin from Studio Home", systemImage: "star.slash")
            }
        }
        .accessibilityIdentifier("catalog.favorite.\(preset.id)")
        .accessibilityLabel(preset.title)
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
        let dragActive = shell.dragSession.isActive
        let isSupportedForDrag = suiteSupportsDrag(scene)
        let isTargeted = targetedSuiteID == "pinned.\(scene.id)" && isSupportedForDrag
        let queueBadge =
            scene.id == shell.convert.tool.id && shell.convert.activity.queue > 0
            ? "\(shell.convert.activity.queue)"
            : nil

        return Button {
            selectSuite(scene.id)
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
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(tint, lineWidth: 2)
                } else if dragActive && isSupportedForDrag {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(tint.opacity(0.42), lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .saturation(dragActive && !isSupportedForDrag ? 0 : 1)
        .opacity(dragActive && !isSupportedForDrag ? 0.35 : 1)
        .dropDestination(for: URL.self) { items, _ in
            targetedSuiteID = nil
            return shell.deliverDroppedFiles(resolvedDropURLs(from: items), to: ToolRoute(toolID: scene.id))
        } isTargeted: { targeted in
            let key = "pinned.\(scene.id)"
            if targeted {
                shell.dragSession.touch()
                if isSupportedForDrag {
                    targetedSuiteID = key
                }
            } else if targetedSuiteID == key {
                targetedSuiteID = nil
            }
        }
        .contextMenu {
            Button {
                selectSuite(scene.id)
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
                selectSuite(group.scene.id)
            } label: {
                Text("Show Only")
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
        let isFavorited = isActionFavorited(action)
        let iconSize: CGFloat = density == .compact ? 32 : 38
        let iconCornerRadius: CGFloat = density == .compact ? 9 : 11
        let dragActive = shell.dragSession.isActive
        let isSupportedForDrag =
            !dragActive
            || StudioToolInputCompatibility.supports(
                urls: shell.dragSession.activeURLs,
                toolID: action.route.toolID,
                page: action.route.page
            )
        let isCardTargeted = targetedActionID == action.id && isSupportedForDrag

        return Button {
            StudioHaptics.selection()
            onOpen(action.route)
        } label: {
            VStack(alignment: .leading, spacing: density == .compact ? 8 : 11) {
                HStack(alignment: .top, spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: iconCornerRadius, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [action.tint, action.tint.opacity(0.74)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        Image(systemName: action.systemImage)
                            .font(.system(size: density == .compact ? 14 : 17, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: iconSize, height: iconSize)
                    .accessibilityHidden(true)

                    Spacer(minLength: 4)

                    if let badge = action.badge, !badge.isEmpty {
                        Text(badge)
                            .font(.caption2.monospaced().weight(.medium))
                            .foregroundStyle(action.tint)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                action.tint.opacity(reduceTransparency ? 0.24 : 0.14),
                                in: Capsule()
                            )
                    }

                    Color.clear
                        .frame(width: 26, height: 26)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(action.title)
                        .font(density == .compact ? .subheadline.weight(.semibold) : .headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(action.subtitle)
                        .font(density == .compact ? .caption : .subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(density.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: action.tint, interactive: true)
            .overlay {
                if isCardTargeted {
                    RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)
                        .strokeBorder(action.tint, lineWidth: 2)
                } else if dragActive && isSupportedForDrag {
                    RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)
                        .strokeBorder(
                            action.tint.opacity(0.48),
                            style: StrokeStyle(lineWidth: 1.25, dash: [5, 4])
                        )
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            Button {
                toggleFavorite(for: action)
            } label: {
                Image(systemName: isFavorited ? "star.fill" : "star")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isFavorited ? action.tint : .secondary)
                    .frame(width: 28, height: 28)
                    .background(
                        isFavorited
                            ? action.tint.opacity(reduceTransparency ? 0.24 : 0.15)
                            : Color.primary.opacity(reduceTransparency ? 0.10 : 0.05),
                        in: Circle()
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(density.cardPadding - 2)
            .accessibilityLabel(
                isFavorited
                    ? "Unpin \(action.title) from Studio Home"
                    : "Pin \(action.title) to Studio Home"
            )
            .accessibilityIdentifier("catalog.pin.\(action.route.toolID).\(action.route.page ?? "home")")
        }
        .saturation(dragActive && !isSupportedForDrag ? 0 : 1)
        .opacity(dragActive && !isSupportedForDrag ? 0.32 : 1)
        .scaleEffect(isCardTargeted && !reduceMotion ? 1.02 : 1)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: isCardTargeted)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: dragActive)
        .dropDestination(for: URL.self) { items, _ in
            targetedActionID = nil
            return shell.deliverDroppedFiles(resolvedDropURLs(from: items), to: action.route)
        } isTargeted: { targeted in
            if targeted {
                shell.dragSession.touch()
                targetedActionID = isSupportedForDrag ? action.id : nil
            } else if targetedActionID == action.id {
                targetedActionID = nil
            }
        }
        .contextMenu {
            Button {
                StudioHaptics.selection()
                onOpen(action.route)
            } label: {
                Label("Open", systemImage: "arrow.up.right.square")
            }

            Button {
                toggleFavorite(for: action)
            } label: {
                Label(
                    isFavorited ? "Unpin from Studio Home" : "Pin to Studio Home",
                    systemImage: isFavorited ? "star.slash" : "star"
                )
            }
        }
        .accessibilityIdentifier("catalog.action.\(action.route.toolID).\(action.route.page ?? "home")")
        .accessibilityLabel("\(action.title), \(action.suiteTitle)")
    }

    private func matchingPreset(for action: CatalogAction) -> StudioSavedPreset? {
        let matches = shell.presetFavorites.presets.filter { preset in
            shell.route(for: preset) == action.route
        }
        return matches.first(where: \.isPinned) ?? matches.first
    }

    private func isActionFavorited(_ action: CatalogAction) -> Bool {
        matchingPreset(for: action)?.isPinned == true
    }

    private func toggleFavorite(for action: CatalogAction) {
        StudioHaptics.selection()

        if let existing = matchingPreset(for: action) {
            if existing.isPinned {
                shell.presetFavorites.togglePin(id: existing.id)
                studioToast?.show("Unpinned from Studio Home", systemImage: "star.slash", tint: .secondary)
                return
            }
            guard shell.presetFavorites.pinnedPresets.count < StudioPresetFavoritesStore.maxPinned else {
                studioToast?.show(
                    "Up to \(StudioPresetFavoritesStore.maxPinned) presets can be pinned",
                    systemImage: "exclamationmark.circle",
                    tint: .orange
                )
                return
            }
            shell.presetFavorites.togglePin(id: existing.id)
            studioToast?.show("Pinned \(action.title) to Studio Home", systemImage: "star.fill", tint: action.tint)
            return
        }

        guard shell.presetFavorites.pinnedPresets.count < StudioPresetFavoritesStore.maxPinned else {
            studioToast?.show(
                "Up to \(StudioPresetFavoritesStore.maxPinned) presets can be pinned",
                systemImage: "exclamationmark.circle",
                tint: .orange
            )
            return
        }

        let preset = StudioSavedPreset(
            id: "catalog.\(action.id)",
            title: action.title,
            subtitle: action.subtitle,
            toolID: action.route.toolID,
            page: action.route.page,
            systemImage: action.systemImage,
            tint: action.sidebarTint,
            isPinned: true,
            lastUsedAt: .now,
            useCount: 0
        )
        shell.presetFavorites.save(preset)
        studioToast?.show("Pinned \(action.title) to Studio Home", systemImage: "star.fill", tint: action.tint)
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

    private static let keywordsByActionID: [String: [String]] = [
        "pdf.scan": ["scan", "camera", "paper", "receipt", "document", "pdf"],
        "pdf.extractTables": [
            "table", "tables", "invoice", "invoices", "csv", "tsv", "excel",
            "spreadsheet", "json", "markdown", "extract", "rows", "columns", "pdf",
        ],
        "pdf.outlineEditor": [
            "outline", "bookmark", "bookmarks", "chapter", "chapters", "toc",
            "table of contents", "headings", "split", "pdf",
        ],
        "pdf.batchOCR": ["ocr", "vision", "text", "searchable", "extract", "batch", "scan"],
        "pdf.watermark": ["watermark", "stamp", "diagonal", "confidential", "draft"],
        "filelab.watermark-frame": [
            "exif", "polaroid", "frame", "gallery", "watermark", "border",
            "camera", "lens", "tile", "photo", "batch",
        ],
        "filelab.archive-peek": [
            "zip", "archive", "peek", "inspect", "extract", "unpack",
            "preview", "selective", "contents",
        ],
        "filelab.archive": ["zip", "archive", "vault", "aar", "encrypt", "clean", "pack"],
        "filelab.photo-collage": ["collage", "polaroid", "grid", "bento", "sheet", "photos"],
        "filelab.video-crop": ["crop", "watermark", "9:16", "1:1", "reels", "shorts", "video"],
        "filelab.video-storyboard": ["storyboard", "contact sheet", "frames", "grid", "video"],
        "filelab.checksum": ["hash", "sha256", "sha512", "checksum", "verify"],
        "filelab.dev-utils": ["json", "jwt", "base64", "url", "timestamp", "dev"],
        "filelab.qrStudio": ["qr", "barcode", "scan", "code"],
        "filelab.color-palette": ["color", "palette", "hex", "wcag", "contrast", "icon"],
        "filelab.image-studio": ["screenshot", "background", "remove", "blur", "redact"],
        "filelab.batch-resize": ["resize", "crop", "thumbnail", "social", "batch"],
        "metadata.scrub": ["exif", "gps", "location", "privacy", "strip", "scrub", "metadata"],
        "metadata.specMatrix": ["exif", "codec", "bitrate", "csv", "markdown", "specs", "matrix"],
        "cleaner.duplicates": ["duplicate", "duplicates", "sha256", "trash", "clean"],
        "cleaner.photosDeepHygiene": ["photos", "screenshots", "blurry", "bursts", "hygiene"],
    ]

    private func actions(for scene: AnyIOSToolScene) -> [CatalogAction] {
        let suiteID = scene.id
        let suiteTitle = scene.tool.title
        let isPinned = shell.toolUsage.isPinned(suiteID)

        if suiteID == shell.convert.tool.id {
            let queueCount = shell.convert.activity.queue
            let completedCount = shell.convert.activity.completed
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
                    sidebarTint: .blue,
                    badge: nil,
                    isPinned: isPinned,
                    keywords: ["photos", "4k", "video", "hevc", "shrink", "media"]
                ),
                CatalogAction(
                    id: "\(suiteID).\(IOSPage.files.rawValue)",
                    suiteID: suiteID,
                    suiteTitle: suiteTitle,
                    route: ToolRoute(toolID: suiteID, page: IOSPage.files.rawValue),
                    title: IOSPage.files.title,
                    subtitle: "Pick local videos and images from Photos or Files",
                    systemImage: IOSPage.files.systemImage,
                    tint: .cyan,
                    sidebarTint: .teal,
                    badge: nil,
                    isPinned: isPinned,
                    keywords: ["files", "video", "photo", "local", "import", "shrink"]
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
                    sidebarTint: .indigo,
                    badge: queueCount > 0 ? "\(queueCount)" : nil,
                    isPinned: isPinned,
                    keywords: ["queue", "jobs", "batch", "progress", "offline"]
                ),
                CatalogAction(
                    id: "\(suiteID).\(IOSPage.completed.rawValue)",
                    suiteID: suiteID,
                    suiteTitle: suiteTitle,
                    route: ToolRoute(toolID: suiteID, page: IOSPage.completed.rawValue),
                    title: IOSPage.completed.title,
                    subtitle: "Review finished conversions and storage saved",
                    systemImage: IOSPage.completed.systemImage,
                    tint: .green,
                    sidebarTint: .green,
                    badge: completedCount > 0 ? "\(completedCount)" : nil,
                    isPinned: isPinned,
                    keywords: ["completed", "finished", "history", "saved"]
                ),
            ]
        }

        if suiteID == DocumentTool().id {
            let scanID = "\(suiteID).scan"
            let scanAction = CatalogAction(
                id: scanID,
                suiteID: suiteID,
                suiteTitle: suiteTitle,
                route: ToolRoute(toolID: suiteID, page: "scan"),
                title: "Scan Document",
                subtitle: "Capture paper pages into a crisp PDF with your camera",
                systemImage: "doc.viewfinder",
                tint: .orange,
                sidebarTint: .orange,
                badge: "CAMERA",
                isPinned: isPinned,
                keywords: Self.keywordsByActionID[scanID] ?? []
            )
            let pdfActions = PDFAction.allCases.map { action in
                let actionID = "\(suiteID).\(action.id)"
                return CatalogAction(
                    id: actionID,
                    suiteID: suiteID,
                    suiteTitle: suiteTitle,
                    route: ToolRoute(toolID: suiteID, page: action.id),
                    title: action.title,
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: color(for: action.tint),
                    sidebarTint: action.tint,
                    badge: nil,
                    isPinned: false,
                    keywords: Self.keywordsByActionID[actionID] ?? []
                )
            }
            return [scanAction] + pdfActions
        }

        if suiteID == FileLabTool().id {
            return FileLabAction.allCases.map { action in
                let actionID = "\(suiteID).\(action.id)"
                return CatalogAction(
                    id: actionID,
                    suiteID: suiteID,
                    suiteTitle: suiteTitle,
                    route: ToolRoute(toolID: suiteID, page: action.id),
                    title: action.title,
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: action.color,
                    sidebarTint: action.tint,
                    badge: nil,
                    isPinned: false,
                    keywords: Self.keywordsByActionID[actionID] ?? []
                )
            }
        }

        if suiteID == CleanerTool().id {
            return CleanerAction.allCases.map { action in
                let actionID = "\(suiteID).\(action.id)"
                return CatalogAction(
                    id: actionID,
                    suiteID: suiteID,
                    suiteTitle: suiteTitle,
                    route: ToolRoute(toolID: suiteID, page: action.id),
                    title: action.title,
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: action.color,
                    sidebarTint: action.tint,
                    badge: nil,
                    isPinned: false,
                    keywords: Self.keywordsByActionID[actionID] ?? []
                )
            }
        }

        if suiteID == MetadataTool().id {
            return MetadataAction.allCases.map { action in
                let actionID = "\(suiteID).\(action.id)"
                return CatalogAction(
                    id: actionID,
                    suiteID: suiteID,
                    suiteTitle: suiteTitle,
                    route: ToolRoute(toolID: suiteID, page: action.id),
                    title: action.title,
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: action.color,
                    sidebarTint: action.tint,
                    badge: nil,
                    isPinned: false,
                    keywords: Self.keywordsByActionID[actionID] ?? []
                )
            }
        }

        if suiteID == AudioTool().id {
            return AudioAction.allCases.map { action in
                let actionID = "\(suiteID).\(action.id)"
                return CatalogAction(
                    id: actionID,
                    suiteID: suiteID,
                    suiteTitle: suiteTitle,
                    route: ToolRoute(toolID: suiteID, page: action.id),
                    title: action.title,
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: color(for: action.tint),
                    sidebarTint: action.tint,
                    badge: nil,
                    isPinned: false,
                    keywords: Self.keywordsByActionID[actionID] ?? []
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
                sidebarTint: sidebarTint(for: suiteID),
                badge: nil,
                isPinned: isPinned
            )
        ]
    }

    private func sidebarTint(for suiteID: String) -> SidebarTint {
        switch suiteID {
        case "pdf": .orange
        case "audio": .teal
        case "metadata": .green
        case "cleaner": .pink
        case "filelab": .indigo
        default: .blue
        }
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
