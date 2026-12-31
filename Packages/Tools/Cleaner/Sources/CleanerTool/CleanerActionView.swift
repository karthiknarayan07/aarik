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

private struct CleanerActionContent: View {
    @Bindable var model: CleanerToolModel
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @State private var isPickingFolder = false
    @State private var isConfirmingTrash = false
    @State private var isConfirmingPhotoDelete = false
    @State private var isTargeted = false
    @State private var previewURL: URL?

    private var isEmpty: Bool {
        model.action == .photosAudit ? false : model.targetURLs.isEmpty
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
            model.addLocations(urls)
            if model.action == .clutter {
                model.startScan()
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
            if case .success(let urls) = result {
                model.addLocations(urls)
            }
        }
        .confirmationDialog("Move Selected to Trash?", isPresented: $isConfirmingTrash, titleVisibility: .visible) {
            let count = model.markedURLs.count
            let itemWord = count == 1 ? "Item" : "Items"
            Button("Move \(count) \(itemWord) to Trash", role: .destructive) {
                model.moveMarkedToTrash()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            let formatted = ByteCountFormatter.string(fromByteCount: model.markedTotalBytes, countStyle: .file)
            Text("Recoverable items totaling \(formatted) will be moved to Trash.")
        }
        .quickLookPreview($previewURL)
        .onChange(of: model.lastTrashSummary) { _, summary in
            guard let summary else { return }
            StudioHaptics.success()
            let itemWord = summary.movedCount == 1 ? "item" : "items"
            studioToast?.show("Moved \(summary.movedCount) \(itemWord) to Trash")
        }
    }

    private var emptyState: some View {
        VStack {
            Spacer(minLength: 16)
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
            .padding(density.cardPadding)
            Spacer(minLength: 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                    Text(error).foregroundStyle(.red)
                }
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
                Button("Clear", role: .destructive) { model.clearAll() }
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
        if !model.clusters.isEmpty {
            ForEach(model.clusters) { cluster in
                Section {
                    ForEach(cluster.items) { item in
                        let marked = model.markedForTrashIDs.contains(item.id)
                        HStack(spacing: 10) {
                            Button {
                                model.toggleTrashMark(itemID: item.id)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: marked ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(marked ? .pink : .secondary)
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
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)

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
        } else if model.hasCompletedScan && !model.isWorking {
            Section {
                ContentUnavailableView(
                    "No Duplicates Found",
                    systemImage: "checkmark.circle",
                    description: Text("No exact duplicates or near-identical shots matched your sensitivity setting.")
                )
            }
        }
    }

    @ViewBuilder private var clutterResultsSection: some View {
        if let breakdown = model.storageBreakdown {
            StorageBreakdownSections(
                report: breakdown,
                selectedCategory: $model.selectedBreakdownCategory,
                markedForTrashIDs: model.markedForTrashIDs,
                onToggleMark: { model.toggleTrashMark(itemID: $0) },
                onPreview: { previewURL = $0 })
        }

        if !model.clutterItems.isEmpty {
            Section("Clutter Findings (\(model.clutterItems.count))") {
                ForEach(model.clutterItems) { item in
                    let marked = model.markedForTrashIDs.contains(item.id)
                    HStack(spacing: 10) {
                        Button {
                            model.toggleTrashMark(itemID: item.id)
                        } label: {
                            HStack {
                                Image(systemName: marked ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(marked ? .orange : .secondary)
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
        } else if model.hasCompletedScan && !model.isWorking {
            if let breakdown = model.storageBreakdown, breakdown.totalFileCount > 0 {
                Section("Clutter Findings") {
                    Label(
                        "No oversized clutter, screenshots, or screen recordings matched your filters.",
                        systemImage: "checkmark.circle"
                    )
                    .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    ContentUnavailableView(
                        "No Clutter Found",
                        systemImage: "checkmark.circle",
                        description: Text("No large files, screenshots, or screen recordings matched your filters.")
                    )
                }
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
        } else if let report = model.photosReport {
            Section("Library Breakdown (\(report.totalAssetsScanned) items)") {
                LabeledContent(
                    "Total Measured Size",
                    value: ByteCountFormatter.string(fromByteCount: report.totalLibraryBytes, countStyle: .file))
                LabeledContent(
                    "Large 4K Videos (\(report.largeVideosCount))",
                    value: ByteCountFormatter.string(fromByteCount: report.largeVideosBytes, countStyle: .file))
                LabeledContent(
                    "Live Photo Paired Videos (\(report.livePhotosCount))",
                    value: ByteCountFormatter.string(
                        fromByteCount: report.livePhotoPairedVideoBytes, countStyle: .file))
                LabeledContent(
                    "RAW Photos (\(report.rawPhotosCount))",
                    value: ByteCountFormatter.string(fromByteCount: report.rawPhotosBytes, countStyle: .file))
            }
            if !report.findings.isEmpty {
                let shownCount = min(60, report.findings.count)
                let headerText =
                    report.findings.count > 60
                    ? "Top \(shownCount) of \(report.findings.count) Space Hogs"
                    : "Top Space Hogs (\(report.findings.count))"
                Section(headerText) {
                    ForEach(report.findings.prefix(60)) { item in
                        let marked = model.markedPhotoIDs.contains(item.id)
                        Button {
                            model.togglePhotoMark(id: item.id)
                        } label: {
                            HStack {
                                Image(systemName: marked ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(marked ? .blue : .secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.fileName).lineLimit(1).truncationMode(.middle)
                                    Text("\(item.kind.title) · \(item.pixelWidth)×\(item.pixelHeight)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(ByteCountFormatter.string(fromByteCount: item.totalBytes, countStyle: .file))
                                    .font(.callout.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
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

    @ViewBuilder private var bottomBar: some View {
        HStack {
            if model.isWorking {
                ProgressView().controlSize(.small)
                Text(model.workingLabel).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { model.cancelWork() }
                    .keyboardShortcut(.cancelAction)
            } else if model.action == .photosAudit {
                Button(model.photosReport == nil ? "Audit Photos" : "Refresh Audit") {
                    model.startScan()
                }
                .buttonStyle(.borderedProminent)
                Spacer()
                if !model.markedPhotoIDs.isEmpty {
                    let bytes = ByteCountFormatter.string(
                        fromByteCount: model.markedPhotoTotalBytes, countStyle: .file)
                    Button("Move \(model.markedPhotoIDs.count) to Recently Deleted (\(bytes))…", role: .destructive) {
                        isConfirmingPhotoDelete = true
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                Button("Scan") { model.startScan() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.targetURLs.isEmpty)
                Spacer()
                if !model.markedURLs.isEmpty {
                    let bytes = ByteCountFormatter.string(fromByteCount: model.markedTotalBytes, countStyle: .file)
                    Button("Move \(model.markedURLs.count) to Trash (\(bytes))…", role: .destructive) {
                        isConfirmingTrash = true
                    }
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
