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
public final class BatchImageResizerModel {
    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var currentTask: Task<Void, Never>?
    @ObservationIgnored private var temporaryExportDir: URL?

    public private(set) var inputURLs: [URL] = []
    public var options = BatchResizeOptions()
    public private(set) var isWorking = false
    public private(set) var completedCount = 0
    public private(set) var totalCount = 0
    public private(set) var statusText: String?
    public private(set) var results: [BatchResizeResult] = []
    public private(set) var outputDirectoryURL: URL?
    public var error: String?

    public init(relaunchGate: RelaunchGate? = nil, recentOutputs: RecentOutputsStore? = nil) {
        self.relaunchGate = relaunchGate
        self.recentOutputs = recentOutputs
    }

    public var progressFraction: Double {
        guard totalCount > 0 else { return 0 }
        return min(max(Double(completedCount) / Double(totalCount), 0), 1)
    }

    public var totalOutputBytes: Int64 {
        results.reduce(0) { $0 + $1.outputBytes }
    }

    public var canExport: Bool {
        let target = options.resolvedTargetSize
        return !isWorking
            && !inputURLs.isEmpty
            && target.width > 0
            && target.height > 0
            && target.width <= BatchImageResizer.maxTargetDimension
            && target.height <= BatchImageResizer.maxTargetDimension
    }

    public func addFiles(_ urls: [URL]) {
        guard !isWorking, !urls.isEmpty else { return }
        error = nil
        var seen = Set(inputURLs.map { $0.standardizedFileURL.path })
        var appended = false
        for url in urls {
            let path = url.standardizedFileURL.path
            if seen.insert(path).inserted {
                inputURLs.append(url)
                appended = true
            }
        }
        if appended {
            clearPreviousResults()
        }
    }

    public func removeFiles(at offsets: IndexSet) {
        guard !isWorking else { return }
        inputURLs.remove(atOffsets: offsets)
        clearPreviousResults()
    }

    public func removeFile(_ url: URL) {
        guard !isWorking else { return }
        let targetPath = url.standardizedFileURL.path
        inputURLs.removeAll { $0.standardizedFileURL.path == targetPath }
        clearPreviousResults()
    }

    public func clear() {
        guard !isWorking else { return }
        inputURLs = []
        error = nil
        clearPreviousResults()
    }

    public func exportBatch(to outputDirectory: URL) {
        startExport(to: outputDirectory, isTemporary: false)
    }

    public func exportToTemporaryDirectory() {
        guard canExport else { return }
        let tempDir = URL.temporaryDirectory.appending(
            path: "filelab-resize-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        startExport(to: tempDir, isTemporary: true)
    }

    public func cancelWork() {
        currentTask?.cancel()
        currentTask = nil
        isWorking = false
        statusText = nil
        completedCount = 0
        totalCount = 0
    }

    public func cancelAndWait() async {
        currentTask?.cancel()
        await currentTask?.value
        currentTask = nil
        isWorking = false
        statusText = nil
        completedCount = 0
        totalCount = 0
        cleanupTemporaryExportDir()
    }

    func waitForCurrentTask() async {
        await currentTask?.value
    }

    private func startExport(to destination: URL, isTemporary: Bool) {
        guard canExport else { return }

        error = nil
        clearPreviousResults()
        if isTemporary {
            temporaryExportDir = destination
        }

        let inputs = inputURLs
        let currentOptions = options
        let total = inputs.count
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        isWorking = true
        completedCount = 0
        totalCount = total
        statusText = "Resizing 0 of \(total)…"

        let progressHandler: @Sendable (Int, Int) -> Void = { [weak self] completed, count in
            guard let model = self else { return }
            Task { @MainActor in
                model.updateProgress(completed: completed, total: count)
            }
        }

        currentTask = Task { [weak self] in
            defer {
                if let token {
                    Task { @MainActor in gate?.endIndependentWork(token) }
                }
            }
            do {
                let worker = Task.detached(priority: .userInitiated) {
                    try BatchImageResizer.resizeBatch(
                        urls: inputs,
                        options: currentOptions,
                        outputDirectory: destination,
                        progress: progressHandler
                    )
                }
                let batchResults = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard !Task.isCancelled else {
                    if isTemporary {
                        await FileLabTempCleanup.removeOffMain(destination)
                    }
                    self?.finishCancelled(isTemporary: isTemporary)
                    return
                }
                self?.finishSuccess(
                    results: batchResults,
                    outputDirectory: destination,
                    inputCount: inputs.count
                )
            } catch is CancellationError {
                if isTemporary {
                    await FileLabTempCleanup.removeOffMain(destination)
                }
                self?.finishCancelled(isTemporary: isTemporary)
            } catch {
                if isTemporary {
                    await FileLabTempCleanup.removeOffMain(destination)
                }
                self?.finishFailure(error.localizedDescription, isTemporary: isTemporary)
            }
        }
    }

    private func updateProgress(completed: Int, total: Int) {
        guard isWorking else { return }
        completedCount = completed
        totalCount = total
        statusText = "Resizing \(completed) of \(total)…"
    }

    private func finishSuccess(results: [BatchResizeResult], outputDirectory: URL, inputCount: Int) {
        self.results = results
        self.outputDirectoryURL = outputDirectory
        self.completedCount = results.count
        self.totalCount = inputCount
        self.isWorking = false
        self.statusText = nil
        recentOutputs?.record(
            toolID: FileLabTool().id,
            actionTitle: FileLabAction.batchResize.title,
            outputs: results.map(\.outputURL),
            inputCount: inputCount
        )
    }

    private func finishCancelled(isTemporary: Bool) {
        if isTemporary {
            temporaryExportDir = nil
        }
        isWorking = false
        statusText = nil
        completedCount = 0
        totalCount = 0
    }

    private func finishFailure(_ message: String, isTemporary: Bool) {
        if isTemporary {
            temporaryExportDir = nil
        }
        error = message
        isWorking = false
        statusText = nil
        completedCount = 0
        totalCount = 0
    }

    private func clearPreviousResults() {
        results = []
        outputDirectoryURL = nil
        cleanupTemporaryExportDir()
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

public struct BatchImageResizerActionView: View {
    @Bindable private var model: BatchImageResizerModel
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @State private var isPickingImages = false
    @State private var isDropTargeted = false
    #if os(macOS)
        @State private var isPickingOutputFolder = false
    #endif

    public init(model: BatchImageResizerModel) {
        self.model = model
    }

    public var body: some View {
        Group {
            if model.inputURLs.isEmpty {
                emptyState
            } else {
                resizerForm
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(FileLabAction.batchResize.color)
        .safeAreaBar(edge: .bottom) {
            if model.isWorking {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) {
                        Text(model.statusText ?? "Resizing…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(model.completedCount)/\(model.totalCount)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Button("Cancel", role: .cancel) { model.cancelWork() }
                            .keyboardShortcut(.cancelAction)
                            .help("Cancel batch resize")
                            .accessibilityLabel("Cancel batch resize")
                    }
                    ProgressView(value: model.progressFraction)
                }
                .padding(.horizontal, density.cardPadding)
                .padding(.vertical, density.rowVerticalPadding + 4)
            } else if !model.results.isEmpty {
                resultBar
                    .padding(.horizontal, density.cardPadding)
                    .padding(.vertical, density.rowVerticalPadding + 2)
            }
        }
        .overlay {
            if isDropTargeted && !model.inputURLs.isEmpty {
                let shape = RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)
                shape
                    .strokeBorder(
                        FileLabAction.batchResize.color,
                        style: StrokeStyle(lineWidth: 3, dash: [10, 6])
                    )
                    .background(FileLabAction.batchResize.color.opacity(0.08), in: shape)
                    .padding(8)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        #if os(iOS)
            .navigationTitle(FileLabAction.batchResize.title)
        #endif
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty else { return false }
            model.addFiles(urls)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .studioFileImporter(
            isPresented: $isPickingImages,
            allowedContentTypes: [.image],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                model.addFiles(urls)
            }
        }
        #if os(macOS)
            .studioFileImporter(
                isPresented: $isPickingOutputFolder,
                allowedContentTypes: [.folder]
            ) { result in
                if case .success(let folder) = result {
                    model.exportBatch(to: folder)
                }
            }
        #endif
        .onChange(of: model.results) { _, newResults in
            guard !newResults.isEmpty else { return }
            StudioHaptics.success()
            let count = newResults.count
            let message = count == 1 ? "Exported 1 image" : "Exported \(count) images"
            studioToast?.show(message)
        }
    }

    private var emptyState: some View {
        VStack {
            Spacer(minLength: 16)
            VStack(spacing: density.sectionSpacing) {
                StudioHeroDropCanvas(
                    title: FileLabAction.batchResize.title,
                    subtitle:
                        "Resize and crop multiple images offline for web, social, and thumbnails "
                        + "without overwriting originals.",
                    systemImage: FileLabAction.batchResize.systemImage,
                    tint: FileLabAction.batchResize.color,
                    badges: ["JPEG", "PNG", "HEIC", "Web", "Social"],
                    primaryButtonTitle: "Choose Images…",
                    isTargeted: isDropTargeted,
                    onPrimaryAction: { isPickingImages = true }
                )
                .frame(maxWidth: 640)

                if let error = model.error {
                    Label(error, systemImage: "xmark.octagon.fill")
                        .font(.subheadline)
                        .foregroundStyle(.red)
                        .padding(density.cardPadding)
                        .frame(maxWidth: 640, alignment: .leading)
                        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .red)
                }
            }
            .padding(density.cardPadding)
            Spacer(minLength: 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var resizerForm: some View {
        Form {
            imagesSection
            presetSection
            exportSettingsSection
            actionSection
            if !model.results.isEmpty && !model.isWorking {
                completionSection
            }
            if let error = model.error {
                Section {
                    Label(error, systemImage: "xmark.octagon.fill")
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var resultBar: some View {
        let outputURLs = model.results.map(\.outputURL)
        let count = model.results.count
        let title = count == 1 ? "Exported 1 image" : "Exported \(count) images"
        let totalSize = model.totalOutputBytes.formatted(.byteCount(style: .file))
        let subtitle = "\(model.options.format.title) · \(totalSize)"
        return StudioResultBar(
            title: title,
            subtitle: subtitle,
            tint: .green,
            outputURLs: outputURLs
        ) {
            #if os(macOS)
                Button("Reveal in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting(outputURLs)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("Reveal exported images in Finder")
                .accessibilityLabel("Reveal exported images in Finder")

                ShareLink(items: outputURLs) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Share exported images")
                .accessibilityLabel("Share exported images")
            #else
                ShareLink(items: outputURLs) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityLabel("Share exported images")
            #endif
        }
    }

    private var imagesSection: some View {
        Section("Images (\(model.inputURLs.count))") {
            ForEach(model.inputURLs, id: \.standardizedFileURL.path) { url in
                HStack(spacing: 8) {
                    Image(systemName: "photo")
                        .foregroundStyle(FileLabAction.batchResize.color)
                    Text(url.lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button {
                        model.removeFile(url)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(model.isWorking)
                    .help("Remove \(url.lastPathComponent)")
                    .accessibilityLabel("Remove \(url.lastPathComponent)")
                }
            }
            .onDelete { model.removeFiles(at: $0) }

            HStack {
                Button("Add Images…", systemImage: "plus") {
                    isPickingImages = true
                }
                .disabled(model.isWorking)
                .help("Add more images to resize")
                .accessibilityLabel("Add images")

                Spacer()

                Button("Clear", role: .destructive) {
                    model.clear()
                }
                .disabled(model.isWorking)
                .help("Clear all selected images")
                .accessibilityLabel("Clear images")
            }
        }
    }

    private var presetSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("Preset")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(BatchResizePreset.allCases) { preset in
                            presetPill(preset)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            if model.options.preset == .custom {
                HStack(spacing: 12) {
                    HStack(spacing: 6) {
                        Text("Width")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        TextField(
                            "Width",
                            value: $model.options.customWidth,
                            format: .number.grouping(.never)
                        )
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 96)
                        #if os(iOS)
                            .keyboardType(.numberPad)
                        #endif
                        Text("px")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        Text("Height")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        TextField(
                            "Height",
                            value: $model.options.customHeight,
                            format: .number.grouping(.never)
                        )
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 96)
                        #if os(iOS)
                            .keyboardType(.numberPad)
                        #endif
                        Text("px")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(model.isWorking)
            } else {
                let target = model.options.resolvedTargetSize
                LabeledContent("Target Size") {
                    Text("\(target.width) × \(target.height) px")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Picker("Sizing Mode", selection: $model.options.mode) {
                    ForEach(BatchResizeMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(model.isWorking)

                Text(model.options.mode.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Dimensions & Crop")
        }
    }

    private var exportSettingsSection: some View {
        Section("Export Options") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Format")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(BatchExportFormat.allCases) { format in
                        formatPill(format)
                    }
                    Spacer()
                }
            }

            if model.options.format.isLossy {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Quality")
                            .font(.subheadline)
                        Spacer()
                        Text("\(Int((model.options.quality * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $model.options.quality, in: 0.5...1.0, step: 0.05)
                        .disabled(model.isWorking)
                }
            }

            Toggle(isOn: $model.options.stripMetadata) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Strip EXIF & GPS")
                    Text("Remove camera, location, and device metadata from exported files.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(model.isWorking)

            Toggle(isOn: $model.options.allowUpscale) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Allow Upscale")
                    Text("Enlarge images smaller than the target dimensions.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(model.isWorking)
        }
    }

    private var actionSection: some View {
        Section {
            HStack {
                Button("Resize & Export…", systemImage: "aspectratio") {
                    #if os(macOS)
                        isPickingOutputFolder = true
                    #else
                        model.exportToTemporaryDirectory()
                    #endif
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canExport)
                .help("Resize and export all queued images")
                .accessibilityLabel("Resize and export images")

                Spacer()

                if !model.inputURLs.isEmpty {
                    Text(
                        model.inputURLs.count == 1
                            ? "1 image ready"
                            : "\(model.inputURLs.count) images ready"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var completionSection: some View {
        Section("Exported (\(model.results.count))") {
            ForEach(model.results, id: \.outputURL.standardizedFileURL.path) { item in
                HStack {
                    Text(item.outputURL.lastPathComponent)
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Text("\(item.outputWidth)×\(item.outputHeight)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text(item.outputBytes.formatted(.byteCount(style: .file)))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func presetPill(_ preset: BatchResizePreset) -> some View {
        let isSelected = model.options.preset == preset
        return Button {
            StudioHaptics.selection()
            model.options.preset = preset
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(preset.shortTitle)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                Text(preset.dimensionsLabel)
                    .font(.caption2.monospacedDigit())
                    .opacity(isSelected ? 0.9 : 0.7)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .background(
                isSelected ? FileLabAction.batchResize.color : Color.secondary.opacity(0.14),
                in: .rect(cornerRadius: 10)
            )
        }
        .buttonStyle(.plain)
        .disabled(model.isWorking)
        .accessibilityLabel("\(preset.title), \(preset.dimensionsLabel)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func formatPill(_ format: BatchExportFormat) -> some View {
        let isSelected = model.options.format == format
        return Button {
            StudioHaptics.selection()
            model.options.format = format
        } label: {
            Text(format.title)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(
                    isSelected ? FileLabAction.batchResize.color : Color.secondary.opacity(0.14),
                    in: .capsule
                )
        }
        .buttonStyle(.plain)
        .disabled(model.isWorking)
        .accessibilityLabel("\(format.title) format")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
