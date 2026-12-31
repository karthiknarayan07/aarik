import AppCore
import AppKit
import AppServices
import AppUI
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Tools & Modules

/// Settings page for choosing starter tool bundles and toggling individual studio tools.
struct ToolsSettingsPage: View {
    let shell: MacShell

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SettingsPageHeader(
                    systemImage: SettingsCategory.tools.systemImage,
                    tint: SettingsCategory.tools.tint,
                    title: SettingsCategory.tools.title,
                    subtitle: SettingsCategory.tools.subtitle
                )

                SettingsCard(
                    title: "Starter Presets",
                    caption: "Quickly switch between curated tool sets. You can fine-tune individual tools below."
                ) {
                    HStack(spacing: 10) {
                        ForEach(ToolSetupPreset.allCases) { preset in
                            presetPill(preset)
                        }
                    }
                }

                SettingsCard(
                    title: "Studio Tools",
                    caption: "Hiding a tool removes it from the sidebar and launchers while preserving saved settings."
                ) {
                    VStack(spacing: 10) {
                        ForEach(Array(shell.tools.enumerated()), id: \.element.id) { index, tool in
                            let isProtected = shell.toolAvailability.isProtected(tool.id)
                            SettingsRow(
                                systemImage: tool.systemImage,
                                tint: toolTint(for: tool.id),
                                title: tool.title,
                                badge: isProtected ? "Core" : nil,
                                badgeTint: .blue,
                                caption: toolCaption(for: tool.id, isProtected: isProtected)
                            ) {
                                Toggle(
                                    tool.title,
                                    isOn: Binding(
                                        get: { shell.toolAvailability.isEnabled(tool.id) },
                                        set: { shell.toolAvailability.setEnabled($0, for: tool.id) }
                                    )
                                )
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .disabled(isProtected)
                                .accessibilityLabel("Enable \(tool.title)")
                            }
                            if index < shell.tools.count - 1 {
                                Divider()
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
    }

    private func presetPill(_ preset: ToolSetupPreset) -> some View {
        let active = isPresetActive(preset)
        return Button {
            shell.toolAvailability.applyPreset(preset, allToolIDs: shell.tools.map(\.id))
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: preset.symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(active ? Color.accentColor : .secondary)
                    Text(preset.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                Text(preset.summary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading)
            .padding(10)
            .background(
                active ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.08),
                in: .rect(cornerRadius: 10)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(active ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? [.isSelected] : [])
    }

    private func isPresetActive(_ preset: ToolSetupPreset) -> Bool {
        let allIDs = Set(shell.tools.map(\.id))
        let expectedDisabled: Set<String>
        if let enabledIDs = preset.enabledIDs {
            expectedDisabled = allIDs
                .subtracting(enabledIDs)
                .subtracting(shell.toolAvailability.protectedToolIDs)
        } else {
            expectedDisabled = []
        }
        return shell.toolAvailability.disabledToolIDs == expectedDisabled
    }

    private func toolTint(for toolID: String) -> Color {
        switch toolID {
        case "convert": .blue
        case "pdf": .red
        case "audio": .pink
        case "metadata": .teal
        case "cleaner": .orange
        case "filelab": .indigo
        default: .accentColor
        }
    }

    private func toolCaption(for toolID: String, isProtected: Bool) -> String {
        if isProtected {
            return "Core engine tool — always enabled across the studio."
        }
        switch toolID {
        case "pdf": return "Merge, split, compress, OCR, sign, and organize PDF documents."
        case "audio": return "Extract, trim, convert, and transcribe audio offline."
        case "metadata": return "Inspect EXIF tags, scrub private metadata, and batch rename files."
        case "cleaner": return "Find duplicates, clutter, and storage-heavy folders."
        case "filelab": return "Batch image resizing, archives, hashes, and developer utilities."
        default: return "Show or hide this tool while keeping its saved preferences."
        }
    }
}

// MARK: - Shortcuts & HUDs

/// Settings page for global hotkeys, floating overlays, Finder Quick Actions, and Quick Run integrations.
struct ShortcutsSettingsPage: View {
    let shell: MacShell

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 16) {
                    SettingsPageHeader(
                        systemImage: SettingsCategory.shortcuts.systemImage,
                        tint: SettingsCategory.shortcuts.tint,
                        title: SettingsCategory.shortcuts.title,
                        subtitle: SettingsCategory.shortcuts.subtitle
                    )

                    QuickLauncherShortcutCard(hotkey: shell.globalHotkey)

                    SettingsCard(
                        title: "Floating Overlays & Studio Shortcuts",
                        caption: "Trigger overlays and shortcut references anytime from the menu bar or keyboard."
                    ) {
                        VStack(spacing: 10) {
                            SettingsRow(
                                systemImage: "tray.and.arrow.down",
                                tint: .blue,
                                title: "Floating Drop Shelf",
                                caption: "Collect files across Finder windows and run batch actions."
                            ) {
                                HStack(spacing: 8) {
                                    SettingsKeyCap("⇧⌘D")
                                    Button(shell.isDropShelfVisible ? "Hide" : "Show") {
                                        shell.toggleDropShelf()
                                    }
                                    .controlSize(.small)
                                }
                            }
                            Divider()
                            SettingsRow(
                                systemImage: "bolt.circle",
                                tint: .orange,
                                title: "Instant Action HUD",
                                caption: "Run quick actions without bringing the main window forward."
                            ) {
                                HStack(spacing: 8) {
                                    SettingsKeyCap("⇧⌘E")
                                    Button("Toggle") {
                                        shell.toggleInstantHUD()
                                    }
                                    .controlSize(.small)
                                }
                            }
                            Divider()
                            SettingsRow(
                                systemImage: "flowchart",
                                tint: .indigo,
                                title: "Workflow Recipes",
                                caption: "Create and run multi-step local automation pipelines."
                            ) {
                                HStack(spacing: 8) {
                                    SettingsKeyCap("⇧⌘R")
                                    Button("Open") {
                                        shell.openRecipesStudio()
                                    }
                                    .controlSize(.small)
                                }
                            }
                            Divider()
                            SettingsRow(
                                systemImage: "keyboard",
                                tint: .purple,
                                title: "Keyboard Shortcuts",
                                caption: "Browse every global and window shortcut in one reference sheet."
                            ) {
                                HStack(spacing: 8) {
                                    SettingsKeyCap("⌘/")
                                    Button("Show Sheet") {
                                        shell.openKeyboardShortcuts()
                                    }
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())

            FinderQuickActionSection()
            QuickRunSettingsSections()
        }
        .formStyle(.grouped)
    }
}

private struct QuickLauncherShortcutCard: View {
    @Bindable var hotkey: GlobalHotkeyManager

    var body: some View {
        SettingsCard(
            title: "Global Quick Launcher",
            caption: "Opens the floating Command Palette from any app, even when the main window is closed."
        ) {
            VStack(alignment: .leading, spacing: 10) {
                SettingsRow(
                    systemImage: "command",
                    tint: .purple,
                    title: "Preset Shortcut",
                    badge: statusBadge,
                    badgeTint: statusTint,
                    caption: statusDetail
                ) {
                    Picker("Preset Shortcut", selection: $hotkey.preset) {
                        ForEach(QuickLauncherHotkeyPreset.allCases) { preset in
                            Text(preset.title).tag(preset)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 136)
                    .disabled(hotkey.customShortcut != nil)
                }

                Divider()

                SettingsRow(
                    systemImage: "record.circle",
                    tint: .indigo,
                    title: "Custom Shortcut",
                    caption: "Record any key combination with ⌘, ⌥, or ⌃ to override the preset above."
                ) {
                    ShortcutRecorderButton(
                        shortcut: $hotkey.customShortcut,
                        placeholder: "Record Shortcut",
                        onConflictCheck: { hotkey.conflictWarning(for: $0) },
                        onRecordingChanged: { isRecording in
                            if isRecording {
                                hotkey.suspend()
                            } else {
                                hotkey.resume()
                            }
                        }
                    )
                }
            }
        }
    }

    private var statusBadge: String? {
        guard hotkey.isEnabled else { return "Off" }
        return hotkey.isRegistered ? "Active" : "Unavailable"
    }

    private var statusTint: Color {
        guard hotkey.isEnabled else { return .secondary }
        return hotkey.isRegistered ? .green : .orange
    }

    private var statusDetail: String {
        guard hotkey.isEnabled else {
            return "Choose a preset or record a custom shortcut to summon the Quick Launcher anywhere."
        }
        return hotkey.isRegistered
            ? "Active — press \(hotkey.activeShortcutTitle) anywhere."
            : "Shortcut unavailable — another app may already use \(hotkey.activeShortcutTitle)."
    }
}

// MARK: - Autopilot & Clipboard

/// Settings page combining Autopilot Watched Folders and Clipboard Guard preferences.
struct AutopilotAndClipboardSettingsPage: View {
    let shell: MacShell

    var body: some View {
        VStack(spacing: 0) {
            SettingsPageHeader(
                systemImage: SettingsCategory.autopilot.systemImage,
                tint: SettingsCategory.autopilot.tint,
                title: SettingsCategory.autopilot.title,
                subtitle: SettingsCategory.autopilot.subtitle
            )
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 12)

            Divider()

            WatchedFoldersSettingsTab(watcher: shell.folderWatcher)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            Form {
                ClipboardGuardSettingsSection(guardModel: shell.clipboardGuard)
            }
            .formStyle(.grouped)
            .frame(height: 220)
        }
    }
}

// MARK: - Permissions

/// Settings page inspecting live macOS privacy permissions and flagging granted-but-unused access.
struct PermissionsSettingsPage: View {
    let shell: MacShell

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SettingsPageHeader(
                    systemImage: SettingsCategory.permissions.systemImage,
                    tint: SettingsCategory.permissions.tint,
                    title: SettingsCategory.permissions.title,
                    subtitle: SettingsCategory.permissions.subtitle
                ) {
                    Button("Refresh") {
                        refreshPermissions()
                    }
                    .controlSize(.small)
                }

                ForEach(StudioPermissionKind.allCases) { kind in
                    permissionCard(kind)
                }
            }
            .padding(20)
        }
        .onAppear {
            shell.permissions.startLiveWatching(watchedFolderCount: shell.folderWatcher.rules.count)
        }
        .onDisappear {
            shell.permissions.stopLiveWatching()
        }
        .onChange(of: shell.folderWatcher.rules.count) { _, newCount in
            shell.permissions.startLiveWatching(watchedFolderCount: newCount)
        }
    }

    private func permissionCard(_ kind: StudioPermissionKind) -> some View {
        let status = shell.permissions.status(for: kind)
        let unusedWarning = shell.permissions.isUnusedWarning(
            for: kind,
            availability: shell.toolAvailability
        )
        let usedByTitles = toolTitles(for: kind.dependentToolIDs)

        return SettingsCard {
            VStack(alignment: .leading, spacing: 10) {
                SettingsRow(
                    systemImage: kind.systemImage,
                    tint: kindTint(for: kind),
                    title: kind.title,
                    badge: status.label,
                    badgeTint: statusTint(for: status),
                    caption: kind.summary
                ) {
                    Button("Open System Settings") {
                        shell.permissions.openSystemSettingsAndWatch(
                            kind,
                            watchedFolderCount: shell.folderWatcher.rules.count
                        )
                    }
                    .controlSize(.small)
                }

                if !usedByTitles.isEmpty {
                    HStack(spacing: 6) {
                        Text("Used by")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        ForEach(usedByTitles, id: \.self) { toolTag in
                            SettingsBadge(toolTag, tint: .secondary)
                        }
                    }
                    .padding(.leading, 38)
                }

                if unusedWarning {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.callout)
                        Text(
                            "This permission is granted, but every tool that uses it is currently hidden in "
                                + "Tools & Modules. You can turn it off in System Settings."
                        )
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.orange.opacity(0.12), in: .rect(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(.orange.opacity(0.32), lineWidth: 1)
                    )
                }
            }
        }
    }

    private func refreshPermissions() {
        shell.permissions.refresh(watchedFolderCount: shell.folderWatcher.rules.count)
    }

    private func toolTitles(for toolIDs: [String]) -> [String] {
        let titleByID = Dictionary(uniqueKeysWithValues: shell.tools.map { ($0.id, $0.title) })
        return toolIDs.map { titleByID[$0] ?? $0.capitalized }
    }

    private func kindTint(for kind: StudioPermissionKind) -> Color {
        switch kind {
        case .photos: .pink
        case .notifications: .red
        case .speechRecognition: .purple
        case .watchedFolders: .orange
        }
    }

    private func statusTint(for status: StudioPermissionStatus) -> Color {
        switch status {
        case .granted: .green
        case .limited: .orange
        case .denied: .red
        case .notDetermined: .secondary
        case .unknown: .secondary
        }
    }
}

// MARK: - Backup & Advanced

/// Settings page for portable JSON backups, XDG declarative config, storage cleanup, highlights, and reset.
struct BackupAndAdvancedPage: View {
    let shell: MacShell

    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var pendingImport: SettingsBackupDocument?
    @State private var isConfirmingImport = false
    @State private var isImportingSettings = false
    @State private var isConfirmingReset = false
    @State private var declarativeConfigPresent = false
    @State private var errorLogCount = 0
    @State private var isBuildingDiagnostics = false
    @State private var diagnosticsMessage: String?

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    private var declarativePath: String {
        shell.declarativeConfigURL.path(percentEncoded: false)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SettingsPageHeader(
                    systemImage: SettingsCategory.backupAndData.systemImage,
                    tint: SettingsCategory.backupAndData.tint,
                    title: SettingsCategory.backupAndData.title,
                    subtitle: SettingsCategory.backupAndData.subtitle
                )

                backupCard
                storageCard
                diagnosticsCard
                updatesAndResetCard
            }
            .padding(20)
        }
        .onAppear {
            refreshDeclarativeConfigPresence()
            shell.storageInspector.refresh()
        }
        .task {
            errorLogCount = await shell.services.errorLog.entries().count
        }
        .alert("Import Settings?", isPresented: $isConfirmingImport) {
            Button("Import", role: .destructive) {
                confirmImport()
            }
            Button("Cancel", role: .cancel) {
                pendingImport = nil
            }
        } message: {
            let count = pendingImport?.preferences.count ?? 0
            Text(
                "This replaces your current portable preferences with \(count) saved setting(s). "
                    + "Your local files and folder bookmarks will not be changed."
            )
        }
        .alert("Reset Preferences to Defaults?", isPresented: $isConfirmingReset) {
            Button("Reset Preferences", role: .destructive) {
                resetPreferences()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "All portable settings return to their built-in defaults. "
                    + "Your media files, history, and folder bookmarks remain untouched."
            )
        }
    }

    private var backupCard: some View {
        SettingsCard(
            title: "Settings Backup",
            caption: "Export or restore portable preferences as JSON. Machine-local bookmarks stay private to this Mac."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Button("Export Settings…", systemImage: "square.and.arrow.up") {
                        exportSettings()
                    }
                    Button("Import Settings…", systemImage: "square.and.arrow.down") {
                        importSettings()
                    }
                    .disabled(isImportingSettings)
                    if isImportingSettings {
                        ProgressView()
                            .controlSize(.small)
                    }
                }

                Divider()

                SettingsRow(
                    systemImage: "doc.text",
                    tint: .teal,
                    title: "Declarative Config",
                    badge: declarativeConfigPresent ? "Active" : "Not Saved",
                    badgeTint: declarativeConfigPresent ? .green : .secondary,
                    caption: "Overlay portable settings automatically on launch from your XDG config path."
                ) {
                    HStack(spacing: 8) {
                        Button("Save Declarative Config") {
                            saveDeclarativeConfig()
                        }
                        .controlSize(.small)
                        if declarativeConfigPresent {
                            Button("Reveal in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([shell.declarativeConfigURL])
                            }
                            .controlSize(.small)
                        }
                    }
                }

                Text(declarativePath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(.leading, 38)

                if let statusMessage {
                    StatusLabel(statusMessage, systemImage: "checkmark.circle.fill", tint: .green)
                        .font(.caption)
                }
                if let errorMessage {
                    StatusLabel(errorMessage, systemImage: "exclamationmark.triangle.fill", tint: .red)
                        .font(.caption)
                }
            }
        }
    }

    private var storageCard: some View {
        SettingsCard(
            title: "Storage & Temporary Caches",
            caption: "App Data holds your saved queue and workspace databases. Temp Caches are safe to clear when idle."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    storageMetricTile(
                        title: "App Data",
                        value: ByteFormat.string(shell.storageInspector.appDataBytes),
                        systemImage: "internaldrive",
                        tint: .blue
                    )
                    storageMetricTile(
                        title: "Temp Caches",
                        value: ByteFormat.string(shell.storageInspector.tempCacheBytes),
                        systemImage: "trash.slash",
                        tint: .orange
                    )
                }

                HStack(spacing: 8) {
                    Button("Refresh") {
                        shell.storageInspector.refresh()
                    }
                    .controlSize(.small)
                    .disabled(shell.storageInspector.isScanning)

                    Button("Clear Temp Caches") {
                        shell.storageInspector.clearTemporaryCaches(relaunchGate: shell.services.relaunchGate)
                    }
                    .controlSize(.small)
                    .disabled(shell.storageInspector.isScanning || shell.storageInspector.tempCacheBytes == 0)

                    Button("Reveal Data Folder") {
                        shell.storageInspector.revealAppDataFolder()
                    }
                    .controlSize(.small)

                    Spacer()

                    if shell.storageInspector.isScanning {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text("Total \(ByteFormat.string(shell.storageInspector.totalBytes))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }

                if let clearedMessage = shell.storageInspector.lastClearedMessage {
                    StatusLabel(clearedMessage, systemImage: "checkmark.circle", tint: .green)
                        .font(.caption)
                }
            }
        }
    }

    private var diagnosticsCard: some View {
        SettingsCard(
            title: "Diagnostics & Logs",
            caption: "Offline error and activity summary with local usernames redacted for privacy-safe bug reports."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    storageMetricTile(
                        title: "Recorded Errors",
                        value: "\(errorLogCount)",
                        systemImage: "exclamationmark.bubble",
                        tint: errorLogCount > 0 ? .orange : .secondary
                    )
                    storageMetricTile(
                        title: "Recent Activities",
                        value: "\(shell.services.activityLog.entries.count)",
                        systemImage: "list.bullet.clipboard",
                        tint: .teal
                    )
                }

                HStack(spacing: 8) {
                    Button("Open Console…") {
                        shell.openDiagnostics()
                    }
                    .controlSize(.small)

                    Button("Copy Redacted Report") {
                        copyDiagnosticsReport()
                    }
                    .controlSize(.small)
                    .disabled(isBuildingDiagnostics)

                    Button("Export Diagnostics…") {
                        exportDiagnosticsReport()
                    }
                    .controlSize(.small)
                    .disabled(isBuildingDiagnostics)

                    Button("Clear Logs") {
                        clearDiagnosticsLogs()
                    }
                    .controlSize(.small)
                    .disabled(errorLogCount == 0 && shell.services.activityLog.entries.isEmpty)

                    Spacer()

                    if isBuildingDiagnostics {
                        ProgressView()
                            .controlSize(.small)
                    }
                }

                if let diagnosticsMessage {
                    StatusLabel(diagnosticsMessage, systemImage: "checkmark.circle", tint: .green)
                        .font(.caption)
                }
            }
        }
    }

    private func copyDiagnosticsReport() {
        isBuildingDiagnostics = true
        diagnosticsMessage = nil
        Task {
            let report = await shell.buildDiagnosticsReport(redactUserPaths: true)
            errorLogCount = await shell.services.errorLog.entries().count
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(report, forType: .string)
            isBuildingDiagnostics = false
            diagnosticsMessage = "Copied privacy-redacted diagnostics report to the clipboard."
        }
    }

    private func exportDiagnosticsReport() {
        isBuildingDiagnostics = true
        diagnosticsMessage = nil
        Task {
            let report = await shell.buildDiagnosticsReport(redactUserPaths: true)
            errorLogCount = await shell.services.errorLog.entries().count
            isBuildingDiagnostics = false

            let panel = NSSavePanel()
            panel.allowedContentTypes = [.plainText]
            panel.canCreateDirectories = true
            panel.nameFieldStringValue = "studio-diagnostics.txt"
            panel.prompt = "Export"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
                let payload = Data(report.utf8)
                try await Task.detached(priority: .userInitiated) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer {
                        if scoped {
                            url.stopAccessingSecurityScopedResource()
                        }
                    }
                    try payload.write(to: url, options: .atomic)
                }.value
                diagnosticsMessage = "Saved diagnostics report to \(url.lastPathComponent)."
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func clearDiagnosticsLogs() {
        Task {
            await shell.services.errorLog.clear()
            shell.services.activityLog.clear()
            errorLogCount = 0
            diagnosticsMessage = "Cleared recorded errors and activity history."
        }
    }

    private var updatesAndResetCard: some View {
        SettingsCard(title: "Updates & Reset") {
            VStack(spacing: 10) {
                SettingsRow(
                    systemImage: "sparkles.rectangle.stack",
                    tint: .blue,
                    title: "Release Highlights",
                    caption: "Review the latest tools, workflows, and improvements."
                ) {
                    Button("What’s New…") {
                        shell.openWhatsNew()
                    }
                    .controlSize(.small)
                }

                Divider()

                SettingsRow(
                    systemImage: "arrow.counterclockwise",
                    tint: .red,
                    title: "Reset Preferences to Defaults",
                    caption: "Restores all portable settings without affecting your files or bookmarks."
                ) {
                    Button("Reset Preferences to Defaults", role: .destructive) {
                        isConfirmingReset = true
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private func storageMetricTile(
        title: String,
        value: String,
        systemImage: String,
        tint: Color
    ) -> some View {
        HStack(spacing: 10) {
            SettingsIconTile(systemImage: systemImage, tint: tint, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
            }
            Spacer(minLength: 4)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 10))
    }

    private func refreshDeclarativeConfigPresence() {
        declarativeConfigPresent = FileManager.default.fileExists(atPath: declarativePath)
    }

    private func exportSettings() {
        errorMessage = nil
        statusMessage = nil

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "studio-settings-backup.json"
        panel.prompt = "Export"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let document = SettingsBackupService.exportBackup(
                from: shell.services.defaults,
                appVersion: appVersion
            )
            let data = try SettingsBackupService.encodeJSON(document)
            let count = document.preferences.count
            Task {
                do {
                    try await Task.detached(priority: .userInitiated) {
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer {
                            if scoped {
                                url.stopAccessingSecurityScopedResource()
                            }
                        }
                        try data.write(to: url, options: .atomic)
                    }.value
                    statusMessage = "Exported \(count) portable setting(s) to \(url.lastPathComponent)."
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func importSettings() {
        guard !isImportingSettings else { return }
        errorMessage = nil
        statusMessage = nil

        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Import"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        isImportingSettings = true
        Task {
            defer { isImportingSettings = false }
            do {
                let document = try await Task.detached(priority: .userInitiated) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer {
                        if scoped {
                            url.stopAccessingSecurityScopedResource()
                        }
                    }
                    if let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]),
                        values.isSymbolicLink == true
                    {
                        throw SettingsBackupError.unreadableFile
                    }
                    let data = try Data(contentsOf: url)
                    return try SettingsBackupService.decodeJSON(data)
                }.value
                pendingImport = document
                isConfirmingImport = true
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func confirmImport() {
        guard let document = pendingImport else { return }
        pendingImport = nil
        SettingsBackupService.apply(document, to: shell.services.defaults)
        shell.reloadPreferencesAfterBackupChange()
        errorMessage = nil
        statusMessage = "Imported \(document.preferences.count) portable setting(s)."
    }

    private func saveDeclarativeConfig() {
        errorMessage = nil
        statusMessage = nil
        do {
            try SettingsBackupService.writeDeclarativeConfig(
                from: shell.services.defaults,
                appVersion: appVersion,
                to: shell.declarativeConfigURL
            )
            refreshDeclarativeConfigPresence()
            statusMessage = "Saved declarative config to \(shell.declarativeConfigURL.lastPathComponent)."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func resetPreferences() {
        SettingsBackupService.resetPortablePreferences(in: shell.services.defaults)
        shell.reloadPreferencesAfterBackupChange()
        errorMessage = nil
        statusMessage = "Portable preferences reset to built-in defaults."
    }
}
