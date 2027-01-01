import AppCore
import AppKit
import AppServices
import AppUI
import AudioTool
import CleanerTool
import Convert
import FileLabTool
import MetadataTool
import PDFTool
import SwiftUI
import UniformTypeIdentifiers

/// Cross-tool Studio Home workspace for macOS: Liquid Glass command bar, universal drop canvas,
/// live active work strip, live storage and queue pulse, pinned-first suite Bento grid, recent quick jumps,
/// and recent outputs.
struct MacStudioHomeView: View {
    let shell: MacShell

    @Environment(\.studioDensity) private var density
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var isDropTargeted = false
    @State private var isPickingFiles = false
    @State private var hoveredPresetID: String?

    private var hasLiveActiveWork: Bool {
        shell.convert.isPreparingToQueue
            || !shell.convert.queuedJobs.isEmpty
            || shell.globalActivity.summary.hasActiveWork
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: density.sectionSpacing) {
                commandBar

                StudioHeroDropCanvas(
                    title: "Drop Any File or Folder to Begin",
                    subtitle: "Auto-routes videos, photos, PDFs, archives, and folders "
                        + "straight to the right offline tool.",
                    systemImage: "arrow.down.doc.fill",
                    tint: .blue,
                    badges: ["4K Video", "PDF", "HEIC / PNG", "ZIP / AAR"],
                    primaryButtonTitle: "Choose Files…",
                    isTargeted: isDropTargeted,
                    onPrimaryAction: { isPickingFiles = true }
                )

                if hasLiveActiveWork {
                    liveActivityStrip
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                }

                if let pending = shell.pendingWindowDrop {
                    windowDropActionBar(pending)
                }

                if let pending = shell.pendingSmartPaste {
                    smartPasteActionBar(pending)
                }

                storageAndActivityPulseCard

                if !pinnedPresets.isEmpty {
                    pinnedPresetsSection
                }

                suitesBentoSection

                if !recentPills.isEmpty {
                    recentQuickJumpsSection
                }

                if !shell.recentOutputs.entries.isEmpty {
                    recentOutputsSection
                }
            }
            .padding(density.cardPadding + 4)
            .frame(maxWidth: 1080, alignment: .leading)
            .frame(maxWidth: .infinity)
            .animation(
                Motion.animation(.smooth(duration: 0.24), reduceMotion: reduceMotion),
                value: hasLiveActiveWork
            )
        }
        .onPasteCommand(of: [.fileURL, .image, .plainText]) { _ in
            shell.smartPasteFromClipboard()
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty else { return false }
            shell.handleWindowDrop(urls)
            return true
        } isTargeted: { targeted in
            withAnimation(Motion.animation(.snappy(duration: 0.2), reduceMotion: reduceMotion)) {
                isDropTargeted = targeted
            }
        }
        .studioFileImporter(
            isPresented: $isPickingFiles,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result, !urls.isEmpty {
                shell.handleWindowDrop(urls)
            }
        }
    }

    // MARK: - Live Active Work Strip

    private var liveActivityStrip: some View {
        let hasQueueJobs = !shell.convert.queuedJobs.isEmpty
        let hasQueueWork = shell.convert.isPreparingToQueue || hasQueueJobs
        let globalSummary = shell.globalActivity.summary
        let isPaused =
            hasQueueJobs
            && (shell.services.queuePause.isPaused || shell.convert.isQueuePaused)
            && !shell.convert.waitsForStart
        let rawProgress = shell.convert.activeRunningProgress ?? globalSummary.overallProgress
        let clampedProgress = rawProgress.map { min(max($0, 0), 1) }

        let activeCount: Int
        if hasQueueJobs {
            activeCount = shell.convert.queuedJobs.count
        } else if globalSummary.activeCount + globalSummary.pausedCount > 0 {
            activeCount = globalSummary.activeCount + globalSummary.pausedCount
        } else {
            activeCount = 1
        }

        let stripTint: Color
        if isPaused {
            stripTint = .orange
        } else if shell.convert.isPreparingToQueue && !hasQueueJobs {
            stripTint = .indigo
        } else {
            stripTint = .blue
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

        let badgeText: String
        if shell.convert.isPreparingToQueue && !hasQueueJobs {
            badgeText = "Preparing"
        } else if isPaused {
            badgeText = "Paused"
        } else if hasQueueJobs && shell.convert.waitsForStart {
            badgeText = "\(activeCount) Queued"
        } else {
            badgeText = "\(activeCount) Active"
        }

        let detailText: String
        if shell.convert.isPreparingToQueue && !hasQueueJobs {
            detailText = "Staging items for offline processing"
        } else if isPaused {
            detailText = shell.services.queuePause.statusText ?? "Paused · Resume anytime"
        } else if hasQueueJobs && shell.convert.waitsForStart {
            detailText = "\(activeCount) \(activeCount == 1 ? "item" : "items") ready to start"
        } else if let clampedProgress {
            let pct = Int((clampedProgress * 100).rounded())
            detailText = "\(pct)% complete · \(activeCount) active"
        } else {
            detailText = "\(activeCount) active studio \(activeCount == 1 ? "task" : "tasks")"
        }

        let isResumeAction = isPaused || shell.convert.waitsForStart
        let controlSize: ControlSize = density == .compact ? .small : .regular

        return HStack(spacing: density == .compact ? 10 : 14) {
            liveActivityIndicator(progress: clampedProgress, isPaused: isPaused, tint: stripTint)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(headline)
                        .font(.callout.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Text(badgeText)
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(stripTint)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            stripTint.opacity(reduceTransparency ? 0.24 : 0.14),
                            in: Capsule()
                        )
                        .fixedSize(horizontal: true, vertical: false)
                }

                HStack(spacing: 10) {
                    if let clampedProgress {
                        ProgressView(value: clampedProgress)
                            .progressViewStyle(.linear)
                            .tint(stripTint)
                            .frame(maxWidth: 220)
                            .accessibilityHidden(true)
                    }

                    Text(detailText)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                if hasQueueJobs {
                    Button {
                        StudioHaptics.selection()
                        shell.services.toggleQueuePaused()
                    } label: {
                        Label(
                            isResumeAction ? "Resume" : "Pause",
                            systemImage: isResumeAction ? "play.fill" : "pause.fill"
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(controlSize)
                    .help(isResumeAction ? "Resume the queue" : "Pause the queue")
                }

                if hasQueueWork {
                    Button {
                        StudioHaptics.selection()
                        shell.showQueue()
                    } label: {
                        Label("Open Queue", systemImage: "list.bullet.rectangle.portrait")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(stripTint)
                    .controlSize(controlSize)
                    .help("Open Queue")
                } else {
                    Button {
                        StudioHaptics.selection()
                        shell.globalActivity.isDrawerPresented = true
                    } label: {
                        Label("View Activity", systemImage: "gauge.with.dots.needle.67percent")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(stripTint)
                    .controlSize(controlSize)
                    .help("Open Studio Activity drawer")
                }
            }
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density == .compact ? 10 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: stripTint)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Live Activity: \(headline)")
    }

    private func liveActivityIndicator(progress: Double?, isPaused: Bool, tint: Color) -> some View {
        let ringSize: CGFloat = density == .compact ? 32 : 36
        return ZStack {
            if let progress {
                Circle()
                    .stroke(tint.opacity(reduceTransparency ? 0.28 : 0.18), lineWidth: 3)

                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(
                        Motion.animation(.easeOut(duration: 0.2), reduceMotion: reduceMotion),
                        value: progress
                    )

                Text("\(Int((progress * 100).rounded()))%")
                    .font(.system(size: density == .compact ? 8 : 9, weight: .bold))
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

    // MARK: - Top Studio Command Bar

    private var commandBar: some View {
        let peerCount = shell.continuityDrop.peers.count
        return HStack(spacing: density == .compact ? 8 : 10) {
            Button {
                shell.openCommandPalette()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text("Jump to any tool, action, or workflow…")
                        .font(density == .compact ? .callout : .body)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text("⌘K")
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary.opacity(0.75), in: .rect(cornerRadius: 5))
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, density == .compact ? 7 : 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .studioGlassSurface(cornerRadius: 12, interactive: true)
            }
            .buttonStyle(.plain)
            .help("Open Quick Launcher (⌘K)")
            .accessibilityLabel("Open Quick Launcher")

            commandPill(
                title: "Paste",
                systemImage: "doc.on.clipboard",
                tint: .blue,
                isActive: shell.pendingSmartPaste != nil,
                badgeCount: nil
            ) {
                shell.smartPasteFromClipboard()
            }
            .help("Smart Paste from Clipboard (⇧⌘V)")

            commandPill(
                title: "Recipes",
                systemImage: "flowchart",
                tint: .purple,
                isActive: shell.isShowingRecipesStudio,
                badgeCount: nil
            ) {
                shell.openRecipesStudio()
            }
            .help("Open Workflow Recipes Studio (⇧⌘R)")

            commandPill(
                title: "Drop Shelf",
                systemImage: "tray.and.arrow.down",
                tint: .accentColor,
                isActive: shell.isDropShelfVisible,
                badgeCount: nil
            ) {
                shell.toggleDropShelf()
            }
            .help("Toggle Floating Drop Shelf (⇧⌘D)")

            commandPill(
                title: "Nearby",
                systemImage: "antenna.radiowaves.left.and.right",
                tint: .teal,
                isActive: shell.isShowingContinuityDrop || peerCount > 0,
                badgeCount: peerCount > 0 ? peerCount : nil
            ) {
                shell.openContinuityDrop()
            }
            .help("Open Offline Continuity Drop to send or receive files with nearby devices")
            .accessibilityLabel(peerCount > 0 ? "Nearby, \(peerCount) available" : "Nearby")
        }
    }

    private func commandPill(
        title: String,
        systemImage: String,
        tint: Color,
        isActive: Bool,
        badgeCount: Int?,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let badgeCount {
                    Text("\(badgeCount)")
                        .font(.caption2.monospacedDigit().weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(tint, in: Capsule())
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, density == .compact ? 7 : 9)
            .studioGlassSurface(cornerRadius: 12, tint: isActive ? tint : nil, interactive: true)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Pending Drop Contextual Action Strip

    private func windowDropActionBar(_ pending: UniversalDropPartition) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label(
                    pending.hasAnySupported
                        ? "\(pending.summaryText) ready"
                        : "\(pending.unsupported.count) file(s) ready",
                    systemImage: "sparkles"
                )
                .font(.callout.weight(.semibold))
                Spacer()
                Button {
                    shell.clearPendingWindowDrop()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .help("Dismiss dropped files")
                .accessibilityLabel("Dismiss dropped files")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if !pending.convertibleMedia.isEmpty {
                        dropChip("Shrink Media", systemImage: "film", tint: .blue) {
                            shell.runWindowDropMedia()
                        }
                    }
                    if !pending.images.isEmpty {
                        dropChip("Image Studio", systemImage: "wand.and.stars.inverse", tint: .purple) {
                            shell.routeWindowDropToFileLab(action: .imageStudio)
                        }
                    }
                    if pending.pdfs.count >= 2 {
                        dropChip("Merge PDFs", systemImage: "doc.on.doc", tint: .orange) {
                            shell.routeWindowDropPDFs(to: .merge)
                        }
                    }
                    if !pending.pdfs.isEmpty {
                        dropChip("Organize Pages", systemImage: "rectangle.grid.2x2", tint: .orange) {
                            shell.routeWindowDropPDFs(to: .organize)
                        }
                        dropChip("Compress PDF", systemImage: "arrow.down.circle", tint: .orange) {
                            shell.routeWindowDropPDFs(to: .compress)
                        }
                        dropChip("OCR PDF", systemImage: "doc.text.viewfinder", tint: .orange) {
                            shell.routeWindowDropPDFs(to: .ocr)
                        }
                    }
                    if !pending.audioCapable.isEmpty {
                        dropChip("Transcribe", systemImage: "waveform", tint: .teal) {
                            shell.routeWindowDropAudio(to: .transcribe)
                        }
                        dropChip("Convert Audio", systemImage: "music.note", tint: .teal) {
                            shell.routeWindowDropAudio(to: .convert)
                        }
                    }
                    if pending.hasAnySupported {
                        dropChip("Strip Metadata", systemImage: "shield.checkered", tint: .green) {
                            shell.routeWindowDropToMetadata(action: .scrub)
                        }
                    }
                    dropChip("Clean ZIP / File Lab", systemImage: "archivebox", tint: .indigo) {
                        shell.routeWindowDropToFileLab(action: .archive)
                    }
                }
            }
        }
        .padding(density.cardPadding)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .accentColor)
    }

    // MARK: - Pending Smart Paste Action Strip

    private func smartPasteActionBar(_ pending: PendingSmartPaste) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label(pending.summary, systemImage: "doc.on.clipboard.fill")
                    .font(.callout.weight(.semibold))
                Spacer()
                Button {
                    shell.clearPendingSmartPaste()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .help("Dismiss pasted clipboard item")
                .accessibilityLabel("Dismiss pasted clipboard item")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(pending.options) { option in
                        dropChip(option.title, systemImage: option.systemImage, tint: option.tint) {
                            shell.executeSmartPaste(option)
                        }
                    }
                }
            }
        }
        .padding(density.cardPadding)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .blue)
    }

    private func dropChip(
        _ title: String,
        systemImage: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(tint.gradient, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Storage & Activity Pulse Card

    private var storageAndActivityPulseCard: some View {
        let activity = shell.services.activity
        let isPaused = shell.services.queuePause.isPaused
        let status: (label: String, detail: String, icon: String, tint: Color) =
            if !activity.isIdle {
                if isPaused {
                    (
                        "Paused",
                        "\(activity.queue) queued",
                        "pause.circle.fill",
                        .orange
                    )
                } else if let progress = activity.runningProgress {
                    (
                        "Active",
                        "\(Int((progress * 100).rounded()))% · \(activity.queue) in queue",
                        "bolt.circle.fill",
                        .blue
                    )
                } else {
                    (
                        "Active",
                        "\(activity.queue) in queue",
                        "bolt.circle.fill",
                        .blue
                    )
                }
            } else {
                ("Idle", "Ready offline", "checkmark.circle.fill", .green)
            }

        return HStack(spacing: density == .compact ? 12 : 16) {
            HStack(spacing: 10) {
                Image(systemName: status.icon)
                    .font(.title2)
                    .foregroundStyle(status.tint)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Queue")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                        Text(status.label)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(status.tint)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(status.tint.opacity(0.14), in: Capsule())
                    }
                    Text(status.detail)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }

            Divider()
                .frame(height: 30)

            pulseMetric(
                label: "Completed",
                value: "\(activity.completed)",
                tint: .primary
            )

            Divider()
                .frame(height: 30)

            pulseMetric(
                label: "Storage Saved",
                value: ByteFormat.string(activity.savedBytes),
                tint: activity.savedBytes > 0 ? .green : .primary
            )

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                Button("Open Media") {
                    shell.openTool(id: shell.convert.tool.id)
                }
                .buttonStyle(.bordered)
                .controlSize(density == .compact ? .small : .regular)
                .help("Open Media suite")

                Button("Open Queue") {
                    shell.showQueue()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(density == .compact ? .small : .regular)
                .help("Open Queue")
            }
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density == .compact ? 10 : 13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
        .accessibilityElement(children: .contain)
    }

    private func pulseMetric(label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Pinned Quick Presets Strip

    private var pinnedPresets: [StudioSavedPreset] {
        shell.presetFavorites.pinnedPresets.filter { shell.isPresetAvailable($0) }
    }

    private var pinnedPresetsSection: some View {
        let allAvailablePresets = shell.presetFavorites.recentPresets.filter { shell.isPresetAvailable($0) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "pin.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                    Text("Pinned Quick Presets")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                }

                Spacer(minLength: 8)

                Menu {
                    ForEach(allAvailablePresets) { preset in
                        Button {
                            StudioHaptics.selection()
                            shell.presetFavorites.togglePin(id: preset.id)
                        } label: {
                            Label(
                                preset.title,
                                systemImage: preset.isPinned ? "checkmark.circle.fill" : "circle"
                            )
                        }
                    }
                    Divider()
                    Button {
                        StudioHaptics.selection()
                        shell.presetFavorites.resetToDefaults()
                    } label: {
                        Label("Restore Default Presets", systemImage: "arrow.counterclockwise")
                    }
                } label: {
                    Label("Manage", systemImage: "slider.horizontal.3")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Pin or unpin quick presets")
                .accessibilityLabel("Manage pinned quick presets")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(pinnedPresets) { preset in
                        pinnedPresetCard(preset)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pinned Quick Presets")
    }

    private func pinnedPresetCard(_ preset: StudioSavedPreset) -> some View {
        let tint = preset.tint.color
        let isHovered = hoveredPresetID == preset.id
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let helpText = preset.subtitle.isEmpty ? "Launch \(preset.title)" : "\(preset.title) — \(preset.subtitle)"

        return Button {
            StudioHaptics.selection()
            shell.openPreset(preset)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: preset.systemImage)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(
                        tint.opacity(reduceTransparency ? 0.24 : 0.16),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(preset.title)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if preset.useCount > 0 {
                            Text("\(preset.useCount)×")
                                .font(.caption2.monospacedDigit().weight(.medium))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                    }

                    if !preset.subtitle.isEmpty {
                        Text(preset.subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, density == .compact ? 7 : 9)
            .frame(minWidth: 196, maxWidth: 256, alignment: .leading)
            .studioGlassSurface(cornerRadius: 14, tint: isHovered ? tint : nil, interactive: true)
            .overlay {
                if isHovered {
                    shape.strokeBorder(tint.opacity(reduceTransparency ? 0.65 : 0.45), lineWidth: 1)
                }
            }
            .scaleEffect(isHovered && !reduceMotion ? 1.012 : 1.0)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(Motion.animation(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                hoveredPresetID = hovering ? preset.id : (hoveredPresetID == preset.id ? nil : hoveredPresetID)
            }
        }
        .help(helpText)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(preset.title)
        .accessibilityHint(preset.subtitle.isEmpty ? "Launches this saved preset" : preset.subtitle)
        .contextMenu {
            Button {
                StudioHaptics.selection()
                shell.openPreset(preset)
            } label: {
                Label("Launch Preset", systemImage: "play.fill")
            }

            Button {
                StudioHaptics.selection()
                shell.presetFavorites.togglePin(id: preset.id)
            } label: {
                Label(
                    preset.isPinned ? "Unpin Preset" : "Pin Preset",
                    systemImage: preset.isPinned ? "pin.slash" : "pin"
                )
            }

            Divider()

            Button {
                StudioHaptics.selection()
                shell.presetFavorites.resetToDefaults()
            } label: {
                Label("Restore Default Presets", systemImage: "arrow.counterclockwise")
            }
        }
    }

    // MARK: - Studio Suites Bento Grid

    private var suitesBentoSection: some View {
        let columns = [GridItem(.adaptive(minimum: 210), spacing: density.gridSpacing)]
        return VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
            HStack {
                Text("Studio Suites")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("Right-click a suite to pin")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            LazyVGrid(columns: columns, spacing: density.gridSpacing) {
                ForEach(orderedSuites) { suite in
                    let pinned = shell.toolUsage.isPinned(suite.toolID)
                    Button {
                        shell.openTool(id: suite.toolID)
                    } label: {
                        StudioBentoCard(
                            title: suite.title,
                            subtitle: suite.subtitle,
                            systemImage: suite.systemImage,
                            tint: suite.tint,
                            badge: suite.badge,
                            isPinned: pinned
                        )
                    }
                    .buttonStyle(.plain)
                    .contentShape(
                        RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)
                    )
                    .help("Open \(suite.title)")
                    .contextMenu {
                        Button("Open \(suite.title)") {
                            shell.openTool(id: suite.toolID)
                        }
                        Button(pinned ? "Unpin" : "Pin to Top") {
                            shell.toolUsage.togglePin(toolID: suite.toolID)
                        }
                        if !suite.quickPages.isEmpty {
                            Divider()
                            ForEach(suite.quickPages, id: \.page) { quick in
                                Button(quick.label) {
                                    shell.openTool(id: suite.toolID, page: quick.page)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Recent Quick Jumps

    private var recentQuickJumpsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Recent Quick Jumps")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Clear") {
                    shell.toolUsage.clearRecents()
                }
                .font(.caption)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Clear recent quick jumps")
                .accessibilityLabel("Clear recent quick jumps")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(recentPills) { pill in
                        Button {
                            shell.openTool(id: pill.toolID, page: pill.page)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: pill.systemImage)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(pill.tint)
                                    .accessibilityHidden(true)
                                Text(pill.title)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, density.rowVerticalPadding)
                            .studioGlassSurface(cornerRadius: 16, interactive: true)
                        }
                        .buttonStyle(.plain)
                        .help("Open \(pill.title)")
                    }
                }
                .padding(.vertical, 1)
            }
        }
    }

    // MARK: - Recent Outputs

    private var recentOutputsSection: some View {
        let items = Array(shell.recentOutputs.entries.prefix(6))
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Recent Outputs")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Clear") {
                    shell.recentOutputs.clear()
                }
                .font(.caption)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Clear recent outputs")
                .accessibilityLabel("Clear recent outputs")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(items) { record in
                        let existing = shell.recentOutputs.existingURLs(for: record)
                        recentOutputRow(record: record, existing: existing)
                    }
                }
                .padding(.vertical, 1)
            }
        }
    }

    @ViewBuilder
    private func recentOutputRow(record: RecentOutputRecord, existing: [URL]) -> some View {
        let accessibilityText =
            existing.isEmpty
            ? "\(record.actionTitle), output moved or deleted"
            : "Reveal \(record.actionTitle) in Finder"
        let chip = Button {
            if !existing.isEmpty {
                NSWorkspace.shared.activateFileViewerSelecting(existing)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: existing.isEmpty ? "doc.questionmark" : "folder.fill")
                    .font(.caption)
                    .foregroundStyle(existing.isEmpty ? Color.secondary : Color.accentColor)
                    .accessibilityHidden(true)
                Text(record.actionTitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if record.bytesSaved > 0 {
                    Text("−\(ByteFormat.string(record.bytesSaved))")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.green)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, density.rowVerticalPadding)
            .studioGlassSurface(cornerRadius: 16, interactive: !existing.isEmpty)
        }
        .buttonStyle(.plain)
        .disabled(existing.isEmpty)
        .help(existing.isEmpty ? "Output moved or deleted" : "Reveal in Finder or drag to another app")
        .accessibilityLabel(accessibilityText)

        if let firstURL = existing.first {
            chip.draggable(firstURL)
        } else {
            chip
        }
    }

    // MARK: - Suite Descriptors

    private var orderedSuites: [StudioSuiteTile] {
        let queueCount = shell.services.activity.queue
        let mediaBadge = queueCount > 0 ? "\(queueCount) queued" : "Video & Photos"
        let base: [StudioSuiteTile] = [
            StudioSuiteTile(
                toolID: shell.convert.tool.id,
                title: shell.convert.tool.title,
                subtitle: "Shrink 4K video and photos offline with full metadata intact.",
                systemImage: shell.convert.tool.systemImage,
                tint: .blue,
                badge: mediaBadge,
                quickPages: []
            ),
            StudioSuiteTile(
                toolID: DocumentTool().id,
                title: "PDF",
                subtitle: "Organize pages, compare diffs, compress, merge, and run OCR.",
                systemImage: DocumentTool().systemImage,
                tint: .orange,
                badge: "\(PDFAction.allCases.count) tools",
                quickPages: [
                    ("Organize Pages", PDFAction.organize.id),
                    ("Compare PDFs", PDFAction.compare.id),
                    ("Compress PDF", PDFAction.compress.id),
                    ("Merge PDFs", PDFAction.merge.id),
                    ("OCR PDF", PDFAction.ocr.id),
                ]
            ),
            StudioSuiteTile(
                toolID: AudioTool().id,
                title: "Audio",
                subtitle: "Transcribe speech privately on-device and convert audio tracks.",
                systemImage: AudioTool().systemImage,
                tint: .teal,
                badge: "\(AudioAction.allCases.count) tools",
                quickPages: [
                    ("Transcribe Offline", AudioAction.transcribe.id),
                    ("Convert Audio", AudioAction.convert.id),
                ]
            ),
            StudioSuiteTile(
                toolID: MetadataTool().id,
                title: "Privacy",
                subtitle: "Audit embedded metadata, scrub EXIF tags, and batch rename.",
                systemImage: MetadataTool().systemImage,
                tint: .green,
                badge: "\(MetadataAction.allCases.count) tools",
                quickPages: [
                    ("Scrub Metadata", MetadataAction.scrub.id),
                    ("Inspect & Audit", MetadataAction.inspect.id),
                    ("Batch Rename", MetadataAction.rename.id),
                ]
            ),
            StudioSuiteTile(
                toolID: CleanerTool().id,
                title: "Cleaner",
                subtitle: "Audit disk usage, diff folders, and surface duplicate files.",
                systemImage: CleanerTool().systemImage,
                tint: .pink,
                badge: "\(CleanerAction.allCases.count) tools",
                quickPages: [
                    ("Storage Audit", CleanerAction.storageAudit.id),
                    ("Compare Folders", CleanerAction.folderDiff.id),
                    ("Find Duplicates", CleanerAction.duplicates.id),
                ]
            ),
            StudioSuiteTile(
                toolID: FileLabTool().id,
                title: "File Lab",
                subtitle: "Image Studio, batch resize, clean archives, QR, and dev utilities.",
                systemImage: FileLabTool().systemImage,
                tint: .indigo,
                badge: "\(FileLabAction.allCases.count) tools",
                quickPages: [
                    ("Screenshot & Image Studio", FileLabAction.imageStudio.id),
                    ("Batch Resize & Crop", FileLabAction.batchResize.id),
                    ("Text & Dev Utils", FileLabAction.devUtils.id),
                    ("Clean Archive", FileLabAction.archive.id),
                    ("QR & Barcodes", FileLabAction.qrStudio.id),
                ]
            ),
        ].filter { suite in shell.visibleTools.contains { $0.id == suite.toolID } }

        let byID = Dictionary(uniqueKeysWithValues: base.map { ($0.toolID, $0) })
        return shell.toolUsage.orderedToolIDs(from: base.map(\.toolID)).compactMap { byID[$0] }
    }

    private var recentPills: [StudioRecentPill] {
        let suitesByID = Dictionary(uniqueKeysWithValues: orderedSuites.map { ($0.toolID, $0) })
        return shell.toolUsage.recentEntries.prefix(6).compactMap { entry in
            guard let suite = suitesByID[entry.toolID] else { return nil }
            let suffix = entry.page.map { " · \($0.capitalized)" } ?? ""
            return StudioRecentPill(
                id: entry.id,
                toolID: entry.toolID,
                page: entry.page,
                title: "\(suite.title)\(suffix)",
                systemImage: suite.systemImage,
                tint: suite.tint
            )
        }
    }
}

private struct StudioSuiteTile: Identifiable {
    let toolID: String
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    let badge: String?
    let quickPages: [(label: String, page: String)]
    var id: String { toolID }
}

private struct StudioRecentPill: Identifiable {
    let id: String
    let toolID: String
    let page: String?
    let title: String
    let systemImage: String
    let tint: Color
}
