import AppCore
import AppKit
import AppServices
import AppUI
import AudioTool
import CleanerTool
import ConvertUI
import FileLabTool
import MetadataTool
import PDFTool
import QuickRunService
import SwiftUI
import UniformTypeIdentifiers

/// The menu bar Control Center hub: 1-click access to every tool, live queue status when active,
/// instant drop routing, and quick toggles for Drop Shelf and Clipboard Guard.
struct MenuBarPanel: View {
    let shell: MacShell
    let close: () -> Void
    @State private var isDropTargeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var density: StudioDensity { shell.density }

    private var runningJobs: [(job: Job, progress: Double)] {
        shell.services.jobs.compactMap { job in
            if case .running(let progress) = job.state { return (job, progress) }
            return nil
        }
    }

    private var modules: MenuBarModules {
        MenuBarModules(activity: shell.services.activity, isPaused: shell.services.queuePause.isPaused)
    }

    private var showsLiveQueue: Bool {
        modules.isRunning || modules.queueCount > 0 || modules.isPaused
    }

    private var activeAutopilotCount: Int {
        shell.folderWatcher.rules.filter(\.isEnabled).count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
            header
            if showsLiveQueue {
                liveQueueModule
            }
            runStatus
            if let pending = shell.pendingDrop {
                MenuBarDropRouterCard(pending: pending, shell: shell, close: close)
            }
            toolLauncherGrid
            compactDropStrip
            if !shell.recentOutputs.entries.isEmpty {
                recentOutputsSection
            }
            quickTogglesAndClipboardSection
        }
        .padding(density == .compact ? 10 : 12)
        .frame(width: 344, alignment: .leading)
        .environment(\.studioDensity, shell.density)
        .preferredColorScheme(shell.appearance.preferredColorScheme)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(AppInfo.displayName) control hub")
        .onDrop(of: [.fileURL], delegate: PopoverDropDelegate(shell: shell, isTargeted: $isDropTargeted))
    }

    private var header: some View {
        let icon = StatusIconState(shell.services.activity, isPaused: shell.services.queuePause.isPaused)
        return HStack(spacing: 6) {
            Label {
                Text(AppInfo.displayName)
            } icon: {
                Group {
                    if let value = icon.variableValue {
                        Image(systemName: icon.symbolName, variableValue: value)
                    } else {
                        Image(systemName: icon.symbolName)
                    }
                }
                .symbolEffect(
                    .bounce, options: .nonRepeating,
                    value: Motion.bounceTrigger(shell.services.activity.completed, reduceMotion: reduceMotion))
            }
            .font(.headline)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(AppInfo.displayName)
            .accessibilityValue(icon.accessibilityStatus)
            .accessibilityAddTraits(.isHeader)

            Spacer()

            MenuBarHeaderActionButton(
                systemImage: "magnifyingglass",
                label: "Quick Launcher (⌘K)",
                reduceMotion: reduceMotion
            ) {
                close()
                shell.toggleQuickLauncher()
            }
            MenuBarHeaderActionButton(
                systemImage: "bolt.fill",
                label: "Instant Action HUD (⇧⌘E)",
                reduceMotion: reduceMotion
            ) {
                close()
                shell.toggleInstantHUD()
            }
            MenuBarHeaderActionButton(
                systemImage: "flowchart",
                label: "Workflow Recipes (⇧⌘R)",
                reduceMotion: reduceMotion
            ) {
                close()
                shell.openRecipesStudio()
            }
            MenuBarHeaderActionButton(
                systemImage: "antenna.radiowaves.left.and.right",
                label: "Continuity Drop",
                reduceMotion: reduceMotion
            ) {
                close()
                shell.openContinuityDrop()
            }
            MenuBarHeaderActionButton(
                systemImage: "gearshape",
                label: "Settings (⌘,)",
                reduceMotion: reduceMotion
            ) {
                close()
                shell.openSettings()
            }
            MenuBarHeaderActionButton(
                systemImage: "macwindow",
                label: "Open Main Window",
                reduceMotion: reduceMotion
            ) {
                close()
                shell.showMainWindow()
            }
        }
    }

    private var liveQueueModule: some View {
        let tint: Color = modules.isPaused ? .orange : (modules.isRunning ? .accentColor : .secondary)
        let statusPillText: String = {
            if modules.isPaused { return "PAUSED" }
            if modules.isRunning {
                return "\(Int((modules.ringValue * 100).rounded()))%"
            }
            return "\(modules.queueCount) QUEUED"
        }()

        return VStack(alignment: .leading, spacing: density == .compact ? 7 : 9) {
            HStack(spacing: 6) {
                Circle()
                    .fill(tint)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(modules.isPaused ? "Queue Paused" : "Live Queue")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if modules.queueCount > 0 {
                    monospacedPill("\(modules.queueCount) queued", tint: .secondary)
                }
                monospacedPill(statusPillText, tint: tint)
            }

            MenuBarStatusModules(
                modules: modules,
                currentName: runningJobs.first?.job.displayName,
                currentPhase: runningJobs.first?.job.phase,
                pauseText: shell.services.queuePause.statusText,
                spokenStatus: spokenStatus,
                togglePause: { shell.services.toggleQueuePaused() })
        }
        .padding(density == .compact ? 9 : 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGlassSurface(
            cornerRadius: density == .compact ? 13 : 15,
            tint: modules.isPaused ? .orange : (modules.isRunning ? .accentColor : nil),
            interactive: false
        )
    }

    private var toolLauncherGrid: some View {
        let items = quickToolTiles
        let gridSpacing: CGFloat = density == .compact ? 6 : 8
        let columns = [GridItem(.flexible(), spacing: gridSpacing), GridItem(.flexible(), spacing: gridSpacing)]
        return LazyVGrid(columns: columns, spacing: gridSpacing) {
            ForEach(items) { item in
                let pinned = shell.toolUsage.isPinned(item.toolID)
                MenuBarToolTileButton(
                    item: item,
                    pinned: pinned,
                    density: density,
                    reduceMotion: reduceMotion
                ) {
                    close()
                    shell.openTool(id: item.toolID)
                }
                .contextMenu {
                    Button(pinned ? "Unpin from Front" : "Pin to Front") {
                        shell.toolUsage.togglePin(toolID: item.toolID)
                    }
                }
            }
        }
    }

    private var quickToolTiles: [MenuBarToolTile] {
        var tiles: [MenuBarToolTile] = [
            MenuBarToolTile(
                toolID: shell.convert.tool.id,
                title: shell.convert.tool.title,
                subtitle: "Shrink & Trim",
                systemImage: shell.convert.tool.systemImage,
                tint: .blue
            )
        ]
        if shell.visibleTools.contains(where: { $0.id == DocumentTool().id }) {
            tiles.append(
                MenuBarToolTile(
                    toolID: DocumentTool().id,
                    title: "PDF",
                    subtitle: "Compress & OCR",
                    systemImage: DocumentTool().systemImage,
                    tint: .orange
                ))
        }
        if shell.visibleTools.contains(where: { $0.id == AudioTool().id }) {
            tiles.append(
                MenuBarToolTile(
                    toolID: AudioTool().id,
                    title: "Audio",
                    subtitle: "Transcribe & Trim",
                    systemImage: AudioTool().systemImage,
                    tint: .teal
                ))
        }
        if shell.visibleTools.contains(where: { $0.id == MetadataTool().id }) {
            tiles.append(
                MenuBarToolTile(
                    toolID: MetadataTool().id,
                    title: "Privacy",
                    subtitle: "Scrub & Rename",
                    systemImage: MetadataTool().systemImage,
                    tint: .green
                ))
        }
        if shell.visibleTools.contains(where: { $0.id == CleanerTool().id }) {
            tiles.append(
                MenuBarToolTile(
                    toolID: CleanerTool().id,
                    title: "Cleaner",
                    subtitle: "Dedupe & Audit",
                    systemImage: CleanerTool().systemImage,
                    tint: .pink
                ))
        }
        if shell.visibleTools.contains(where: { $0.id == FileLabTool().id }) {
            tiles.append(
                MenuBarToolTile(
                    toolID: FileLabTool().id,
                    title: "File Lab",
                    subtitle: "ZIP, QR & Hash",
                    systemImage: FileLabTool().systemImage,
                    tint: .indigo
                ))
        }
        let byID = Dictionary(uniqueKeysWithValues: tiles.map { ($0.toolID, $0) })
        return shell.toolUsage.orderedToolIDs(from: tiles.map(\.toolID)).compactMap { byID[$0] }
    }

    private var compactDropStrip: some View {
        let cornerRadius: CGFloat = density == .compact ? 12 : 14
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(
                        isDropTargeted
                            ? Color.accentColor.opacity(reduceTransparency ? 0.24 : 0.18)
                            : Color.primary.opacity(0.06)
                    )
                Image(systemName: isDropTargeted ? "plus.circle.fill" : "arrow.down.doc")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)
            }
            .frame(width: 28, height: 28)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(isDropTargeted ? "Release to Route Files" : "Drop Any File Here")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(isDropTargeted ? Color.accentColor : Color.primary)
                Text("Videos, images, PDFs, audio, or archives")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button("Choose…", action: chooseFiles)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityHint("Opens a file picker to route files to a tool")
        }
        .padding(.horizontal, density == .compact ? 10 : 12)
        .padding(.vertical, density == .compact ? 8 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGlassSurface(
            cornerRadius: cornerRadius,
            tint: isDropTargeted ? .accentColor : nil,
            interactive: true
        )
        .overlay {
            if isDropTargeted {
                shape.strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            } else {
                shape.strokeBorder(Color.primary.opacity(0.08), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            }
        }
        .shadow(
            color: isDropTargeted && !reduceTransparency ? Color.accentColor.opacity(0.24) : .clear,
            radius: 10,
            y: 3
        )
        .scaleEffect(isDropTargeted && !reduceMotion ? 1.01 : 1.0)
        .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.8), value: isDropTargeted)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Drop files here")
    }

    private var recentOutputsSection: some View {
        let items = Array(shell.recentOutputs.entries.prefix(3))
        let totalCount = shell.recentOutputs.entries.count
        return VStack(alignment: .leading, spacing: density == .compact ? 5 : 6) {
            HStack(spacing: 6) {
                Label("Recent Outputs", systemImage: "clock.arrow.circlepath")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                monospacedPill("\(totalCount)", tint: .secondary)
                Spacer()
                Button("Clear") {
                    shell.recentOutputs.clear()
                }
                .font(.caption2.weight(.medium))
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            ForEach(items) { record in
                let existing = shell.recentOutputs.existingURLs(for: record)
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(record.actionTitle)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        Text(
                            record.bytesSaved > 0
                                ? "Saved \(ByteFormat.string(record.bytesSaved))"
                                : "\(record.outputPaths.count) file(s)"
                        )
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(record.bytesSaved > 0 ? Color.green : Color.secondary)
                    }
                    Spacer(minLength: 4)
                    if !existing.isEmpty {
                        Button {
                            close()
                            NSWorkspace.shared.activateFileViewerSelecting(existing)
                        } label: {
                            Image(systemName: "folder")
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                        .help("Reveal in Finder")
                        .accessibilityLabel("Reveal \(record.actionTitle) in Finder")
                    } else {
                        Text("Moved")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .padding(.horizontal, density == .compact ? 10 : 12)
        .padding(.vertical, density == .compact ? 8 : 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGlassSurface(cornerRadius: density == .compact ? 11 : 13, interactive: false)
    }

    private var quickTogglesAndClipboardSection: some View {
        let guardModel = shell.clipboardGuard
        let spacing: CGFloat = density == .compact ? 6 : 8

        return VStack(alignment: .leading, spacing: spacing) {
            HStack(spacing: spacing) {
                MenuBarToggleTileButton(
                    title: "Drop Shelf",
                    subtitle: shell.isDropShelfVisible ? "Shown" : "Hidden",
                    statusBadge: shell.isDropShelfVisible ? "ON" : "OFF",
                    systemImage: "tray.and.arrow.down.fill",
                    isOn: shell.isDropShelfVisible,
                    tint: .blue,
                    density: density,
                    reduceMotion: reduceMotion
                ) {
                    close()
                    shell.toggleDropShelf()
                }
                MenuBarToggleTileButton(
                    title: "Auto Clipboard",
                    subtitle: guardModel.isAutoOptimizeEnabled ? "On" : "Off",
                    statusBadge: guardModel.isAutoOptimizeEnabled ? "ON" : "OFF",
                    systemImage: "doc.on.clipboard.fill",
                    isOn: guardModel.isAutoOptimizeEnabled,
                    tint: .green,
                    density: density,
                    reduceMotion: reduceMotion
                ) {
                    guardModel.isAutoOptimizeEnabled.toggle()
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Button {
                        Task { await guardModel.optimizeCurrentClipboard(automatic: false) }
                    } label: {
                        Label("Shrink Clipboard", systemImage: "sparkles.rectangle.stack")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(guardModel.isWorking)

                    Button {
                        Task { await guardModel.extractTextToClipboard() }
                    } label: {
                        Label("OCR Clipboard", systemImage: "text.viewfinder")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(guardModel.isWorking)
                }

                if let status = guardModel.statusMessage {
                    HStack(spacing: 6) {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        if guardModel.canRestoreOriginal {
                            Button("Undo") {
                                _ = guardModel.restoreOriginalClipboard()
                            }
                            .buttonStyle(.borderless)
                            .font(.caption.weight(.medium))
                        }
                    }
                }

                if activeAutopilotCount > 0 {
                    HStack(spacing: 6) {
                        Image(systemName: "folder.badge.gearshape")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        let folderWord = activeAutopilotCount == 1 ? "folder" : "folders"
                        Text("Autopilot watching \(activeAutopilotCount) \(folderWord)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        monospacedPill("\(activeAutopilotCount)", tint: .accentColor)
                        Spacer()
                        Button("Manage…") {
                            close()
                            shell.openSettings()
                        }
                        .buttonStyle(.borderless)
                        .font(.caption2.weight(.medium))
                    }
                }
            }
            .padding(density == .compact ? 9 : 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGlassSurface(cornerRadius: density == .compact ? 11 : 13, interactive: false)
        }
    }

    private func monospacedPill(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption2.monospaced().weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(reduceTransparency ? 0.18 : 0.12), in: Capsule())
            .overlay {
                Capsule().strokeBorder(tint.opacity(0.24), lineWidth: 0.75)
            }
    }

    private var spokenStatus: String {
        let running = runningJobs
        guard !running.isEmpty else { return idleText }
        return running.map { "\($0.job.displayName), \(runningDetail($0.job, progress: $0.progress))" }
            .joined(separator: "; ")
    }

    /// Runs started from the menu bar: live lines, tally, and one-click access to skipped items.
    @ViewBuilder private var runStatus: some View {
        let board = shell.menuBarRuns
        if !board.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if board.lines.count > 1 {
                    HStack(spacing: 6) {
                        Text("Quick Runs")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        monospacedPill("\(board.lines.count) active", tint: .accentColor)
                    }
                }
                ForEach(Array(board.lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if let notice = board.notice {
                    Text(notice.text)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if !board.reviewRunIDs.isEmpty {
                    Button("Show Skipped…") {
                        close()
                        let runs = board.reviewRunIDs
                        Task { await shell.reviewQuickRuns(runs) }
                    }
                    .controlSize(.small)
                    .accessibilityHint("Opens the main window with the skipped items selected")
                }
            }
            .padding(density == .compact ? 9 : 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGlassSurface(
                cornerRadius: density == .compact ? 11 : 13,
                tint: .accentColor,
                interactive: false
            )
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Quick run status")
        }
    }

    private func runningDetail(_ job: Job, progress: Double) -> String {
        let percent = "\(Int((progress * 100).rounded())) percent"
        return job.phase.map { "\($0) \(percent)" } ?? percent
    }

    private var idleText: String {
        let waiting = shell.services.activity.queue
        if waiting == 0 { return "Nothing in the queue." }
        guard let paused = shell.services.queuePause.statusText else { return "\(waiting) waiting." }
        return shell.services.isQueuePaused ? "Queue paused, \(waiting) waiting." : "\(paused), \(waiting) waiting."
    }

    private func chooseFiles() {
        close()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.item]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Choose videos, images, PDFs, audio, or any file."
        panel.prompt = "Open"
        NSApp.activate()
        panel.begin { response in
            guard response == .OK else { return }
            let urls = panel.urls
            Task { @MainActor in shell.handleMenuBarDrop(urls) }
        }
    }
}

private struct MenuBarToolTile: Identifiable {
    let toolID: String
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color

    var id: String { toolID }
}

private struct MenuBarPressButtonStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(reduceMotion ? nil : .snappy(duration: 0.14), value: configuration.isPressed)
    }
}

private struct MenuBarHeaderActionButton: View {
    let systemImage: String
    let label: String
    let reduceMotion: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.callout.weight(.medium))
                .foregroundStyle(isHovered ? Color.primary : Color.secondary)
                .frame(width: 26, height: 26)
                .studioGlassSurface(
                    cornerRadius: 13,
                    tint: isHovered ? .accentColor : nil,
                    interactive: true
                )
                .contentShape(Circle())
        }
        .buttonStyle(MenuBarPressButtonStyle(reduceMotion: reduceMotion))
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeOut(duration: 0.14)) {
                    isHovered = hovering
                }
            }
        }
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct MenuBarToolTileButton: View {
    let item: MenuBarToolTile
    let pinned: Bool
    let density: StudioDensity
    let reduceMotion: Bool
    let action: () -> Void

    @State private var isHovered = false

    private var cornerRadius: CGFloat {
        density == .compact ? 11 : 13
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: density == .compact ? 8 : 9) {
                Image(systemName: item.systemImage)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: density == .compact ? 26 : 28, height: density == .compact ? 26 : 28)
                    .background(item.tint.gradient, in: .circle)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 3) {
                        Text(item.title)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if pinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 8))
                                .foregroundStyle(item.tint)
                        }
                    }
                    Text(item.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, density == .compact ? 8 : 9)
            .padding(.vertical, density == .compact ? 7 : 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGlassSurface(
                cornerRadius: cornerRadius,
                tint: isHovered || pinned ? item.tint : nil,
                interactive: true
            )
            .overlay {
                if isHovered {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(item.tint.opacity(0.45), lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
        .buttonStyle(MenuBarPressButtonStyle(reduceMotion: reduceMotion))
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeOut(duration: 0.14)) {
                    isHovered = hovering
                }
            }
        }
        .accessibilityLabel("\(item.title), \(item.subtitle)")
    }
}

private struct MenuBarToggleTileButton: View {
    let title: String
    let subtitle: String
    let statusBadge: String
    let systemImage: String
    let isOn: Bool
    let tint: Color
    let density: StudioDensity
    let reduceMotion: Bool
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var cornerRadius: CGFloat {
        density == .compact ? 11 : 13
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(isOn ? Color.white : Color.secondary)
                    .frame(width: 26, height: 26)
                    .background {
                        if isOn {
                            Circle().fill(tint.gradient)
                        } else {
                            Circle().fill(.quaternary)
                        }
                    }
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(statusBadge)
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(isOn ? tint : .secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            (isOn ? tint : Color.primary).opacity(reduceTransparency ? 0.18 : 0.11),
                            in: Capsule()
                        )
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, density == .compact ? 8 : 10)
            .padding(.vertical, density == .compact ? 7 : 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGlassSurface(
                cornerRadius: cornerRadius,
                tint: isOn || isHovered ? tint : nil,
                interactive: true
            )
            .overlay {
                if isOn || isHovered {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(tint.opacity(isOn ? 0.42 : 0.28), lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
        .buttonStyle(MenuBarPressButtonStyle(reduceMotion: reduceMotion))
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeOut(duration: 0.14)) {
                    isHovered = hovering
                }
            }
        }
        .accessibilityLabel("\(title), \(subtitle)")
    }
}

/// The popover's drop target. Accepts dropped files and hands them off to the universal drop router.
private struct PopoverDropDelegate: DropDelegate {
    let shell: MacShell
    @Binding var isTargeted: Bool

    func validateDrop(info: DropInfo) -> Bool {
        !info.itemProviders(for: [.fileURL]).isEmpty
    }

    func dropEntered(info: DropInfo) { isTargeted = true }

    func dropExited(info: DropInfo) { isTargeted = false }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted = false
        let providers = info.itemProviders(for: [.fileURL])
        guard !providers.isEmpty else { return false }
        Task { @MainActor in
            var urls: [URL] = []
            for provider in providers {
                let url: URL? = await withCheckedContinuation { continuation in
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
                }
                if let url { urls.append(url) }
            }
            if !urls.isEmpty { shell.handleMenuBarDrop(urls) }
        }
        return true
    }
}
