#if os(macOS)
    import AppKit
#endif
import AppCore
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
public final class ArchiveInspectorModel {
    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var currentTask: Task<Void, Never>?
    @ObservationIgnored private var temporaryExportDir: URL?

    public private(set) var archiveURL: URL?
    public private(set) var inspection: ZipArchiveInspection?
    public var searchQuery = ""
    public var hideMacOSJunk = true
    public var flattenFolders = false
    public private(set) var selectedPaths: Set<String> = []
    public private(set) var isWorking = false
    public private(set) var statusText: String?
    public private(set) var lastResult: ZipSelectiveExtractResult?
    public var error: String?

    public init(relaunchGate: RelaunchGate? = nil, recentOutputs: RecentOutputsStore? = nil) {
        self.relaunchGate = relaunchGate
        self.recentOutputs = recentOutputs
    }

    public var filteredEntries: [ZipArchiveEntry] {
        guard let entries = inspection?.entries else { return [] }
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return entries.filter { entry in
            guard !entry.isDirectory else { return false }
            if hideMacOSJunk && entry.isMacOSJunk {
                return false
            }
            if !query.isEmpty {
                return entry.path.localizedStandardContains(query)
                    || entry.fileName.localizedStandardContains(query)
            }
            return true
        }
    }

    private var activeSelectedEntries: [ZipArchiveEntry] {
        guard let entries = inspection?.entries else { return [] }
        return entries.filter { entry in
            guard !entry.isDirectory else { return false }
            guard selectedPaths.contains(entry.id) else { return false }
            if hideMacOSJunk && entry.isMacOSJunk {
                return false
            }
            return true
        }
    }

    public var selectedCount: Int {
        activeSelectedEntries.count
    }

    public var selectedBytes: Int64 {
        activeSelectedEntries.reduce(0) { $0 + $1.uncompressedBytes }
    }

    public var canExtract: Bool {
        !isWorking && archiveURL != nil && inspection != nil && selectedCount > 0
    }

    public func loadArchive(from url: URL) {
        currentTask?.cancel()
        currentTask = nil
        cleanupTemporaryExportDir()

        error = nil
        lastResult = nil
        inspection = nil
        selectedPaths = []
        searchQuery = ""
        archiveURL = url
        isWorking = true
        statusText = "Inspecting archive…"

        currentTask = Task { [weak self] in
            do {
                let result = try await ArchiveInspectorService.inspectZip(at: url)
                guard !Task.isCancelled else {
                    self?.finishInspectCancelled()
                    return
                }
                self?.finishInspectSuccess(result)
            } catch is CancellationError {
                self?.finishInspectCancelled()
            } catch {
                self?.finishInspectFailure(error.localizedDescription)
            }
        }
    }

    public func toggleSelection(path: String) {
        guard !isWorking else { return }
        if selectedPaths.contains(path) {
            selectedPaths.remove(path)
        } else {
            selectedPaths.insert(path)
        }
    }

    public func selectAllVisible() {
        guard !isWorking else { return }
        for entry in filteredEntries where !entry.isDirectory {
            selectedPaths.insert(entry.id)
        }
    }

    public func clearSelection() {
        guard !isWorking else { return }
        selectedPaths.removeAll()
    }

    public func extractSelected(to directory: URL) {
        startExtraction(to: directory, isTemporary: false)
    }

    public func extractSelectedToTemporaryDirectory() {
        guard canExtract else { return }
        let tempDir = URL.temporaryDirectory.appending(
            path: "filelab-zip-extract-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        startExtraction(to: tempDir, isTemporary: true)
    }

    public func clear() {
        currentTask?.cancel()
        currentTask = nil
        cleanupTemporaryExportDir()
        archiveURL = nil
        inspection = nil
        searchQuery = ""
        selectedPaths = []
        lastResult = nil
        error = nil
        isWorking = false
        statusText = nil
    }

    public func cancelWork() {
        currentTask?.cancel()
        currentTask = nil
        isWorking = false
        statusText = nil
    }

    public func cancelAndWait() async {
        currentTask?.cancel()
        await currentTask?.value
        currentTask = nil
        isWorking = false
        statusText = nil
        cleanupTemporaryExportDir()
    }

    func waitForCurrentTask() async {
        await currentTask?.value
    }

    private func startExtraction(to destination: URL, isTemporary: Bool) {
        guard canExtract, let sourceURL = archiveURL else { return }

        error = nil
        lastResult = nil
        cleanupTemporaryExportDir()
        if isTemporary {
            temporaryExportDir = destination
        }

        let paths = selectedPaths
        let flatten = flattenFolders
        let skipJunk = hideMacOSJunk
        let count = selectedCount
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        isWorking = true
        statusText = count == 1 ? "Extracting 1 file…" : "Extracting \(count) files…"

        currentTask = Task { [weak self] in
            defer {
                if let token {
                    Task { @MainActor in gate?.endIndependentWork(token) }
                }
            }
            do {
                let result = try await ArchiveInspectorService.extractEntries(
                    paths,
                    from: sourceURL,
                    into: destination,
                    flattenFolders: flatten,
                    skipMacOSJunk: skipJunk
                )
                guard !Task.isCancelled else {
                    if isTemporary {
                        await FileLabTempCleanup.removeOffMain(destination)
                    }
                    self?.finishExtractCancelled(isTemporary: isTemporary)
                    return
                }
                self?.finishExtractSuccess(result)
            } catch is CancellationError {
                if isTemporary {
                    await FileLabTempCleanup.removeOffMain(destination)
                }
                self?.finishExtractCancelled(isTemporary: isTemporary)
            } catch {
                if isTemporary {
                    await FileLabTempCleanup.removeOffMain(destination)
                }
                self?.finishExtractFailure(error.localizedDescription, isTemporary: isTemporary)
            }
        }
    }

    private func finishInspectSuccess(_ result: ZipArchiveInspection) {
        inspection = result
        isWorking = false
        statusText = nil
    }

    private func finishInspectCancelled() {
        isWorking = false
        statusText = nil
        if inspection == nil {
            archiveURL = nil
        }
    }

    private func finishInspectFailure(_ message: String) {
        error = message
        isWorking = false
        statusText = nil
        if inspection == nil {
            archiveURL = nil
        }
    }

    private func finishExtractSuccess(_ result: ZipSelectiveExtractResult) {
        lastResult = result
        isWorking = false
        statusText = nil
        recentOutputs?.record(
            toolID: FileLabTool().id,
            actionTitle: "Archive Inspector",
            outputs: result.extractedURLs,
            inputCount: 1
        )
    }

    private func finishExtractCancelled(isTemporary: Bool) {
        if isTemporary {
            temporaryExportDir = nil
        }
        isWorking = false
        statusText = nil
    }

    private func finishExtractFailure(_ message: String, isTemporary: Bool) {
        if isTemporary {
            temporaryExportDir = nil
        }
        error = message
        isWorking = false
        statusText = nil
    }

    private func cleanupTemporaryExportDir() {
        if let dir = temporaryExportDir {
            if recentOutputs?.containsAnyFile(in: dir) != true {
                FileLabTempCleanup.removeInBackground(dir)
            }
            temporaryExportDir = nil
        }
    }
}

public struct ArchiveInspectorView: View {
    private static let accentColor: Color = .indigo

    @Bindable private var model: ArchiveInspectorModel
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @State private var isPickingArchive = false
    @State private var isDropTargeted = false
    #if os(macOS)
        @State private var isInspectorPresented = true
        @State private var isPickingOutputFolder = false
    #else
        @State private var isInspectorPresented = false
    #endif

    public init(model: ArchiveInspectorModel) {
        self.model = model
    }

    public var body: some View {
        Group {
            if let inspection = model.inspection {
                StudioCanvasInspectorLayout(
                    inspectorTitle: "Extract Options",
                    isInspectorPresented: $isInspectorPresented
                ) {
                    canvasWorkspace(inspection)
                } inspector: {
                    inspectorForm(inspection)
                }
            } else {
                emptyDropStage
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(Self.accentColor)
        .safeAreaBar(edge: .bottom) {
            if model.isWorking {
                workingProgressBar
            }
        }
        #if os(macOS)
            .toolbar {
                if model.inspection != nil {
                    ToolbarItem(placement: .automatic) {
                        Button {
                            isInspectorPresented.toggle()
                        } label: {
                            Label(
                                isInspectorPresented ? "Hide Inspector" : "Show Inspector",
                                systemImage: "sidebar.trailing"
                            )
                        }
                        .help(isInspectorPresented ? "Hide Inspector" : "Show Inspector")
                        .accessibilityLabel(isInspectorPresented ? "Hide Inspector" : "Show Inspector")
                    }
                }
            }
        #else
            .navigationTitle("Archive Inspector")
        #endif
        .dropDestination(for: URL.self) { urls, _ in
            guard let first = urls.first(where: Self.isZipURL) else { return false }
            model.loadArchive(from: first)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .studioFileImporter(
            isPresented: $isPickingArchive,
            allowedContentTypes: [.zip]
        ) { result in
            if case .success(let url) = result {
                model.loadArchive(from: url)
            }
        }
        #if os(macOS)
            .studioFileImporter(
                isPresented: $isPickingOutputFolder,
                allowedContentTypes: [.folder]
            ) { result in
                if case .success(let folder) = result {
                    model.extractSelected(to: folder)
                }
            }
        #endif
        .onChange(of: model.lastResult) { _, newResult in
            guard let newResult, !newResult.extractedURLs.isEmpty else { return }
            StudioHaptics.success()
            let count = newResult.extractedURLs.count
            let message = count == 1 ? "Extracted 1 file" : "Extracted \(count) files"
            studioToast?.show(message, systemImage: "checkmark.circle.fill", tint: .green)
        }
    }

    // MARK: - Empty State

    private var emptyDropStage: some View {
        VStack {
            Spacer(minLength: 16)
            VStack(spacing: density.sectionSpacing) {
                StudioHeroDropCanvas(
                    title: "Inspect & Extract ZIP Archives",
                    subtitle:
                        "Peek inside large archives instantly without unpacking, filter macOS clutter, "
                        + "and extract only the files you need.",
                    systemImage: "doc.zipper",
                    tint: Self.accentColor,
                    badges: ["Instant Peek", "Selective Extract", "Zip-Slip Safe", "macOS Junk Filter"],
                    primaryButtonTitle: "Choose ZIP Archive…",
                    isTargeted: isDropTargeted,
                    onPrimaryAction: { isPickingArchive = true }
                )
                .frame(maxWidth: 640)

                if let error = model.error {
                    errorBanner(error)
                        .frame(maxWidth: 640)
                }
            }
            .padding(density.cardPadding)
            Spacer(minLength: 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Canvas Workspace

    private func canvasWorkspace(_ inspection: ZipArchiveInspection) -> some View {
        let visibleEntries = model.filteredEntries
        return VStack(spacing: density.sectionSpacing) {
            summaryHeader(inspection)
            searchFilterBar(visibleCount: visibleEntries.count)
            entriesListCard(visibleEntries: visibleEntries, totalFiles: inspection.fileCount)

            if let error = model.error {
                errorBanner(error)
            }

            if let result = model.lastResult, !model.isWorking {
                resultBar(result)
            }
        }
        .padding(density.cardPadding)
        #if os(iOS)
            .padding(.bottom, 64)
        #endif
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if isDropTargeted {
                let shape = RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)
                shape
                    .strokeBorder(Self.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [9, 5]))
                    .background(Self.accentColor.opacity(0.08), in: shape)
                    .padding(8)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func summaryHeader(_ inspection: ZipArchiveInspection) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "doc.zipper")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Self.accentColor)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(inspection.archiveName)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text("Archive size: \(inspection.archiveByteSize.formatted(.byteCount(style: .file)))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    Button("Replace…", systemImage: "doc.zipper") {
                        isPickingArchive = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.isWorking)

                    Button("Clear", role: .destructive) {
                        model.clear()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.isWorking)
                }
                .fixedSize(horizontal: true, vertical: false)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    statPill(
                        label: inspection.fileCount == 1 ? "1 file" : "\(inspection.fileCount) files",
                        systemImage: "doc.on.doc",
                        tint: Self.accentColor
                    )

                    statPill(
                        label:
                            "\(inspection.totalUncompressedBytes.formatted(.byteCount(style: .file))) unpacked",
                        systemImage: "internaldrive",
                        tint: .secondary
                    )

                    if inspection.directoryCount > 0 {
                        statPill(
                            label:
                                inspection.directoryCount == 1
                                ? "1 folder"
                                : "\(inspection.directoryCount) folders",
                            systemImage: "folder",
                            tint: .secondary
                        )
                    }

                    if inspection.junkCount > 0 {
                        let junkLabel =
                            inspection.junkCount == 1
                            ? "1 macOS junk item"
                            : "\(inspection.junkCount) macOS junk items"
                        statPill(
                            label: junkLabel,
                            systemImage: "sparkles",
                            tint: .orange
                        )
                    }
                }
            }
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 4)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private func statPill(label: String, systemImage: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage)
                .font(.caption2.weight(.semibold))
            Text(label)
                .font(.caption.monospacedDigit().weight(.medium))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(tint.opacity(0.12), in: Capsule())
        .overlay {
            Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 0.75)
        }
    }

    private func searchFilterBar(visibleCount: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField("Filter files by name or folder…", text: $model.searchQuery)
                .textFieldStyle(.plain)
                .disabled(model.isWorking)

            if !model.searchQuery.isEmpty {
                Button {
                    model.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }

            Text("\(visibleCount) shown")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.secondary.opacity(0.12), in: Capsule())
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 2)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private func entriesListCard(visibleEntries: [ZipArchiveEntry], totalFiles: Int) -> some View {
        Group {
            if visibleEntries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: totalFiles == 0 ? "archivebox" : "line.3.horizontal.decrease.circle")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text(
                        totalFiles == 0
                            ? "This archive has no files."
                            : "No files match your current filter."
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(visibleEntries) { entry in
                            entryRow(entry)
                        }
                    }
                    .padding(density.rowVerticalPadding + 2)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 220, maxHeight: .infinity)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private func entryRow(_ entry: ZipArchiveEntry) -> some View {
        let isSelected = model.selectedPaths.contains(entry.id)
        let isSafe = ArchiveInspectorService.isSafeRelativePath(entry.path)
        let compressedLabel = entry.compressedBytes.formatted(.byteCount(style: .file))
        let uncompressedLabel = entry.uncompressedBytes.formatted(.byteCount(style: .file))

        return Button {
            StudioHaptics.selection()
            model.toggleSelection(path: entry.id)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.body)
                    .foregroundStyle(isSelected ? Self.accentColor : .secondary)

                Image(systemName: Self.iconName(for: entry.fileName))
                    .font(.subheadline)
                    .foregroundStyle(entry.isMacOSJunk ? .orange : Self.accentColor)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(entry.path)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if entry.isMacOSJunk {
                            Text("Junk")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.orange.opacity(0.14), in: Capsule())
                        }

                        if !isSafe {
                            Text("Unsafe path")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.red)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.red.opacity(0.14), in: Capsule())
                        }
                    }

                    Text("\(compressedLabel) → \(uncompressedLabel)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                ratioPill(for: entry)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, density.rowVerticalPadding)
            .background(
                isSelected ? Self.accentColor.opacity(0.10) : Color.clear,
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.isWorking)
        .accessibilityLabel("\(entry.path), \(uncompressedLabel)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func ratioPill(for entry: ZipArchiveEntry) -> some View {
        let ratio = entry.compressionRatioPercent
        let label = ratio > 0 ? "-\(ratio)%" : entry.compressionMethodLabel
        let pillColor: Color = ratio > 0 ? Self.accentColor : .secondary
        return Text(label)
            .font(.caption2.monospacedDigit().weight(.semibold))
            .foregroundStyle(pillColor)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(pillColor.opacity(0.12), in: Capsule())
    }

    // MARK: - Inspector Form

    private func inspectorForm(_ inspection: ZipArchiveInspection) -> some View {
        Form {
            Section("Filters & Layout") {
                Toggle(isOn: $model.hideMacOSJunk) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Hide .DS_Store / __MACOSX")
                        Text("Hide and skip Finder clutter and AppleDouble metadata files.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(model.isWorking)

                Toggle(isOn: $model.flattenFolders) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Flatten Subfolders")
                        Text("Write extracted files directly into the destination folder.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(model.isWorking)
            }

            Section("Selection") {
                LabeledContent("Selected Files") {
                    Text("\(model.selectedCount) of \(inspection.fileCount)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                LabeledContent("Selected Size") {
                    Text(model.selectedBytes.formatted(.byteCount(style: .file)))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    Button("Select All Visible") {
                        StudioHaptics.selection()
                        model.selectAllVisible()
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.isWorking || model.filteredEntries.isEmpty)

                    Spacer()

                    Button("Clear Selection") {
                        StudioHaptics.selection()
                        model.clearSelection()
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.isWorking || model.selectedPaths.isEmpty)
                }
            }

            Section("Extract") {
                Button {
                    StudioHaptics.lightImpact()
                    #if os(macOS)
                        isPickingOutputFolder = true
                    #else
                        model.extractSelectedToTemporaryDirectory()
                    #endif
                } label: {
                    Label(extractButtonTitle, systemImage: "arrow.down.doc.fill")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Self.accentColor)
                .controlSize(.large)
                .disabled(!model.canExtract)
                .help("Extract the checked files from the archive")
                .accessibilityLabel(extractButtonTitle)

                Text(
                    "Entries are validated against Zip-Slip traversal, verified with CRC-32, "
                        + "and saved without overwriting existing files."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .tint(Self.accentColor)
    }

    private var extractButtonTitle: String {
        let count = model.selectedCount
        if count == 0 {
            return "Extract Selected Files…"
        }
        if count == 1 {
            return "Extract 1 Selected File…"
        }
        return "Extract \(count) Selected Files…"
    }

    // MARK: - Status, Error & Result Chrome

    private var workingProgressBar: some View {
        HStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
            Text(model.statusText ?? "Working…")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Cancel", role: .cancel) {
                model.cancelWork()
            }
            .keyboardShortcut(.cancelAction)
            .help("Cancel archive operation")
            .accessibilityLabel("Cancel archive operation")
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 4)
    }

    private func resultBar(_ result: ZipSelectiveExtractResult) -> some View {
        let count = result.extractedURLs.count
        let title = count == 1 ? "Extracted 1 file" : "Extracted \(count) files"
        let bytesText = result.totalBytesWritten.formatted(.byteCount(style: .file))
        let subtitle: String
        if result.skippedJunkCount > 0 {
            subtitle = "\(bytesText) · skipped \(result.skippedJunkCount) junk"
        } else {
            subtitle = bytesText
        }

        return StudioResultBar(
            title: title,
            subtitle: subtitle,
            tint: .green,
            outputURLs: result.extractedURLs
        ) {
            #if os(macOS)
                Button("Reveal in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting(result.extractedURLs)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("Reveal extracted files in Finder")
                .accessibilityLabel("Reveal extracted files in Finder")

                ShareLink(items: result.extractedURLs) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Share extracted files")
                .accessibilityLabel("Share extracted files")
            #else
                ShareLink(items: result.extractedURLs) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityLabel("Share extracted files")
            #endif
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "xmark.octagon.fill")
                .foregroundStyle(.red)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                model.error = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss error")
        }
        .padding(density.cardPadding)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .red)
    }

    private static func isZipURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext == "zip" { return true }
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .zip)
    }

    private static func iconName(for fileName: String) -> String {
        let ext = URL(filePath: fileName).pathExtension.lowercased()
        switch ext {
        case "png", "jpg", "jpeg", "heic", "gif", "webp", "tiff", "svg":
            return "photo"
        case "mov", "mp4", "m4v", "mkv", "avi":
            return "film"
        case "mp3", "m4a", "wav", "aac", "flac", "aiff":
            return "waveform"
        case "pdf":
            return "doc.richtext"
        case "zip", "gz", "tar", "aar", "7z", "rar":
            return "doc.zipper"
        case "swift", "js", "ts", "py", "json", "xml", "yml", "yaml", "html", "css", "sh":
            return "chevron.left.forwardslash.chevron.right"
        case "txt", "md", "rtf", "csv", "log":
            return "doc.text"
        default:
            return "doc"
        }
    }
}
