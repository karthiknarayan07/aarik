import AppCore
import AppUI
import Foundation
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// Unified iOS 26 Outputs & Continuity Vault: segmented filter, inline search, Liquid Glass Continuity Drop banner,
/// and chronological gallery with Quick Look, ShareLink, drag-out, and cross-tool "Continue in…" chaining.
struct IOSOutputsVaultView: View {
    @Bindable var shell: IOSShell
    let onOpen: (ToolRoute) -> Void

    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Namespace private var filterPillNamespace

    @State private var selectedFilter: VaultFilter = .all
    @State private var searchText = ""
    @State private var isImporterPresented = false
    @State private var quickLookURL: URL?
    @State private var quickLookItems: [URL] = []

    private enum VaultFilter: String, CaseIterable, Identifiable {
        case all
        case exports
        case nearby

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: "All"
            case .exports: "Exports"
            case .nearby: "Nearby Inbox"
            }
        }

        var systemImage: String {
            switch self {
            case .all: "tray.full"
            case .exports: "arrow.up.doc"
            case .nearby: "antenna.radiowaves.left.and.right"
            }
        }
    }

    private enum VaultSourceKind: Equatable {
        case export
        case nearby
    }

    private struct VaultItem: Identifiable {
        let id: String
        let recordID: UUID?
        let sourceKind: VaultSourceKind
        let toolID: String
        let fileName: String
        let extraFileCount: Int
        let actionBadge: String
        let byteSize: Int64?
        let bytesSaved: Int64
        let timestamp: Date
        let existingURLs: [URL]
        let sourceRoute: ToolRoute?

        var firstURL: URL? { existingURLs.first }
    }

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var allItems: [VaultItem] {
        let enabledToolIDs = Set(shell.visibleScenes.map(\.id))
        let fileManager = FileManager.default
        var nearbyPaths: Set<String> = []
        var combined: [VaultItem] = []

        for received in shell.continuityDrop.receivedFiles {
            let normalized = received.url.standardizedFileURL.path(percentEncoded: false)
            nearbyPaths.insert(normalized)
            let exists = fileManager.fileExists(atPath: normalized)
            let route: ToolRoute? = received.targetHint.toolID.flatMap { id in
                enabledToolIDs.contains(id) ? ToolRoute(toolID: id) : nil
            }
            combined.append(
                VaultItem(
                    id: "nearby.\(received.id.uuidString)",
                    recordID: nil,
                    sourceKind: .nearby,
                    toolID: "continuity",
                    fileName: received.fileName,
                    extraFileCount: 0,
                    actionBadge: "From \(received.senderName)",
                    byteSize: received.byteSize > 0 ? received.byteSize : nil,
                    bytesSaved: 0,
                    timestamp: received.receivedAt,
                    existingURLs: exists ? [received.url] : [],
                    sourceRoute: route
                )
            )
        }

        for record in shell.recentOutputs.entries {
            let existing = shell.recentOutputs.existingURLs(for: record, fileManager: fileManager)
            if record.toolID == "continuity",
                let firstPath = record.outputURLs.first?.standardizedFileURL.path(percentEncoded: false),
                nearbyPaths.contains(firstPath)
            {
                continue
            }

            let isNearby = record.toolID == "continuity"
            let primaryName =
                existing.first?.lastPathComponent
                ?? record.outputURLs.first?.lastPathComponent
                ?? record.actionTitle
            let totalFiles = max(existing.count, record.outputPaths.count)
            let fileBytes: Int64? =
                if record.bytesSaved > 0 {
                    nil
                } else {
                    totalByteSize(of: existing)
                }
            let route = enabledToolIDs.contains(record.toolID) ? ToolRoute(toolID: record.toolID) : nil

            combined.append(
                VaultItem(
                    id: "export.\(record.id.uuidString)",
                    recordID: record.id,
                    sourceKind: isNearby ? .nearby : .export,
                    toolID: record.toolID,
                    fileName: primaryName,
                    extraFileCount: max(0, totalFiles - 1),
                    actionBadge: record.actionTitle,
                    byteSize: fileBytes,
                    bytesSaved: record.bytesSaved,
                    timestamp: record.timestamp,
                    existingURLs: existing,
                    sourceRoute: route
                )
            )
        }

        return combined.sorted { lhs, rhs in
            if lhs.timestamp != rhs.timestamp {
                return lhs.timestamp > rhs.timestamp
            }
            return lhs.id < rhs.id
        }
    }

    private var filteredItems: [VaultItem] {
        allItems.filter { item in
            switch selectedFilter {
            case .all:
                break
            case .exports:
                guard item.sourceKind == .export else { return false }
            case .nearby:
                guard item.sourceKind == .nearby else { return false }
            }

            guard !trimmedQuery.isEmpty else { return true }
            return item.fileName.localizedCaseInsensitiveContains(trimmedQuery)
                || item.actionBadge.localizedCaseInsensitiveContains(trimmedQuery)
                || item.toolID.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: density.sectionSpacing) {
                filterControls
                continuityInboxBanner

                if allItems.isEmpty {
                    calmEmptyState
                } else if filteredItems.isEmpty {
                    noMatchingOutputsState
                } else {
                    outputsGallerySection
                }
            }
            .padding(density.cardPadding)
            .padding(.bottom, 24)
            .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: selectedFilter)
            .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: trimmedQuery)
        }
        .navigationTitle("Outputs")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    StudioHaptics.selection()
                    shell.openSettings()
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                .accessibilityIdentifier("outputs.settings")
            }

            ToolbarItemGroup(placement: .primaryAction) {
                if !shell.recentOutputs.entries.isEmpty {
                    Button {
                        StudioHaptics.selection()
                        shell.recentOutputs.clear()
                        studioToast?.show("Cleared vault history", systemImage: "trash", tint: .secondary)
                    } label: {
                        Label("Clear History", systemImage: "trash")
                    }
                    .accessibilityIdentifier("outputs.clearHistory")
                }

                Button {
                    StudioHaptics.lightImpact()
                    isImporterPresented = true
                } label: {
                    Label("Import Files", systemImage: "plus.circle.fill")
                }
                .accessibilityIdentifier("outputs.quickImport")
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
        .quickLookPreview($quickLookURL, in: quickLookItems)
    }

    // MARK: - Segmented Filter & Inline Search

    private var filterControls: some View {
        VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
            HStack(spacing: 6) {
                ForEach(VaultFilter.allCases) { filter in
                    filterPill(for: filter)
                }
            }
            .padding(4)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("outputs.filterSegment")

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                TextField("Search outputs or nearby files…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("outputs.searchField")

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
                    .accessibilityLabel("Clear search")
                    .accessibilityIdentifier("outputs.searchClear")
                }
            }
            .padding(.horizontal, density.cardPadding - 2)
            .padding(.vertical, density.rowVerticalPadding + 4)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius)
        }
    }

    @ViewBuilder
    private func filterPill(for filter: VaultFilter) -> some View {
        let isSelected = selectedFilter == filter
        let count = itemCount(for: filter)
        let tint: Color = filter == .nearby ? .teal : .accentColor

        Button {
            selectFilter(filter)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: filter.systemImage)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isSelected ? tint : .secondary)
                    .accessibilityHidden(true)

                Text(filter.title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                if count > 0 {
                    Text("\(count)")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(isSelected ? tint : .secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            (isSelected ? tint : Color.secondary).opacity(reduceTransparency ? 0.22 : 0.14),
                            in: Capsule()
                        )
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 8)
            .padding(.vertical, density.rowVerticalPadding + 2)
            .background {
                if isSelected {
                    Capsule()
                        .fill(tint.opacity(reduceTransparency ? 0.24 : 0.16))
                        .overlay {
                            Capsule().strokeBorder(tint.opacity(0.42), lineWidth: 1)
                        }
                        .matchedGeometryEffect(id: "outputs.filter.active", in: filterPillNamespace)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("outputs.filter.\(filter.id)")
    }

    private func selectFilter(_ filter: VaultFilter) {
        StudioHaptics.selection()
        if reduceMotion {
            selectedFilter = filter
        } else {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                selectedFilter = filter
            }
        }
    }

    private func itemCount(for filter: VaultFilter) -> Int {
        switch filter {
        case .all:
            allItems.count
        case .exports:
            allItems.count(where: { $0.sourceKind == .export })
        case .nearby:
            allItems.count(where: { $0.sourceKind == .nearby })
        }
    }

    // MARK: - Continuity Drop Inbox Banner

    private var continuityInboxBanner: some View {
        let peerCount = shell.continuityDrop.peers.count
        let receivedCount = shell.continuityDrop.receivedFiles.count
        let peerBadgeText =
            if peerCount > 0 {
                peerCount == 1 ? "1 Nearby" : "\(peerCount) Nearby"
            } else if shell.continuityDrop.isActive {
                "Listening"
            } else {
                "Local Wi-Fi"
            }
        let subtitleText =
            if peerCount > 0 {
                receivedCount > 0
                    ? "\(receivedCount) verified transfer(s) in inbox · Encrypted local Wi-Fi"
                    : "Ready for direct peer-to-peer transfers over local Wi-Fi"
            } else {
                "Encrypted offline transfers between your Mac, iPhone, and iPad"
            }

        return VStack(alignment: .leading, spacing: density == .compact ? 10 : 12) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [.teal, .teal.opacity(0.72)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: density == .compact ? 16 : 18, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: density == .compact ? 36 : 42, height: density == .compact ? 36 : 42)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Continuity Drop")
                            .font(density == .compact ? .subheadline.weight(.semibold) : .headline)
                            .foregroundStyle(.primary)

                        Text(peerBadgeText)
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.teal)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.teal.opacity(reduceTransparency ? 0.24 : 0.14), in: Capsule())
                    }

                    Text(subtitleText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)
            }

            Button {
                StudioHaptics.lightImpact()
                shell.openContinuityDrop()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "laptopcomputer.and.iphone")
                        .font(.subheadline.weight(.semibold))
                        .accessibilityHidden(true)
                    Text("Send or Receive with Nearby Mac")
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.teal)
            .controlSize(density == .compact ? .regular : .large)
            .accessibilityIdentifier("outputs.continuityBanner.action")
        }
        .padding(density.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .teal, interactive: true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("outputs.continuityBanner")
    }

    // MARK: - Unified Chronological Gallery

    private var outputsGallerySection: some View {
        VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
            HStack {
                Text(galleryHeaderTitle)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)

                Spacer()

                Text("\(filteredItems.count)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(.quaternary.opacity(0.65), in: Capsule())
            }
            .padding(.horizontal, 2)

            LazyVStack(spacing: density == .compact ? 8 : 10) {
                ForEach(filteredItems) { item in
                    vaultCard(for: item)
                }
            }
        }
    }

    private var galleryHeaderTitle: String {
        switch selectedFilter {
        case .all: "Recent Vault"
        case .exports: "Tool Exports"
        case .nearby: "Nearby Transfers"
        }
    }

    @ViewBuilder
    private func vaultCard(for item: VaultItem) -> some View {
        let tint = tintColor(for: item.toolID)
        let chainTargets = item.existingURLs.isEmpty
            ? []
            : StudioOutputChainTarget.targets(for: item.existingURLs)
        let card = vaultCardSurface(for: item, tint: tint, chainTargets: chainTargets)
            .contextMenu {
                if let firstURL = item.firstURL {
                    Button {
                        openQuickLook(for: item, startingAt: firstURL)
                    } label: {
                        Label("Quick Look", systemImage: "eye")
                    }
                }

                if let route = item.sourceRoute {
                    Button {
                        StudioHaptics.selection()
                        onOpen(route)
                    } label: {
                        Label("Open Tool", systemImage: "arrow.up.right.square")
                    }
                }

                if !item.existingURLs.isEmpty, !chainTargets.isEmpty {
                    Menu {
                        chainMenuItems(for: item.existingURLs, targets: chainTargets)
                    } label: {
                        Label("Continue in…", systemImage: "arrow.triangle.branch")
                    }
                }

                if let recordID = item.recordID {
                    Divider()

                    Button(role: .destructive) {
                        StudioHaptics.selection()
                        shell.recentOutputs.remove(id: recordID)
                        studioToast?.show("Removed from Vault", systemImage: "trash", tint: .secondary)
                    } label: {
                        Label("Remove from Vault", systemImage: "trash")
                    }
                }
            }

        if let firstURL = item.firstURL {
            card.draggable(firstURL) {
                dragPreview(fileName: item.fileName, tint: tint)
            }
        } else {
            card
        }
    }

    private func vaultCardSurface(
        for item: VaultItem,
        tint: Color,
        chainTargets: [StudioOutputChainTarget]
    ) -> some View {
        let isAvailable = !item.existingURLs.isEmpty
        let featuredTarget = featuredContextualTarget(in: chainTargets)

        return VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: symbol(for: item, isAvailable: isAvailable))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isAvailable ? tint : Color.secondary)
                    .frame(width: 34, height: 34)
                    .background(
                        (isAvailable ? tint : Color.secondary).opacity(reduceTransparency ? 0.22 : 0.14),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(item.fileName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if item.extraFileCount > 0 {
                            Text("+\(item.extraFileCount)")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(tint)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(tint.opacity(0.14), in: Capsule())
                        }
                    }

                    HStack(spacing: 6) {
                        Text(item.actionBadge)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(tint.opacity(reduceTransparency ? 0.22 : 0.12), in: Capsule())
                            .lineLimit(1)

                        if item.bytesSaved > 0 {
                            Text("Saved \(ByteFormat.string(item.bytesSaved))")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.green)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(reduceTransparency ? 0.22 : 0.14), in: Capsule())
                        } else if let byteSize = item.byteSize, byteSize > 0 {
                            Text(ByteFormat.string(byteSize))
                                .font(.caption2.monospacedDigit().weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(.quaternary.opacity(0.6), in: Capsule())
                        }

                        Spacer(minLength: 4)

                        Text(item.timestamp.formatted(.relative(presentation: .named)))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }

            if let firstURL = item.firstURL {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Button {
                            openQuickLook(for: item, startingAt: firstURL)
                        } label: {
                            Label("Quick Look", systemImage: "eye")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                        .accessibilityLabel("Quick Look \(item.fileName)")

                        ShareLink(items: item.existingURLs) {
                            Label("Share", systemImage: "square.and.arrow.up")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                        .accessibilityLabel("Share \(item.fileName)")

                        if let featuredTarget {
                            Button {
                                StudioHaptics.selection()
                                shell.chainOutputs(item.existingURLs, to: featuredTarget)
                            } label: {
                                Label(featuredTarget.title, systemImage: featuredTarget.systemImage)
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .tint(featuredTarget.tint)
                            .controlSize(.small)
                            .accessibilityIdentifier("outputs.chain.\(featuredTarget.id)")
                        }

                        continueInMenu(for: item.existingURLs, targets: chainTargets)
                    }
                    .padding(.vertical, 1)
                }
            } else {
                HStack {
                    Label("Original file moved or deleted", systemImage: "doc.questionmark")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
        }
        .padding(density.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGlassSurface(
            cornerRadius: density.cardCornerRadius,
            tint: isAvailable ? tint : nil,
            interactive: isAvailable
        )
        .accessibilityElement(children: .contain)
    }

    private func continueInMenu(for urls: [URL], targets: [StudioOutputChainTarget]) -> some View {
        Menu {
            chainMenuItems(for: urls, targets: targets)
        } label: {
            Label("Continue in…", systemImage: "arrow.triangle.branch")
                .font(.caption.weight(.semibold))
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.small)
    }

    @ViewBuilder
    private func chainMenuItems(for urls: [URL], targets: [StudioOutputChainTarget]) -> some View {
        let toolTargets = targets.filter { $0 != .continuityDrop }
        let includesContinuity = targets.contains(.continuityDrop)

        ForEach(toolTargets) { target in
            Button {
                StudioHaptics.selection()
                shell.chainOutputs(urls, to: target)
            } label: {
                Label(target.title, systemImage: target.systemImage)
            }
        }

        if includesContinuity {
            if !toolTargets.isEmpty {
                Divider()
            }
            Button {
                StudioHaptics.selection()
                shell.chainOutputs(urls, to: .continuityDrop)
            } label: {
                Label("Send to Nearby Mac", systemImage: StudioOutputChainTarget.continuityDrop.systemImage)
            }
        }
    }

    private func featuredContextualTarget(in targets: [StudioOutputChainTarget]) -> StudioOutputChainTarget? {
        for candidate: StudioOutputChainTarget in [.archivePeek, .extractTables, .watermarkFrame] {
            if targets.contains(candidate) {
                return candidate
            }
        }
        return nil
    }

    private func dragPreview(fileName: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.up.forward.square")
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
            Text(fileName)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .studioGlassSurface(cornerRadius: 12, tint: tint)
    }

    // MARK: - Empty States

    private var calmEmptyState: some View {
        VStack(spacing: 14) {
            ContentUnavailableView {
                Label("Your Outputs Vault Is Empty", systemImage: "tray.full")
            } description: {
                Text(
                    "Finished exports and files received over Continuity Drop appear here for Quick Look, "
                        + "sharing, and chaining."
                )
            } actions: {
                HStack(spacing: 10) {
                    Button {
                        StudioHaptics.lightImpact()
                        isImporterPresented = true
                    } label: {
                        Label("Import Files", systemImage: "plus.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("outputs.empty.import")

                    Button {
                        StudioHaptics.selection()
                        shell.openContinuityDrop()
                    } label: {
                        Label("Open Continuity Drop", systemImage: "antenna.radiowaves.left.and.right")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("outputs.empty.continuity")
                }
            }
        }
        .padding(.vertical, 16)
        .padding(.horizontal, density.cardPadding)
        .frame(maxWidth: .infinity)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private var noMatchingOutputsState: some View {
        VStack(spacing: 12) {
            ContentUnavailableView {
                Label("No Matching Outputs", systemImage: "magnifyingglass")
            } description: {
                Text("Try clearing your search or switching back to All.")
            } actions: {
                Button("Show All") {
                    StudioHaptics.selection()
                    searchText = ""
                    selectedFilter = .all
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    // MARK: - Helpers

    private func openQuickLook(for item: VaultItem, startingAt url: URL) {
        StudioHaptics.selection()
        quickLookItems = item.existingURLs
        quickLookURL = url
    }

    private func tintColor(for toolID: String) -> Color {
        if toolID == "continuity" {
            return .teal
        }
        return IOSTint.color(for: toolID)
    }

    private func symbol(for item: VaultItem, isAvailable: Bool) -> String {
        guard isAvailable else { return "doc.questionmark" }
        if item.sourceKind == .nearby {
            return "antenna.radiowaves.left.and.right"
        }
        switch item.toolID {
        case "pdf": return "doc.richtext.fill"
        case "audio": return "waveform"
        case "metadata": return "shield.checkered"
        case "cleaner": return "sparkles.rectangle.stack.fill"
        case "filelab": return "archivebox.fill"
        default: return "film"
        }
    }

    private func totalByteSize(of urls: [URL]) -> Int64? {
        guard !urls.isEmpty else { return nil }
        var sum: Int64 = 0
        for url in urls {
            if let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
                let size = values.fileSize,
                size > 0
            {
                sum += Int64(size)
            }
        }
        return sum > 0 ? sum : nil
    }
}
