import AppCore
import AppServices
import AppUI
import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// JSON document wrapper used by `.fileExporter` when exporting portable settings backups.
struct JSONSettingsDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    let data: Data

    init(data: Data = Data()) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// App-wide iOS Settings sheet covering Appearance, Tools & Modules, Backup & Restore, Storage & Privacy, and About.
struct IOSSettingsSheet: View {
    @Bindable var shell: IOSShell
    var onDismiss: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var searchText = ""
    @State private var fileImporter = FileImporterCoordinator()

    @State private var isExporting = false
    @State private var exportDocument: JSONSettingsDocument?
    @State private var exportedCount = 0
    @State private var isImporting = false
    @State private var isImportingBackup = false
    @State private var isConfirmingReset = false
    @State private var backupStatus: String?
    @State private var backupError: String?

    @State private var appDataBytes: Int64 = 0
    @State private var tempCacheBytes: Int64 = 0
    @State private var isScanningStorage = false
    @State private var isClearingCaches = false
    @State private var storageMessage: String?
    @State private var storageMessageIsWarning = false
    @State private var storageScanTask: Task<Void, Never>?

    @State private var errorLogCount = 0
    @State private var diagnosticsReport = ""
    @State private var diagnosticsStatus: String?
    @State private var isBuildingDiagnostics = false

    static var currentVersion: String {
        let raw =
            (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? "1.0" : raw
    }

    private var normalizedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var showAppearanceSection: Bool {
        matchesSearch([
            "appearance", "theme", "system", "light", "dark", "color",
            "density", "compact", "comfortable",
        ])
    }

    private var matchingToolScenes: [AnyIOSToolScene] {
        if normalizedQuery.isEmpty
            || matchesSearch(["tools", "modules", "presets", "essential", "creator", "all tools", "required"])
        {
            return shell.scenes
        }
        return shell.scenes.filter { $0.tool.title.localizedCaseInsensitiveContains(normalizedQuery) }
    }

    private var showToolsSection: Bool {
        !matchingToolScenes.isEmpty
    }

    private var showBackupSection: Bool {
        matchesSearch(["backup", "restore", "export", "import", "json", "reset", "portable", "preferences"])
    }

    private var showStorageSection: Bool {
        matchesSearch([
            "storage", "privacy", "data", "cache", "caches", "temporary", "clear", "photos", "speech", "permissions",
            "ios settings",
        ])
    }

    private var showDiagnosticsSection: Bool {
        matchesSearch(["diagnostics", "logs", "error", "activity", "debug", "report", "support"])
    }

    private var showAboutSection: Bool {
        matchesSearch(["about", "updates", "version", "what's new", "what’s new", "release", "highlights"])
            || AppInfo.displayName.localizedCaseInsensitiveContains(normalizedQuery)
    }

    private var hasVisibleSections: Bool {
        showAppearanceSection || showToolsSection || showBackupSection || showStorageSection
            || showDiagnosticsSection || showAboutSection
    }

    var body: some View {
        NavigationStack {
            Form {
                if showAppearanceSection {
                    appearanceSection
                }
                if showToolsSection {
                    toolsSection
                }
                if showBackupSection {
                    backupSection
                }
                if showStorageSection {
                    storageSection
                }
                if showDiagnosticsSection {
                    diagnosticsSection
                }
                if showAboutSection {
                    aboutSection
                }
            }
            .overlay {
                if !hasVisibleSections {
                    ContentUnavailableView.search(text: searchText)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Search settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        close()
                    }
                    .accessibilityIdentifier("settings.done")
                }
            }
            .fileExporter(
                isPresented: $isExporting,
                document: exportDocument,
                contentType: .json,
                defaultFilename: "studio-settings-backup"
            ) { result in
                handleExportResult(result)
            }
            .studioFileImporter(
                isPresented: $isImporting,
                allowedContentTypes: [.json]
            ) { result in
                handleImportResult(result)
            }
            .confirmationDialog(
                "Reset Portable Preferences?",
                isPresented: $isConfirmingReset,
                titleVisibility: .visible
            ) {
                Button("Reset Preferences", role: .destructive) {
                    resetPortablePreferences()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    "All portable settings return to their built-in defaults. "
                        + "Your files and local history remain untouched."
                )
            }
            .onAppear {
                refreshStorageSizes()
            }
            .onDisappear {
                storageScanTask?.cancel()
                storageScanTask = nil
            }
        }
        .studioFileImporterHost(fileImporter)
    }

    // MARK: - Sections

    private var appearanceSection: some View {
        Section {
            Picker("Appearance", selection: $shell.appearance) {
                ForEach(AppAppearance.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("settings.appearance")

            VStack(alignment: .leading, spacing: 6) {
                Picker("Interface Density", selection: $shell.density) {
                    ForEach(StudioDensity.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("settings.density")

                Text(shell.density.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
        } header: {
            Text("Appearance")
        } footer: {
            Text("Choose System to follow your device appearance, or lock Light or Dark mode.")
        }
    }

    private var toolsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text("Quick Presets")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(ToolSetupPreset.allCases) { preset in
                        presetButton(for: preset)
                    }
                }
            }
            .padding(.vertical, 4)

            ForEach(matchingToolScenes) { scene in
                toolRow(for: scene)
            }
        } header: {
            Text("Tools & Modules")
        } footer: {
            Text("Hiding a tool removes it from Browse while keeping its saved preferences.")
        }
    }

    private var backupSection: some View {
        Section {
            Button {
                prepareExport()
            } label: {
                Label("Export Settings…", systemImage: "square.and.arrow.up")
            }
            .accessibilityIdentifier("settings.export")

            Button {
                backupError = nil
                backupStatus = nil
                isImporting = true
            } label: {
                HStack {
                    Label("Import Settings…", systemImage: "square.and.arrow.down")
                    Spacer()
                    if isImportingBackup {
                        ProgressView()
                    }
                }
            }
            .disabled(isImportingBackup)
            .accessibilityIdentifier("settings.import")

            Button(role: .destructive) {
                isConfirmingReset = true
            } label: {
                Label("Reset Portable Preferences…", systemImage: "arrow.counterclockwise")
            }
            .accessibilityIdentifier("settings.reset")

            if let backupStatus {
                statusBanner(backupStatus, systemImage: "checkmark.circle.fill", tint: .green)
            }
            if let backupError {
                statusBanner(backupError, systemImage: "exclamationmark.triangle.fill", tint: .red)
            }
        } header: {
            Text("Backup & Restore")
        } footer: {
            Text("Export or restore portable preferences as JSON. Local files and device-specific paths stay private.")
        }
    }

    private var storageSection: some View {
        Section {
            LabeledContent("App Data") {
                if isScanningStorage && appDataBytes == 0 {
                    ProgressView()
                } else {
                    Text(ByteFormat.string(appDataBytes))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            LabeledContent("Temporary Caches") {
                if isScanningStorage && tempCacheBytes == 0 {
                    ProgressView()
                } else {
                    Text(ByteFormat.string(tempCacheBytes))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            Button {
                clearTemporaryCaches()
            } label: {
                HStack {
                    Label("Clear Temporary Caches", systemImage: "trash")
                    Spacer()
                    if isClearingCaches {
                        ProgressView()
                    }
                }
            }
            .disabled(isClearingCaches || isScanningStorage)
            .accessibilityIdentifier("settings.clearCaches")

            if let storageMessage {
                statusBanner(
                    storageMessage,
                    systemImage: storageMessageIsWarning
                        ? "exclamationmark.triangle.fill"
                        : "checkmark.circle.fill",
                    tint: storageMessageIsWarning ? .orange : .green
                )
            }

            Button {
                openSystemSettings()
            } label: {
                Label("Open iOS Settings", systemImage: "gear")
            }
            .accessibilityIdentifier("settings.openSystemSettings")
        } header: {
            Text("Storage & Privacy")
        } footer: {
            Text(
                "Manage Photos and Speech Recognition permissions in iOS Settings. "
                    + "Temporary caches clear safely when idle."
            )
        }
    }

    private var diagnosticsSection: some View {
        Section {
            LabeledContent("Recorded Errors") {
                Text("\(errorLogCount)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            LabeledContent("Recent Activities") {
                Text("\(shell.services.activityLog.entries.count)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Button {
                shell.openDiagnostics()
            } label: {
                Label("Open Diagnostics Console…", systemImage: "stethoscope")
            }
            .accessibilityIdentifier("settings.openDiagnosticsConsole")

            Button {
                copyDiagnosticsReport()
            } label: {
                HStack {
                    Label("Copy Redacted Diagnostics", systemImage: "doc.on.doc")
                    Spacer()
                    if isBuildingDiagnostics {
                        ProgressView()
                    }
                }
            }
            .disabled(isBuildingDiagnostics)
            .accessibilityIdentifier("settings.copyDiagnostics")

            if !diagnosticsReport.isEmpty {
                ShareLink(item: diagnosticsReport) {
                    Label("Share Diagnostics Report…", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("settings.shareDiagnostics")
            }

            Button(role: .destructive) {
                clearDiagnostics()
            } label: {
                Label("Clear Diagnostic Logs", systemImage: "trash")
            }
            .disabled(errorLogCount == 0 && shell.services.activityLog.entries.isEmpty)
            .accessibilityIdentifier("settings.clearDiagnostics")

            if let diagnosticsStatus {
                statusBanner(diagnosticsStatus, systemImage: "checkmark.circle.fill", tint: .green)
            }
        } header: {
            Text("Diagnostics & Logs")
        } footer: {
            Text("Builds an offline report with device usernames and container IDs automatically redacted.")
        }
        .task {
            await refreshDiagnostics()
        }
    }

    private func refreshDiagnostics() async {
        errorLogCount = await shell.services.errorLog.entries().count
        diagnosticsReport = await shell.buildDiagnosticsReport(redactUserPaths: true)
    }

    private func copyDiagnosticsReport() {
        isBuildingDiagnostics = true
        diagnosticsStatus = nil
        Task {
            let report = await shell.buildDiagnosticsReport(redactUserPaths: true)
            diagnosticsReport = report
            errorLogCount = await shell.services.errorLog.entries().count
            UIPasteboard.general.string = report
            isBuildingDiagnostics = false
            diagnosticsStatus = "Copied redacted diagnostics report to the clipboard."
        }
    }

    private func clearDiagnostics() {
        Task {
            await shell.services.errorLog.clear()
            shell.services.activityLog.clear()
            errorLogCount = 0
            diagnosticsReport = await shell.buildDiagnosticsReport(redactUserPaths: true)
            diagnosticsStatus = "Cleared recorded errors and activity history."
        }
    }

    private var aboutSection: some View {
        Section("About & Updates") {
            LabeledContent("App", value: AppInfo.displayName)
            LabeledContent("Version", value: Self.currentVersion)
            Button {
                shell.openWhatsNew()
            } label: {
                Label("What’s New…", systemImage: "sparkles.rectangle.stack")
            }
            .accessibilityIdentifier("settings.whatsNew")
        }
    }

    // MARK: - Subviews

    private func presetButton(for preset: ToolSetupPreset) -> some View {
        let active = isPresetActive(preset)
        return Button {
            shell.toolAvailability.applyPreset(preset, allToolIDs: shell.scenes.map(\.id))
        } label: {
            VStack(spacing: 4) {
                Image(systemName: preset.symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(active ? Color.accentColor : .secondary)
                Text(preset.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .background(
                active ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.1),
                in: .rect(cornerRadius: 10)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(active ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? [.isSelected] : [])
        .accessibilityIdentifier("settings.preset.\(preset.id)")
    }

    private func toolRow(for scene: AnyIOSToolScene) -> some View {
        let isProtected = shell.toolAvailability.isProtected(scene.id)
        return Toggle(
            isOn: Binding(
                get: { shell.toolAvailability.isEnabled(scene.id) },
                set: { shell.toolAvailability.setEnabled($0, for: scene.id) }
            )
        ) {
            HStack(spacing: 10) {
                Image(systemName: scene.tool.systemImage)
                    .font(.body.weight(.medium))
                    .foregroundStyle(toolTint(for: scene.id))
                    .frame(width: 24)
                    .accessibilityHidden(true)
                Text(scene.tool.title)
                if isProtected {
                    Text("Required")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14), in: .capsule)
                }
            }
        }
        .disabled(isProtected)
        .accessibilityIdentifier("settings.tool.\(scene.id)")
    }

    private func statusBanner(_ message: String, systemImage: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .font(.subheadline)
                .accessibilityHidden(true)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }

    // MARK: - Helpers & Actions

    private func close() {
        if let onDismiss {
            onDismiss()
        } else {
            dismiss()
        }
    }

    private func matchesSearch(_ keywords: [String]) -> Bool {
        let query = normalizedQuery
        guard !query.isEmpty else { return true }
        return keywords.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    private func isPresetActive(_ preset: ToolSetupPreset) -> Bool {
        let allIDs = Set(shell.scenes.map(\.id))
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
        case "pdf": .orange
        case "audio": .teal
        case "metadata": .green
        case "cleaner": .pink
        case "filelab": .indigo
        default: .blue
        }
    }

    private func prepareExport() {
        backupError = nil
        backupStatus = nil
        do {
            let backup = SettingsBackupService.exportBackup(
                from: shell.services.defaults,
                appVersion: Self.currentVersion
            )
            let data = try SettingsBackupService.encodeJSON(backup)
            exportDocument = JSONSettingsDocument(data: data)
            exportedCount = backup.preferences.count
            isExporting = true
        } catch {
            backupError = error.localizedDescription
        }
    }

    private func handleExportResult(_ result: Result<URL, any Error>) {
        switch result {
        case .success(let url):
            backupError = nil
            backupStatus = "Exported \(exportedCount) portable setting(s) to \(url.lastPathComponent)."
        case .failure(let error):
            if (error as? CocoaError)?.code != .userCancelled {
                backupStatus = nil
                backupError = error.localizedDescription
            }
        }
    }

    private func handleImportResult(_ result: Result<URL, any Error>) {
        switch result {
        case .success(let url):
            guard !isImportingBackup else { return }
            backupError = nil
            backupStatus = nil
            isImportingBackup = true
            Task {
                defer { isImportingBackup = false }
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
                    SettingsBackupService.apply(
                        document,
                        replacingMissing: true,
                        to: shell.services.defaults
                    )
                    shell.reloadPreferencesAfterBackupChange()
                    backupError = nil
                    backupStatus = "Imported \(document.preferences.count) portable setting(s)."
                    StudioHaptics.success()
                } catch {
                    backupStatus = nil
                    backupError = error.localizedDescription
                }
            }
        case .failure(let error):
            if (error as? CocoaError)?.code != .userCancelled {
                backupStatus = nil
                backupError = error.localizedDescription
            }
        }
    }

    private func resetPortablePreferences() {
        SettingsBackupService.resetPortablePreferences(in: shell.services.defaults)
        shell.reloadPreferencesAfterBackupChange()
        backupError = nil
        backupStatus = "Portable preferences reset to built-in defaults."
    }

    private func refreshStorageSizes() {
        guard !isClearingCaches else { return }
        storageScanTask?.cancel()
        isScanningStorage = true
        let dataURL = shell.storageDirectory

        storageScanTask = Task {
            let result = await Task.detached(priority: .utility) {
                IOSStorageMaintenance.scanSizes(appDataURL: dataURL)
            }.value
            guard !Task.isCancelled else { return }
            appDataBytes = result.appDataBytes
            tempCacheBytes = result.tempCacheBytes
            isScanningStorage = false
        }
    }

    private func clearTemporaryCaches() {
        let relaunchGate = shell.services.relaunchGate
        guard !relaunchGate.isBusy else {
            storageMessage = "Wait for active work to finish before clearing temporary caches."
            storageMessageIsWarning = true
            return
        }
        guard !isClearingCaches else { return }

        storageScanTask?.cancel()
        isClearingCaches = true
        isScanningStorage = true
        storageMessage = nil
        storageMessageIsWarning = false

        let dataURL = shell.storageDirectory
        let workToken = relaunchGate.beginIndependentWork()

        Task {
            defer {
                relaunchGate.endIndependentWork(workToken)
            }
            let outcome = await Task.detached(priority: .userInitiated) {
                IOSStorageMaintenance.removeKnownTempSubdirectories(appDataURL: dataURL)
            }.value
            appDataBytes = outcome.scan.appDataBytes
            tempCacheBytes = outcome.scan.tempCacheBytes
            isScanningStorage = false
            isClearingCaches = false

            if outcome.clearedBytes > 0 {
                storageMessage = "Cleared \(ByteFormat.string(outcome.clearedBytes)) of temporary caches."
            } else if outcome.removedAny {
                storageMessage = "Cleared temporary caches."
            } else {
                storageMessage = "Temporary caches are already empty."
            }
            storageMessageIsWarning = false
        }
    }

    private func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}

// MARK: - Off-Main Storage Maintenance

private struct IOSStorageScanResult: Sendable {
    let appDataBytes: Int64
    let tempCacheBytes: Int64
}

private struct IOSTempCacheClearOutcome: Sendable {
    let scan: IOSStorageScanResult
    let clearedBytes: Int64
    let removedAny: Bool
}

private enum IOSStorageMaintenance: Sendable {
    private static let tempSubdirectoryNames = [
        "metadata-tool",
        "filelab-tool",
        "pdf-tool",
        "audio-tool",
        "cleaner-tool",
    ]

    static func scanSizes(appDataURL: URL) -> IOSStorageScanResult {
        let fileManager = FileManager.default
        let appData = PrivateFileStore.directoryByteSize(at: appDataURL, fileManager: fileManager)
        let tempRoot = fileManager.temporaryDirectory.standardizedFileURL

        var tempTotal: Int64 = 0
        for name in tempSubdirectoryNames {
            let subdir = tempRoot.appending(path: name, directoryHint: .isDirectory)
            let size = PrivateFileStore.directoryByteSize(at: subdir, fileManager: fileManager)
            let (sum, overflow) = tempTotal.addingReportingOverflow(size)
            tempTotal = overflow ? Int64.max : sum
        }
        return IOSStorageScanResult(appDataBytes: appData, tempCacheBytes: tempTotal)
    }

    static func removeKnownTempSubdirectories(appDataURL: URL) -> IOSTempCacheClearOutcome {
        let fileManager = FileManager.default
        let tempRoot = fileManager.temporaryDirectory.standardizedFileURL

        var clearedBytes: Int64 = 0
        var removedAny = false

        for name in tempSubdirectoryNames {
            let subdir = tempRoot.appending(path: name, directoryHint: .isDirectory).standardizedFileURL
            guard subdir.deletingLastPathComponent() == tempRoot else { continue }
            guard
                let values = try? subdir.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]),
                values.isSymbolicLink != true,
                values.isDirectory == true
            else {
                continue
            }

            let beforeBytes = PrivateFileStore.directoryByteSize(at: subdir, fileManager: fileManager)
            do {
                try fileManager.removeItem(at: subdir)
                removedAny = true
                let (sum, overflow) = clearedBytes.addingReportingOverflow(beforeBytes)
                clearedBytes = overflow ? Int64.max : sum
            } catch {
                continue
            }
        }

        let scan = scanSizes(appDataURL: appDataURL)
        return IOSTempCacheClearOutcome(scan: scan, clearedBytes: clearedBytes, removedAny: removedAny)
    }
}
