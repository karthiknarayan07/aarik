#if os(macOS)
    import AppKit
#endif
import AppCore
import CoreGraphics
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
public final class BatchImageWatermarkFrameModel {
    private struct LoadedThumbnail: Sendable {
        let path: String
        let image: CGImage
    }

    private struct LoadedSelectedSource: Sendable {
        let path: String
        let image: CGImage
        let exif: PhotoEXIFStampInfo
    }

    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var thumbnailTask: Task<Void, Never>?
    @ObservationIgnored private var sourceLoadTask: Task<Void, Never>?
    @ObservationIgnored private var renderTask: Task<Void, Never>?
    @ObservationIgnored private var exportTask: Task<Void, Never>?
    @ObservationIgnored private var temporaryExportDir: URL?
    @ObservationIgnored private var selectedBasePath: String?
    @ObservationIgnored private var selectedBaseImage: CGImage?

    public private(set) var inputURLs: [URL] = []
    public private(set) var selectedIndex: Int = 0
    public private(set) var originalPreviewImage: CGImage?
    public private(set) var previewImage: CGImage?
    public private(set) var selectedEXIF: PhotoEXIFStampInfo = PhotoEXIFStampInfo()
    public private(set) var thumbnails: [String: CGImage] = [:]
    public private(set) var isWorking = false
    public private(set) var isRenderingPreview = false
    public private(set) var progress: WatermarkBatchProgress?
    public private(set) var lastResult: WatermarkBatchResult?
    public var error: String?

    public var options = BatchWatermarkFrameOptions() {
        didSet {
            guard options != oldValue else { return }
            clearPreviousExport()
            let previewChanged =
                options.frameStyle != oldValue.frameStyle
                || options.showCameraEXIF != oldValue.showCameraEXIF
                || options.customCaption != oldValue.customCaption
                || options.watermarkPlacement != oldValue.watermarkPlacement
                || options.watermarkText != oldValue.watermarkText
                || options.watermarkOpacity != oldValue.watermarkOpacity
                || options.borderThicknessRatio != oldValue.borderThicknessRatio
                || options.outputFormat != oldValue.outputFormat
            guard previewChanged else { return }
            let debounce =
                options.customCaption != oldValue.customCaption
                || options.watermarkText != oldValue.watermarkText
                || options.watermarkOpacity != oldValue.watermarkOpacity
                || options.borderThicknessRatio != oldValue.borderThicknessRatio
            schedulePreviewRender(debounced: debounce)
        }
    }

    public init(relaunchGate: RelaunchGate? = nil, recentOutputs: RecentOutputsStore? = nil) {
        self.relaunchGate = relaunchGate
        self.recentOutputs = recentOutputs
    }

    public var canExport: Bool {
        !isWorking && !inputURLs.isEmpty
    }

    public var canAddMore: Bool {
        inputURLs.count < BatchImageWatermarkEngine.maxBatchCount
    }

    public var selectedURL: URL? {
        guard inputURLs.indices.contains(selectedIndex) else { return nil }
        return inputURLs[selectedIndex]
    }

    public func addFiles(_ urls: [URL]) {
        guard !isWorking, !urls.isEmpty else { return }
        error = nil

        let wasEmpty = inputURLs.isEmpty
        var seen = Set(inputURLs.map { $0.standardizedFileURL.path })
        var appendedURLs: [URL] = []
        var hitLimit = false

        for url in urls {
            let path = url.standardizedFileURL.path
            guard seen.insert(path).inserted else { continue }
            if inputURLs.count >= BatchImageWatermarkEngine.maxBatchCount {
                hitLimit = true
                break
            }
            inputURLs.append(url)
            appendedURLs.append(url)
        }

        if hitLimit {
            error =
                "Up to \(BatchImageWatermarkEngine.maxBatchCount) photos can be processed in a single batch."
        }
        guard !appendedURLs.isEmpty else { return }

        clearPreviousExport()
        if wasEmpty {
            selectedIndex = 0
        }
        loadMissingThumbnails()
        if wasEmpty || selectedBaseImage == nil {
            loadSelectedPhotoSource()
        }
    }

    public func selectIndex(_ index: Int) {
        guard inputURLs.indices.contains(index) else { return }
        let path = inputURLs[index].standardizedFileURL.path
        if selectedIndex == index && selectedBasePath == path && selectedBaseImage != nil {
            return
        }
        selectedIndex = index
        loadSelectedPhotoSource()
    }

    public func removeFile(at index: Int) {
        guard !isWorking, inputURLs.indices.contains(index) else { return }
        let removed = inputURLs.remove(at: index)
        let removedPath = removed.standardizedFileURL.path
        thumbnails.removeValue(forKey: removedPath)
        clearPreviousExport()

        if inputURLs.isEmpty {
            sourceLoadTask?.cancel()
            renderTask?.cancel()
            sourceLoadTask = nil
            renderTask = nil
            selectedIndex = 0
            selectedBasePath = nil
            selectedBaseImage = nil
            selectedEXIF = PhotoEXIFStampInfo()
            originalPreviewImage = nil
            previewImage = nil
            isRenderingPreview = false
            return
        }

        if selectedIndex >= inputURLs.count {
            selectedIndex = inputURLs.count - 1
        }
        let nextPath = inputURLs[selectedIndex].standardizedFileURL.path
        if selectedBasePath != nextPath {
            loadSelectedPhotoSource()
        }
    }

    public func exportBatch(to directory: URL) {
        startExport(to: directory, isTemporary: false)
    }

    public func exportBatchToTemporaryDirectory() {
        guard canExport else { return }
        let tempDir = URL.temporaryDirectory.appending(
            path: "filelab-watermark-frame-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        startExport(to: tempDir, isTemporary: true)
    }

    public func clear() {
        thumbnailTask?.cancel()
        sourceLoadTask?.cancel()
        renderTask?.cancel()
        exportTask?.cancel()
        thumbnailTask = nil
        sourceLoadTask = nil
        renderTask = nil
        exportTask = nil
        inputURLs = []
        selectedIndex = 0
        thumbnails = [:]
        selectedBasePath = nil
        selectedBaseImage = nil
        selectedEXIF = PhotoEXIFStampInfo()
        originalPreviewImage = nil
        previewImage = nil
        progress = nil
        isWorking = false
        isRenderingPreview = false
        error = nil
        clearPreviousExport()
    }

    public func cancelWork() {
        thumbnailTask?.cancel()
        sourceLoadTask?.cancel()
        renderTask?.cancel()
        exportTask?.cancel()
        thumbnailTask = nil
        sourceLoadTask = nil
        renderTask = nil
        exportTask = nil
        isWorking = false
        isRenderingPreview = false
        progress = nil
    }

    public func cancelAndWait() async {
        thumbnailTask?.cancel()
        sourceLoadTask?.cancel()
        renderTask?.cancel()
        exportTask?.cancel()
        await thumbnailTask?.value
        await sourceLoadTask?.value
        await renderTask?.value
        await exportTask?.value
        thumbnailTask = nil
        sourceLoadTask = nil
        renderTask = nil
        exportTask = nil
        isWorking = false
        isRenderingPreview = false
        progress = nil
        cleanupTemporaryExportDir()
    }

    func waitForPendingTasks() async {
        await thumbnailTask?.value
        await sourceLoadTask?.value
        await renderTask?.value
        await exportTask?.value
    }

    // MARK: - Preview & Thumbnail Pipeline

    private func loadMissingThumbnails() {
        let missing = inputURLs.filter { thumbnails[$0.standardizedFileURL.path] == nil }
        guard !missing.isEmpty else { return }

        thumbnailTask?.cancel()
        thumbnailTask = Task { [weak self] in
            let loaded = await Self.decodeThumbnails(for: missing)
            guard !Task.isCancelled else { return }
            self?.applyThumbnails(loaded)
        }
    }

    private func applyThumbnails(_ loaded: [LoadedThumbnail]) {
        let validPaths = Set(inputURLs.map { $0.standardizedFileURL.path })
        for entry in loaded where validPaths.contains(entry.path) {
            thumbnails[entry.path] = entry.image
        }
    }

    private func loadSelectedPhotoSource() {
        sourceLoadTask?.cancel()
        renderTask?.cancel()

        guard let url = selectedURL else {
            selectedBasePath = nil
            selectedBaseImage = nil
            selectedEXIF = PhotoEXIFStampInfo()
            originalPreviewImage = nil
            previewImage = nil
            isRenderingPreview = false
            return
        }

        let targetPath = url.standardizedFileURL.path
        selectedBasePath = nil
        selectedBaseImage = nil
        isRenderingPreview = true

        sourceLoadTask = Task { [weak self] in
            do {
                let loaded = try await Self.decodeSelectedSource(from: url)
                guard !Task.isCancelled else { return }
                self?.applySelectedSource(loaded, expectedPath: targetPath)
            } catch is CancellationError {
                self?.isRenderingPreview = false
            } catch {
                self?.selectedEXIF = PhotoEXIFStampInfo()
                self?.originalPreviewImage = nil
                self?.previewImage = nil
                self?.error = error.localizedDescription
                self?.isRenderingPreview = false
            }
        }
    }

    private func applySelectedSource(_ loaded: LoadedSelectedSource, expectedPath: String) {
        guard selectedURL?.standardizedFileURL.path == expectedPath else { return }
        selectedBasePath = loaded.path
        selectedBaseImage = loaded.image
        selectedEXIF = loaded.exif
        schedulePreviewRender(debounced: false)
    }

    private func schedulePreviewRender(debounced: Bool) {
        renderTask?.cancel()
        guard let baseImage = selectedBaseImage else {
            isRenderingPreview = false
            return
        }

        let currentEXIF = selectedEXIF
        let currentOptions = options
        isRenderingPreview = true

        renderTask = Task { [weak self] in
            do {
                if debounced {
                    try await Task.sleep(for: .milliseconds(60))
                }
                try Task.checkCancellation()
                let rendered = try await Self.renderPreview(
                    baseImage,
                    exif: currentEXIF,
                    options: currentOptions
                )
                guard !Task.isCancelled else { return }
                self?.originalPreviewImage = baseImage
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

    // MARK: - Batch Export Pipeline

    private func startExport(to directory: URL, isTemporary: Bool) {
        guard canExport else { return }
        exportTask?.cancel()
        error = nil
        clearPreviousExport()
        if isTemporary {
            temporaryExportDir = directory
        }

        let urls = inputURLs
        let currentOptions = options
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        isWorking = true
        progress = WatermarkBatchProgress(
            completed: 0,
            total: urls.count,
            currentFileName: urls.first?.lastPathComponent ?? "",
            fraction: 0
        )

        let progressHandler: @Sendable (WatermarkBatchProgress) -> Void = { [weak self] update in
            guard let model = self else { return }
            Task { @MainActor in
                model.applyProgress(update)
            }
        }

        exportTask = Task { [weak self] in
            defer {
                if let token {
                    Task { @MainActor in gate?.endIndependentWork(token) }
                }
            }
            do {
                let result = try await BatchImageWatermarkEngine.processBatch(
                    urls: urls,
                    options: currentOptions,
                    into: directory,
                    onProgress: progressHandler
                )
                guard !Task.isCancelled else {
                    if isTemporary {
                        await FileLabTempCleanup.removeOffMain(directory)
                    }
                    self?.finishExportCancelled(isTemporary: isTemporary)
                    return
                }
                self?.finishExportSuccess(result, inputCount: urls.count)
            } catch is CancellationError {
                if isTemporary {
                    await FileLabTempCleanup.removeOffMain(directory)
                }
                self?.finishExportCancelled(isTemporary: isTemporary)
            } catch {
                if isTemporary {
                    await FileLabTempCleanup.removeOffMain(directory)
                }
                self?.finishExportFailure(error.localizedDescription, isTemporary: isTemporary)
            }
        }
    }

    private func applyProgress(_ update: WatermarkBatchProgress) {
        guard isWorking else { return }
        progress = update
    }

    private func finishExportSuccess(_ result: WatermarkBatchResult, inputCount: Int) {
        lastResult = result
        isWorking = false
        progress = nil
        recentOutputs?.record(
            toolID: FileLabTool().id,
            actionTitle: "Watermark & EXIF Frame",
            outputs: result.outputURLs,
            inputCount: inputCount
        )
    }

    private func finishExportCancelled(isTemporary: Bool) {
        if isTemporary {
            temporaryExportDir = nil
        }
        isWorking = false
        progress = nil
    }

    private func finishExportFailure(_ message: String, isTemporary: Bool) {
        if isTemporary {
            temporaryExportDir = nil
        }
        error = message
        isWorking = false
        progress = nil
    }

    private func clearPreviousExport() {
        lastResult = nil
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

    @concurrent
    private static func decodeThumbnails(for urls: [URL]) async -> [LoadedThumbnail] {
        var loaded: [LoadedThumbnail] = []
        loaded.reserveCapacity(urls.count)
        for url in urls {
            if Task.isCancelled { break }
            let path = url.standardizedFileURL.path
            if let image = try? autoreleasepool(invoking: {
                try BatchImageWatermarkEngine.loadOrientedImage(from: url, maxPixelSize: 240)
            }) {
                loaded.append(LoadedThumbnail(path: path, image: image))
            }
        }
        return loaded
    }

    @concurrent
    private static func decodeSelectedSource(from url: URL) async throws -> LoadedSelectedSource {
        try Task.checkCancellation()
        let path = url.standardizedFileURL.path
        let exif = PhotoEXIFStampInfo.read(from: url)
        let image = try autoreleasepool {
            try BatchImageWatermarkEngine.loadOrientedImage(from: url, maxPixelSize: 1400)
        }
        try Task.checkCancellation()
        return LoadedSelectedSource(path: path, image: image, exif: exif)
    }

    @concurrent
    private static func renderPreview(
        _ image: CGImage,
        exif: PhotoEXIFStampInfo,
        options: BatchWatermarkFrameOptions
    ) async throws -> CGImage {
        try Task.checkCancellation()
        return try autoreleasepool {
            try BatchImageWatermarkEngine.render(image, exif: exif, options: options)
        }
    }
}

public struct BatchImageWatermarkFrameView: View {
    private enum CanvasMode: String, CaseIterable, Identifiable {
        case preview
        case splitCompare

        var id: String { rawValue }
    }

    @Bindable private var model: BatchImageWatermarkFrameModel
    private let accentColor: Color = .orange
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var isImportingPhotos = false
    @State private var isTargeted = false
    @State private var canvasMode: CanvasMode = .preview
    @State private var splitFraction: CGFloat = 0.5
    #if os(macOS)
        @State private var isInspectorPresented = true
        @State private var isPickingExportFolder = false
    #else
        @State private var isInspectorPresented = false
    #endif

    public init(model: BatchImageWatermarkFrameModel) {
        self.model = model
    }

    private var canCompare: Bool {
        model.originalPreviewImage != nil && model.previewImage != nil
    }

    public var body: some View {
        Group {
            if model.inputURLs.isEmpty {
                emptyDropStage
            } else {
                StudioCanvasInspectorLayout(
                    inspectorTitle: "Frame & Watermark",
                    isInspectorPresented: $isInspectorPresented
                ) {
                    canvasWorkspace
                } inspector: {
                    inspectorForm
                }
            }
        }
        .tint(accentColor)
        .safeAreaBar(edge: .bottom) {
            if model.isWorking {
                workingProgressBar
            }
        }
        #if os(macOS)
            .toolbar {
                if !model.inputURLs.isEmpty {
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
            .navigationTitle("Watermark & Frame")
        #endif
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty else { return false }
            model.addFiles(urls)
            return true
        } isTargeted: { targeted in
            isTargeted = targeted
        }
        .studioFileImporter(
            isPresented: $isImportingPhotos,
            allowedContentTypes: [.image],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                model.addFiles(urls)
            }
        }
        #if os(macOS)
            .studioFileImporter(
                isPresented: $isPickingExportFolder,
                allowedContentTypes: [.folder]
            ) { result in
                if case .success(let folder) = result {
                    model.exportBatch(to: folder)
                }
            }
        #endif
        .onChange(of: model.lastResult) { _, result in
            guard let result, !result.outputURLs.isEmpty else { return }
            StudioHaptics.success()
            let count = result.outputURLs.count
            let message = count == 1 ? "Exported 1 framed photo" : "Exported \(count) framed photos"
            studioToast?.show(message)
        }
        .onChange(of: model.inputURLs.isEmpty) { _, isEmpty in
            if isEmpty {
                canvasMode = .preview
                splitFraction = 0.5
            }
        }
    }

    // MARK: - Empty Drop Stage

    private var emptyDropStage: some View {
        VStack {
            Spacer(minLength: 16)
            VStack(spacing: density.sectionSpacing) {
                StudioHeroDropCanvas(
                    title: "Watermark & Camera EXIF Frame",
                    subtitle:
                        "Add gallery EXIF borders, Polaroid chins, and corner or tiled watermarks to up to 50 photos "
                        + "offline.",
                    systemImage: "photo.artframe",
                    tint: .orange,
                    badges: ["EXIF Frame", "Gallery Border", "Tiled Watermark", "Batch 50"],
                    primaryButtonTitle: "Choose Photos…",
                    isTargeted: isTargeted,
                    onPrimaryAction: { isImportingPhotos = true }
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

    private var canvasWorkspace: some View {
        VStack(spacing: density.sectionSpacing) {
            canvasHeaderBar
            previewStage
            thumbnailStripBar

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
    }

    private var canvasHeaderBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                canvasBadgeSummary
                Spacer(minLength: 8)
                canvasHeaderTrailingControls
            }

            VStack(alignment: .leading, spacing: 8) {
                canvasBadgeSummary
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    canvasHeaderTrailingControls
                }
            }
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 2)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private var canvasBadgeSummary: some View {
        HStack(spacing: 6) {
            Image(systemName: model.options.frameStyle.systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(accentColor)
            Text(previewBadgeLabel)
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private var canvasHeaderTrailingControls: some View {
        HStack(spacing: 8) {
            if model.isRenderingPreview {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Rendering preview")
            }

            if canCompare {
                canvasModeToggle
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var canvasModeToggle: some View {
        HStack(spacing: 3) {
            canvasModeButton(.preview, title: "Preview", systemImage: "eye")
            canvasModeButton(.splitCompare, title: "Split Compare", systemImage: "rectangle.split.2x1")
        }
        .padding(3)
        .studioGlassSurface(cornerRadius: 999)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Canvas view mode")
    }

    private func canvasModeButton(_ mode: CanvasMode, title: String, systemImage: String) -> some View {
        let isSelected = canvasMode == mode
        return Button {
            guard canvasMode != mode else { return }
            StudioHaptics.selection()
            if reduceMotion {
                canvasMode = mode
            } else {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                    canvasMode = mode
                }
            }
        } label: {
            Label(title, systemImage: systemImage)
                .font(.caption.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(accentColor.opacity(reduceTransparency ? 0.96 : 0.88))
                    }
                }
        }
        .buttonStyle(.plain)
        .contentShape(Capsule())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var previewStage: some View {
        let shape = RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)
        if canvasMode == .splitCompare,
            let originalImage = model.originalPreviewImage,
            let renderedImage = model.previewImage
        {
            StudioBeforeAfterSlider(
                splitFraction: $splitFraction,
                metrics: StudioBeforeAfterMetrics(
                    beforeLabel: "Original",
                    afterLabel: "Framed & Watermarked",
                    beforeDimensions: "\(originalImage.width)×\(originalImage.height)",
                    afterDimensions: "\(renderedImage.width)×\(renderedImage.height)"
                ),
                allowsZoom: true
            ) {
                StudioComparisonImageLayer(image: originalImage, showsCheckerboard: true)
            } after: {
                StudioComparisonImageLayer(image: renderedImage, showsCheckerboard: true)
            }
            .frame(maxWidth: .infinity, minHeight: 240, maxHeight: .infinity)
            .overlay {
                if isTargeted {
                    shape
                        .strokeBorder(accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [9, 5]))
                        .background(accentColor.opacity(0.09), in: shape)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        } else {
            ZStack {
                shape
                    .fill(Color.secondary.opacity(0.08))

                if let preview = model.previewImage {
                    Image(decorative: preview, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .shadow(color: .black.opacity(0.16), radius: 16, y: 6)
                        .padding(18)
                } else {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Preparing preview…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 240, maxHeight: .infinity)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius)
            .overlay {
                if isTargeted {
                    shape
                        .strokeBorder(accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [9, 5]))
                        .background(accentColor.opacity(0.09), in: shape)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private var previewBadgeLabel: String {
        var parts: [String] = []
        if let url = model.selectedURL {
            parts.append(url.lastPathComponent)
        }
        parts.append(model.options.frameStyle.shortTitle)
        if let preview = model.previewImage {
            parts.append("\(preview.width)×\(preview.height)")
        }
        return parts.joined(separator: " • ")
    }

    private var thumbnailStripBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label(
                    "Photos (\(model.inputURLs.count)/\(BatchImageWatermarkEngine.maxBatchCount))",
                    systemImage: "photo.on.rectangle.angled"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

                Spacer()

                Button("Add Photos…", systemImage: "photo.badge.plus") {
                    StudioHaptics.lightImpact()
                    isImportingPhotos = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.isWorking || !model.canAddMore)

                Button("Clear", role: .destructive) {
                    model.clear()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.isWorking)
            }

            let entries = Array(model.inputURLs.enumerated())
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(entries, id: \.element.standardizedFileURL.path) { index, url in
                        thumbnailCard(url: url, index: index)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(density.cardPadding)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private func thumbnailCard(url: URL, index: Int) -> some View {
        let isSelected = index == model.selectedIndex
        let path = url.standardizedFileURL.path
        return VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Button {
                    StudioHaptics.selection()
                    model.selectIndex(index)
                } label: {
                    ZStack(alignment: .topLeading) {
                        if let thumb = model.thumbnails[path] {
                            Image(decorative: thumb, scale: 1)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 74, height: 74)
                                .clipShape(.rect(cornerRadius: 8))
                        } else {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color.secondary.opacity(0.14))
                                .frame(width: 74, height: 74)
                                .overlay(ProgressView().controlSize(.small))
                        }

                        Text("\(index + 1)")
                            .font(.caption2.bold().monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(
                                isSelected ? accentColor : Color.black.opacity(0.65),
                                in: .capsule
                            )
                            .padding(4)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Select \(url.lastPathComponent)")

                Button(role: .destructive) {
                    StudioHaptics.selection()
                    model.removeFile(at: index)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.white, Color.black.opacity(0.65))
                }
                .buttonStyle(.plain)
                .padding(3)
                .disabled(model.isWorking)
                .accessibilityLabel("Remove \(url.lastPathComponent)")
            }

            Text(url.lastPathComponent)
                .font(.caption2)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(isSelected ? .primary : .secondary)
                .frame(width: 74)
        }
        .padding(6)
        .background(
            isSelected ? accentColor.opacity(0.12) : Color.secondary.opacity(0.08),
            in: .rect(cornerRadius: 10)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isSelected ? accentColor : Color.clear, lineWidth: 1.5)
        )
    }

    // MARK: - Inspector Form

    private var inspectorForm: some View {
        Form {
            frameAndEXIFSection
            watermarkSection
            exportSection
        }
        .formStyle(.grouped)
        .tint(accentColor)
    }

    private static let orderedFrameStyles: [ImageFrameStyle] = [
        .galleryWhite, .galleryDark, .polaroid, .none,
    ]

    private static let orderedWatermarkPlacements: [ImageWatermarkPlacement] = [
        .bottomRight, .tiledDiagonal, .bottomLeft, .topRight, .topLeft, .center, .none,
    ]

    private var frameAndEXIFSection: some View {
        Section("Frame & EXIF") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Frame Style")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Self.orderedFrameStyles) { style in
                            frameStylePill(style)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            if model.options.frameStyle.addsBorder {
                Toggle(isOn: $model.options.showCameraEXIF) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Show Camera EXIF")
                        Text(exifSummaryCaption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .disabled(model.isWorking)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Custom Caption")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextField(
                        "Custom Caption",
                        text: $model.options.customCaption,
                        prompt: Text("Optional gallery title or location")
                    )
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .disabled(model.isWorking)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Border Thickness")
                            .font(.subheadline)
                        Spacer()
                        Text("\(Int((model.options.borderThicknessRatio * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $model.options.borderThicknessRatio, in: 0.02...0.14, step: 0.01)
                        .disabled(model.isWorking)
                }
            }
        }
    }

    private var exifSummaryCaption: String {
        let parts = [model.selectedEXIF.primaryLine, model.selectedEXIF.technicalLine].filter { !$0.isEmpty }
        if !parts.isEmpty {
            return parts.joined(separator: " • ")
        }
        return "Stamps camera model, focal length, aperture, shutter, and ISO when present."
    }

    private var watermarkSection: some View {
        Section("Watermark") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Placement")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Self.orderedWatermarkPlacements) { placement in
                            placementPill(placement)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            if model.options.watermarkPlacement != .none {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Watermark Text")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextField(
                        "Watermark Text",
                        text: $model.options.watermarkText,
                        prompt: Text("© Studio Name")
                    )
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .disabled(model.isWorking)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Opacity")
                            .font(.subheadline)
                        Spacer()
                        Text("\(Int((model.options.watermarkOpacity * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $model.options.watermarkOpacity, in: 0.1...1.0, step: 0.05)
                        .disabled(model.isWorking)
                }
            }
        }
    }

    private var exportSection: some View {
        Section("Export") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Format")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(WatermarkOutputFormat.allCases) { format in
                        formatPill(format)
                    }
                    Spacer()
                }
            }

            if model.options.outputFormat.isLossy {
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

            Toggle(isOn: $model.options.stripGPSMetadata) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Strip GPS Metadata")
                    Text("Removes latitude and longitude coordinates from exported files.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(model.isWorking)

            Button {
                StudioHaptics.lightImpact()
                #if os(macOS)
                    isPickingExportFolder = true
                #else
                    isInspectorPresented = false
                    model.exportBatchToTemporaryDirectory()
                #endif
            } label: {
                Label(exportButtonTitle, systemImage: "square.and.arrow.down")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!model.canExport)
            .padding(.top, 2)
        }
    }

    private var exportButtonTitle: String {
        let count = model.inputURLs.count
        return count == 1 ? "Export 1 Photo…" : "Export \(count) Photos…"
    }

    // MARK: - Status & Result Chrome

    private var workingProgressBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                if let progress = model.progress {
                    Text(
                        progress.currentFileName.isEmpty
                            ? "Exporting photos…"
                            : "Exporting \(progress.currentFileName)…"
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    Spacer()
                    Text("\(progress.completed)/\(progress.total)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("Exporting photos…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                Button("Cancel", role: .cancel) { model.cancelWork() }
                    .keyboardShortcut(.cancelAction)
            }
            ProgressView(value: model.progress?.fraction ?? 0)
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 4)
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
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 2)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .red)
    }

    private func resultBar(_ result: WatermarkBatchResult) -> some View {
        let count = result.outputURLs.count
        let title = count == 1 ? "Exported 1 photo" : "Exported \(count) photos"
        let totalSize = result.totalBytes.formatted(.byteCount(style: .file))
        let subtitle = "\(model.options.outputFormat.title) · \(totalSize)"
        return StudioResultBar(
            title: title,
            subtitle: subtitle,
            tint: .green,
            outputURLs: result.outputURLs
        ) {
            #if os(macOS)
                Button("Reveal in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting(result.outputURLs)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                ShareLink(items: result.outputURLs) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            #else
                ShareLink(items: result.outputURLs) {
                    Label("Share Photos", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            #endif
        }
    }

    // MARK: - Option Pills

    private func frameStylePill(_ style: ImageFrameStyle) -> some View {
        let isSelected = model.options.frameStyle == style
        return Button {
            StudioHaptics.selection()
            model.options.frameStyle = style
        } label: {
            Label(style.shortTitle, systemImage: style.systemImage)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(
                    isSelected ? accentColor : Color.secondary.opacity(0.14),
                    in: .capsule
                )
        }
        .buttonStyle(.plain)
        .disabled(model.isWorking)
        .accessibilityLabel(style.title)
    }

    private func placementPill(_ placement: ImageWatermarkPlacement) -> some View {
        let isSelected = model.options.watermarkPlacement == placement
        return Button {
            StudioHaptics.selection()
            model.options.watermarkPlacement = placement
        } label: {
            Label(placement.title, systemImage: placement.systemImage)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(
                    isSelected ? accentColor : Color.secondary.opacity(0.14),
                    in: .capsule
                )
        }
        .buttonStyle(.plain)
        .disabled(model.isWorking)
    }

    private func formatPill(_ format: WatermarkOutputFormat) -> some View {
        let isSelected = model.options.outputFormat == format
        return Button {
            StudioHaptics.selection()
            model.options.outputFormat = format
        } label: {
            Text(format.title)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(
                    isSelected ? accentColor : Color.secondary.opacity(0.14),
                    in: .capsule
                )
        }
        .buttonStyle(.plain)
        .disabled(model.isWorking)
    }
}
