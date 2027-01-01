import AppCore
import AppServices
import AppUI
import Convert
import PDFTool
import SwiftUI
import UniformTypeIdentifiers

/// Action-first iOS 26 Studio command center: universal import drop canvas launching the Action Lens, tactile
/// 4-tile quick action dock, smart paste strip, live studio pulse, pinned quick-jump strip, and utility shortcuts.
struct IOSStudioHomeView: View {
    @Bindable var shell: IOSShell
    let onOpen: (ToolRoute) -> Void
    var onBrowseTools: (() -> Void)? = nil
    var onOpenOutputs: (() -> Void)? = nil

    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var isImporting = false
    @State private var isShowingOutputsSheet = false
    @State private var isHeroDropTargeted = false
    @State private var targetedPresetID: String?
    @State private var targetedJumpID: String?

    private struct QuickJumpItem: Identifiable {
        let id: String
        let scene: AnyIOSToolScene
        let route: ToolRoute
        let subtitle: String
        let isPinned: Bool
        let badge: String?
    }

    private var hasLiveActiveWork: Bool {
        shell.convert.isPreparingToQueue
            || !shell.convert.queuedJobs.isEmpty
            || shell.globalActivity.summary.hasActiveWork
    }

    private var recentOutputsCount: Int {
        shell.recentOutputs.entries.count + shell.continuityDrop.receivedFiles.count
    }

    private var orderedScenes: [AnyIOSToolScene] {
        let active = shell.visibleScenes
        let byID = Dictionary(uniqueKeysWithValues: active.map { ($0.id, $0) })
        return shell.toolUsage.orderedToolIDs(from: active.map(\.id)).compactMap { byID[$0] }
    }

    private var visiblePinnedPresets: [StudioSavedPreset] {
        let enabledIDs = Set(shell.visibleScenes.map(\.id))
        return shell.presetFavorites.pinnedPresets.filter { preset in
            enabledIDs.contains(shell.route(for: preset).toolID)
        }
    }

    private var quickJumpItems: [QuickJumpItem] {
        let byID = Dictionary(uniqueKeysWithValues: shell.visibleScenes.map { ($0.id, $0) })
        var items: [QuickJumpItem] = []
        var seenRoutes: Set<String> = []

        // Show pinned tools first so favorites stay anchored at the leading edge.
        for scene in orderedScenes where shell.toolUsage.isPinned(scene.id) {
            let key = scene.id
            guard seenRoutes.insert(key).inserted else { continue }
            items.append(makeQuickJumpItem(scene: scene, page: nil))
        }

        // Next include recently opened tool pages for 1-tap resume.
        for entry in shell.toolUsage.recentEntries.prefix(6) {
            guard let scene = byID[entry.toolID] else { continue }
            let key = entry.page.map { "\(entry.toolID).\($0)" } ?? entry.toolID
            guard seenRoutes.insert(key).inserted else { continue }
            items.append(makeQuickJumpItem(scene: scene, page: entry.page))
        }

        // Fill remaining slots with enabled suites so a fresh install still offers immediate quick-jumps.
        for scene in orderedScenes where items.count < 6 {
            let key = scene.id
            guard seenRoutes.insert(key).inserted else { continue }
            items.append(makeQuickJumpItem(scene: scene, page: nil))
        }

        return items
    }

    private var dockColumns: [GridItem] {
        [
            GridItem(.flexible(), spacing: density.gridSpacing),
            GridItem(.flexible(), spacing: density.gridSpacing),
        ]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: density.sectionSpacing) {
                heroDropSection
                if hasLiveActiveWork {
                    liveActivityHeroCard
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                }
                quickActionDock
                if !visiblePinnedPresets.isEmpty {
                    quickPresetsSection
                }
                if let pending = shell.pendingSmartPaste {
                    smartPasteStrip(for: pending)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                studioPulseCard
                if !quickJumpItems.isEmpty {
                    pinnedQuickJumpSection
                }
                utilityShortcutsSection
            }
            .padding(density.cardPadding)
            .padding(.bottom, 16)
            .animation(
                Motion.animation(.smooth(duration: 0.24), reduceMotion: reduceMotion),
                value: hasLiveActiveWork
            )
            .animation(
                Motion.animation(.smooth(duration: 0.24), reduceMotion: reduceMotion),
                value: shell.pendingSmartPaste
            )
            .animation(
                Motion.animation(.smooth(duration: 0.22), reduceMotion: reduceMotion),
                value: visiblePinnedPresets.map(\.id)
            )
        }
        .studioFileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.movie, .image, .pdf, .audio, .data],
            allowsMultipleSelection: true
        ) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            shell.presentActionLens(for: urls)
        }
        .sheet(isPresented: $isShowingOutputsSheet) {
            NavigationStack {
                IOSOutputsVaultView(
                    shell: shell,
                    onOpen: { route in
                        isShowingOutputsSheet = false
                        onOpen(route)
                    },
                    onDismiss: {
                        isShowingOutputsSheet = false
                    }
                )
            }
        }
    }

    // MARK: - Hero Import Drop Canvas

    private var heroDropSection: some View {
        StudioHeroDropCanvas(
            title: "Drop or Import Any File",
            subtitle: "Pick videos, photos, PDFs, audio, or archives — choose the sharpest offline action in one tap.",
            systemImage: "sparkles.rectangle.stack.fill",
            tint: .blue,
            badges: ["Video", "Photo", "PDF", "Audio", "Archive"],
            primaryButtonTitle: "Choose Photos or Files…",
            isTargeted: isHeroDropTargeted || shell.dragSession.isActive,
            onPrimaryAction: {
                StudioHaptics.lightImpact()
                isImporting = true
            }
        )
        .dropDestination(for: URL.self) { urls, _ in
            let active = shell.dragSession.activeURLs
            let resolved: [URL]
            if urls.count == 1, active.count > 1,
                let first = urls.first,
                active.contains(where: { $0.standardizedFileURL.path == first.standardizedFileURL.path })
            {
                resolved = active
            } else {
                resolved = urls.filter(\.isFileURL)
            }
            shell.dragSession.end()
            guard !resolved.isEmpty else { return false }
            StudioHaptics.success()
            shell.presentActionLens(for: resolved)
            return true
        } isTargeted: { targeted in
            isHeroDropTargeted = targeted
            if targeted {
                shell.dragSession.touch()
            }
        }
        .accessibilityIdentifier("home.heroDrop")
    }

    // MARK: - Live Activity Hero Card

    private var liveActivityHeroCard: some View {
        let hasQueueItems = shell.convert.isPreparingToQueue || !shell.convert.queuedJobs.isEmpty
        let globalSummary = shell.globalActivity.summary
        let isPaused = hasQueueItems && shell.convert.queuePause.isPaused && !shell.convert.waitsForStart
        let rawProgress = shell.convert.activeRunningProgress ?? globalSummary.overallProgress
        let clampedProgress = rawProgress.map { min(max($0, 0), 1) }

        let activeCount: Int
        if !shell.convert.queuedJobs.isEmpty {
            activeCount = shell.convert.queuedJobs.count
        } else if globalSummary.activeCount + globalSummary.pausedCount > 0 {
            activeCount = globalSummary.activeCount + globalSummary.pausedCount
        } else {
            activeCount = 1
        }

        let cardTint: Color = isPaused ? .orange : .blue

        let countPillText: String
        if shell.convert.isPreparingToQueue && shell.convert.queuedJobs.isEmpty {
            countPillText = "Preparing"
        } else if isPaused {
            countPillText = "\(activeCount) Paused"
        } else if hasQueueItems && shell.convert.waitsForStart {
            countPillText = "\(activeCount) Queued"
        } else {
            countPillText = "\(activeCount) Active"
        }

        let headline: String
        if let queueSummary = shell.convert.activeQueueSummaryText {
            headline = queueSummary
        } else if shell.convert.isPreparingToQueue {
            headline = "Preparing Queue…"
        } else if globalSummary.hasActiveWork {
            headline = globalSummary.headline
        } else {
            headline = "Studio Work Active"
        }

        let subtitle: String
        if shell.convert.isPreparingToQueue && shell.convert.queuedJobs.isEmpty {
            subtitle = "Staging items for offline processing"
        } else if isPaused {
            subtitle = shell.convert.queuePause.statusText ?? "Paused · Resume in Queue"
        } else if hasQueueItems && shell.convert.waitsForStart {
            subtitle = "Ready to start on device"
        } else if let clampedProgress {
            let pct = Int((clampedProgress * 100).rounded())
            subtitle = "\(pct)% complete · Runs privately offline"
        } else {
            subtitle = "Processing privately on device"
        }

        let showsIndeterminateBar =
            clampedProgress == nil && !isPaused && !(hasQueueItems && shell.convert.waitsForStart)

        return VStack(alignment: .leading, spacing: density == .compact ? 9 : 11) {
            HStack(alignment: .center, spacing: 11) {
                liveActivityRing(progress: clampedProgress, isPaused: isPaused, tint: cardTint)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(headline)
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Text(countPillText)
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(cardTint)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                cardTint.opacity(reduceTransparency ? 0.24 : 0.14),
                                in: Capsule()
                            )
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    Text(subtitle)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button {
                    StudioHaptics.selection()
                    if hasQueueItems {
                        onOpen(ToolRoute(toolID: shell.convert.tool.id, page: IOSPage.queue.rawValue))
                    } else {
                        shell.globalActivity.isDrawerPresented = true
                    }
                } label: {
                    Text(hasQueueItems ? "Open Queue" : "Activity")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(cardTint)
                .controlSize(.small)
                .accessibilityIdentifier(hasQueueItems ? "home.continue" : "home.liveActivity.drawer")
            }

            if let clampedProgress {
                ProgressView(value: clampedProgress)
                    .progressViewStyle(.linear)
                    .tint(cardTint)
                    .accessibilityHidden(true)
            } else if showsIndeterminateBar {
                ProgressView()
                    .progressViewStyle(.linear)
                    .tint(cardTint)
                    .accessibilityHidden(true)
            }
        }
        .padding(density.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: cardTint, interactive: true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.liveActivity")
    }

    private func liveActivityRing(progress: Double?, isPaused: Bool, tint: Color) -> some View {
        let ringSize: CGFloat = density == .compact ? 36 : 40
        return ZStack {
            if let progress {
                Circle()
                    .stroke(tint.opacity(reduceTransparency ? 0.28 : 0.18), lineWidth: 3.5)

                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(tint, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(
                        Motion.animation(.easeOut(duration: 0.2), reduceMotion: reduceMotion),
                        value: progress
                    )

                Text("\(Int((progress * 100).rounded()))%")
                    .font(.system(size: density == .compact ? 9 : 10, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(tint)
            } else if isPaused {
                Circle()
                    .fill(tint.opacity(reduceTransparency ? 0.24 : 0.15))

                Image(systemName: "pause.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
            } else {
                Circle()
                    .fill(tint.opacity(reduceTransparency ? 0.24 : 0.15))

                ProgressView()
                    .controlSize(.small)
                    .tint(tint)
            }
        }
        .frame(width: ringSize, height: ringSize)
        .accessibilityHidden(true)
    }

    // MARK: - Tactile 4-Tile Quick Action Dock

    private var quickActionDock: some View {
        let peerCount = shell.continuityDrop.peers.count
        let scanAvailable = shell.visibleScenes.contains(where: { $0.id == DocumentTool().id })

        return LazyVGrid(columns: dockColumns, spacing: density.gridSpacing) {
            dockTile(
                title: "Import",
                subtitle: "Any file to Action Lens",
                systemImage: "plus.circle.fill",
                tint: .blue,
                badge: nil
            ) {
                StudioHaptics.lightImpact()
                isImporting = true
            }
            .accessibilityIdentifier("home.quickImport")

            dockTile(
                title: "Scan Document",
                subtitle: "Capture pages to PDF",
                systemImage: "doc.viewfinder",
                tint: .orange,
                badge: nil
            ) {
                StudioHaptics.lightImpact()
                if scanAvailable {
                    onOpen(ToolRoute(toolID: DocumentTool().id, page: "scan"))
                } else if let first = shell.visibleScenes.first {
                    onOpen(ToolRoute(toolID: first.id))
                }
            }
            .accessibilityIdentifier("home.quickScan")

            dockTile(
                title: "Paste Clipboard",
                subtitle: "Smart route text & media",
                systemImage: "doc.on.clipboard.fill",
                tint: .purple,
                badge: nil
            ) {
                StudioHaptics.lightImpact()
                shell.smartPasteFromClipboard()
            }
            .accessibilityIdentifier("home.quickPaste")

            dockTile(
                title: "Nearby Mac",
                subtitle: peerCount > 0 ? "\(peerCount) device(s) nearby" : "Encrypted local Wi-Fi",
                systemImage: "antenna.radiowaves.left.and.right",
                tint: .teal,
                badge: peerCount > 0 ? "\(peerCount)" : nil
            ) {
                StudioHaptics.selection()
                shell.openContinuityDrop()
            }
            .accessibilityLabel(
                peerCount > 0 ? "Nearby Mac, \(peerCount) nearby" : "Nearby Mac"
            )
            .accessibilityIdentifier("home.quickContinuity")
        }
    }

    private func dockTile(
        title: String,
        subtitle: String,
        systemImage: String,
        tint: Color,
        badge: String?,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: density == .compact ? 7 : 9) {
                HStack(alignment: .top) {
                    Image(systemName: systemImage)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(tint)
                        .frame(width: 32, height: 32)
                        .background(
                            tint.opacity(reduceTransparency ? 0.24 : 0.15),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )
                        .accessibilityHidden(true)

                    Spacer(minLength: 4)

                    if let badge, !badge.isEmpty {
                        Text(badge)
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(tint, in: Capsule())
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(density.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGlassSurface(
                cornerRadius: density.cardCornerRadius,
                tint: tint,
                interactive: true
            )
            .contentShape(RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 1-Tap Pinned Quick Presets Strip

    private var quickPresetsSection: some View {
        VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
            HStack(spacing: 6) {
                Image(systemName: "star.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.yellow)
                    .accessibilityHidden(true)

                Text("Quick Presets")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .accessibilityAddTraits(.isHeader)

                Text("\(visiblePinnedPresets.count)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(.quaternary.opacity(0.65), in: Capsule())

                Spacer()

                if let onBrowseTools {
                    Button {
                        StudioHaptics.selection()
                        onBrowseTools()
                    } label: {
                        HStack(spacing: 4) {
                            Text("Manage")
                                .font(.caption.weight(.semibold))
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .accessibilityHidden(true)
                        }
                        .foregroundStyle(.blue)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("home.quickPresets.manage")
                }
            }
            .padding(.horizontal, 2)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: density.gridSpacing) {
                    ForEach(visiblePinnedPresets) { preset in
                        quickPresetCard(for: preset)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.quickPresets")
    }

    private func resolvedDropURLs(from urls: [URL]) -> [URL] {
        let active = shell.dragSession.activeURLs
        if urls.count == 1, active.count > 1, let first = urls.first, active.contains(first) {
            return active
        }
        return urls
    }

    private func quickPresetCard(for preset: StudioSavedPreset) -> some View {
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
        let isTargeted = targetedPresetID == preset.id && isSupportedForDrag

        return Button {
            StudioHaptics.selection()
            shell.openPreset(preset)
        } label: {
            VStack(alignment: .leading, spacing: density == .compact ? 6 : 8) {
                HStack(alignment: .top) {
                    Image(systemName: preset.systemImage)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tint)
                        .frame(width: 30, height: 30)
                        .background(
                            tint.opacity(reduceTransparency ? 0.24 : 0.15),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .accessibilityHidden(true)

                    Spacer(minLength: 4)

                    Image(systemName: "star.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(preset.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if !preset.subtitle.isEmpty {
                        Text(preset.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(density.cardPadding)
            .frame(width: density == .compact ? 164 : 182, alignment: .leading)
            .studioGlassSurface(
                cornerRadius: density.cardCornerRadius,
                tint: tint,
                interactive: true
            )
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
        .scaleEffect(isTargeted && !reduceMotion ? 1.02 : 1)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: isTargeted)
        .dropDestination(for: URL.self) { items, _ in
            targetedPresetID = nil
            return shell.deliverDroppedFiles(resolvedDropURLs(from: items), to: route)
        } isTargeted: { targeted in
            if targeted {
                shell.dragSession.touch()
                targetedPresetID = isSupportedForDrag ? preset.id : nil
            } else if targetedPresetID == preset.id {
                targetedPresetID = nil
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
                studioToast?.show("Removed from Quick Presets", systemImage: "star.slash", tint: .secondary)
            } label: {
                Label("Unpin from Home", systemImage: "star.slash")
            }
        }
        .accessibilityIdentifier("home.preset.\(preset.id)")
        .accessibilityLabel(preset.title)
        .accessibilityHint(preset.subtitle)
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

    // MARK: - Smart Paste Action Strip

    private func smartPasteStrip(for pending: PendingSmartPaste) -> some View {
        VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
            HStack(spacing: 8) {
                Image(systemName: "doc.on.clipboard.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.purple)
                    .accessibilityHidden(true)

                Text(pending.summary)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 6)

                Button {
                    StudioHaptics.selection()
                    shell.pendingSmartPaste = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss smart paste")
                .accessibilityIdentifier("home.smartPaste.dismiss")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: density == .compact ? 6 : 8) {
                    ForEach(pending.options) { option in
                        Button {
                            StudioHaptics.lightImpact()
                            shell.executeSmartPaste(option)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: option.systemImage)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(option.tint)
                                    .accessibilityHidden(true)

                                Text(option.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(option.tint.opacity(0.14), in: Capsule())
                            .overlay {
                                Capsule().strokeBorder(option.tint.opacity(0.28), lineWidth: 1)
                            }
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("home.smartPaste.\(option.id)")
                    }
                }
                .padding(.vertical, 1)
            }
        }
        .padding(density.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .purple)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.smartPaste")
    }

    // MARK: - Storage Saved & Studio Status Card

    private var studioPulseCard: some View {
        let activity = shell.convert.activity
        let outputsCount = recentOutputsCount
        let hasOutputs = outputsCount > 0

        let tint: Color
        if activity.savedBytes > 0 {
            tint = .green
        } else if hasOutputs {
            tint = .blue
        } else {
            tint = .accentColor
        }

        let symbol: String
        if activity.savedBytes > 0 {
            symbol = "checkmark.seal.fill"
        } else if hasOutputs {
            symbol = "tray.full.fill"
        } else {
            symbol = "waveform.path.ecg"
        }

        let headline: String
        if activity.savedBytes > 0 {
            headline = "Saved \(ByteFormat.string(activity.savedBytes))"
        } else if activity.completed > 0 {
            headline = "\(activity.completed) Completed"
        } else if hasOutputs {
            headline = outputsCount == 1 ? "1 Recent Output" : "\(outputsCount) Recent Outputs"
        } else {
            headline = "Studio Ready"
        }

        let subtitle = pulseSubtitle(activity: activity, outputsCount: outputsCount)
        let actionTitle = hasOutputs ? "View Outputs" : "Open Library"

        return HStack(alignment: .center, spacing: 10) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(
                    tint.opacity(reduceTransparency ? 0.24 : 0.14),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(headline)
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if hasOutputs && (activity.savedBytes > 0 || activity.completed > 0) {
                        Text("\(outputsCount) \(outputsCount == 1 ? "output" : "outputs")")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                tint.opacity(reduceTransparency ? 0.24 : 0.14),
                                in: Capsule()
                            )
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }

                Text(subtitle)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Button {
                StudioHaptics.selection()
                if hasOutputs {
                    if let onOpenOutputs {
                        onOpenOutputs()
                    } else {
                        isShowingOutputsSheet = true
                    }
                } else {
                    onOpen(ToolRoute(toolID: shell.convert.tool.id))
                }
            } label: {
                Text(actionTitle)
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(tint)
            .controlSize(.small)
            .accessibilityIdentifier(hasOutputs ? "home.viewOutputs" : "home.openLibrary")
        }
        .padding(density.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: tint)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.storagePulse")
    }

    private func pulseSubtitle(activity: ActivitySummary, outputsCount: Int) -> String {
        if activity.savedBytes > 0 {
            return "\(activity.completed) finished · Everything stays offline"
        }
        if outputsCount > 0 {
            return "Ready to preview, share, or send nearby"
        }
        if activity.completed > 0 {
            return "All tools ready offline"
        }
        return "\(shell.visibleScenes.count) offline suites ready on device"
    }

    // MARK: - Pinned & Recent Quick-Jump Strip

    private var pinnedQuickJumpSection: some View {
        VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
            HStack {
                Text("Pinned & Recent")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .accessibilityAddTraits(.isHeader)

                Spacer()

                if let onBrowseTools {
                    Button {
                        StudioHaptics.selection()
                        onBrowseTools()
                    } label: {
                        HStack(spacing: 4) {
                            Text("Browse All Tools")
                                .font(.caption.weight(.semibold))
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .accessibilityHidden(true)
                        }
                        .foregroundStyle(.blue)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("home.browseAllTools")
                }
            }
            .padding(.horizontal, 2)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: density.gridSpacing) {
                    ForEach(quickJumpItems) { item in
                        quickJumpCard(for: item)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func quickJumpCard(for item: QuickJumpItem) -> some View {
        let tint = IOSTint.color(for: item.scene.id)
        let dragActive = shell.dragSession.isActive
        let isSupportedForDrag =
            !dragActive
            || StudioToolInputCompatibility.supports(
                urls: shell.dragSession.activeURLs,
                toolID: item.route.toolID,
                page: item.route.page
            )
        let isTargeted = targetedJumpID == item.id && isSupportedForDrag

        return Button {
            StudioHaptics.selection()
            onOpen(item.route)
        } label: {
            VStack(alignment: .leading, spacing: density == .compact ? 6 : 8) {
                HStack(alignment: .top) {
                    Image(systemName: item.scene.tool.systemImage)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tint)
                        .frame(width: 30, height: 30)
                        .background(
                            tint.opacity(reduceTransparency ? 0.24 : 0.15),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .accessibilityHidden(true)

                    Spacer(minLength: 4)

                    if let badge = item.badge {
                        Text(badge)
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(tint, in: Capsule())
                    } else if item.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(tint)
                            .accessibilityHidden(true)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.scene.tool.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(item.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(density.cardPadding)
            .frame(width: density == .compact ? 156 : 172, alignment: .leading)
            .studioGlassSurface(
                cornerRadius: density.cardCornerRadius,
                tint: tint,
                interactive: true
            )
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
        .scaleEffect(isTargeted && !reduceMotion ? 1.02 : 1)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: isTargeted)
        .dropDestination(for: URL.self) { items, _ in
            targetedJumpID = nil
            return shell.deliverDroppedFiles(resolvedDropURLs(from: items), to: item.route)
        } isTargeted: { targeted in
            if targeted {
                shell.dragSession.touch()
                targetedJumpID = isSupportedForDrag ? item.id : nil
            } else if targetedJumpID == item.id {
                targetedJumpID = nil
            }
        }
        .contextMenu {
            Button {
                StudioHaptics.selection()
                onOpen(item.route)
            } label: {
                Label("Open", systemImage: "arrow.up.right.square")
            }
            Button {
                StudioHaptics.selection()
                shell.toolUsage.togglePin(toolID: item.scene.id)
            } label: {
                Label(
                    item.isPinned ? "Unpin" : "Pin to Top",
                    systemImage: item.isPinned ? "pin.slash" : "pin"
                )
            }
        }
        .accessibilityIdentifier("home.tool.\(item.scene.id)")
        .accessibilityLabel(item.scene.tool.title)
        .accessibilityHint(item.subtitle)
    }

    private func makeQuickJumpItem(scene: AnyIOSToolScene, page: String?) -> QuickJumpItem {
        let isPinned = shell.toolUsage.isPinned(scene.id)
        let queueBadge =
            scene.id == shell.convert.tool.id && shell.convert.activity.queue > 0
            ? "\(shell.convert.activity.queue)"
            : nil
        let subtitle: String =
            if let page, !page.isEmpty {
                page.replacingOccurrences(of: "-", with: " ").localizedCapitalized
            } else {
                IOSTint.subtitle(for: scene.id)
            }
        let id = page.map { "\(scene.id).\($0)" } ?? scene.id
        return QuickJumpItem(
            id: id,
            scene: scene,
            route: ToolRoute(toolID: scene.id, page: page),
            subtitle: subtitle,
            isPinned: isPinned,
            badge: queueBadge
        )
    }

    // MARK: - Workflow Recipes & Diagnostics Shortcuts

    private var utilityShortcutsSection: some View {
        VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
            Text("Workflow & System")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .padding(.horizontal, 2)
                .accessibilityAddTraits(.isHeader)

            LazyVGrid(columns: dockColumns, spacing: density.gridSpacing) {
                utilityShortcutCard(
                    title: "Workflow Recipes",
                    subtitle: "Multi-step pipelines",
                    systemImage: "flowchart",
                    tint: .purple
                ) {
                    StudioHaptics.selection()
                    shell.openRecipes()
                }
                .accessibilityIdentifier("home.quickRecipes")

                utilityShortcutCard(
                    title: "Diagnostics",
                    subtitle: "Logs & offline report",
                    systemImage: "stethoscope",
                    tint: .orange
                ) {
                    StudioHaptics.selection()
                    shell.openDiagnostics()
                }
                .accessibilityIdentifier("home.quickDiagnostics")
            }
        }
    }

    private func utilityShortcutCard(
        title: String,
        subtitle: String,
        systemImage: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 32, height: 32)
                    .background(
                        tint.opacity(reduceTransparency ? 0.24 : 0.14),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(density.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGlassSurface(
                cornerRadius: density.cardCornerRadius,
                tint: tint,
                interactive: true
            )
            .contentShape(RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
