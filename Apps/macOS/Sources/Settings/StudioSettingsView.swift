import AppCore
import AppKit
import AppServices
import AppUI
import Convert
import MediaEngine
import SwiftUI
import UniformTypeIdentifiers

/// Searchable sidebar Settings window styled after macOS System Settings with unified settings cards.
struct StudioSettingsView: View {
    let shell: MacShell
    let updater: Updater

    @State private var selectedCategory: SettingsCategory = .general
    @State private var searchQuery = ""

    private var trimmedQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var searchResults: [SettingsSearchEntry] {
        SettingsSearchIndex.search(trimmedQuery)
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 215, max: 240)
        } detail: {
            detailPage
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 720, height: 560)
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            searchField
                .padding(.horizontal, 10)
                .padding(.top, 10)
                .padding(.bottom, 8)

            if trimmedQuery.isEmpty {
                categoryList
            } else {
                searchResultsList
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .font(.callout)
            TextField("Search settings…", text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.callout)
            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 8))
    }

    private var categoryList: some View {
        List(
            SettingsCategory.allCases,
            selection: Binding(
                get: { Optional(selectedCategory) },
                set: { newValue in
                    if let newValue {
                        selectedCategory = newValue
                    }
                }
            )
        ) { category in
            HStack(spacing: 10) {
                SettingsIconTile(systemImage: category.systemImage, tint: category.tint, size: 22)
                Text(category.title)
                    .font(.body)
                    .lineLimit(1)
            }
            .padding(.vertical, 2)
            .tag(category)
        }
        .listStyle(.sidebar)
    }

    @ViewBuilder
    private var searchResultsList: some View {
        if searchResults.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                Text("No matching settings")
                    .font(.callout.weight(.medium))
                Text("Try another keyword such as backup, speed, or photos.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(searchResults) { entry in
                Button {
                    selectedCategory = entry.category
                    searchQuery = ""
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        SettingsIconTile(
                            systemImage: entry.systemImage,
                            tint: entry.category.tint,
                            size: 22
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.title)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(entry.category.title)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(entry.category.tint)
                            Text(entry.subtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 4)
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.sidebar)
        }
    }

    @ViewBuilder
    private var detailPage: some View {
        switch selectedCategory {
        case .general:
            StudioGeneralSettingsPage(shell: shell, updater: updater)
        case .tools:
            ToolsSettingsPage(shell: shell)
        case .output:
            StudioOutputSettingsPage(shell: shell)
        case .shortcuts:
            ShortcutsSettingsPage(shell: shell)
        case .autopilot:
            AutopilotAndClipboardSettingsPage(shell: shell)
        case .permissions:
            PermissionsSettingsPage(shell: shell)
        case .backupAndData:
            BackupAndAdvancedPage(shell: shell)
        }
    }
}

// MARK: - General

/// General settings page covering Launch at Login, Appearance, Media defaults, Queue, Performance, and Updates.
struct StudioGeneralSettingsPage: View {
    @Bindable var shell: MacShell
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
    @AppStorage(LiquidGlassPreference.defaultsKey) private var liquidGlassEnabled = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SettingsPageHeader(
                    systemImage: SettingsCategory.general.systemImage,
                    tint: SettingsCategory.general.tint,
                    title: SettingsCategory.general.title,
                    subtitle: SettingsCategory.general.subtitle
                )

                startupAndAppearanceCard
                defaultMediaCard
                queueAndPerformanceCard
                updatesCard
            }
            .padding(20)
        }
        .onAppear {
            shell.launchAtLogin.refresh()
        }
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

    private var startupAndAppearanceCard: some View {
        SettingsCard(title: "Startup & Appearance") {
            VStack(alignment: .leading, spacing: 10) {
                SettingsRow(
                    systemImage: "power",
                    tint: .green,
                    title: "Launch at Login",
                    badge: launchAtLoginBadge,
                    badgeTint: launchAtLoginBadgeTint,
                    caption: launchAtLoginCaption
                ) {
                    Toggle(
                        "Launch at Login",
                        isOn: Binding(
                            get: { shell.launchAtLogin.isEnabled },
                            set: { shell.launchAtLogin.setEnabled($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .disabled(shell.launchAtLogin.isBusy || shell.launchAtLogin.status == .unstableLocation)
                }

                if shell.launchAtLogin.status == .needsApproval {
                    HStack {
                        Spacer()
                        Button("Open Login Items Settings…") {
                            shell.launchAtLogin.openLoginItemsSettings()
                        }
                        .controlSize(.small)
                    }
                }

                if let errorMessage = shell.launchAtLogin.errorMessage {
                    StatusLabel(errorMessage, systemImage: "exclamationmark.triangle", tint: .orange)
                        .font(.caption)
                }

                Divider()

                SettingsRow(
                    systemImage: shell.appearance.systemImage,
                    tint: .blue,
                    title: "Appearance",
                    caption: "Match macOS appearance automatically or stay in Light or Dark mode."
                ) {
                    Picker("Appearance", selection: $shell.appearance) {
                        ForEach(AppAppearance.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 210)
                }

                Divider()

                SettingsRow(
                    systemImage: "rectangle.grid.2x2",
                    tint: .indigo,
                    title: "Interface Density",
                    caption: shell.density.summary
                ) {
                    Picker("Interface Density", selection: $shell.density) {
                        ForEach(StudioDensity.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 210)
                }

                Divider()

                SettingsRow(
                    systemImage: "sparkles.rectangle.stack",
                    tint: .cyan,
                    title: "Translucent Floating Panels",
                    caption: "Use glass material behind floating launchers unless Reduce Transparency is on."
                ) {
                    Toggle("Translucent Floating Panels", isOn: $liquidGlassEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }
        }
    }

    private var defaultMediaCard: some View {
        SettingsCard(
            title: "Default Media & Image Settings",
            caption: "Applied to new items added to the queue unless overridden in the inspector."
        ) {
            VStack(alignment: .leading, spacing: 10) {
                SettingsRow(
                    systemImage: "slider.horizontal.3",
                    tint: .blue,
                    title: "Default Preset",
                    caption: "Default video quality and size target."
                ) {
                    Picker("Default Preset", selection: $preset) {
                        ForEach(Preset.allCases, id: \.self) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }

                Divider()

                SettingsRow(
                    systemImage: "arrow.up.left.and.arrow.down.right",
                    tint: .indigo,
                    title: "Image Resolution",
                    caption: "Maximum pixel dimension for image exports."
                ) {
                    Picker("Image Resolution", selection: $imageResolution) {
                        ForEach(ImageAdvancedOptions.Resolution.primaryCases) { res in
                            Text(res.title).tag(res)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }

                Divider()

                SettingsRow(
                    systemImage: "photo",
                    tint: .teal,
                    title: "Image Format",
                    caption: "Target container for processed images."
                ) {
                    Picker("Image Format", selection: $imageFormat) {
                        ForEach(ImageOutputFormat.allCases.filter(\.isEncodingSupported)) { fmt in
                            Text(fmt.title).tag(fmt)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }

                if imageFormat != .png && imageFormat != .tiff {
                    Divider()
                    SettingsRow(
                        systemImage: "dial.medium",
                        tint: .orange,
                        title: "Image Quality",
                        caption: "Higher values preserve more detail at a larger file size."
                    ) {
                        HStack(spacing: 8) {
                            Slider(
                                value: $imageQualityPercent,
                                in: ImageAdvancedOptions
                                    .minimumQualityPercent...ImageAdvancedOptions
                                    .maximumQualityPercent,
                                step: 5
                            )
                            .frame(width: 120)
                            Text("\(Int(imageQualityPercent.rounded()))%")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .frame(width: 38, alignment: .trailing)
                        }
                    }
                }

                Divider()

                SettingsRow(
                    systemImage: "livephoto",
                    tint: .pink,
                    title: "Live Photos",
                    caption: "Choose whether to preserve the paired motion clip."
                ) {
                    Picker("Live Photos", selection: $livePhotoMode) {
                        ForEach(LivePhotoMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }
            }
        }
    }

    private var queueAndPerformanceCard: some View {
        SettingsCard(title: "Queue & Performance") {
            VStack(alignment: .leading, spacing: 10) {
                SettingsRow(
                    systemImage: "play.circle",
                    tint: .teal,
                    title: "Start the Queue Automatically",
                    caption: "When off, the queue waits until you press Resume."
                ) {
                    Toggle("Start the Queue Automatically", isOn: $autoStart)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    SettingsRow(
                        systemImage: "gauge.with.dots.needle.67percent",
                        tint: .purple,
                        title: "Performance Speed",
                        caption: speed.summary
                    ) {
                        Picker("Performance Speed", selection: $speed) {
                            ForEach(SpeedSetting.allCases) { option in
                                Text(option.title).tag(option)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 210)
                        .accessibilityLabel("Conversion Speed")
                        .accessibilityHint(speed.summary)
                    }
                }
            }
        }
    }

    private var updatesCard: some View {
        SettingsCard(title: "Updates") {
            if updater.isConfigured {
                VStack(spacing: 10) {
                    SettingsRow(
                        systemImage: "arrow.triangle.2.circlepath",
                        tint: .blue,
                        title: "Check for Updates Automatically",
                        caption: "Periodically checks for signed releases without interrupting active jobs."
                    ) {
                        Toggle(
                            "Check for Updates Automatically",
                            isOn: $updater.automaticallyChecksForUpdates
                        )
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }

                    Divider()

                    SettingsRow(
                        systemImage: "arrow.down.circle",
                        tint: .blue,
                        title: "Download Updates Automatically",
                        caption: "Downloads verified updates in the background so installation is ready when idle."
                    ) {
                        Toggle(
                            "Download Updates Automatically",
                            isOn: $updater.automaticallyDownloadsUpdates
                        )
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }

                    Divider()

                    SettingsRow(
                        systemImage: "icloud.and.arrow.down",
                        tint: .blue,
                        title: "Software Updates",
                        caption: lastCheckedCaption
                    ) {
                        Button("Check for Updates…") {
                            updater.checkForUpdates()
                        }
                        .controlSize(.small)
                        .disabled(!updater.canCheckForUpdates)
                    }
                }
            } else {
                SettingsRow(
                    systemImage: "arrow.triangle.2.circlepath",
                    tint: .gray,
                    title: "Updates",
                    caption: "Updates are off in development builds."
                )
            }
        }
    }

    private var lastCheckedCaption: String {
        guard let date = updater.lastUpdateCheckDate else {
            return "Look for a newer signed build right now."
        }
        return "Last checked \(date.formatted(date: .abbreviated, time: .shortened))."
    }

    private var launchAtLoginBadge: String? {
        switch shell.launchAtLogin.status {
        case .enabled: "Active"
        case .off: nil
        case .needsApproval: "Needs Approval"
        case .unstableLocation: "Move to Applications"
        }
    }

    private var launchAtLoginBadgeTint: Color {
        switch shell.launchAtLogin.status {
        case .enabled: .green
        case .off: .secondary
        case .needsApproval, .unstableLocation: .orange
        }
    }

    private var launchAtLoginCaption: String {
        switch shell.launchAtLogin.status {
        case .enabled:
            "Starts automatically when you sign in so Autopilot and global hotkeys are ready."
        case .off:
            "Start automatically at login so Autopilot folders and hotkeys work right away."
        case .needsApproval:
            "Allow this app under Login Items in System Settings to finish enabling."
        case .unstableLocation:
            "Move the app into your Applications folder before turning on Launch at Login."
        }
    }
}

// MARK: - Output & Files

/// Output & Files settings page reusing the app's save-destination and originals-backup preferences.
struct StudioOutputSettingsPage: View {
    let shell: MacShell

    @AppStorage(AppSettings.Keys.defaultSaveTo) private var saveTo = SaveLocation.Choice.nextToOriginal
    @AppStorage(AppSettings.Keys.defaultSaveFolder) private var saveFolder: Data?
    @AppStorage(AppSettings.Keys.keepOriginals) private var keepOriginals = false
    @AppStorage(AppSettings.Keys.originalsFolder) private var originalsPath = ""

    @State private var isChoosingFolder = false
    @State private var folderTarget = FolderTarget.output

    private enum FolderTarget { case output, originals }

    private var saveToChoice: Binding<SaveLocation.Choice> {
        Binding {
            saveTo
        } set: { newValue in
            if newValue == .folder, saveFolder == nil {
                chooseFolder(for: .output)
            } else {
                saveTo = newValue
            }
        }
    }

    private var originalsFolder: URL {
        originalsPath.isEmpty ? AppSettings.defaultOriginalsFolder : URL(filePath: originalsPath)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SettingsPageHeader(
                    systemImage: SettingsCategory.output.systemImage,
                    tint: SettingsCategory.output.tint,
                    title: SettingsCategory.output.title,
                    subtitle: SettingsCategory.output.subtitle
                )

                SettingsCard(
                    title: "Output Destination",
                    caption: "Choose where newly saved files go by default."
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        SettingsRow(
                            systemImage: "square.and.arrow.down",
                            tint: .teal,
                            title: "Save Converted Videos",
                            caption: "Place outputs next to the source file or collect them in one folder."
                        ) {
                            Picker("Save Converted Videos", selection: saveToChoice) {
                                Text(SaveLocation.Choice.nextToOriginal.title)
                                    .tag(SaveLocation.Choice.nextToOriginal)
                                Text(SaveLocation.Choice.folder.title)
                                    .tag(SaveLocation.Choice.folder)
                            }
                            .labelsHidden()
                            .frame(width: 170)
                        }

                        if saveTo == .folder {
                            Divider()
                            folderRow(
                                title: "Output Folder",
                                folder: saveFolder.flatMap(AppSettings.resolve),
                                accessibilityName: "output folder"
                            ) {
                                chooseFolder(for: .output)
                            }
                        }
                    }
                }

                SettingsCard(
                    title: "Originals Safety Backup",
                    caption: "Before Replace moves an original to the Trash, a copy is saved here. "
                        + "Nothing in the folder is overwritten."
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        SettingsRow(
                            systemImage: "doc.on.doc",
                            tint: .blue,
                            title: "Keep a Copy of Originals",
                            caption: "Extra safety net alongside macOS Trash when replacing originals."
                        ) {
                            Toggle("Keep a Copy of Originals", isOn: $keepOriginals)
                                .labelsHidden()
                                .toggleStyle(.switch)
                        }

                        if keepOriginals {
                            Divider()
                            folderRow(
                                title: "Originals Folder",
                                folder: originalsFolder,
                                accessibilityName: "originals folder"
                            ) {
                                chooseFolder(for: .originals)
                            }
                            if !FileManager.default.fileExists(atPath: originalsFolder.path) {
                                StatusLabel(
                                    "The folder is missing. Replace keeps originals until it's back.",
                                    systemImage: "exclamationmark.triangle",
                                    tint: .orange
                                )
                                .font(.caption)
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
        .studioFileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            chose(url)
        }
        .onChange(of: keepOriginals) { _, isOn in
            if isOn { AppSettings.prepareOriginalsFolder(shell.services.defaults) }
        }
        .onChange(of: saveTo) { shell.convert.applyDefaultSaveLocation() }
        .onChange(of: saveFolder) { shell.convert.applyDefaultSaveLocation() }
    }

    private func folderRow(
        title: String,
        folder: URL?,
        accessibilityName: String,
        change: @escaping () -> Void
    ) -> some View {
        SettingsRow(
            systemImage: "folder",
            tint: .teal,
            title: title,
            caption: folder?.path
        ) {
            HStack(spacing: 8) {
                if let folder {
                    Text(folder.lastPathComponent)
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                        .help(folder.path)
                } else {
                    Label("Unavailable", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                Button("Choose…", action: change)
                    .controlSize(.small)
                    .accessibilityLabel("Choose the \(accessibilityName)")
            }
        }
    }

    private func chooseFolder(for target: FolderTarget) {
        folderTarget = target
        isChoosingFolder = true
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
