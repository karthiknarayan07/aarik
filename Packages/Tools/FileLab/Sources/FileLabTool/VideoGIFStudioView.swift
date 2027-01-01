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
public final class VideoGIFStudioModel {
    private static let actionTitle = "Video to GIF / APNG"
    private static let minimumClipSpan: Double = 0.2

    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var scrubTask: Task<Void, Never>?
    @ObservationIgnored private var exportTask: Task<Void, Never>?
    @ObservationIgnored private var temporaryExportDir: URL?

    public private(set) var sourceURL: URL?
    public private(set) var videoDuration: Double = 0
    public private(set) var videoSize: CGSize = .zero
    public private(set) var sourceByteSize: Int64 = 0
    public private(set) var previewFrame: CGImage?
    public private(set) var isLoading = false
    public private(set) var isExporting = false
    public private(set) var exportProgress: Double = 0
    public private(set) var statusText: String?
    public private(set) var lastResult: VideoGIFResult?
    public var error: String?

    public var options = VideoGIFOptions() {
        didSet {
            guard options != oldValue else { return }
            lastResult = nil
        }
    }

    public init(relaunchGate: RelaunchGate? = nil, recentOutputs: RecentOutputsStore? = nil) {
        self.relaunchGate = relaunchGate
        self.recentOutputs = recentOutputs
    }

    public var isWorking: Bool {
        isExporting
    }

    public var estimate: VideoGIFEstimate {
        VideoGIFStudioEngine.estimate(videoSize: videoSize, options: options)
    }

    public var canExport: Bool {
        !isLoading
            && !isExporting
            && sourceURL != nil
            && videoDuration > 0
            && videoSize.width > 0
            && videoSize.height > 0
            && options.endSeconds > options.startSeconds
    }

    public var selectedClipDuration: Double {
        max(0, options.endSeconds - options.startSeconds)
    }

    public func loadVideo(from url: URL) {
        guard !isExporting else { return }
        loadTask?.cancel()
        scrubTask?.cancel()
        cleanupTemporaryExportDir()

        sourceURL = url
        videoDuration = 0
        videoSize = .zero
        sourceByteSize = 0
        previewFrame = nil
        lastResult = nil
        error = nil
        isLoading = true
        statusText = "Inspecting video…"

        loadTask = Task { [weak self] in
            do {
                let probed = try await VideoGIFStudioEngine.probe(url: url)
                guard !Task.isCancelled else { return }
                self?.applyLoadedVideo(probed)
            } catch is CancellationError {
                self?.finishLoadingCancelled()
            } catch {
                self?.finishLoadingFailure(error.localizedDescription)
            }
        }
    }

    public func updateClipStart(_ seconds: Double) {
        guard !isExporting, videoDuration > 0 else { return }
        let span = min(Self.minimumClipSpan, videoDuration * 0.5)
        let maxStart = max(0, videoDuration - span)
        let clampedStart = min(max(seconds.isFinite ? seconds : 0, 0), maxStart)
        var updated = options
        updated.startSeconds = clampedStart
        if updated.endSeconds <= clampedStart + span {
            updated.endSeconds = min(videoDuration, clampedStart + span)
        }
        options = updated
        schedulePreviewScrub(to: clampedStart)
    }

    public func updateClipEnd(_ seconds: Double) {
        guard !isExporting, videoDuration > 0 else { return }
        let span = min(Self.minimumClipSpan, videoDuration * 0.5)
        let minEnd = min(videoDuration, span)
        let clampedEnd = min(max(seconds.isFinite ? seconds : videoDuration, minEnd), videoDuration)
        var updated = options
        updated.endSeconds = clampedEnd
        if updated.startSeconds >= clampedEnd - span {
            updated.startSeconds = max(0, clampedEnd - span)
        }
        options = updated
        schedulePreviewScrub(to: max(0, clampedEnd - 0.05))
    }

    public func selectFullClip() {
        guard !isExporting, videoDuration > 0 else { return }
        var updated = options
        updated.startSeconds = 0
        updated.endSeconds = videoDuration
        options = updated
        schedulePreviewScrub(to: min(videoDuration * 0.1, max(0, videoDuration - 0.05)))
    }

    public func export(to directory: URL) {
        startExport(to: directory, isTemporary: false)
    }

    public func exportToTemporaryDirectory() {
        guard canExport else { return }
        let tempDir = URL.temporaryDirectory.appending(
            path: "filelab-videogif-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        startExport(to: tempDir, isTemporary: true)
    }

    public func clear() {
        guard !isExporting else { return }
        loadTask?.cancel()
        scrubTask?.cancel()
        loadTask = nil
        scrubTask = nil
        cleanupTemporaryExportDir()
        sourceURL = nil
        videoDuration = 0
        videoSize = .zero
        sourceByteSize = 0
        previewFrame = nil
        options = VideoGIFOptions()
        isLoading = false
        exportProgress = 0
        statusText = nil
        lastResult = nil
        error = nil
    }

    public func cancelWork() {
        loadTask?.cancel()
        scrubTask?.cancel()
        exportTask?.cancel()
        loadTask = nil
        scrubTask = nil
        exportTask = nil
        isLoading = false
        isExporting = false
        exportProgress = 0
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
        isLoading = false
        isExporting = false
        exportProgress = 0
        statusText = nil
        cleanupTemporaryExportDir()
    }

    func waitForPendingTasks() async {
        await loadTask?.value
        await scrubTask?.value
        await exportTask?.value
    }

    private func applyLoadedVideo(
        _ probed: (duration: Double, size: CGSize, byteSize: Int64, previewFrame: CGImage?)
    ) {
        videoDuration = probed.duration
        videoSize = probed.size
        sourceByteSize = probed.byteSize
        previewFrame = probed.previewFrame
        var updated = options
        updated.startSeconds = 0
        updated.endSeconds = min(probed.duration, 5.0)
        options = updated
        isLoading = false
        statusText = nil
    }

    private func finishLoadingCancelled() {
        isLoading = false
        statusText = nil
    }

    private func finishLoadingFailure(_ message: String) {
        error = message
        isLoading = false
        statusText = nil
    }

    private func schedulePreviewScrub(to seconds: Double) {
        guard let url = sourceURL, !isExporting else { return }
        scrubTask?.cancel()
        scrubTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(90))
                try Task.checkCancellation()
                let frame = try await VideoGIFStudioEngine.previewFrame(from: url, at: seconds)
                guard !Task.isCancelled else { return }
                if let frame {
                    self?.previewFrame = frame
                }
            } catch {
                return
            }
        }
    }

    private func startExport(to destinationDirectory: URL, isTemporary: Bool) {
        guard canExport, let videoURL = sourceURL else { return }

        exportTask?.cancel()
        scrubTask?.cancel()
        error = nil
        lastResult = nil
        cleanupTemporaryExportDir()
        if isTemporary {
            temporaryExportDir = destinationDirectory
        }

        let currentOptions = options
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        isExporting = true
        exportProgress = 0
        statusText = "Sampling frames…"

        let progressHandler: @Sendable (Double) async -> Void = { [weak self] fraction in
            await MainActor.run {
                self?.updateExportProgress(fraction)
            }
        }

        exportTask = Task { [weak self] in
            defer {
                if let token {
                    gate?.endIndependentWork(token)
                }
            }
            do {
                let result = try await VideoGIFStudioEngine.exportAnimated(
                    from: videoURL,
                    options: currentOptions,
                    outputDirectory: destinationDirectory,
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

    private func updateExportProgress(_ fraction: Double) {
        guard isExporting else { return }
        let clamped = min(max(fraction, 0), 1)
        exportProgress = clamped
        if clamped < 0.90 {
            statusText = "Sampling & encoding frames…"
        } else {
            statusText = "Verifying \(options.format.shortTitle)…"
        }
    }

    private func finishExportSuccess(_ result: VideoGIFResult) {
        lastResult = result
        exportProgress = 1
        isExporting = false
        statusText = nil
        recentOutputs?.record(
            toolID: FileLabTool().id,
            actionTitle: Self.actionTitle,
            outputs: [result.outputURL],
            inputCount: 1,
            bytesSaved: max(0, sourceByteSize - result.byteSize)
        )
    }

    private func finishExportCancelled(isTemporary: Bool) {
        if isTemporary {
            temporaryExportDir = nil
        }
        isExporting = false
        exportProgress = 0
        statusText = nil
    }

    private func finishExportFailure(_ message: String, isTemporary: Bool) {
        if isTemporary {
            temporaryExportDir = nil
        }
        error = message
        isExporting = false
        exportProgress = 0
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

public struct VideoGIFStudioView: View {
    private static let accentColor: Color = .pink

    @Bindable private var model: VideoGIFStudioModel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @State private var isPickingVideo = false
    @State private var isDropTargeted = false
    #if os(macOS)
        @State private var isInspectorPresented = true
        @State private var isPickingOutputFolder = false
    #else
        @State private var isInspectorPresented = false
    #endif

    public init(model: VideoGIFStudioModel) {
        self.model = model
    }

    public var body: some View {
        Group {
            if model.sourceURL == nil {
                emptyDropStage
            } else {
                StudioCanvasInspectorLayout(
                    inspectorTitle: "Loop & Export",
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
            if model.isExporting {
                exportProgressBar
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
            .navigationTitle("Video to GIF / APNG")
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
                    model.export(to: folder)
                }
            }
        #endif
        .onChange(of: model.lastResult) { _, newResult in
            if let result = newResult {
                StudioHaptics.success()
                studioToast?.show("Exported \(result.outputURL.lastPathComponent)")
            }
        }
    }

    private var emptyDropStage: some View {
        VStack {
            Spacer(minLength: 16)
            VStack(spacing: density.sectionSpacing) {
                StudioHeroDropCanvas(
                    title: "Drop a Video to Create a Loop",
                    subtitle:
                        "Turn clips into smooth Animated GIFs or APNGs with boomerang loops and size caps offline.",
                    systemImage: "repeat.circle.fill",
                    tint: Self.accentColor,
                    badges: ["Animated GIF", "APNG", "Boomerang", "GitHub 5 MB", "Offline"],
                    primaryButtonTitle: "Choose Video…",
                    isTargeted: isDropTargeted,
                    onPrimaryAction: { isPickingVideo = true }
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
            previewStage
            clipStatsPillRow

            if let error = model.error {
                errorBanner(error)
            }

            if let result = model.lastResult, !model.isExporting {
                resultBar(result)
            }
        }
        .padding(density.cardPadding)
        #if os(iOS)
            .padding(.bottom, 64)
        #endif
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var sourceToolbarStrip: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "repeat.circle.fill")
                    .foregroundStyle(Self.accentColor)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.sourceURL?.lastPathComponent ?? "Video")
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if model.videoDuration > 0 {
                        Text(sourceMetadataCaption)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
            }

            HStack(spacing: 8) {
                Button("Replace…", systemImage: "film.stack") {
                    StudioHaptics.selection()
                    isPickingVideo = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.isExporting)

                Button("Clear", role: .destructive) {
                    StudioHaptics.selection()
                    model.clear()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.isExporting)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 2)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private var previewStage: some View {
        let shape = RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)
        return ZStack {
            shape.fill(Color(red: 0.08, green: 0.09, blue: 0.11))

            if let frame = model.previewFrame {
                Image(decorative: frame, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .padding(14)
            } else {
                loadingCanvasPlaceholder
            }

            if model.videoDuration > 0 {
                let startText = Self.formatSeconds(model.options.startSeconds)
                let endText = Self.formatSeconds(model.options.endSeconds)
                VStack {
                    HStack {
                        HStack(spacing: 6) {
                            Image(
                                systemName: model.options.boomerang ? "arrow.left.arrow.right" : "repeat"
                            )
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Self.accentColor)
                            .accessibilityHidden(true)
                            Text(model.options.format.shortTitle)
                                .font(.caption.weight(.semibold))
                            Text("• \(startText)–\(endText)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(
                            reduceTransparency
                                ? AnyShapeStyle(BackgroundStyle())
                                : AnyShapeStyle(Material.ultraThinMaterial),
                            in: .capsule
                        )
                        .overlay(
                            Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
                        )
                        Spacer()
                    }
                    Spacer()
                }
                .padding(14)
                .allowsHitTesting(false)
            }

            if model.isExporting {
                VStack(spacing: 10) {
                    ProgressView(value: model.exportProgress)
                        .progressViewStyle(.linear)
                        .frame(maxWidth: 240)
                    Text(
                        "\(model.statusText ?? "Encoding…") \(Int((model.exportProgress * 100).rounded()))%"
                    )
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(.white)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .background(
                    reduceTransparency
                        ? AnyShapeStyle(Color.black.opacity(0.86))
                        : AnyShapeStyle(Material.ultraThinMaterial),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            }
        }
        .frame(maxWidth: .infinity, minHeight: 240, maxHeight: .infinity)
        .clipShape(shape)
        .overlay {
            if isDropTargeted {
                shape
                    .strokeBorder(Self.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [9, 5]))
                    .background(Self.accentColor.opacity(0.10), in: shape)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            } else {
                shape
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private var loadingCanvasPlaceholder: some View {
        VStack(spacing: 10) {
            if model.isLoading {
                ProgressView()
                    .controlSize(.regular)
                Text("Inspecting video…")
                    .font(.subheadline)
                    .foregroundStyle(Color.white.opacity(0.76))
            } else {
                Image(systemName: "film.slash")
                    .font(.title)
                    .foregroundStyle(Color.white.opacity(0.6))
                    .accessibilityHidden(true)
                Text("Preview unavailable for this clip.")
                    .font(.subheadline)
                    .foregroundStyle(Color.white.opacity(0.72))
            }
        }
        .padding(24)
    }

    private var clipStatsPillRow: some View {
        let estimate = model.estimate
        let sizeText = Self.formatByteCount(estimate.estimatedBytes)
        let targetColor: Color
        let targetIcon: String
        let targetSurfaceTint: Color?
        let emphasizeWarning: Bool
        if model.options.sizeTarget == .none {
            targetColor = Self.accentColor
            targetIcon = "internaldrive"
            targetSurfaceTint = nil
            emphasizeWarning = false
        } else if estimate.exceedsTarget {
            targetColor = .red
            targetIcon = "exclamationmark.triangle.fill"
            targetSurfaceTint = .red
            emphasizeWarning = true
        } else {
            targetColor = .green
            targetIcon = "checkmark.circle.fill"
            targetSurfaceTint = .green
            emphasizeWarning = false
        }

        return HStack(spacing: 10) {
            statPill(
                label: "Frames",
                value: model.options.boomerang
                    ? "\(estimate.frameCount) (Boomerang)"
                    : "\(estimate.frameCount)",
                systemImage: "square.stack.3d.up.fill",
                tint: Self.accentColor
            )
            statPill(
                label: "Output px",
                value: estimate.outputWidth > 0
                    ? "\(estimate.outputWidth) × \(estimate.outputHeight)"
                    : "—",
                systemImage: "aspectratio",
                tint: .secondary
            )
            statPill(
                label: "Est. Size",
                value: sizeText,
                systemImage: targetIcon,
                tint: targetColor,
                surfaceTint: targetSurfaceTint,
                emphasizeWarning: emphasizeWarning
            )
        }
    }

    private func statPill(
        label: String,
        value: String,
        systemImage: String,
        tint: Color,
        surfaceTint: Color? = nil,
        emphasizeWarning: Bool = false
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(emphasizeWarning ? Color.red : Color.primary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .studioGlassSurface(cornerRadius: 12, tint: surfaceTint)
        .accessibilityElement(children: .combine)
    }

    private var inspectorForm: some View {
        Form {
            formatAndResolutionSection
            clipRangeAndMotionSection
            sizeCapSection
            exportSection
        }
        .formStyle(.grouped)
        .tint(Self.accentColor)
    }

    private var formatAndResolutionSection: some View {
        let fpsBounds = Double(VideoGIFOptions.fpsRange.lowerBound)...Double(VideoGIFOptions.fpsRange.upperBound)
        return Section("Format & Resolution") {
            Picker("Format", selection: $model.options.format) {
                ForEach(AnimatedExportFormat.allCases) { format in
                    Text(format.shortTitle).tag(format)
                }
            }
            .pickerStyle(.segmented)
            .disabled(model.isExporting)

            Picker("Width Preset", selection: $model.options.widthPreset) {
                ForEach(AnimatedWidthPreset.allCases) { preset in
                    Text(preset.title).tag(preset)
                }
            }
            .disabled(model.isExporting)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Frame Rate")
                        .font(.subheadline)
                    Spacer()
                    Text("\(model.options.fps) fps")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(value: fpsBinding, in: fpsBounds, step: 1)
                    .disabled(model.isExporting)
            }
        }
    }

    private var clipRangeAndMotionSection: some View {
        Section("Clip Range & Motion") {
            if model.videoDuration > 0 {
                let maxDuration = max(0.1, model.videoDuration)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Clip Start")
                            .font(.subheadline)
                        Spacer()
                        Text(Self.formatSeconds(model.options.startSeconds))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: clipStartBinding, in: 0...maxDuration)
                        .disabled(model.isExporting)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Clip End")
                            .font(.subheadline)
                        Spacer()
                        Text(Self.formatSeconds(model.options.endSeconds))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: clipEndBinding, in: 0...maxDuration)
                        .disabled(model.isExporting)
                }

                HStack {
                    Text("Selected Span")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%.1f s", model.selectedClipDuration))
                        .font(.caption.weight(.semibold).monospacedDigit())
                    Button("Full Clip") {
                        StudioHaptics.selection()
                        model.selectFullClip()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.semibold))
                    .disabled(model.isExporting)
                }
            }

            Picker("Speed", selection: $model.options.speedMultiplier) {
                ForEach(VideoGIFOptions.speedOptions, id: \.self) { speed in
                    Text(Self.formatSpeed(speed)).tag(speed)
                }
            }
            .pickerStyle(.segmented)
            .disabled(model.isExporting)

            Toggle(isOn: $model.options.boomerang) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Boomerang Loop")
                    Text("Appends reversed inner frames for a seamless ping-pong loop.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(model.isExporting)

            Toggle("Loop Forever", isOn: $model.options.loopForever)
                .disabled(model.isExporting)
        }
    }

    private var sizeCapSection: some View {
        let estimate = model.estimate
        return Section("Size Cap Meter") {
            Picker("Size Target", selection: $model.options.sizeTarget) {
                ForEach(AnimatedSizeTarget.allCases) { target in
                    Text(target.title).tag(target)
                }
            }
            .disabled(model.isExporting)

            if let maxBytes = model.options.sizeTarget.maxBytes, maxBytes > 0 {
                let ratio = min(1.0, Double(estimate.estimatedBytes) / Double(maxBytes))
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label(
                            estimate.exceedsTarget ? "Above Target Cap" : "Within Target Cap",
                            systemImage: estimate.exceedsTarget
                                ? "exclamationmark.triangle.fill"
                                : "checkmark.circle.fill"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(estimate.exceedsTarget ? .red : .green)
                        Spacer()
                        Text(
                            "\(Self.formatByteCount(estimate.estimatedBytes)) / \(Self.formatByteCount(maxBytes))"
                        )
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                    ProgressView(value: ratio)
                        .tint(estimate.exceedsTarget ? .red : .green)
                    if estimate.exceedsTarget {
                        Text("Lower width, frame rate, or clip length to fit under the cap.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var exportSection: some View {
        Section("Export") {
            Button {
                StudioHaptics.lightImpact()
                #if os(macOS)
                    isPickingOutputFolder = true
                #else
                    isInspectorPresented = false
                    model.exportToTemporaryDirectory()
                #endif
            } label: {
                Label("Export Animated File…", systemImage: "square.and.arrow.down")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.return, modifiers: .command)
            #if os(macOS)
                .help("Export animated file (⌘↩)")
            #endif
            .disabled(!model.canExport)
        }
    }

    private var exportProgressBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text(model.statusText ?? "Exporting animated file…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(Int((model.exportProgress * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Button("Cancel", role: .cancel) { model.cancelWork() }
                    .keyboardShortcut(.cancelAction)
            }
            ProgressView(value: model.exportProgress)
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.subheadline)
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
            .accessibilityLabel("Dismiss error")
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 2)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .red)
    }

    private func resultBar(_ result: VideoGIFResult) -> some View {
        let width = Int(result.pixelSize.width.rounded())
        let height = Int(result.pixelSize.height.rounded())
        let sizeText = Self.formatByteCount(result.byteSize)
        return StudioResultBar(
            title: result.outputURL.lastPathComponent,
            subtitle: "\(width) × \(height) px • \(result.frameCount) frames • \(sizeText)",
            tint: .green,
            outputURLs: [result.outputURL]
        ) {
            #if os(macOS)
                Button("Reveal in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([result.outputURL])
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                ShareLink(item: result.outputURL) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            #else
                ShareLink(item: result.outputURL) {
                    Label("Share Animated File", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            #endif
        }
    }

    private var sourceMetadataCaption: String {
        let width = Int(model.videoSize.width.rounded())
        let height = Int(model.videoSize.height.rounded())
        var parts = [
            Self.formatSeconds(model.videoDuration),
            "\(width)×\(height)",
        ]
        if model.sourceByteSize > 0 {
            parts.append(Self.formatByteCount(model.sourceByteSize))
        }
        return parts.joined(separator: " • ")
    }

    private var fpsBinding: Binding<Double> {
        Binding(
            get: { Double(model.options.fps) },
            set: { model.options.fps = Int($0.rounded()) }
        )
    }

    private var clipStartBinding: Binding<Double> {
        Binding(
            get: { model.options.startSeconds },
            set: { model.updateClipStart($0) }
        )
    }

    private var clipEndBinding: Binding<Double> {
        Binding(
            get: { model.options.endSeconds },
            set: { model.updateClipEnd($0) }
        )
    }

    private static func formatSeconds(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "00:00.0" }
        let minutes = Int(seconds) / 60
        let remaining = seconds - Double(minutes * 60)
        return String(format: "%02d:%04.1f", minutes, remaining)
    }

    private static func formatSpeed(_ speed: Double) -> String {
        if abs(speed - speed.rounded()) < 0.01 {
            return "\(Int(speed.rounded()))×"
        }
        return String(format: "%.1f×", speed)
    }

    private static func formatByteCount(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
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
