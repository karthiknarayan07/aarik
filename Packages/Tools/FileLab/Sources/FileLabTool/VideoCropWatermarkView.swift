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
public final class VideoCropWatermarkModel {
    private static let actionTitle = "Video Reframe"

    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var scrubTask: Task<Void, Never>?
    @ObservationIgnored private var exportTask: Task<Void, Never>?
    @ObservationIgnored private var temporaryExportDir: URL?

    public private(set) var sourceURL: URL?
    public private(set) var sourceInfo: VideoCropSourceInfo?
    public private(set) var previewFrame: CGImage?
    public var previewSeconds: Double = 0
    public private(set) var lastResult: VideoCropResult?
    public private(set) var isWorking = false
    public private(set) var isLoadingPreview = false
    public private(set) var progress: Double = 0
    public private(set) var statusText: String?
    public var error: String?

    public var options = VideoCropWatermarkOptions() {
        didSet {
            guard options != oldValue else { return }
            lastResult = nil
        }
    }

    public init(relaunchGate: RelaunchGate? = nil, recentOutputs: RecentOutputsStore? = nil) {
        self.relaunchGate = relaunchGate
        self.recentOutputs = recentOutputs
    }

    public var canExport: Bool {
        !isWorking && sourceURL != nil && sourceInfo != nil
    }

    public var outputPixelSize: (width: Int, height: Int)? {
        guard let info = sourceInfo else { return nil }
        let rect = options.cropRect.pixelRect(
            sourceWidth: info.naturalWidth,
            sourceHeight: info.naturalHeight
        )
        guard rect.width > 0, rect.height > 0 else { return nil }
        return (Int(rect.width), Int(rect.height))
    }

    public func loadVideo(from url: URL) {
        guard !isWorking else { return }
        loadTask?.cancel()
        scrubTask?.cancel()
        cleanupTemporaryExportDir()

        sourceURL = url
        sourceInfo = nil
        previewFrame = nil
        previewSeconds = 0
        lastResult = nil
        error = nil
        isLoadingPreview = true
        options.aspectPreset = .free
        options.cropRect = .full

        loadTask = Task { [weak self] in
            do {
                let (info, frame) = try await VideoCropWatermarkEngine.loadSourceInfoAndPreview(
                    from: url,
                    atSeconds: nil
                )
                guard !Task.isCancelled else { return }
                let initialSeconds = min(1.0, min(info.durationSeconds * 0.25, max(0, info.durationSeconds - 0.02)))
                self?.sourceInfo = info
                self?.previewFrame = frame
                self?.previewSeconds = initialSeconds
                self?.isLoadingPreview = false
            } catch is CancellationError {
                self?.isLoadingPreview = false
            } catch {
                self?.error = error.localizedDescription
                self?.isLoadingPreview = false
            }
        }
    }

    public func scrubPreview(to seconds: Double) {
        guard !isWorking, let url = sourceURL, let info = sourceInfo else { return }
        let maxSeek = max(0, info.durationSeconds)
        let clamped = min(max(seconds.isFinite ? seconds : 0, 0), maxSeek)
        previewSeconds = clamped

        scrubTask?.cancel()
        isLoadingPreview = true
        error = nil

        scrubTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(60))
                try Task.checkCancellation()
                let (_, frame) = try await VideoCropWatermarkEngine.loadSourceInfoAndPreview(
                    from: url,
                    atSeconds: clamped
                )
                guard !Task.isCancelled else { return }
                self?.previewFrame = frame
                self?.isLoadingPreview = false
            } catch is CancellationError {
                self?.isLoadingPreview = false
            } catch {
                self?.error = error.localizedDescription
                self?.isLoadingPreview = false
            }
        }
    }

    public func selectAspectPreset(_ preset: VideoAspectPreset) {
        guard !isWorking else { return }
        var updated = options
        updated.aspectPreset = preset
        if let targetRatio = preset.aspectRatio, let info = sourceInfo {
            updated.cropRect = updated.cropRect.fitted(
                toAspectRatio: targetRatio,
                sourceWidth: info.naturalWidth,
                sourceHeight: info.naturalHeight
            )
        }
        options = updated
    }

    public func resetCrop() {
        guard !isWorking else { return }
        var updated = options
        updated.aspectPreset = .free
        updated.cropRect = .full
        options = updated
    }

    public func exportVideo(to directory: URL) {
        startExport(to: directory, isTemporary: false)
    }

    public func exportVideoToTemporaryDirectory() {
        guard canExport else { return }
        let tempDir = URL.temporaryDirectory.appending(
            path: "filelab-reframe-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        startExport(to: tempDir, isTemporary: true)
    }

    public func clear() {
        guard !isWorking else { return }
        loadTask?.cancel()
        scrubTask?.cancel()
        loadTask = nil
        scrubTask = nil
        cleanupTemporaryExportDir()
        sourceURL = nil
        sourceInfo = nil
        previewFrame = nil
        previewSeconds = 0
        lastResult = nil
        isLoadingPreview = false
        progress = 0
        statusText = nil
        error = nil
        options.aspectPreset = .free
        options.cropRect = .full
    }

    public func cancelWork() {
        loadTask?.cancel()
        scrubTask?.cancel()
        exportTask?.cancel()
        loadTask = nil
        scrubTask = nil
        exportTask = nil
        isWorking = false
        isLoadingPreview = false
        progress = 0
        statusText = nil
    }

    public func cancelAndWait() async {
        loadTask?.cancel()
        scrubTask?.cancel()
        exportTask?.cancel()
        await loadTask?.value
        await scrubTask?.value
        await exportTask?.value
        loadTask = nil
        scrubTask = nil
        exportTask = nil
        isWorking = false
        isLoadingPreview = false
        progress = 0
        statusText = nil
        cleanupTemporaryExportDir()
    }

    func waitForPendingTasks() async {
        await loadTask?.value
        await scrubTask?.value
        await exportTask?.value
    }

    private func startExport(to destinationDirectory: URL, isTemporary: Bool) {
        guard canExport, let videoURL = sourceURL else { return }

        exportTask?.cancel()
        error = nil
        lastResult = nil
        cleanupTemporaryExportDir()
        if isTemporary {
            temporaryExportDir = destinationDirectory
        }

        let currentOptions = options
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        isWorking = true
        progress = 0
        statusText = "Preparing export…"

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
                        await FileLabTempCleanup.removeOffMain(destinationDirectory)
                    }
                    self?.finishExportCancelled(isTemporary: isTemporary)
                    return
                }
                self?.finishExportSuccess(result)
            } catch is CancellationError {
                if isTemporary {
                    await FileLabTempCleanup.removeOffMain(destinationDirectory)
                }
                self?.finishExportCancelled(isTemporary: isTemporary)
            } catch {
                if isTemporary {
                    await FileLabTempCleanup.removeOffMain(destinationDirectory)
                }
                self?.finishExportFailure(error.localizedDescription, isTemporary: isTemporary)
            }
        }
    }

    @concurrent
    private static func runNonOverwritingExport(
        videoURL: URL,
        directory: URL,
        options: VideoCropWatermarkOptions,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> VideoCropResult {
        let accessedDir = directory.startAccessingSecurityScopedResource()
        defer { if accessedDir { directory.stopAccessingSecurityScopedResource() } }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        for _ in 0..<32 {
            try Task.checkCancellation()
            let outputURL = VideoCropWatermarkEngine.suggestedOutputURL(
                for: videoURL,
                in: directory,
                codec: options.codec
            )
            do {
                return try await VideoCropWatermarkEngine.export(
                    from: videoURL,
                    outputURL: outputURL,
                    options: options,
                    onProgress: onProgress
                )
            } catch VideoCropWatermarkError.outputExists {
                continue
            }
        }
        throw VideoCropWatermarkError.exportFailed("Could not find an available output filename.")
    }

    private func updateExportProgress(_ fraction: Double) {
        guard isWorking else { return }
        let clamped = min(max(fraction, 0), 1)
        progress = clamped
        if clamped < 0.94 {
            statusText = "Rendering reframed video…"
        } else {
            statusText = "Verifying output…"
        }
    }

    private func finishExportSuccess(_ result: VideoCropResult) {
        lastResult = result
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
            if recentOutputs?.containsAnyFile(in: dir) != true {
                FileLabTempCleanup.removeInBackground(dir)
            }
            temporaryExportDir = nil
        }
    }
}

public struct VideoCropWatermarkView: View {
    private enum CanvasMode: String, CaseIterable, Identifiable {
        case cropFrame
        case beforeAfter

        var id: String { rawValue }
    }

    private static let accentColor: Color = .teal

    @Bindable private var model: VideoCropWatermarkModel
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var isImportingVideo = false
    @State private var isSavingCopy = false
    @State private var isTargeted = false
    @State private var canvasMode: CanvasMode = .cropFrame
    @State private var splitFraction: CGFloat = 0.5
    @State private var dragStartCropRect: NormalizedCropRect?
    #if os(macOS)
        @State private var isInspectorPresented = true
        @State private var isPickingOutputFolder = false
    #else
        @State private var isInspectorPresented = false
    #endif

    public init(model: VideoCropWatermarkModel) {
        self.model = model
    }

    private var hasActiveCrop: Bool {
        model.options.cropRect != .full || model.options.aspectPreset != .free
    }

    private var hasActiveEdits: Bool {
        hasActiveCrop || model.options.watermark.isEnabled
    }

    private var canCompare: Bool {
        model.previewFrame != nil && hasActiveEdits
    }

    public var body: some View {
        Group {
            if model.sourceURL == nil {
                emptyDropStage
            } else {
                StudioCanvasInspectorLayout(
                    inspectorTitle: "Crop & Watermark",
                    isInspectorPresented: $isInspectorPresented
                ) {
                    canvasWorkspace
                } inspector: {
                    inspectorForm
                }
            }
        }
        .tint(Self.accentColor)
        .safeAreaBar(edge: .bottom) {
            if model.isWorking {
                workingProgressBar
                    .padding(.horizontal, density.cardPadding)
                    .padding(.vertical, 8)
            }
        }
        #if os(macOS)
            .toolbar {
                if model.sourceURL != nil {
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
            .navigationTitle("Video Reframe")
        #endif
        .dropDestination(for: URL.self) { urls, _ in
            guard let first = urls.first(where: Self.isMovieURL) else {
                return false
            }
            model.loadVideo(from: first)
            return true
        } isTargeted: { targeted in
            isTargeted = targeted
        }
        .studioFileImporter(
            isPresented: $isImportingVideo,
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
                    model.exportVideo(to: folder)
                }
            }
        #endif
        .fileExporter(
            isPresented: $isSavingCopy,
            document: VideoCropExportDocument(url: model.lastResult?.outputURL),
            contentType: .mpeg4Movie,
            defaultFilename: model.lastResult?.outputURL.deletingPathExtension().lastPathComponent
        ) { result in
            switch result {
            case .success(let url):
                StudioHaptics.success()
                studioToast?.show(
                    "Saved \(url.lastPathComponent)",
                    systemImage: "checkmark.circle.fill",
                    tint: .green
                )
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    model.error = "Could not save video: \(error.localizedDescription)"
                }
            }
        }
        .onChange(of: model.lastResult) { _, newResult in
            guard let result = newResult else { return }
            StudioHaptics.success()
            studioToast?.show(
                "Exported \(result.outputURL.lastPathComponent)",
                systemImage: "checkmark.circle.fill",
                tint: .green
            )
        }
        .onChange(of: canCompare) { _, available in
            if !available && canvasMode != .cropFrame {
                canvasMode = .cropFrame
            }
        }
        .onChange(of: model.sourceURL) { _, _ in
            canvasMode = .cropFrame
            splitFraction = 0.5
        }
    }

    private var emptyDropStage: some View {
        VStack {
            Spacer(minLength: 16)
            VStack(spacing: density.sectionSpacing) {
                StudioHeroDropCanvas(
                    title: "Drop a Video to Crop & Reframe",
                    subtitle:
                        "Reframe to 9:16, 1:1, 4:5, or custom dimensions with optional corner watermark burn-in.",
                    systemImage: "crop",
                    tint: Self.accentColor,
                    badges: ["9:16", "1:1", "4:5", "HEVC", "H.264"],
                    primaryButtonTitle: "Choose Video…",
                    isTargeted: isTargeted,
                    onPrimaryAction: { isImportingVideo = true }
                )
                .frame(maxWidth: 620)

                if let error = model.error {
                    errorBanner(error)
                        .frame(maxWidth: 620)
                }
            }
            .padding(density.cardPadding)
            Spacer(minLength: 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var canvasWorkspace: some View {
        VStack(spacing: density.sectionSpacing) {
            sourceToolbarStrip
            if canCompare {
                canvasModeHeader
            }
            visualCropStage

            if let info = model.sourceInfo {
                previewScrubber(info: info)
            }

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

    private var canvasModeHeader: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)
            canvasModeToggle
            Spacer(minLength: 0)
        }
        .overlay(alignment: .trailing) {
            if canvasMode == .beforeAfter && model.isLoadingPreview {
                ProgressView()
                    .controlSize(.small)
                    .padding(6)
                    .studioGlassSurface(cornerRadius: 999)
                    .accessibilityLabel("Loading video frame")
            }
        }
    }

    private var canvasModeToggle: some View {
        HStack(spacing: 3) {
            canvasModeButton(.cropFrame, title: "Crop Frame", systemImage: "crop")
            canvasModeButton(.beforeAfter, title: "Before & After", systemImage: "rectangle.split.2x1")
        }
        .padding(3)
        .studioGlassSurface(cornerRadius: 999)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Preview mode")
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
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(Self.accentColor.opacity(reduceTransparency ? 0.96 : 0.88))
                    }
                }
        }
        .buttonStyle(.plain)
        .contentShape(Capsule())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var sourceToolbarStrip: some View {
        HStack(spacing: 12) {
            if let info = model.sourceInfo {
                sourceInfoStrip(info)
            } else if let url = model.sourceURL {
                HStack(spacing: 8) {
                    Image(systemName: "film")
                        .foregroundStyle(Self.accentColor)
                    Text(url.lastPathComponent)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                }
            }

            HStack(spacing: 8) {
                Button("Replace…", systemImage: "film.stack") {
                    isImportingVideo = true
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
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 2)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private var stageBackdropGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.06, green: 0.07, blue: 0.10),
                Color(red: 0.09, green: 0.11, blue: 0.15),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    @ViewBuilder
    private var visualCropStage: some View {
        let shape = RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)
        if canvasMode == .beforeAfter, hasActiveEdits, let frame = model.previewFrame {
            StudioBeforeAfterSlider(
                splitFraction: $splitFraction,
                metrics: comparisonMetrics(for: frame),
                allowsZoom: true
            ) {
                comparisonBeforeLayer(frame: frame)
            } after: {
                comparisonAfterLayer(frame: frame)
            }
            .frame(maxWidth: .infinity, minHeight: 260, maxHeight: .infinity)
            .overlay {
                if isTargeted {
                    shape
                        .strokeBorder(Self.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [9, 5]))
                        .background(Self.accentColor.opacity(0.10), in: shape)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        } else {
            ZStack {
                shape
                    .fill(stageBackdropGradient)

                if let frame = model.previewFrame {
                    interactiveCanvas(frame: frame)
                        .padding(14)
                } else {
                    loadingCanvasPlaceholder
                }

                if let size = model.outputPixelSize, model.previewFrame != nil {
                    VStack {
                        HStack {
                            HStack(spacing: 6) {
                                Image(systemName: "aspectratio")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Self.accentColor)
                                Text("\(size.width) × \(size.height) px")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.white)
                                if model.options.aspectPreset != .free {
                                    Text("• \(model.options.aspectPreset.title)")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.white.opacity(0.78))
                                }
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(.ultraThinMaterial, in: .capsule)
                            .overlay(
                                Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
                            )
                            Spacer()
                        }
                        Spacer()
                    }
                    .padding(14)
                    .allowsHitTesting(false)
                }

                if model.isLoadingPreview {
                    VStack {
                        HStack {
                            Spacer()
                            ProgressView()
                                .controlSize(.small)
                                .padding(7)
                                .background(.regularMaterial, in: .circle)
                        }
                        Spacer()
                    }
                    .padding(14)
                    .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 260, maxHeight: .infinity)
            .clipShape(shape)
            .overlay {
                if isTargeted {
                    shape
                        .strokeBorder(Self.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [9, 5]))
                        .background(Self.accentColor.opacity(0.10), in: shape)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                } else {
                    shape
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private func comparisonMetrics(for frame: CGImage) -> StudioBeforeAfterMetrics {
        let beforeDimensions: String
        if let info = model.sourceInfo {
            beforeDimensions = "\(info.naturalWidth)×\(info.naturalHeight)"
        } else {
            beforeDimensions = "\(frame.width)×\(frame.height)"
        }

        let afterLabel: String
        if hasActiveCrop && model.options.watermark.isEnabled {
            afterLabel = "Reframed + Mark"
        } else if hasActiveCrop {
            afterLabel = "Reframed"
        } else {
            afterLabel = "Watermarked"
        }

        let afterDimensions: String?
        if let size = model.outputPixelSize {
            if model.options.aspectPreset != .free {
                afterDimensions = "\(size.width)×\(size.height) · \(model.options.aspectPreset.title)"
            } else {
                afterDimensions = "\(size.width)×\(size.height)"
            }
        } else {
            afterDimensions = nil
        }

        return StudioBeforeAfterMetrics(
            beforeLabel: "Original",
            afterLabel: afterLabel,
            beforeDimensions: beforeDimensions,
            afterDimensions: afterDimensions
        )
    }

    private func comparisonBeforeLayer(frame: CGImage) -> some View {
        ZStack {
            stageBackdropGradient
            Image(decorative: frame, scale: 1)
                .resizable()
                .scaledToFit()
                .padding(14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func comparisonAfterLayer(frame: CGImage) -> some View {
        let croppedFrame = Self.croppedPreviewImage(from: frame, cropRect: model.options.cropRect)
        return ZStack {
            stageBackdropGradient
            GeometryReader { geometry in
                let imageSize = CGSize(
                    width: CGFloat(max(1, croppedFrame.width)),
                    height: CGFloat(max(1, croppedFrame.height))
                )
                let fitRect = Self.fittedRect(imageSize: imageSize, in: geometry.size)
                ZStack(alignment: .topLeading) {
                    Image(decorative: croppedFrame, scale: 1)
                        .resizable()
                        .frame(width: fitRect.width, height: fitRect.height)
                        .position(x: fitRect.midX, y: fitRect.midY)

                    if model.options.watermark.isEnabled {
                        watermarkLivePreview(in: fitRect)
                            .allowsHitTesting(false)
                    }
                }
            }
            .padding(14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private static func croppedPreviewImage(from frame: CGImage, cropRect: NormalizedCropRect) -> CGImage {
        guard cropRect != .full else { return frame }
        let pixelRect = cropRect.pixelRect(sourceWidth: frame.width, sourceHeight: frame.height)
        let bounds = CGRect(x: 0, y: 0, width: frame.width, height: frame.height)
        let clamped = pixelRect.intersection(bounds).integral
        guard !clamped.isNull, !clamped.isEmpty, clamped.width >= 1, clamped.height >= 1,
            let cropped = frame.cropping(to: clamped)
        else {
            return frame
        }
        return cropped
    }

    private var loadingCanvasPlaceholder: some View {
        VStack(spacing: 10) {
            if model.isLoadingPreview {
                ProgressView()
                    .controlSize(.regular)
                    .tint(.white)
                Text("Loading video frame…")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.76))
            } else {
                Image(systemName: "film.slash")
                    .font(.title)
                    .foregroundStyle(.white.opacity(0.6))
                Text("Preview unavailable for this clip.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.72))
            }
        }
        .padding(24)
    }

    private var inspectorForm: some View {
        Form {
            cropAndAspectSection
            watermarkSection
            exportSettingsSection
        }
        .formStyle(.grouped)
        .tint(Self.accentColor)
    }

    private var workingProgressBar: some View {
        let percent = Int((model.progress * 100).rounded())
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text(model.statusText ?? "Exporting reframed video…")
                    .font(.subheadline.weight(.medium))
                Spacer(minLength: 8)
                Text("\(percent)%")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                Button("Cancel", role: .cancel) { model.cancelWork() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
            }
            ProgressView(value: model.progress)
                .progressViewStyle(.linear)
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 4)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: Self.accentColor)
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

    private func resultBar(_ result: VideoCropResult) -> some View {
        let sizeString = ByteCountFormatter.string(
            fromByteCount: result.outputBytes,
            countStyle: .file
        )
        return StudioResultBar(
            title: result.outputURL.lastPathComponent,
            subtitle: "\(result.outputWidth) × \(result.outputHeight) px • \(sizeString)",
            tint: .green,
            outputURLs: [result.outputURL]
        ) {
            #if os(macOS)
                Button("Reveal in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([result.outputURL])
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("Save Copy…", systemImage: "square.and.arrow.down") {
                    StudioHaptics.selection()
                    isSavingCopy = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                ShareLink(item: result.outputURL) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            #else
                Button("Save…", systemImage: "square.and.arrow.down") {
                    StudioHaptics.selection()
                    isSavingCopy = true
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                ShareLink(item: result.outputURL) {
                    Label("Share Video", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            #endif
        }
    }

    private func interactiveCanvas(frame: CGImage) -> some View {
        GeometryReader { geometry in
            let containerSize = geometry.size
            let imageSize = CGSize(width: CGFloat(max(1, frame.width)), height: CGFloat(max(1, frame.height)))
            let fitRect = Self.fittedRect(imageSize: imageSize, in: containerSize)
            let crop = model.options.cropRect
            let cropRect = CGRect(
                x: fitRect.minX + CGFloat(crop.x) * fitRect.width,
                y: fitRect.minY + CGFloat(crop.y) * fitRect.height,
                width: CGFloat(crop.width) * fitRect.width,
                height: CGFloat(crop.height) * fitRect.height
            )

            ZStack(alignment: .topLeading) {
                Image(decorative: frame, scale: 1)
                    .resizable()
                    .frame(width: fitRect.width, height: fitRect.height)
                    .position(x: fitRect.midX, y: fitRect.midY)

                Path { path in
                    path.addRect(fitRect)
                    path.addRect(cropRect)
                }
                .fill(Color.black.opacity(0.58), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)

                ruleOfThirdsOverlay(in: cropRect)
                    .allowsHitTesting(false)

                Rectangle()
                    .strokeBorder(Color.white.opacity(0.92), lineWidth: 1.5)
                    .frame(width: cropRect.width, height: cropRect.height)
                    .position(x: cropRect.midX, y: cropRect.midY)
                    .allowsHitTesting(false)

                cornerAccents(in: cropRect)
                    .allowsHitTesting(false)

                if model.options.watermark.isEnabled {
                    watermarkLivePreview(in: cropRect)
                        .allowsHitTesting(false)
                }

                Rectangle()
                    .fill(Color.white.opacity(0.001))
                    .frame(width: cropRect.width, height: cropRect.height)
                    .position(x: cropRect.midX, y: cropRect.midY)
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                guard !model.isWorking, fitRect.width > 1, fitRect.height > 1 else { return }
                                let start = dragStartCropRect ?? model.options.cropRect
                                if dragStartCropRect == nil {
                                    dragStartCropRect = start
                                }
                                let dx = Double(value.translation.width / fitRect.width)
                                let dy = Double(value.translation.height / fitRect.height)
                                model.options.cropRect = NormalizedCropRect(
                                    x: start.x + dx,
                                    y: start.y + dy,
                                    width: start.width,
                                    height: start.height
                                )
                            }
                            .onEnded { _ in
                                dragStartCropRect = nil
                            }
                    )
            }
        }
    }

    private func ruleOfThirdsOverlay(in rect: CGRect) -> some View {
        Path { path in
            let thirdW = rect.width / 3
            let thirdH = rect.height / 3
            for step in 1...2 {
                let x = rect.minX + thirdW * CGFloat(step)
                path.move(to: CGPoint(x: x, y: rect.minY))
                path.addLine(to: CGPoint(x: x, y: rect.maxY))

                let y = rect.minY + thirdH * CGFloat(step)
                path.move(to: CGPoint(x: rect.minX, y: y))
                path.addLine(to: CGPoint(x: rect.maxX, y: y))
            }
        }
        .stroke(Color.white.opacity(0.32), lineWidth: 0.75)
    }

    private func cornerAccents(in rect: CGRect) -> some View {
        let len = min(18, rect.width * 0.22, rect.height * 0.22)
        return Path { path in
            // Top-left
            path.move(to: CGPoint(x: rect.minX, y: rect.minY + len))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX + len, y: rect.minY))

            // Top-right
            path.move(to: CGPoint(x: rect.maxX - len, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + len))

            // Bottom-left
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY - len))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX + len, y: rect.maxY))

            // Bottom-right
            path.move(to: CGPoint(x: rect.maxX - len, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - len))
        }
        .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
    }

    @ViewBuilder
    private func watermarkLivePreview(in cropRect: CGRect) -> some View {
        let resolved = model.options.watermark.resolvedText(creationDate: model.sourceInfo?.creationDate)
        if !resolved.isEmpty, cropRect.width >= 30, cropRect.height >= 24 {
            let baseSide = min(cropRect.width, cropRect.height)
            let fontSize = max(8, min(22, baseSide * CGFloat(model.options.watermark.fontScale) * 1.35))
            let margin = max(4, min(14, baseSide * 0.04))
            let alignment = Self.swiftUIAlignment(for: model.options.watermark.position)

            ZStack(alignment: alignment) {
                Color.clear
                Text(resolved)
                    .font(.system(size: fontSize, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(Color.white.opacity(model.options.watermark.opacity))
                    .padding(.horizontal, max(6, fontSize * 0.55))
                    .padding(.vertical, max(2, fontSize * 0.28))
                    .background(
                        Color(red: 0.05, green: 0.06, blue: 0.08)
                            .opacity(model.options.watermark.opacity * 0.68),
                        in: .capsule
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                Color.white.opacity(model.options.watermark.opacity * 0.28),
                                lineWidth: 0.75
                            )
                    )
                    .padding(margin)
            }
            .frame(width: cropRect.width, height: cropRect.height)
            .clipped()
            .position(x: cropRect.midX, y: cropRect.midY)
        }
    }

    private func previewScrubber(info: VideoCropSourceInfo) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label("Preview Frame", systemImage: "film.stack")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(
                    "\(Self.formatTimestamp(model.previewSeconds)) / \(Self.formatTimestamp(info.durationSeconds))"
                )
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            Slider(
                value: scrubberBinding,
                in: 0...max(0.01, info.durationSeconds)
            )
            .disabled(model.isWorking)
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 2)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private func sourceInfoStrip(_ info: VideoCropSourceInfo) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "film")
                .foregroundStyle(Self.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(info.fileName)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(sourceInfoCaption(info))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
        }
    }

    private var cropAndAspectSection: some View {
        Section("Aspect Ratio & Crop") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Aspect Preset")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(VideoAspectPreset.allCases) { preset in
                            aspectPresetPill(preset)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            sliderRow(
                title: "Horizontal Position (X)",
                valueText: "\(Int((model.options.cropRect.x * 100).rounded()))%",
                value: cropXBinding,
                range: 0...max(0.001, 1.0 - model.options.cropRect.width),
                disabled: model.isWorking || model.options.cropRect.width >= 0.999
            )

            sliderRow(
                title: "Vertical Position (Y)",
                valueText: "\(Int((model.options.cropRect.y * 100).rounded()))%",
                value: cropYBinding,
                range: 0...max(0.001, 1.0 - model.options.cropRect.height),
                disabled: model.isWorking || model.options.cropRect.height >= 0.999
            )

            sliderRow(
                title: "Width",
                valueText: "\(Int((model.options.cropRect.width * 100).rounded()))%",
                value: cropWidthBinding,
                range: NormalizedCropRect.minimumSide...1.0,
                disabled: model.isWorking
            )

            sliderRow(
                title: "Height",
                valueText: "\(Int((model.options.cropRect.height * 100).rounded()))%",
                value: cropHeightBinding,
                range: NormalizedCropRect.minimumSide...1.0,
                disabled: model.isWorking
            )

            Button("Reset Crop", systemImage: "arrow.counterclockwise") {
                StudioHaptics.selection()
                model.resetCrop()
                studioToast?.show("Crop reset", systemImage: "arrow.counterclockwise", tint: Self.accentColor)
            }
            .buttonStyle(.bordered)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .disabled(
                model.isWorking
                    || (model.options.cropRect == .full && model.options.aspectPreset == .free)
            )
        }
    }

    private var watermarkSection: some View {
        Section("Watermark Burn-In") {
            Toggle(isOn: $model.options.watermark.isEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Enable Watermark")
                    Text("Burn a crisp text or capture date pill directly into every exported frame.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(model.isWorking)

            if model.options.watermark.isEnabled {
                TextField(
                    "Watermark Text",
                    text: $model.options.watermark.text,
                    prompt: Text("Studio Name or Draft Label")
                )
                .disabled(model.isWorking)

                Toggle(isOn: $model.options.watermark.includeCreationDate) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Include Capture Date")
                        if let date = model.sourceInfo?.creationDate {
                            Text(date.formatted(date: .abbreviated, time: .omitted))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Appends the video's capture date when available.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(model.isWorking)

                Picker("Corner Position", selection: $model.options.watermark.position) {
                    ForEach(VideoWatermarkPosition.allCases) { position in
                        Text(position.title).tag(position)
                    }
                }
                .disabled(model.isWorking)

                sliderRow(
                    title: "Opacity",
                    valueText: "\(Int((model.options.watermark.opacity * 100).rounded()))%",
                    value: $model.options.watermark.opacity,
                    range: VideoWatermarkOptions.opacityRange,
                    disabled: model.isWorking
                )

                sliderRow(
                    title: "Text Scale",
                    valueText: String(format: "%.1f%%", model.options.watermark.fontScale * 100),
                    value: $model.options.watermark.fontScale,
                    range: VideoWatermarkOptions.fontScaleRange,
                    disabled: model.isWorking
                )
            }
        }
    }

    private var exportSettingsSection: some View {
        Section("Export Settings") {
            Picker("Codec", selection: $model.options.codec) {
                ForEach(VideoExportCodec.allCases) { codec in
                    Text(codec.title).tag(codec)
                }
            }
            .pickerStyle(.segmented)
            .disabled(model.isWorking)

            Toggle(isOn: $model.options.preserveMetadata) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Preserve Metadata")
                    Text("Keep capture date, location, and container tags from the source clip.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(model.isWorking)

            Toggle(isOn: $model.options.muteAudio) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mute Audio")
                    Text("Omit all audio tracks from the reframed export.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(model.isWorking)

            if model.isWorking {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(model.statusText ?? "Exporting reframed video…")
                            .font(.caption.weight(.medium))
                        Spacer()
                        Text("\(Int((model.progress * 100).rounded()))%")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: model.progress)
                        .progressViewStyle(.linear)
                    Button("Cancel Export", role: .cancel) { model.cancelWork() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(.vertical, 2)
            }

            Button {
                StudioHaptics.lightImpact()
                #if os(macOS)
                    isPickingOutputFolder = true
                #else
                    isInspectorPresented = false
                    model.exportVideoToTemporaryDirectory()
                #endif
            } label: {
                Label("Export Video…", systemImage: "square.and.arrow.down")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!model.canExport)
        }
    }

    private func aspectPresetPill(_ preset: VideoAspectPreset) -> some View {
        let isSelected = model.options.aspectPreset == preset
        return Button {
            StudioHaptics.selection()
            model.selectAspectPreset(preset)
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

    private func sliderRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        disabled: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.subheadline)
                Spacer()
                Text(valueText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
                .disabled(disabled)
        }
    }

    private var scrubberBinding: Binding<Double> {
        Binding(
            get: { model.previewSeconds },
            set: { model.scrubPreview(to: $0) }
        )
    }

    private var cropXBinding: Binding<Double> {
        Binding(
            get: { model.options.cropRect.x },
            set: { newX in
                let current = model.options.cropRect
                model.options.cropRect = NormalizedCropRect(
                    x: newX,
                    y: current.y,
                    width: current.width,
                    height: current.height
                )
            }
        )
    }

    private var cropYBinding: Binding<Double> {
        Binding(
            get: { model.options.cropRect.y },
            set: { newY in
                let current = model.options.cropRect
                model.options.cropRect = NormalizedCropRect(
                    x: current.x,
                    y: newY,
                    width: current.width,
                    height: current.height
                )
            }
        )
    }

    private var cropWidthBinding: Binding<Double> {
        Binding(
            get: { model.options.cropRect.width },
            set: { newWidth in
                let current = model.options.cropRect
                var updated = model.options
                updated.aspectPreset = .free
                updated.cropRect = NormalizedCropRect(
                    x: current.x,
                    y: current.y,
                    width: newWidth,
                    height: current.height
                )
                model.options = updated
            }
        )
    }

    private var cropHeightBinding: Binding<Double> {
        Binding(
            get: { model.options.cropRect.height },
            set: { newHeight in
                let current = model.options.cropRect
                var updated = model.options
                updated.aspectPreset = .free
                updated.cropRect = NormalizedCropRect(
                    x: current.x,
                    y: current.y,
                    width: current.width,
                    height: newHeight
                )
                model.options = updated
            }
        )
    }

    private func sourceInfoCaption(_ info: VideoCropSourceInfo) -> String {
        var parts = [
            Self.formatTimestamp(info.durationSeconds),
            "\(info.naturalWidth) × \(info.naturalHeight)",
        ]
        if info.frameRate.isFinite, info.frameRate > 0 {
            let formattedFPS =
                abs(info.frameRate - info.frameRate.rounded()) < 0.05
                ? "\(Int(info.frameRate.rounded())) fps"
                : String(format: "%.2f fps", info.frameRate)
            parts.append(formattedFPS)
        }
        if info.byteSize > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: info.byteSize, countStyle: .file))
        }
        return parts.joined(separator: " • ")
    }

    private static func fittedRect(imageSize: CGSize, in containerSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, containerSize.width > 0, containerSize.height > 0 else {
            return .zero
        }
        let scale = min(containerSize.width / imageSize.width, containerSize.height / imageSize.height)
        let width = imageSize.width * scale
        let height = imageSize.height * scale
        return CGRect(
            x: (containerSize.width - width) / 2,
            y: (containerSize.height - height) / 2,
            width: width,
            height: height
        )
    }

    private static func swiftUIAlignment(for position: VideoWatermarkPosition) -> Alignment {
        switch position {
        case .topLeft: .topLeading
        case .topRight: .topTrailing
        case .bottomLeft: .bottomLeading
        case .bottomRight: .bottomTrailing
        case .center: .center
        }
    }

    private static func formatTimestamp(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else {
            return "00:00"
        }
        let totalSeconds = Int(seconds.rounded(.down))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let remaining = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, remaining)
        }
        return String(format: "%02d:%02d", minutes, remaining)
    }

    private static func isMovieURL(_ url: URL) -> Bool {
        if let extType = UTType(filenameExtension: url.pathExtension) {
            return extType.conforms(to: .movie) || extType.conforms(to: .video)
        }
        if let contentType = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType,
            contentType.conforms(to: .movie) || contentType.conforms(to: .video)
        {
            return true
        }
        return false
    }
}

private struct VideoCropExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.mpeg4Movie, .movie] }
    let url: URL?

    init(url: URL?) { self.url = url }

    init(configuration: ReadConfiguration) throws {
        self.url = nil
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        guard let url else { throw CocoaError(.fileReadNoSuchFile) }
        return try FileWrapper(url: url, options: [])
    }
}
