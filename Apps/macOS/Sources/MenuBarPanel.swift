import AppCore
import AppKit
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if showsLiveQueue {
                MenuBarStatusModules(
                    modules: modules,
                    currentName: runningJobs.first?.job.displayName,
                    currentPhase: runningJobs.first?.job.phase,
                    pauseText: shell.services.queuePause.statusText,
                    spokenStatus: spokenStatus,
                    togglePause: { shell.services.toggleQueuePaused() })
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
            MenuBarClipboardSection(shell: shell, guardModel: shell.clipboardGuard, close: close)
        }
        .padding(12)
        .frame(width: 344, alignment: .leading)
        .preferredColorScheme(shell.appearance.preferredColorScheme)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(AppInfo.displayName) control hub")
        .onDrop(of: [.fileURL], delegate: PopoverDropDelegate(shell: shell, isTargeted: $isDropTargeted))
    }

    private var header: some View {
        let icon = StatusIconState(shell.services.activity, isPaused: shell.services.queuePause.isPaused)
        return HStack(spacing: 8) {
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

            headerAction(systemImage: "magnifyingglass", label: "Quick Launcher (⌘K)") {
                close()
                shell.toggleQuickLauncher()
            }
            headerAction(systemImage: "bolt.fill", label: "Instant Action HUD (⇧⌘E)") {
                close()
                shell.toggleInstantHUD()
            }
            headerAction(systemImage: "flowchart", label: "Workflow Recipes (⇧⌘R)") {
                close()
                shell.openRecipesStudio()
            }
            headerAction(systemImage: "antenna.radiowaves.left.and.right", label: "Continuity Drop") {
                close()
                shell.openContinuityDrop()
            }
            headerAction(systemImage: "gearshape", label: "Settings (⌘,)") {
                close()
                shell.openSettings()
            }
            headerAction(systemImage: "macwindow", label: "Open Main Window") {
                close()
                shell.showMainWindow()
            }
        }
    }

    private func headerAction(systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 26)
                .background(.quaternary.opacity(0.65), in: .circle)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private var toolLauncherGrid: some View {
        let items = quickToolTiles
        let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(items) { item in
                let pinned = shell.toolUsage.isPinned(item.toolID)
                Button {
                    close()
                    shell.openTool(id: item.toolID)
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: item.systemImage)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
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
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Text(item.subtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.65), in: .rect(cornerRadius: 12))
                    .contentShape(.rect(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button(pinned ? "Unpin from Front" : "Pin to Front") {
                        shell.toolUsage.togglePin(toolID: item.toolID)
                    }
                }
                .accessibilityLabel("\(item.title), \(item.subtitle)")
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
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.doc")
                .font(.callout.weight(.semibold))
                .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)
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
                .controlSize(.small)
                .accessibilityHint("Opens a file picker to route files to a tool")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(isDropTargeted ? 0.95 : 0.7), in: .rect(cornerRadius: 14))
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 14).strokeBorder(.tint, lineWidth: 2)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Drop files here")
    }

    private var recentOutputsSection: some View {
        let items = Array(shell.recentOutputs.entries.prefix(3))
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Recent Outputs", systemImage: "clock.arrow.circlepath")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Clear") {
                    shell.recentOutputs.clear()
                }
                .font(.caption2)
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
                        .font(.caption2)
                        .foregroundStyle(.secondary)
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
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.65), in: .rect(cornerRadius: 12))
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
            .frame(maxWidth: .infinity, alignment: .leading)
            .controlModule()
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
