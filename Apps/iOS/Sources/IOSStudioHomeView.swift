import AppCore
import AppServices
import Convert
import SwiftUI
import UniformTypeIdentifiers

/// Unified cross-tool Studio Home for iPhone and iPad: universal file drop canvas, quick studio actions,
/// live pulse summary, pinned-first Bento suite gallery, and shareable recent outputs.
struct IOSStudioHomeView: View {
    @Bindable var shell: IOSShell
    let onOpen: (ToolRoute) -> Void

    @Environment(\.studioDensity) private var density
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isImporting = false

    private var orderedScenes: [AnyIOSToolScene] {
        let active = shell.visibleScenes
        let byID = Dictionary(uniqueKeysWithValues: active.map { ($0.id, $0) })
        return shell.toolUsage.orderedToolIDs(from: active.map(\.id)).compactMap { byID[$0] }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: density.sectionSpacing) {
                heroDropSection
                if let pending = shell.pendingSmartPaste {
                    smartPasteStrip(for: pending)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                quickActionsStrip
                studioPulseCard
                suitesGridSection
                if !shell.recentOutputs.entries.isEmpty {
                    recentOutputsSection
                }
            }
            .padding(density.cardPadding)
            .padding(.bottom, 16)
            .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: shell.pendingSmartPaste)
        }
        .studioFileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.movie, .image, .pdf, .data],
            allowsMultipleSelection: true
        ) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            Task { await shell.routeImportedFiles(urls) }
        }
    }

    // MARK: - Hero Drop Canvas

    private var heroDropSection: some View {
        StudioHeroDropCanvas(
            title: "Import Files to Begin",
            subtitle: "Pick videos, photos, PDFs, or archives — routed straight to the right offline tool.",
            systemImage: "sparkles.rectangle.stack.fill",
            tint: .blue,
            badges: ["Video", "Photo", "PDF", "Archive"],
            primaryButtonTitle: "Choose Files…",
            onPrimaryAction: {
                StudioHaptics.lightImpact()
                isImporting = true
            }
        )
        .accessibilityIdentifier("home.heroDrop")
    }

    // MARK: - Smart Paste Action Strip

    private func smartPasteStrip(for pending: PendingSmartPaste) -> some View {
        VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
            HStack(spacing: 8) {
                Image(systemName: "doc.on.clipboard.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.blue)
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
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .blue)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.smartPaste")
    }

    // MARK: - Quick Studio Actions

    private var quickActionsStrip: some View {
        let peerCount = shell.continuityDrop.peers.count
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: density == .compact ? 8 : 10) {
                quickActionPill(
                    title: "Paste",
                    systemImage: "doc.on.clipboard",
                    tint: .blue,
                    badge: nil
                ) {
                    StudioHaptics.lightImpact()
                    shell.smartPasteFromClipboard()
                }
                .accessibilityIdentifier("home.quickPaste")

                quickActionPill(
                    title: "Workflow Recipes",
                    systemImage: "flowchart",
                    tint: .purple,
                    badge: nil
                ) {
                    StudioHaptics.selection()
                    shell.openRecipes()
                }
                .accessibilityIdentifier("home.quickRecipes")

                quickActionPill(
                    title: "Continuity Drop",
                    systemImage: "antenna.radiowaves.left.and.right",
                    tint: .teal,
                    badge: peerCount > 0 ? "\(peerCount)" : nil
                ) {
                    StudioHaptics.selection()
                    shell.openContinuityDrop()
                }
                .accessibilityLabel(
                    peerCount > 0 ? "Continuity Drop, \(peerCount) nearby" : "Continuity Drop"
                )
                .accessibilityIdentifier("home.quickContinuity")

                quickActionPill(
                    title: "Diagnostics",
                    systemImage: "stethoscope",
                    tint: .orange,
                    badge: nil
                ) {
                    StudioHaptics.selection()
                    shell.openDiagnostics()
                }
                .accessibilityIdentifier("home.quickDiagnostics")
            }
            .padding(.vertical, 2)
        }
    }

    private func quickActionPill(
        title: String,
        systemImage: String,
        tint: Color,
        badge: String?,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: systemImage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)

                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if let badge, !badge.isEmpty {
                    Text(badge)
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(tint, in: Capsule())
                }
            }
            .padding(.horizontal, density == .compact ? 11 : 13)
            .padding(.vertical, density == .compact ? 7 : 9)
            .studioGlassSurface(cornerRadius: 20, tint: tint, interactive: true)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Compact Studio Pulse / Media Summary Card

    private var studioPulseCard: some View {
        let activity = shell.convert.activity
        let globalSummary = shell.globalActivity.summary
        let hasQueueWork = activity.queue > 0
        let hasGlobalWork = globalSummary.hasActiveWork
        let progress = activity.runningProgress ?? globalSummary.overallProgress

        let tint: Color =
            if hasQueueWork {
                shell.convert.queuePause.isPaused && !shell.convert.waitsForStart ? .orange : .blue
            } else if hasGlobalWork {
                .blue
            } else if activity.savedBytes > 0 {
                .green
            } else {
                .accentColor
            }

        let symbol: String =
            if hasQueueWork {
                shell.convert.queuePause.isPaused && !shell.convert.waitsForStart
                    ? "pause.circle.fill" : "arrow.triangle.2.circlepath"
            } else if hasGlobalWork {
                "gauge.with.dots.needle.67percent"
            } else if activity.savedBytes > 0 {
                "checkmark.seal.fill"
            } else {
                "waveform.path.ecg"
            }

        let headline: String =
            if hasQueueWork {
                globalSummary.hasActiveWork ? globalSummary.headline : "Media Queue"
            } else if hasGlobalWork {
                globalSummary.headline
            } else if activity.savedBytes > 0 {
                "Saved \(ByteFormat.string(activity.savedBytes))"
            } else if activity.completed > 0 {
                "\(activity.completed) Completed"
            } else {
                "Studio Ready"
            }

        let subtitle: String = pulseSubtitle(activity: activity, globalSummary: globalSummary)
        let actionTitle = hasQueueWork ? "View Queue" : "Open Library"

        return VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(headline)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                Button {
                    StudioHaptics.selection()
                    if hasQueueWork {
                        onOpen(ToolRoute(toolID: shell.convert.tool.id, page: IOSPage.queue.rawValue))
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
                .accessibilityIdentifier(hasQueueWork ? "home.continue" : "home.openLibrary")
            }

            if let progress, hasQueueWork || hasGlobalWork {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .tint(tint)
            }
        }
        .padding(density.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: tint)
        .accessibilityElement(children: .contain)
    }

    private func pulseSubtitle(
        activity: ActivitySummary,
        globalSummary: StudioActivitySummary
    ) -> String {
        if activity.queue > 0 {
            if shell.convert.waitsForStart {
                return activity.queue == 1 ? "1 item ready to start" : "\(activity.queue) items ready to start"
            }
            if let pause = shell.convert.queuePause.statusText {
                return pause
            }
            if let progress = activity.runningProgress {
                return "In progress · \(Int((progress * 100).rounded()))%"
            }
            return activity.queue == 1 ? "1 item waiting" : "\(activity.queue) items waiting"
        }
        if globalSummary.hasActiveWork {
            let activeTotal = globalSummary.activeCount + globalSummary.pausedCount
            return activeTotal == 1 ? "1 active studio task" : "\(activeTotal) active studio tasks"
        }
        if activity.savedBytes > 0 {
            return "\(activity.completed) finished · Everything stays offline"
        }
        if activity.completed > 0 {
            return "All tools ready offline"
        }
        return "\(shell.visibleScenes.count) offline suites ready on device"
    }

    // MARK: - Pinned & Studio Suites Bento Grid

    private var suitesGridSection: some View {
        VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
            HStack {
                Text("Studio Suites")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(orderedScenes.count)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(.quaternary.opacity(0.65), in: Capsule())
                    .accessibilityLabel("\(orderedScenes.count) suites")
            }
            .padding(.horizontal, 2)

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 155), spacing: density.gridSpacing)],
                spacing: density.gridSpacing
            ) {
                ForEach(orderedScenes) { scene in
                    suiteCard(for: scene)
                }
            }
        }
    }

    private func suiteCard(for scene: AnyIOSToolScene) -> some View {
        let isPinned = shell.toolUsage.isPinned(scene.id)
        let badge =
            scene.id == shell.convert.tool.id && shell.convert.activity.queue > 0
            ? "\(shell.convert.activity.queue)"
            : nil

        return Button {
            StudioHaptics.selection()
            onOpen(ToolRoute(toolID: scene.id))
        } label: {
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
        .accessibilityIdentifier("home.tool.\(scene.id)")
        .accessibilityLabel(scene.tool.title)
        .accessibilityHint(IOSTint.subtitle(for: scene.id))
    }

    // MARK: - Recent Outputs Horizontal Strip

    private var recentOutputsSection: some View {
        let items = Array(shell.recentOutputs.entries.prefix(8))
        return VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
            HStack {
                Text("Recent Outputs")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Clear") {
                    StudioHaptics.selection()
                    shell.recentOutputs.clear()
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Clear recent outputs")
            }
            .padding(.horizontal, 2)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: density.gridSpacing) {
                    ForEach(items) { record in
                        recentOutputCard(for: record)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    @ViewBuilder
    private func recentOutputCard(for record: RecentOutputRecord) -> some View {
        let existing = shell.recentOutputs.existingURLs(for: record)
        let tint = IOSTint.color(for: record.toolID)
        let card = recentOutputCardContent(record: record, existing: existing, tint: tint)

        if let firstURL = existing.first {
            card.draggable(firstURL)
        } else {
            card
        }
    }

    private func recentOutputCardContent(
        record: RecentOutputRecord,
        existing: [URL],
        tint: Color
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: existing.isEmpty ? "doc.questionmark" : "doc.fill")
                .font(.callout.weight(.semibold))
                .foregroundStyle(existing.isEmpty ? Color.secondary : tint)
                .frame(width: 30, height: 30)
                .background(tint.opacity(0.14), in: Circle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(record.actionTitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(
                    record.bytesSaved > 0
                        ? "Saved \(ByteFormat.string(record.bytesSaved))"
                        : "\(record.outputPaths.count) file(s)"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            if let first = existing.first {
                ShareLink(items: existing) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Share \(first.lastPathComponent)")
            } else {
                Text("Moved")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, density.cardPadding - 2)
        .padding(.vertical, density.rowVerticalPadding + 4)
        .frame(width: density == .compact ? 215 : 245, alignment: .leading)
        .studioGlassSurface(
            cornerRadius: density.cardCornerRadius,
            tint: existing.isEmpty ? nil : tint
        )
        .accessibilityElement(children: .contain)
    }
}
