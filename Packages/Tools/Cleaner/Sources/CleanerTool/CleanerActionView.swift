import AppCore
#if os(macOS)
    import AppKit
#endif
import ImageIO
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// Main workspace view for Duplicates & Bursts, Storage Audit & Clutter, Photos Audit, and Folder Diff.
public struct CleanerActionView: View {
    private let workspace: CleanerWorkspace
    private let action: CleanerAction

    public init(workspace: CleanerWorkspace, action: CleanerAction) {
        self.workspace = workspace
        self.action = action
    }

    public var body: some View {
        switch action {
        case .folderDiff:
            FolderDiffView(model: workspace.folderDiffModel)
        case .organizeFolder:
            SmartFolderOrganizerView(model: workspace.organizerModel, tint: CleanerAction.organizeFolder.color)
        case .photosDeepHygiene:
            PhotosDeepHygieneView(
                model: workspace.photosDeepHygieneModel, tint: CleanerAction.photosDeepHygiene.color)
        case .duplicates, .clutter, .photosAudit:
            CleanerActionContent(model: workspace.model(for: action))
        }
    }
}

private enum CleanerPendingWork: Equatable {
    case scan
    case trash
    case deletePhotos(count: Int, bytes: Int64)
}

private struct CleanerActionContent: View {
    @Bindable var model: CleanerToolModel
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @State private var isPickingFolder = false
    @State private var isConfirmingTrash = false
    @State private var isConfirmingPhotoDelete = false
    @State private var isTargeted = false
    @State private var previewURL: URL?
    @State private var searchText = ""
    @State private var pendingWork: CleanerPendingWork?
    @FocusState private var isSearchFocused: Bool

    private var isEmpty: Bool {
        model.action == .photosAudit ? false : model.targetURLs.isEmpty
    }

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasFilterableResults: Bool {
        switch model.action {
        case .duplicates:
            !model.clusters.isEmpty
        case .clutter:
            !model.clutterItems.isEmpty
        case .photosAudit:
            !(model.photosReport?.findings.isEmpty ?? true)
        case .folderDiff, .organizeFolder, .photosDeepHygiene:
            false
        }
    }

    var body: some View {
        Group {
            if isEmpty {
                emptyState
            } else {
                mainForm
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(model.action.color)
        .safeAreaBar(edge: .bottom) {
            if !isEmpty {
                bottomBar
                    .padding(.horizontal, density.cardPadding)
                    .padding(.vertical, density.rowVerticalPadding + 4)
            }
        }
        .overlay { dropHighlight }
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty else { return false }
            StudioHaptics.selection()
            model.addLocations(urls)
            if model.action == .clutter {
                startScanAction()
            }
            return true
        } isTargeted: {
            isTargeted = $0
        }
        #if os(iOS)
            .navigationTitle(model.action.title)
        #endif
        .studioFileImporter(
            isPresented: $isPickingFolder,
            allowedContentTypes: [.folder, .item],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result, !urls.isEmpty {
                StudioHaptics.selection()
                model.addLocations(urls)
            }
        }
        .confirmationDialog("Move Selected to Trash?", isPresented: $isConfirmingTrash, titleVisibility: .visible) {
            let count = model.markedURLs.count
            let itemWord = count == 1 ? "Item" : "Items"
            Button("Move \(count) \(itemWord) to Trash", role: .destructive) {
                pendingWork = .trash
                model.moveMarkedToTrash()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            let formatted = ByteCountFormatter.string(fromByteCount: model.markedTotalBytes, countStyle: .file)
            Text("Recoverable items totaling \(formatted) will be moved to Trash.")
        }
        .quickLookPreview($previewURL)
        .onChange(of: model.isWorking) { wasWorking, isWorking in
            guard wasWorking, !isWorking else { return }
            handleWorkFinished()
        }
        .onChange(of: model.lastTrashSummary) { _, summary in
            guard let summary else { return }
            StudioHaptics.success()
            let itemWord = summary.movedCount == 1 ? "item" : "items"
            let formatted = ByteCountFormatter.string(fromByteCount: summary.reclaimedBytes, countStyle: .file)
            studioToast?.show(
                "Moved \(summary.movedCount) \(itemWord) (\(formatted)) to Trash",
                systemImage: "trash",
                tint: .orange
            )
        }
    }

    private var emptyState: some View {
        VStack {
            Spacer(minLength: 16)
            VStack(spacing: density.sectionSpacing) {
                StudioHeroDropCanvas(
                    title: model.action.title,
                    subtitle: model.action.summary,
                    systemImage: model.action.systemImage,
                    tint: model.action.color,
                    badges: ["SHA-256", "Vision Bursts", "Trash Only"],
                    primaryButtonTitle: "Choose Folders…",
                    isTargeted: isTargeted,
                    onPrimaryAction: { isPickingFolder = true }
                )
                .frame(maxWidth: 640)

                if let error = model.error {
                    errorBanner(error)
                        .padding(.horizontal, density.cardPadding)
                        .padding(.vertical, density.rowVerticalPadding + 2)
                        .frame(maxWidth: 640, alignment: .leading)
                        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .red)
                }
            }
            .padding(density.cardPadding)
            Spacer(minLength: 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)

            Button("Dismiss") {
                model.error = nil
            }
            .buttonStyle(.borderless)
            .font(.caption.weight(.semibold))
            #if os(macOS)
                .help("Dismiss error")
            #endif
        }
    }

    private var resultsFilterSection: some View {
        Section {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                TextField("Filter findings…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .focused($isSearchFocused)
                    .onSubmit {}
                    .onKeyPress(.escape) {
                        guard !searchText.isEmpty || isSearchFocused else { return .ignored }
                        if !searchText.isEmpty {
                            StudioHaptics.selection()
                            searchText = ""
                        } else {
                            isSearchFocused = false
                        }
                        return .handled
                    }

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
                    #if os(macOS)
                        .help("Clear filter (Esc)")
                    #endif
                    .accessibilityLabel("Clear filter")
                }
            }
            #if os(macOS)
                .background {
                    Button("") {
                        isSearchFocused = true
                    }
                    .keyboardShortcut("f", modifiers: .command)
                    .hidden()
                }
            #endif
        }
    }

    private var mainForm: some View {
        Form {
            if model.action != .photosAudit {
                locationsSection
                optionsSection
            }

            if let summary = model.lastTrashSummary {
                Section {
                    Label(summary.statusText, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }

            if let error = model.error {
                Section {
                    errorBanner(error)
                }
            }

            if hasFilterableResults {
                resultsFilterSection
            }

            switch model.action {
            case .duplicates:
                duplicatesResultsSection
            case .clutter:
                clutterResultsSection
            case .photosAudit:
                photosAuditSection
            case .folderDiff, .organizeFolder, .photosDeepHygiene:
                EmptyView()
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(
            "Move Selected Photos to Recently Deleted?",
            isPresented: $isConfirmingPhotoDelete,
            titleVisibility: .visible
        ) {
            Button("Move \(model.markedPhotoIDs.count) to Recently Deleted", role: .destructive) {
                pendingWork = .deletePhotos(
                    count: model.markedPhotoIDs.count,
                    bytes: model.markedPhotoTotalBytes
                )
                model.moveMarkedPhotosToRecentlyDeleted()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            let bytes = ByteCountFormatter.string(fromByteCount: model.markedPhotoTotalBytes, countStyle: .file)
            let count = model.markedPhotoIDs.count
            Text("Photos will ask you to confirm moving \(count) items (\(bytes)) to Recently Deleted.")
        }
    }

    private var locationsSection: some View {
        Section("Folders to Scan (\(model.targetURLs.count))") {
            ForEach(model.targetURLs, id: \.standardizedFileURL.path) { url in
                Label(url.lastPathComponent, systemImage: "folder")
            }
            .onDelete { model.removeLocation(at: $0) }

            HStack {
                Button("Add Folder…") { isPickingFolder = true }
                    .disabled(model.isWorking)
                Spacer()
                Button("Clear", role: .destructive) {
                    StudioHaptics.selection()
                    pendingWork = nil
                    searchText = ""
                    model.clearAll()
                }
                .disabled(model.isWorking)
            }
        }
    }

    @ViewBuilder private var optionsSection: some View {
        if model.action == .duplicates {
            Section("Duplicate Detection") {
                Picker("Sensitivity", selection: $model.sensitivity) {
                    ForEach(SimilaritySensitivity.allCases) { level in
                        Text(level.title).tag(level)
                    }
                }
            }
        } else {
            Section("Clutter Filters") {
                Picker("Minimum Large File", selection: $model.minLargeFileThreshold) {
                    ForEach(ClutterSizeThreshold.primaryCases) { size in
                        Text(size.title).tag(size)
                    }
                }
                Toggle("Screenshots", isOn: $model.includeScreenshots)
                Toggle("Screen Recordings", isOn: $model.includeScreenRecordings)
            }
        }
    }

    @ViewBuilder private var duplicatesResultsSection: some View {
        let query = trimmedQuery
        let visibleClusters =
            query.isEmpty
            ? model.clusters
            : model.clusters.filter { cluster in
                cluster.items.contains { $0.name.localizedCaseInsensitiveContains(query) }
            }

        if model.isWorking && model.clusters.isEmpty {
            scanningProgressSection
        } else if !visibleClusters.isEmpty {
            ForEach(visibleClusters) { cluster in
                Section {
                    ForEach(cluster.items) { item in
                        let marked = model.markedForTrashIDs.contains(item.id)
                        HStack(spacing: 10) {
                            Button {
                                StudioHaptics.selection()
                                model.toggleTrashMark(itemID: item.id)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: marked ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(marked ? .pink : .secondary)
                                        .accessibilityHidden(true)
                                    AsyncFileThumbnail(url: item.url)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(item.name)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                            if item.id == cluster.recommendedKeepID {
                                                Text("Best Pick")
                                                    .font(.caption2.weight(.semibold))
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(.green.opacity(0.18), in: .capsule)
                                                    .foregroundStyle(.green)
                                            }
                                        }
                                        Text(itemDetailText(item))
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(marked ? .isSelected : [])

                            Button {
                                previewURL = item.url
                            } label: {
                                Image(systemName: "eye")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help("Quick Look")
                            .accessibilityLabel("Quick Look \(item.name)")

                            #if os(macOS)
                                Button {
                                    NSWorkspace.shared.activateFileViewerSelecting([item.url])
                                    StudioHaptics.selection()
                                    studioToast?.show(
                                        "Revealed \(item.name) in Finder",
                                        systemImage: "folder",
                                        tint: .secondary
                                    )
                                } label: {
                                    Image(systemName: "folder")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                                .help("Reveal in Finder")
                                .accessibilityLabel("Reveal \(item.name) in Finder")
                            #endif
                        }
                    }
                } header: {
                    Text(cluster.kind.rawValue)
                }
            }
        } else if !model.clusters.isEmpty && !query.isEmpty {
            Section {
                ContentUnavailableView(
                    "No Matching Duplicates",
                    systemImage: "magnifyingglass",
                    description: Text("No duplicate clusters match \"\(query)\".")
                )
            }
        } else if model.hasCompletedScan && !model.isWorking {
            cleanCompletionSection(
                title: "All Clean · No duplicates found",
                subtitle: "No exact duplicates or near-identical shots matched your sensitivity setting."
            )
        }
    }

    @ViewBuilder private var clutterResultsSection: some View {
        let query = trimmedQuery
        let visibleClutter =
            query.isEmpty
            ? model.clutterItems
            : model.clutterItems.filter { item in
                item.name.localizedCaseInsensitiveContains(query)
                    || item.category.title.localizedCaseInsensitiveContains(query)
            }

        if let breakdown = model.storageBreakdown {
            StorageBreakdownSections(
                report: breakdown,
                isLoading: model.isWorking,
                selectedCategory: $model.selectedBreakdownCategory,
                markedForTrashIDs: model.markedForTrashIDs,
                onToggleMark: { model.toggleTrashMark(itemID: $0) },
                onPreview: { previewURL = $0 })
        } else if model.isWorking && model.clutterItems.isEmpty {
            scanningProgressSection
        }

        if !visibleClutter.isEmpty {
            Section("Clutter Findings (\(visibleClutter.count))") {
                ForEach(visibleClutter) { item in
                    let marked = model.markedForTrashIDs.contains(item.id)
                    HStack(spacing: 10) {
                        Button {
                            StudioHaptics.selection()
                            model.toggleTrashMark(itemID: item.id)
                        } label: {
                            HStack {
                                Image(systemName: marked ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(marked ? .orange : .secondary)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Text(item.category.title)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(ByteCountFormatter.string(fromByteCount: item.fileSize, countStyle: .file))
                                    .font(.callout.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(marked ? .isSelected : [])

                        Button {
                            previewURL = item.url
                        } label: {
                            Image(systemName: "eye")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("Quick Look")
                        .accessibilityLabel("Quick Look \(item.name)")

                        #if os(macOS)
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([item.url])
                                StudioHaptics.selection()
                                studioToast?.show(
                                    "Revealed \(item.name) in Finder",
                                    systemImage: "folder",
                                    tint: .secondary
                                )
                            } label: {
                                Image(systemName: "folder")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help("Reveal in Finder")
                            .accessibilityLabel("Reveal \(item.name) in Finder")
                        #endif
                    }
                }
            }
        } else if !model.clutterItems.isEmpty && !query.isEmpty {
            Section {
                ContentUnavailableView(
                    "No Matching Clutter",
                    systemImage: "magnifyingglass",
                    description: Text("No clutter items match \"\(query)\".")
                )
            }
        } else if model.hasCompletedScan && !model.isWorking {
            if let breakdown = model.storageBreakdown, breakdown.totalFileCount > 0 {
                let fileWord = breakdown.totalFileCount == 1 ? "file" : "files"
                cleanCompletionSection(
                    title: "All Clean · No clutter found",
                    subtitle:
                        "Inspected \(breakdown.totalFileCount) \(fileWord) — no oversized clutter, "
                        + "screenshots, or screen recordings matched your filters."
                )
            } else {
                cleanCompletionSection(
                    title: "All Clean · No clutter found",
                    subtitle: "No large files, screenshots, or screen recordings matched your filters."
                )
            }
        }
    }

    @ViewBuilder private var photosAuditSection: some View {
        if model.photosAuthorizationNeeded {
            Section {
                ContentUnavailableView(
                    "Photos Access Needed",
                    systemImage: "photo.on.rectangle.angled",
                    description: Text(
                        "Allow Photos access to audit 4K videos, Live Photo bloat, and RAW photos locally."))
            }
        } else if model.isWorking && model.photosReport == nil {
            scanningProgressSection
        } else if let report = model.photosReport {
            Section("Library Breakdown (\(report.totalAssetsScanned) items)") {
                LabeledContent(
                    "Total Measured Size",
                    value: ByteCountFormatter.string(fromByteCount: report.totalLibraryBytes, countStyle: .file)
                )
                .monospacedDigit()
                LabeledContent(
                    "Large 4K Videos (\(report.largeVideosCount))",
                    value: ByteCountFormatter.string(fromByteCount: report.largeVideosBytes, countStyle: .file)
                )
                .monospacedDigit()
                LabeledContent(
                    "Live Photo Paired Videos (\(report.livePhotosCount))",
                    value: ByteCountFormatter.string(
                        fromByteCount: report.livePhotoPairedVideoBytes, countStyle: .file)
                )
                .monospacedDigit()
                LabeledContent(
                    "RAW Photos (\(report.rawPhotosCount))",
                    value: ByteCountFormatter.string(fromByteCount: report.rawPhotosBytes, countStyle: .file)
                )
                .monospacedDigit()
            }
            if !report.findings.isEmpty {
                let query = trimmedQuery
                let filteredFindings =
                    query.isEmpty
                    ? report.findings
                    : report.findings.filter { item in
                        item.fileName.localizedCaseInsensitiveContains(query)
                            || item.kind.title.localizedCaseInsensitiveContains(query)
                    }

                if filteredFindings.isEmpty {
                    Section {
                        ContentUnavailableView(
                            "No Matching Photos",
                            systemImage: "magnifyingglass",
                            description: Text("No audited photos match \"\(query)\".")
                        )
                    }
                } else {
                    let shownCount = min(60, filteredFindings.count)
                    let headerText =
                        filteredFindings.count > 60
                        ? "Top \(shownCount) of \(filteredFindings.count) Space Hogs"
                        : "Top Space Hogs (\(filteredFindings.count))"
                    Section(headerText) {
                        ForEach(filteredFindings.prefix(60)) { item in
                            let marked = model.markedPhotoIDs.contains(item.id)
                            Button {
                                StudioHaptics.selection()
                                model.togglePhotoMark(id: item.id)
                            } label: {
                                HStack {
                                    Image(systemName: marked ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(marked ? .blue : .secondary)
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.fileName).lineLimit(1).truncationMode(.middle)
                                        Text("\(item.kind.title) · \(item.pixelWidth)×\(item.pixelHeight)")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(ByteCountFormatter.string(fromByteCount: item.totalBytes, countStyle: .file))
                                        .font(.callout.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(marked ? .isSelected : [])
                        }
                    }
                }
            } else if !model.isWorking {
                let itemWord = report.totalAssetsScanned == 1 ? "item" : "items"
                cleanCompletionSection(
                    title: "Photos Library Looks Clean",
                    subtitle:
                        "Inspected \(report.totalAssetsScanned) \(itemWord) — no oversized 4K videos, "
                        + "Live Photo bloat, or RAW space hogs found."
                )
            }
        } else {
            Section {
                ContentUnavailableView(
                    "Audit Your Photos Library",
                    systemImage: "photo.stack.fill",
                    description: Text(
                        "Reads local metadata to surface large 4K videos, Live Photo bloat, and RAW files "
                            + "without downloading from iCloud."
                    )
                )
            }
        }
    }

    private var scanningProgressSection: some View {
        Section {
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.workingLabel)
                        .font(.callout.weight(.semibold))
                    Text("Inspecting local files without modifying originals.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(density.cardPadding)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: model.action.color)
            .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
            .listRowBackground(Color.clear)
        }
    }

    private func cleanCompletionSection(title: String, subtitle: String) -> some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.title2)
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(density.cardPadding)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .green)
            .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
            .listRowBackground(Color.clear)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var bottomBar: some View {
        HStack {
            if model.isWorking {
                ProgressView().controlSize(.small)
                Text(model.workingLabel).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) {
                    StudioHaptics.selection()
                    pendingWork = nil
                    model.cancelWork()
                }
                .keyboardShortcut(.cancelAction)
            } else if model.action == .photosAudit {
                Button(model.photosReport == nil ? "Audit Photos" : "Refresh Audit") {
                    startScanAction()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                #if os(macOS)
                    .help("Audit Photos library (⌘↩)")
                #endif
                Spacer()
                if !model.markedPhotoIDs.isEmpty {
                    let bytes = ByteCountFormatter.string(
                        fromByteCount: model.markedPhotoTotalBytes, countStyle: .file)
                    Button("Move \(model.markedPhotoIDs.count) to Recently Deleted (\(bytes))…", role: .destructive) {
                        isConfirmingPhotoDelete = true
                    }
                    .monospacedDigit()
                    .buttonStyle(.bordered)
                }
            } else {
                Button("Scan") { startScanAction() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    #if os(macOS)
                        .help("Scan selected folders (⌘↩)")
                    #endif
                    .disabled(model.targetURLs.isEmpty)
                Spacer()
                if !model.markedURLs.isEmpty {
                    let bytes = ByteCountFormatter.string(fromByteCount: model.markedTotalBytes, countStyle: .file)
                    Button("Move \(model.markedURLs.count) to Trash (\(bytes))…", role: .destructive) {
                        isConfirmingTrash = true
                    }
                    .monospacedDigit()
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    @ViewBuilder private var dropHighlight: some View {
        if isTargeted && !isEmpty {
            let shape = RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)
            shape
                .strokeBorder(model.action.color, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                .background(model.action.color.opacity(0.08), in: shape)
                .padding(8)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func startScanAction() {
        pendingWork = .scan
        StudioHaptics.lightImpact()
        model.startScan()
    }

    private func handleWorkFinished() {
        let finishedWork = pendingWork
        pendingWork = nil
        guard model.error == nil, !model.photosAuthorizationNeeded else { return }

        switch finishedWork {
        case .scan:
            emitScanCompletionFeedback()
        case .deletePhotos(let count, let bytes):
            guard count > 0 else { return }
            let photoWord = count == 1 ? "photo" : "photos"
            let sizeText = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            StudioHaptics.success()
            studioToast?.show(
                "Moved \(count) \(photoWord) (\(sizeText)) to Recently Deleted",
                systemImage: "trash",
                tint: .orange
            )
        case .trash, nil:
            break
        }
    }

    private func emitScanCompletionFeedback() {
        guard model.hasCompletedScan else { return }
        switch model.action {
        case .duplicates:
            if model.clusters.isEmpty {
                emitAllCleanToast()
            } else {
                let count = model.clusters.reduce(0) { $0 + max(0, $1.items.count - 1) }
                let bytes = model.clusters.reduce(Int64(0)) { $0 + $1.estimatedSavingsBytes }
                emitFindingsToast(count: count, reclaimableBytes: bytes)
            }
        case .clutter:
            if model.clutterItems.isEmpty {
                emitAllCleanToast()
            } else {
                let count = model.clutterItems.count
                let bytes = model.clutterItems.reduce(Int64(0)) { $0 + $1.fileSize }
                emitFindingsToast(count: count, reclaimableBytes: bytes)
            }
        case .photosAudit:
            guard let report = model.photosReport else { return }
            if report.findings.isEmpty {
                emitAllCleanToast()
            } else {
                emitFindingsToast(count: report.findings.count, reclaimableBytes: report.totalReclaimableHintBytes)
            }
        case .folderDiff, .organizeFolder, .photosDeepHygiene:
            break
        }
    }

    private func emitAllCleanToast() {
        StudioHaptics.success()
        studioToast?.show(
            "Scan complete · Nothing to clean",
            systemImage: "checkmark.circle.fill",
            tint: .green
        )
    }

    private func emitFindingsToast(count: Int, reclaimableBytes: Int64) {
        let itemWord = count == 1 ? "item" : "items"
        let sizeText = ByteCountFormatter.string(fromByteCount: reclaimableBytes, countStyle: .file)
        StudioHaptics.success()
        studioToast?.show(
            "Found \(count) \(itemWord) · \(sizeText) reclaimable",
            systemImage: "checkmark.circle.fill",
            tint: model.action.color
        )
    }

    private func itemDetailText(_ item: CleanableFileItem) -> String {
        let size = ByteCountFormatter.string(fromByteCount: item.fileSize, countStyle: .file)
        if item.pixelCount > 0 {
            let mp = String(format: "%.1f MP", Double(item.pixelCount) / 1_000_000.0)
            return "\(size) · \(mp)"
        }
        return size
    }
}

/// Lightweight async thumbnail loader for duplicate image review (runs off MainActor).
private struct AsyncFileThumbnail: View {
    let url: URL
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "doc")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.quaternary.opacity(0.5))
                    .accessibilityHidden(true)
            }
        }
        .frame(width: 34, height: 34)
        .clipShape(.rect(cornerRadius: 6))
        .task(id: url) {
            let worker = Task.detached(priority: .utility) { () -> CGImage? in
                guard !Task.isCancelled else { return nil }
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                guard !Task.isCancelled else { return nil }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 96,
                ]
                return CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary)
            }
            let loaded = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { return }
            image = loaded
        }
    }
}
