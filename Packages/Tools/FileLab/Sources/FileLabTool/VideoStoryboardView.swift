#if os(macOS)
    import AppKit
#elseif canImport(UIKit)
    import UIKit
#endif
import AppCore
import CoreGraphics
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
public final class VideoStoryboardModel {
    private static let previewMaxTileWidth = 320
    private static let actionTitle = "Video Storyboard"

    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var cachedFrames: [StoryboardFrameSample] = []
    @ObservationIgnored private var extractTask: Task<Void, Never>?
    @ObservationIgnored private var previewRenderTask: Task<Void, Never>?
    @ObservationIgnored private var exportTask: Task<Void, Never>?
    @ObservationIgnored private var copyTask: Task<Void, Never>?
    @ObservationIgnored private var temporaryExportDir: URL?

    public private(set) var sourceURL: URL?
    public private(set) var videoInfo: StoryboardVideoInfo?
    public private(set) var previewImage: CGImage?
    public private(set) var lastExportResult: StoryboardRenderResult?
    public private(set) var isWorking = false
    public private(set) var isRenderingPreview = false
    public private(set) var progress: Double = 0
    public private(set) var statusText: String?
    public private(set) var copiedRecently = false
    public var error: String?

    public var preset: StoryboardGridPreset = .grid4x4

    public var options = StoryboardOptions() {
        didSet {
            guard options != oldValue else { return }
            lastExportResult = nil
            guard sourceURL != nil else { return }
            if options.frameCount != oldValue.frameCount || cachedFrames.count != options.frameCount {
                scheduleFrameExtraction(debounced: true)
            } else if options.columns != oldValue.columns
                || options.rows != oldValue.rows
                || options.spacing != oldValue.spacing
                || options.showHeader != oldValue.showHeader
                || options.showTimestamps != oldValue.showTimestamps
                || options.theme != oldValue.theme
                || options.tileWidth != oldValue.tileWidth
            {
                let debounce = options.spacing != oldValue.spacing || options.tileWidth != oldValue.tileWidth
                schedulePreviewRender(debounced: debounce)
            }
        }
    }

    public init(relaunchGate: RelaunchGate? = nil, recentOutputs: RecentOutputsStore? = nil) {
        self.relaunchGate = relaunchGate
        self.recentOutputs = recentOutputs
    }

    public var canExport: Bool {
        !isWorking && sourceURL != nil
    }

    public var canCopyImage: Bool {
        !isWorking && previewImage != nil && options.format.supportsImageClipboard
    }

    public var estimatedOutputSize: (width: Int, height: Int)? {
        guard let info = videoInfo else { return nil }
        return VideoStoryboardGenerator.canvasSize(for: info, options: options)
    }

    public func selectPreset(_ newPreset: StoryboardGridPreset) {
        guard !isWorking else { return }
        preset = newPreset
        guard newPreset != .custom else { return }
        var updated = options
        updated.columns = newPreset.columns
        updated.rows = newPreset.rows
        options = updated
    }

    public func loadVideo(from url: URL) {
        guard !isWorking else { return }
        extractTask?.cancel()
        previewRenderTask?.cancel()
        copyTask?.cancel()
        cleanupTemporaryExportDir()
        sourceURL = url
        videoInfo = nil
        cachedFrames = []
        previewImage = nil
        lastExportResult = nil
        copiedRecently = false
        error = nil
        scheduleFrameExtraction(debounced: false)
    }

    public func copyPreviewImage() {
        guard let image = previewImage, options.format.supportsImageClipboard, !isWorking else { return }
        let format = options.format
        copyTask?.cancel()
        error = nil
        copyTask = Task { [weak self] in
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try VideoStoryboardGenerator.encodeImageData(image, format: format)
                }.value
                guard !Task.isCancelled else { return }
                Self.writeImageToClipboard(data, format: format)
                self?.copiedRecently = true
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                self?.copiedRecently = false
            } catch is CancellationError {
                return
            } catch {
                self?.error = error.localizedDescription
            }
        }
    }

    public func exportContactSheet(to directory: URL) {
        startExport(to: directory, isTemporary: false)
    }

    public func exportContactSheetToTemporaryDirectory() {
        guard canExport else { return }
        let tempDir = URL.temporaryDirectory.appending(
            path: "filelab-storyboard-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        startExport(to: tempDir, isTemporary: true)
    }

    public func clear() {
        guard !isWorking else { return }
        extractTask?.cancel()
        previewRenderTask?.cancel()
        copyTask?.cancel()
        extractTask = nil
        previewRenderTask = nil
        copyTask = nil
        cleanupTemporaryExportDir()
        sourceURL = nil
        videoInfo = nil
        cachedFrames = []
        previewImage = nil
        lastExportResult = nil
        isRenderingPreview = false
        progress = 0
        statusText = nil
        copiedRecently = false
        error = nil
    }

    public func cancelWork() {
        extractTask?.cancel()
        previewRenderTask?.cancel()
        exportTask?.cancel()
        extractTask = nil
        previewRenderTask = nil
        exportTask = nil
        isWorking = false
        isRenderingPreview = false
        progress = 0
        statusText = nil
    }

    public func cancelAndWait() async {
        extractTask?.cancel()
        previewRenderTask?.cancel()
        exportTask?.cancel()
        copyTask?.cancel()
        await extractTask?.value
        await previewRenderTask?.value
        await exportTask?.value
        await copyTask?.value
        extractTask = nil
        previewRenderTask = nil
        exportTask = nil
        copyTask = nil
        isWorking = false
        isRenderingPreview = false
        progress = 0
        statusText = nil
        cleanupTemporaryExportDir()
    }

    func waitForPendingTasks() async {
        await extractTask?.value
        await previewRenderTask?.value
        await exportTask?.value
        await copyTask?.value
    }

    private func scheduleFrameExtraction(debounced: Bool) {
        extractTask?.cancel()
        previewRenderTask?.cancel()
        guard let url = sourceURL else {
            isRenderingPreview = false
            return
        }

        let targetCount = options.frameCount
        let maxTileWidth = min(options.tileWidth, Self.previewMaxTileWidth)
        error = nil
        isRenderingPreview = true

        extractTask = Task { [weak self] in
            do {
                if debounced {
                    try await Task.sleep(for: .milliseconds(120))
                }
                try Task.checkCancellation()
                let (info, frames) = try await VideoStoryboardGenerator.extractFrames(
                    from: url,
                    count: targetCount,
                    maxTileWidth: maxTileWidth,
                    exactTiming: false
                )
                guard !Task.isCancelled else { return }
                self?.videoInfo = info
                self?.cachedFrames = frames
                self?.schedulePreviewRender(debounced: false)
            } catch is CancellationError {
                self?.isRenderingPreview = false
            } catch {
                self?.error = error.localizedDescription
                self?.isRenderingPreview = false
            }
        }
    }

    private func schedulePreviewRender(debounced: Bool) {
        previewRenderTask?.cancel()
        guard let info = videoInfo, !cachedFrames.isEmpty else {
            previewImage = nil
            isRenderingPreview = false
            return
        }

        let frames = cachedFrames
        var previewOptions = options
        previewOptions.tileWidth = min(options.tileWidth, Self.previewMaxTileWidth)
        let resolvedOptions = previewOptions
        isRenderingPreview = true
        error = nil

        previewRenderTask = Task { [weak self] in
            do {
                if debounced {
                    try await Task.sleep(for: .milliseconds(50))
                }
                let worker = Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    return try VideoStoryboardGenerator.renderContactSheet(
                        frames: frames,
                        info: info,
                        options: resolvedOptions
                    )
                }
                let rendered = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard !Task.isCancelled else { return }
                self?.previewImage = rendered
                self?.isRenderingPreview = false
            } catch is CancellationError {
                self?.isRenderingPreview = false
            } catch {
                self?.error = error.localizedDescription
                self?.isRenderingPreview = false
            }
        }
    }

    private func startExport(to destinationDirectory: URL, isTemporary: Bool) {
        guard canExport, let videoURL = sourceURL else { return }

        exportTask?.cancel()
        error = nil
        lastExportResult = nil
        cleanupTemporaryExportDir()
        if isTemporary {
            temporaryExportDir = destinationDirectory
        }

        let currentOptions = options
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        isWorking = true
        progress = 0
        statusText = "Sampling frames…"

        let progressHandler: @Sendable (Double) -> Void = { [weak self] fraction in
            guard let model = self else { return }
            Task { @MainActor in
                model.updateExportProgress(fraction)
            }
        }

        exportTask = Task { [weak self] in
            defer {
                if let token {
                    Task { @MainActor in gate?.endIndependentWork(token) }
                }
            }
            do {
                let result = try await Self.runNonOverwritingExport(
                    videoURL: videoURL,
                    directory: destinationDirectory,
                    options: currentOptions,
                    onProgress: progressHandler
                )
                guard !Task.isCancelled else {
                    if isTemporary {
                        try? FileManager.default.removeItem(at: destinationDirectory)
                    }
                    self?.finishExportCancelled(isTemporary: isTemporary)
                    return
                }
                self?.finishExportSuccess(result)
            } catch is CancellationError {
                if isTemporary {
                    try? FileManager.default.removeItem(at: destinationDirectory)
                }
                self?.finishExportCancelled(isTemporary: isTemporary)
            } catch {
                if isTemporary {
                    try? FileManager.default.removeItem(at: destinationDirectory)
                }
                self?.finishExportFailure(error.localizedDescription, isTemporary: isTemporary)
            }
        }
    }

    @concurrent
    private static func runNonOverwritingExport(
        videoURL: URL,
        directory: URL,
        options: StoryboardOptions,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> StoryboardRenderResult {
        let accessedDir = directory.startAccessingSecurityScopedResource()
        defer { if accessedDir { directory.stopAccessingSecurityScopedResource() } }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        for _ in 0..<32 {
            try Task.checkCancellation()
            let outputURL = VideoStoryboardGenerator.suggestedOutputURL(
                for: videoURL,
                in: directory,
                format: options.format
            )
            do {
                return try await VideoStoryboardGenerator.generate(
                    from: videoURL,
                    outputURL: outputURL,
                    options: options,
                    onProgress: onProgress
                )
            } catch VideoStoryboardError.outputExists {
                continue
            }
        }
        throw VideoStoryboardError.renderFailed
    }

    private func updateExportProgress(_ fraction: Double) {
        guard isWorking else { return }
        let clamped = min(max(fraction, 0), 1)
        progress = clamped
        if clamped < 0.85 {
            statusText = "Sampling frames…"
        } else if clamped < 0.95 {
            statusText = "Rendering contact sheet…"
        } else {
            statusText = "Writing \(options.format.title)…"
        }
    }

    private func finishExportSuccess(_ result: StoryboardRenderResult) {
        lastExportResult = result
        videoInfo = result.info
        progress = 1
        isWorking = false
        statusText = nil
        recentOutputs?.record(
            toolID: FileLabTool().id,
            actionTitle: Self.actionTitle,
            outputs: [result.outputURL],
            inputCount: 1
        )
    }

    private func finishExportCancelled(isTemporary: Bool) {
        if isTemporary {
            temporaryExportDir = nil
        }
        isWorking = false
        progress = 0
        statusText = nil
    }

    private func finishExportFailure(_ message: String, isTemporary: Bool) {
        if isTemporary {
            temporaryExportDir = nil
        }
        error = message
        isWorking = false
        progress = 0
        statusText = nil
    }

    private func cleanupTemporaryExportDir() {
        if let dir = temporaryExportDir {
            try? FileManager.default.removeItem(at: dir)
            temporaryExportDir = nil
        }
    }

    private static func writeImageToClipboard(_ data: Data, format: StoryboardOutputFormat) {
        #if os(macOS)
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            if format == .jpeg {
                pasteboard.setData(data, forType: NSPasteboard.PasteboardType(UTType.jpeg.identifier))
            } else {
                pasteboard.setData(data, forType: .png)
            }
        #elseif canImport(UIKit)
            if let image = UIImage(data: data) {
                UIPasteboard.general.image = image
            }
        #endif
    }
}

public struct VideoStoryboardView: View {
    private static let accentColor: Color = .pink

    @Bindable private var model: VideoStoryboardModel
    @State private var isPickingVideo = false
    @State private var isDropTargeted = false
    #if os(macOS)
        @State private var isPickingOutputFolder = false
    #endif

    public init(model: VideoStoryboardModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            previewSection
            if let error = model.error {
                Section {
                    Label(error, systemImage: "xmark.octagon.fill")
                        .foregroundStyle(.red)
                }
            }
            gridLayoutSection
            appearanceSection
            exportSection
            if let result = model.lastExportResult, !model.isWorking {
                completionSection(result)
            }
        }
        .formStyle(.grouped)
        .tint(Self.accentColor)
        .safeAreaBar(edge: .bottom) {
            if model.isWorking {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) {
                        Text(model.statusText ?? "Generating contact sheet…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int((model.progress * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Button("Cancel", role: .cancel) { model.cancelWork() }
                            .keyboardShortcut(.cancelAction)
                    }
                    ProgressView(value: model.progress)
                }
                .padding(.horizontal)
                .padding(.vertical, 12)
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(
                        Self.accentColor,
                        style: StrokeStyle(lineWidth: 3, dash: [10, 6])
                    )
                    .background(Self.accentColor.opacity(0.08), in: .rect(cornerRadius: 14))
                    .padding(8)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        #if os(iOS)
            .navigationTitle("Video Storyboard")
        #endif
        .dropDestination(for: URL.self) { urls, _ in
            guard let first = urls.first(where: Self.isMovieURL) else {
                return false
            }
            model.loadVideo(from: first)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .studioFileImporter(
            isPresented: $isPickingVideo,
            allowedContentTypes: [.movie]
        ) { result in
            if case .success(let url) = result {
                model.loadVideo(from: url)
            }
        }
        #if os(macOS)
            .studioFileImporter(
                isPresented: $isPickingOutputFolder,
                allowedContentTypes: [.folder]
            ) { result in
                if case .success(let folder) = result {
                    model.exportContactSheet(to: folder)
                }
            }
        #endif
    }

    private var previewSection: some View {
        Section {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(
                        model.options.theme == .dark
                            ? Color(red: 0.08, green: 0.09, blue: 0.11)
                            : Color(red: 0.95, green: 0.95, blue: 0.97)
                    )
                if let preview = model.previewImage {
                    Image(decorative: preview, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .padding(10)
                } else {
                    emptyCanvasPlaceholder
                }
                if model.isRenderingPreview {
                    VStack {
                        HStack {
                            Spacer()
                            ProgressView()
                                .controlSize(.small)
                                .padding(6)
                                .background(.regularMaterial, in: .circle)
                        }
                        Spacer()
                    }
                    .padding(10)
                    .allowsHitTesting(false)
                }
            }
            .frame(minHeight: 240, maxHeight: 360)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.secondary.opacity(0.2))
            )

            if let info = model.videoInfo {
                videoInfoStrip(info)
            }

            controlActionStrip
        } header: {
            HStack {
                Text("Preview")
                Spacer()
                if let outputSize = model.estimatedOutputSize {
                    Text("\(outputSize.width) × \(outputSize.height) px")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var emptyCanvasPlaceholder: some View {
        VStack(spacing: 10) {
            Image(systemName: "rectangle.grid.3x2.fill")
                .font(.largeTitle)
                .foregroundStyle(Self.accentColor)
            Text("Drop a video here or choose a clip to generate a contact sheet.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
        }
        .padding(24)
    }

    private func videoInfoStrip(_ info: StoryboardVideoInfo) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "film")
                .foregroundStyle(Self.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(info.fileName)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(videoInfoCaption(info))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if info.isHDR {
                Text("HDR")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .foregroundStyle(.orange)
                    .background(Color.orange.opacity(0.16), in: .capsule)
            }
        }
    }

    private var controlActionStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button("Choose Video…", systemImage: "film.stack") {
                    isPickingVideo = true
                }
                .buttonStyle(.bordered)
                .disabled(model.isWorking)

                Spacer()

                if model.sourceURL != nil {
                    Button("Clear", role: .destructive) {
                        model.clear()
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.isWorking)
                }
            }

            if model.sourceURL != nil {
                HStack(spacing: 8) {
                    if model.options.format.supportsImageClipboard {
                        Button(
                            model.copiedRecently ? "Copied" : "Copy Image",
                            systemImage: model.copiedRecently ? "checkmark" : "doc.on.clipboard"
                        ) {
                            model.copyPreviewImage()
                        }
                        .buttonStyle(.bordered)
                        .disabled(!model.canCopyImage)
                    }

                    Button("Export Contact Sheet…", systemImage: "square.and.arrow.down") {
                        #if os(macOS)
                            isPickingOutputFolder = true
                        #else
                            model.exportContactSheetToTemporaryDirectory()
                        #endif
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canExport)

                    Spacer()
                }
            }
        }
    }

    private var gridLayoutSection: some View {
        Section("Grid Layout") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Preset")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(StoryboardGridPreset.allCases) { preset in
                            presetPill(preset)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            if model.preset == .custom {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Columns")
                            .font(.subheadline)
                        Spacer()
                        Text("\(model.options.columns)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: columnsBinding,
                        in: Double(StoryboardOptions.columnRange.lowerBound)...Double(
                            StoryboardOptions.columnRange.upperBound),
                        step: 1
                    )
                    .disabled(model.isWorking)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Rows")
                            .font(.subheadline)
                        Spacer()
                        Text("\(model.options.rows)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: rowsBinding,
                        in: Double(StoryboardOptions.rowRange.lowerBound)...Double(
                            StoryboardOptions.rowRange.upperBound),
                        step: 1
                    )
                    .disabled(model.isWorking)
                }
            }

            LabeledContent("Sampled Frames") {
                Text(
                    model.options.frameCount == 1
                        ? "1 frame"
                        : "\(model.options.frameCount) frames"
                )
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Tile Width")
                        .font(.subheadline)
                    Spacer()
                    Text("\(model.options.tileWidth) px")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: tileWidthBinding,
                    in: Double(StoryboardOptions.tileWidthRange.lowerBound)...Double(
                        StoryboardOptions.tileWidthRange.upperBound),
                    step: 40
                )
                .disabled(model.isWorking)
            }
        }
    }

    private var appearanceSection: some View {
        Section("Appearance & Overlays") {
            Picker("Theme", selection: $model.options.theme) {
                ForEach(StoryboardTheme.allCases) { theme in
                    Text(theme.title).tag(theme)
                }
            }
            .pickerStyle(.segmented)
            .disabled(model.isWorking)

            Toggle(isOn: $model.options.showHeader) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Metadata Header")
                    Text("Include file name, duration, resolution, frame rate, and codec.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(model.isWorking)

            Toggle(isOn: $model.options.showTimestamps) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Timestamp Overlays")
                    Text("Show a timecode badge on each frame tile.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(model.isWorking)
        }
    }

    private var exportSection: some View {
        Section("Export Format") {
            Picker("Format", selection: $model.options.format) {
                ForEach(StoryboardOutputFormat.allCases) { format in
                    Text(format.title).tag(format)
                }
            }
            .pickerStyle(.segmented)
            .disabled(model.isWorking)
        }
    }

    private func completionSection(_ result: StoryboardRenderResult) -> some View {
        Section("Exported") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(result.outputURL.lastPathComponent)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text("\(result.canvasWidth) × \(result.canvasHeight) px • \(result.frameCount) frames")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                HStack(spacing: 10) {
                    #if os(macOS)
                        Button("Reveal in Finder", systemImage: "folder") {
                            NSWorkspace.shared.activateFileViewerSelecting([result.outputURL])
                        }
                        .buttonStyle(.borderedProminent)
                        ShareLink(item: result.outputURL) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.bordered)
                    #else
                        ShareLink(item: result.outputURL) {
                            Label("Share Contact Sheet", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.borderedProminent)
                    #endif
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func presetPill(_ preset: StoryboardGridPreset) -> some View {
        let isSelected = model.preset == preset
        return Button {
            model.selectPreset(preset)
        } label: {
            Text(preset.title)
                .font(.caption.weight(isSelected ? .semibold : .medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(
                    isSelected ? Self.accentColor : Color.secondary.opacity(0.14),
                    in: .capsule
                )
        }
        .buttonStyle(.plain)
        .disabled(model.isWorking)
    }

    private var columnsBinding: Binding<Double> {
        Binding(
            get: { Double(model.options.columns) },
            set: { model.options.columns = Int($0.rounded()) }
        )
    }

    private var rowsBinding: Binding<Double> {
        Binding(
            get: { Double(model.options.rows) },
            set: { model.options.rows = Int($0.rounded()) }
        )
    }

    private var tileWidthBinding: Binding<Double> {
        Binding(
            get: { Double(model.options.tileWidth) },
            set: { model.options.tileWidth = Int($0.rounded()) }
        )
    }

    private func videoInfoCaption(_ info: StoryboardVideoInfo) -> String {
        var parts = [
            VideoStoryboardGenerator.formatTimestamp(info.durationSeconds),
            "\(info.pixelWidth)×\(info.pixelHeight)",
        ]
        if let fps = info.frameRate, fps.isFinite, fps > 0 {
            let formattedFPS =
                abs(fps - fps.rounded()) < 0.05
                ? "\(Int(fps.rounded())) fps"
                : String(format: "%.2f fps", fps)
            parts.append(formattedFPS)
        }
        if !info.codecName.isEmpty {
            parts.append(info.codecName)
        }
        return parts.joined(separator: " • ")
    }

    private static func isMovieURL(_ url: URL) -> Bool {
        if let contentType = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType,
            contentType.conforms(to: .movie) || contentType.conforms(to: .video)
        {
            return true
        }
        if let extType = UTType(filenameExtension: url.pathExtension),
            extType.conforms(to: .movie) || extType.conforms(to: .video)
        {
            return true
        }
        return false
    }
}
