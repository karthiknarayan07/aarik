import AppCore
import AppKit
import AppServices
import AppUI
import Convert
import MediaEngine
import SwiftUI
import UniformTypeIdentifiers

/// The Settings window: General and Output.
struct SettingsView: View {
    let shell: MacShell
    let updater: Updater

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings(shell: shell, updater: updater) }
            Tab("Output", systemImage: "square.and.arrow.down") { OutputSettings(shell: shell) }
            Tab("Autopilot", systemImage: "folder.badge.gearshape") {
                WatchedFoldersSettingsTab(watcher: shell.folderWatcher)
            }
        }
        .frame(width: 520, height: 520)
    }
}

private struct GeneralSettings: View {
    let shell: MacShell
    @Bindable var updater: Updater
    @AppStorage(AppSettings.Keys.preset) private var preset = Preset.balanced
    @AppStorage(AppSettings.Keys.defaultImageResolution) private var imageResolution =
        ImageAdvancedOptions.Resolution.keepOriginal
    @AppStorage(AppSettings.Keys.defaultImageFormat) private var imageFormat = ImageOutputFormat.keepOriginal
    @AppStorage(AppSettings.Keys.defaultImageQualityPercent) private var imageQualityPercent =
        ImageAdvancedOptions.defaultQualityPercent
    @AppStorage(AppSettings.Keys.defaultLivePhotoMode) private var livePhotoMode = LivePhotoMode.preserve
    @AppStorage(AppSettings.Keys.autoStartQueue) private var autoStart = true
    @AppStorage(AppSettings.Keys.speed) private var speed = SpeedSetting.default

    var body: some View {
        Form {
            Picker("Default Preset", selection: $preset) {
                ForEach(Preset.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            Section("Default Image Settings") {
                Picker("Image Resolution", selection: $imageResolution) {
                    ForEach(ImageAdvancedOptions.Resolution.primaryCases) { res in
                        Text(res.title).tag(res)
                    }
                }
                Picker("Image Format", selection: $imageFormat) {
                    ForEach(ImageOutputFormat.allCases.filter(\.isEncodingSupported)) { fmt in
                        Text(fmt.title).tag(fmt)
                    }
                }
                if imageFormat != .png && imageFormat != .tiff {
                    HStack {
                        Text("Image Quality")
                        Slider(
                            value: $imageQualityPercent,
                            in: ImageAdvancedOptions
                                .minimumQualityPercent...ImageAdvancedOptions
                                .maximumQualityPercent,
                            step: 5
                        )
                        Text("\(Int(imageQualityPercent.rounded()))%")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                    }
                }
                Picker("Live Photos", selection: $livePhotoMode) {
                    ForEach(LivePhotoMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
            }
            Toggle(isOn: $autoStart) {
                Text("Start the Queue Automatically")
                Text("When off, the queue waits until you press Resume.")
            }
            Section {
                Picker("Conversion Speed", selection: $speed) {
                    ForEach(SpeedSetting.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.radioGroup)
                .accessibilityLabel("Conversion Speed")
                .accessibilityHint(speed.summary)
            } header: {
                Text("Performance")
            } footer: {
                // What the selected option does, drawn by the grouped form like System Settings' explanatory text.
                Text(speed.summary)
            }
            Section("Updates") {
                if updater.isConfigured {
                    Toggle("Check for Updates Automatically", isOn: $updater.automaticallyChecksForUpdates)
                    Button("Check for Updates…") { updater.checkForUpdates() }
                        .disabled(!updater.canCheckForUpdates)
                } else {
                    Text("Updates are off in development builds.")
                        .foregroundStyle(.secondary)
                }
            }
            QuickLauncherSettingsSection(hotkey: shell.globalHotkey)
            FinderQuickActionSection()
            QuickRunSettingsSections()
            ClipboardGuardSettingsSection(guardModel: shell.clipboardGuard)
        }
        .formStyle(.grouped)
        // The inspector's preset is this same stored value; keep the open window in step.
        .onChange(of: preset) { _, newValue in
            if shell.convert.preset != newValue { shell.convert.preset = newValue }
        }
        .onChange(of: imageResolution) { shell.convert.applyDefaultAdvancedOptions() }
        .onChange(of: imageFormat) { shell.convert.applyDefaultAdvancedOptions() }
        .onChange(of: imageQualityPercent) { shell.convert.applyDefaultAdvancedOptions() }
        .onChange(of: livePhotoMode) { shell.convert.applyDefaultAdvancedOptions() }
        .onChange(of: speed) { _, newValue in
            if shell.services.speed != newValue { shell.services.speed = newValue }
        }
    }
}

private struct OutputSettings: View {
    let shell: MacShell
    @AppStorage(AppSettings.Keys.defaultSaveTo) private var saveTo = SaveLocation.Choice.nextToOriginal
    @AppStorage(AppSettings.Keys.defaultSaveFolder) private var saveFolder: Data?
    @AppStorage(AppSettings.Keys.keepOriginals) private var keepOriginals = false
    @AppStorage(AppSettings.Keys.originalsFolder) private var originalsPath = ""
    @State private var isChoosingFolder = false
    /// Which folder the open panel picks; kept after the panel closes so its result still knows.
    @State private var folderTarget = FolderTarget.output

    private enum FolderTarget { case output, originals }

    private func chooseFolder(for target: FolderTarget) {
        folderTarget = target
        isChoosingFolder = true
    }

    private var saveToChoice: Binding<SaveLocation.Choice> {
        Binding {
            saveTo
        } set: { newValue in
            if newValue == .folder, saveFolder == nil { chooseFolder(for: .output) } else { saveTo = newValue }
        }
    }

    private var originalsFolder: URL {
        originalsPath.isEmpty ? AppSettings.defaultOriginalsFolder : URL(filePath: originalsPath)
    }

    var body: some View {
        Form {
            Section {
                Picker("Save Converted Videos", selection: saveToChoice) {
                    Text(SaveLocation.Choice.nextToOriginal.title).tag(SaveLocation.Choice.nextToOriginal)
                    Text(SaveLocation.Choice.folder.title).tag(SaveLocation.Choice.folder)
                }
                if saveTo == .folder {
                    FolderRow(
                        folder: saveFolder.flatMap(AppSettings.resolve),
                        accessibilityName: "output folder"
                    ) {
                        chooseFolder(for: .output)
                    }
                }
            }
            Section {
                Toggle(isOn: $keepOriginals) {
                    Text("Keep a Copy of Originals")
                    Text(
                        "Before Replace moves an original to the Trash, a copy is saved here. Nothing in the folder is "
                            + "overwritten.")
                }
                if keepOriginals {
                    FolderRow(folder: originalsFolder, accessibilityName: "originals folder") {
                        chooseFolder(for: .originals)
                    }
                    if !FileManager.default.fileExists(atPath: originalsFolder.path) {
                        StatusLabel(
                            "The folder is missing. Replace keeps originals until it's back.",
                            systemImage: "exclamationmark.triangle", tint: .orange)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            chose(url)
        }
        .onChange(of: keepOriginals) { _, isOn in
            if isOn { AppSettings.prepareOriginalsFolder(shell.services.defaults) }
        }
        .onChange(of: saveTo) { shell.convert.applyDefaultSaveLocation() }
        .onChange(of: saveFolder) { shell.convert.applyDefaultSaveLocation() }
    }

    private func chose(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        switch folderTarget {
        case .output:
            var location = SaveLocation()
            guard (try? location.setFolder(url)) != nil else { return }
            saveFolder = location.folderBookmark
            saveTo = .folder
        case .originals:
            originalsPath = url.path
        }
    }
}

private struct FolderRow: View {
    let folder: URL?
    let accessibilityName: String
    let change: () -> Void

    var body: some View {
        LabeledContent("Folder") {
            HStack {
                if let folder {
                    Text(folder.lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                        .help(folder.path)
                } else {
                    Label("Unavailable", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                Button("Choose…", action: change)
                    .accessibilityLabel("Choose the \(accessibilityName)")
            }
        }
    }
}

private struct QuickLauncherSettingsSection: View {
    @Bindable var hotkey: GlobalHotkeyManager

    var body: some View {
        Section {
            Picker("Global Shortcut", selection: $hotkey.preset) {
                ForEach(QuickLauncherHotkeyPreset.allCases) { preset in
                    Text(preset.title).tag(preset)
                }
            }
            if hotkey.preset != .off {
                LabeledContent("Status") {
                    Text(
                        hotkey.isRegistered
                            ? "Active — press \(hotkey.preset.title) anywhere"
                            : "Shortcut unavailable"
                    )
                    .foregroundStyle(hotkey.isRegistered ? .secondary : .orange)
                }
            }
        } header: {
            Text("Quick Launcher")
        } footer: {
            Text("Opens the floating Command Palette from any app, even when the main window is closed.")
        }
    }
}
