import AppCore
import SwiftUI
import UniformTypeIdentifiers

/// Main workspace view for Duplicates & Bursts and Large & Clutter scanning.
public struct CleanerActionView: View {
    private let workspace: CleanerWorkspace
    private let action: CleanerAction

    public init(workspace: CleanerWorkspace, action: CleanerAction) {
        self.workspace = workspace
        self.action = action
    }

    public var body: some View {
        CleanerActionContent(model: workspace.model(for: action))
    }
}

private struct CleanerActionContent: View {
    @Bindable var model: CleanerToolModel
    @State private var isPickingFolder = false
    @State private var isConfirmingTrash = false
    @State private var isTargeted = false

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
            if !isEmpty { bottomBar.padding(.horizontal).padding(.vertical, 12) }
        }
        .overlay { dropHighlight }
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty else { return false }
            model.addLocations(urls)
            return true
        } isTargeted: {
            isTargeted = $0
        }
        #if os(iOS)
            .navigationTitle(model.action.title)
        #endif
        .fileImporter(
            isPresented: $isPickingFolder,
            allowedContentTypes: [.folder, .item],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                model.addLocations(urls)
            }
        }
        .confirmationDialog("Move Selected to Trash?", isPresented: $isConfirmingTrash, titleVisibility: .visible) {
            Button(
                "Move \(model.markedURLs.count) Items to Trash",
                role: .destructive
            ) {
                model.moveMarkedToTrash()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            let formatted = ByteCountFormatter.string(fromByteCount: model.markedTotalBytes, countStyle: .file)
            Text("Recoverable items totaling \(formatted) will be moved to Trash.")
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(model.action.title, systemImage: model.action.systemImage)
        } description: {
            Text(model.action.summary)
        } actions: {
            Button("Choose Folders or Files…") { isPickingFolder = true }
                .buttonStyle(.borderedProminent)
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
            Text(
                "Photos will ask you to confirm moving \(model.markedPhotoIDs.count) items (\(bytes)) to Recently Deleted."
            )
        }
    }

    @State private var isConfirmingPhotoDelete = false

    private var locationsSection: some View {
        Section("Folders to Scan (\(model.targetURLs.count))") {
            ForEach(model.targetURLs, id: \.standardizedFileURL.path) { url in
                Label(url.lastPathComponent, systemImage: "folder")
            }
            .onDelete { model.removeLocation(at: $0) }

            HStack {
                Button("Add Folder…") { isPickingFolder = true }
                Spacer()
                Button("Clear", role: .destructive) { model.clearAll() }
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
                        Button {
                            model.toggleTrashMark(itemID: item.id)
                        } label: {
                            HStack {
                                Image(systemName: marked ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(marked ? .pink : .secondary)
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
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text(cluster.kind.rawValue)
                }
            }
        }
    }

    @ViewBuilder private var clutterResultsSection: some View {
        if !model.clutterItems.isEmpty {
            Section("Clutter Findings (\(model.clutterItems.count))") {
                ForEach(model.clutterItems) { item in
                    let marked = model.markedForTrashIDs.contains(item.id)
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
                    }
                    .buttonStyle(.plain)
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
                Section("Top Space Hogs (\(report.findings.count))") {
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
                                    Text(
                                        "\(item.kind.title) · \(item.pixelWidth)×\(item.pixelHeight)"
                                    )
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
                        "Reads only local metadata to surface large 4K videos, Live Photo video bloat, and RAW files without downloading from iCloud."
                    )
                )
            }
        }
    }

    @ViewBuilder private var bottomBar: some View {
        HStack {
            if model.isWorking {
                ProgressView().controlSize(.small)
                Text("Scanning…").font(.callout).foregroundStyle(.secondary)
                Spacer()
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
        if isTargeted {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(model.action.color, lineWidth: 3)
                .padding(8)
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
