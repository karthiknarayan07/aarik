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
public final class VideoTrimStudioModel {
    private static let actionTitle = "Video Trim & Split"

    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var scrubTask: Task<Void, Never>?
    @ObservationIgnored private var exportTask: Task<Void, Never>?
    @ObservationIgnored private var temporaryExportDir: URL?
    private var pendingSourceURL: URL?

    public private(set) var probe: VideoTrimProbe?
    public private(set) var filmstrip: [CGImage] = []
    public private(set) var previewFrame: CGImage?
    public var trimRange = VideoTrimRange(startSeconds: 0, endSeconds: 0)
    public var playheadSeconds: Double = 0
    public var exportMode: VideoTrimExportMode = .losslessPassthrough
    public private(set) var isLoading = false
    public private(set) var isLoadingFrame = false
    public private(set) var isExporting = false
    public private(set) var exportProgress: Double = 0
    public private(set) var statusText: String?
    public private(set) var lastResult: VideoTrimResult?
    public var error: String?

    public init(relaunchGate: RelaunchGate? = nil, recentOutputs: RecentOutputsStore? = nil) {
        self.relaunchGate = relaunchGate
        self.recentOutputs = recentOutputs
    }

    public var sourceURL: URL? {
        probe?.url ?? pendingSourceURL
    }

    public var canExport: Bool {
        !isExporting && !isLoading && probe != nil && trimRange.durationSeconds >= 0.05
    }

    public var canSplitAtPlayhead: Bool {
        guard !isExporting, !isLoading, let probe else { return false }
        return playheadSeconds >= 0.1 && (probe.durationSeconds - playheadSeconds) >= 0.1
    }

    public var isRangeModified: Bool {
        guard let probe else { return false }
        return trimRange.startSeconds > 0.01 || abs(trimRange.endSeconds - probe.durationSeconds) > 0.01
    }

    public var estimatedOutputBytes: Int64 {
        guard let probe else { return 0 }
        return VideoTrimRange.estimatedByteSize(
            totalBytes: probe.byteSize,
            totalDuration: probe.durationSeconds,
            rangeDuration: trimRange.durationSeconds
        )
    }

    public var activePreviewFrame: CGImage? {
        if let previewFrame {
            return previewFrame
        }
        guard !filmstrip.isEmpty, let probe, probe.durationSeconds > 0 else {
            return nil
        }
        let fraction = min(max(playheadSeconds / probe.durationSeconds, 0), 1)
        let index = min(filmstrip.count - 1, Int((fraction * Double(filmstrip.count)).rounded(.down)))
        return filmstrip[index]
    }

    public func loadVideo(from url: URL) {
        guard !isExporting else { return }
        loadTask?.cancel()
        scrubTask?.cancel()
        cleanupTemporaryExportDir()

        pendingSourceURL = url
        probe = nil
        filmstrip = []
        previewFrame = nil
        trimRange = VideoTrimRange(startSeconds: 0, endSeconds: 0)
        playheadSeconds = 0
        lastResult = nil
        error = nil
        isLoading = true
        isLoadingFrame = false

        loadTask = Task { [weak self] in
            do {
                let probed = try await VideoTrimStudioEngine.probe(url: url)
                guard !Task.isCancelled, let self else { return }
                self.probe = probed
                self.trimRange = VideoTrimRange.clamped(
                    start: 0,
                    end: probed.durationSeconds,
                    totalDuration: probed.durationSeconds
                )
                self.playheadSeconds = 0

                async let framesTask = VideoTrimStudioEngine.generateFilmstrip(
                    url: url,
                    frameCount: 10,
                    maxHeight: 120
                )
                async let initialFrameTask = VideoTrimStudioEngine.previewFrame(
                    url: url,
                    atSeconds: 0,
                    maxHeight: 720
                )

                let loadedFrames = (try? await framesTask) ?? []
                let loadedPreview = try? await initialFrameTask
                guard !Task.isCancelled else { return }
                self.filmstrip = loadedFrames
                self.previewFrame = loadedPreview ?? loadedFrames.first
                self.isLoading = false
            } catch is CancellationError {
                self?.isLoading = false
            } catch {
                self?.pendingSourceURL = nil
                self?.error = error.localizedDescription
                self?.isLoading = false
            }
        }
    }

    public func seekPlayhead(to seconds: Double, fetchFrame: Bool = true) {
        guard !isExporting, let probe else { return }
        let clamped = min(max(seconds.isFinite ? seconds : 0, 0), max(0, probe.durationSeconds))
        playheadSeconds = clamped
        if fetchFrame {
            schedulePreviewFetch(for: probe.url, at: clamped)
        }
    }

    public func setStart(_ seconds: Double) {
        guard !isExporting, let probe else { return }
        let total = probe.durationSeconds
        let minLength = min(0.25, total)
        let finite = seconds.isFinite ? seconds : 0
        let maxStart = max(0, trimRange.endSeconds - minLength)
        let clampedStart = min(max(finite, 0), maxStart)
        trimRange = VideoTrimRange(startSeconds: clampedStart, endSeconds: trimRange.endSeconds)
        lastResult = nil
        if playheadSeconds < clampedStart {
            playheadSeconds = clampedStart
        }
    }

    public func setEnd(_ seconds: Double) {
        guard !isExporting, let probe else { return }
        let total = probe.durationSeconds
        let minLength = min(0.25, total)
        let finite = seconds.isFinite ? seconds : total
        let minEnd = min(total, trimRange.startSeconds + minLength)
        let clampedEnd = min(max(finite, minEnd), total)
        trimRange = VideoTrimRange(startSeconds: trimRange.startSeconds, endSeconds: clampedEnd)
        lastResult = nil
        if playheadSeconds > clampedEnd {
            playheadSeconds = clampedEnd
        }
    }

    public func setStartToPlayhead() {
        setStart(playheadSeconds)
    }

    public func setEndToPlayhead() {
        setEnd(playheadSeconds)
    }

    public func resetRange() {
        guard !isExporting, let probe else { return }
        trimRange = VideoTrimRange.clamped(
            start: 0,
            end: probe.durationSeconds,
            totalDuration: probe.durationSeconds
        )
        playheadSeconds = 0
        lastResult = nil
        schedulePreviewFetch(for: probe.url, at: 0)
    }

    public func trimAndExport(to directory: URL) {
        startTrimExport(to: directory, isTemporary: false)
    }

    public func trimAndExportToTemporaryDirectory() {
        guard canExport else { return }
        let tempDir = URL.temporaryDirectory.appending(
            path: "filelab-trim-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        startTrimExport(to: tempDir, isTemporary: true)
    }

    public func splitAtPlayhead(to directory: URL) {
        startSplitExport(to: directory, isTemporary: false)
    }

    public func splitAtPlayheadToTemporaryDirectory() {
        guard canSplitAtPlayhead else { return }
        let tempDir = URL.temporaryDirectory.appending(
            path: "filelab-split-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        startSplitExport(to: tempDir, isTemporary: true)
    }

    public func clear() {
        guard !isExporting else { return }
        loadTask?.cancel()
        scrubTask?.cancel()
        loadTask = nil
        scrubTask = nil
        cleanupTemporaryExportDir()
        pendingSourceURL = nil
        probe = nil
        filmstrip = []
        previewFrame = nil
        trimRange = VideoTrimRange(startSeconds: 0, endSeconds: 0)
        playheadSeconds = 0
        lastResult = nil
        isLoading = false
        isLoadingFrame = false
        exportProgress = 0
        statusText = nil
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
        isLoadingFrame = false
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
        isLoadingFrame = false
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

    func configureForTesting(probe: VideoTrimProbe) {
        self.pendingSourceURL = probe.url
        self.probe = probe
        self.trimRange = VideoTrimRange.clamped(
            start: 0,
            end: probe.durationSeconds,
            totalDuration: probe.durationSeconds
        )
        self.playheadSeconds = 0
        self.lastResult = nil
        self.error = nil
        self.isLoading = false
    }

    private func schedulePreviewFetch(for url: URL, at seconds: Double) {
        scrubTask?.cancel()
        isLoadingFrame = true

        scrubTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(45))
                try Task.checkCancellation()
                let frame = try await VideoTrimStudioEngine.previewFrame(
                    url: url,
                    atSeconds: seconds,
                    maxHeight: 720
                )
                guard !Task.isCancelled else { return }
                self?.previewFrame = frame
                self?.isLoadingFrame = false
            } catch is CancellationError {
                self?.isLoadingFrame = false
            } catch {
                self?.isLoadingFrame = false
            }
        }
    }

    private func startTrimExport(to destinationDirectory: URL, isTemporary: Bool) {
        guard canExport, let probe else { return }

        exportTask?.cancel()
        error = nil
        lastResult = nil
        cleanupTemporaryExportDir()
        if isTemporary {
            temporaryExportDir = destinationDirectory
        }

        let sourceURL = probe.url
        let currentRange = trimRange
        let currentMode = exportMode
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        isExporting = true
        exportProgress = 0
        statusText =
            currentMode == .losslessPassthrough
            ? "Cutting clip losslessly…"
            : "Encoding frame-accurate clip…"

        let progressHandler: @Sendable (Double) async -> Void = { [weak self] fraction in
            await MainActor.run {
                self?.updateExportProgress(fraction, isSplit: false)
            }
        }

        exportTask = Task { [weak self] in
            defer {
                if let token {
                    gate?.endIndependentWork(token)
                }
            }
            do {
                let result = try await VideoTrimStudioEngine.trim(
                    url: sourceURL,
                    range: currentRange,
                    mode: currentMode,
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

    private func startSplitExport(to destinationDirectory: URL, isTemporary: Bool) {
        guard canSplitAtPlayhead, let probe else { return }

        exportTask?.cancel()
        error = nil
        lastResult = nil
        cleanupTemporaryExportDir()
        if isTemporary {
            temporaryExportDir = destinationDirectory
        }

        let sourceURL = probe.url
        let splitPoint = playheadSeconds
        let currentMode = exportMode
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        isExporting = true
        exportProgress = 0
        statusText = "Exporting Part 1 of 2…"

        let progressHandler: @Sendable (Double) async -> Void = { [weak self] fraction in
            await MainActor.run {
                self?.updateExportProgress(fraction, isSplit: true)
            }
        }

        exportTask = Task { [weak self] in
            defer {
                if let token {
                    gate?.endIndependentWork(token)
                }
            }
            do {
                let result = try await VideoTrimStudioEngine.splitAt(
                    url: sourceURL,
                    splitSeconds: splitPoint,
                    mode: currentMode,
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

    private func updateExportProgress(_ fraction: Double, isSplit: Bool) {
        guard isExporting else { return }
        let clamped = min(max(fraction, 0), 1)
        exportProgress = clamped
        if isSplit {
            if clamped < 0.49 {
                statusText = "Exporting Part 1 of 2…"
            } else if clamped < 0.96 {
                statusText = "Exporting Part 2 of 2…"
            } else {
                statusText = "Verifying split clips…"
            }
        } else if clamped < 0.94 {
            statusText =
                exportMode == .losslessPassthrough
                ? "Cutting clip losslessly…"
                : "Encoding frame-accurate clip…"
        } else {
            statusText = "Verifying trimmed clip…"
        }
    }

    private func finishExportSuccess(_ result: VideoTrimResult) {
        lastResult = result
        exportProgress = 1
        isExporting = false
        statusText = nil
        recentOutputs?.record(
            toolID: FileLabTool().id,
            actionTitle: Self.actionTitle,
            outputs: result.outputURLs,
            inputCount: 1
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

public struct VideoTrimStudioView: View {
    private enum PendingFolderAction {
        case trim
        case split
    }

    private static let accentColor: Color = .indigo
    private static let filmstripSpace = "videoTrimFilmstripSpace"

    @Bindable private var model: VideoTrimStudioModel
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @State private var isImportingVideo = false
    @State private var isSavingCopy = false
    @State private var isTargeted = false
    @State private var inDragStartSeconds: Double?
    @State private var outDragStartSeconds: Double?
    #if os(macOS)
        @State private var isInspectorPresented = true
        @State private var isPickingOutputFolder = false
        @State private var pendingFolderAction: PendingFolderAction = .trim
    #else
        @State private var isInspectorPresented = false
    #endif

    public init(model: VideoTrimStudioModel) {
        self.model = model
    }

    private var exportDocumentContentType: UTType {
        guard let firstURL = model.lastResult?.outputURLs.first else {
            return .mpeg4Movie
        }
        return switch firstURL.pathExtension.lowercased() {
        case "mov": .quickTimeMovie
        default: .mpeg4Movie
        }
    }

    public var body: some View {
        Group {
            if model.sourceURL == nil {
                emptyDropStage
            } else {
                StudioCanvasInspectorLayout(
                    inspectorTitle: "Trim & Split",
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
            .navigationTitle("Video Trim & Split")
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
                    switch pendingFolderAction {
                    case .trim:
                        model.trimAndExport(to: folder)
                    case .split:
                        model.splitAtPlayhead(to: folder)
                    }
                }
            }
        #endif
        .fileExporter(
            isPresented: $isSavingCopy,
            document: VideoTrimExportDocument(url: model.lastResult?.outputURLs.first),
            contentType: exportDocumentContentType,
            defaultFilename: model.lastResult?.outputURLs.first?.deletingPathExtension().lastPathComponent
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
                    model.error = "Could not save clip: \(error.localizedDescription)"
                }
            }
        }
        .onChange(of: model.lastResult) { _, newResult in
            guard let result = newResult else { return }
            StudioHaptics.success()
            let message: String
            if result.outputURLs.count == 1, let first = result.outputURLs.first {
                message = "Exported \(first.lastPathComponent)"
            } else {
                message = "Split into \(result.outputURLs.count) clips"
            }
            studioToast?.show(
                message,
                systemImage: "checkmark.circle.fill",
                tint: .green
            )
        }
    }

    private var emptyDropStage: some View {
        VStack {
            Spacer(minLength: 16)
            VStack(spacing: density.sectionSpacing) {
                StudioHeroDropCanvas(
                    title: "Drop a Video to Trim & Split",
                    subtitle:
                        "Cut clips instantly without re-encoding, or split any recording cleanly at the playhead.",
                    systemImage: "scissors",
                    tint: Self.accentColor,
                    badges: ["Lossless Cut", "Zero Re-Encode", "Filmstrip", "Split at Playhead"],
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
            previewStage

            if let probe = model.probe {
                filmstripScrubberCard(probe: probe)
                metricsCapsuleBar
            }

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
            if let probe = model.probe {
                HStack(spacing: 8) {
                    Image(systemName: "film")
                        .foregroundStyle(Self.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(probe.fileName)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(sourceInfoCaption(probe))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                }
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
                .disabled(model.isExporting)

                Button("Clear", role: .destructive) {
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

    private var stageBackdropGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.06, green: 0.07, blue: 0.11),
                Color(red: 0.09, green: 0.10, blue: 0.16),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var previewStage: some View {
        let shape = RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)
        let isInsideRange =
            model.playheadSeconds >= model.trimRange.startSeconds - 0.02
            && model.playheadSeconds <= model.trimRange.endSeconds + 0.02

        return ZStack {
            shape
                .fill(stageBackdropGradient)

            if let frame = model.activePreviewFrame {
                Image(decorative: frame, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .padding(14)
                    .opacity(isInsideRange ? 1.0 : 0.65)
            } else {
                loadingCanvasPlaceholder
            }

            if let probe = model.probe {
                VStack {
                    HStack {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(isInsideRange ? Self.accentColor : Color.orange)
                                .frame(width: 7, height: 7)
                            Text(VideoTrimRange.formatTimecode(model.playheadSeconds))
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.white)
                            Text(isInsideRange ? "• Kept" : "• Outside Trim")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.white.opacity(0.78))
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: .capsule)
                        .overlay(
                            Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
                        )
                        Spacer()

                        if model.isLoadingFrame {
                            ProgressView()
                                .controlSize(.small)
                                .padding(7)
                                .background(.regularMaterial, in: .circle)
                        }
                    }
                    Spacer()
                    transportOverlay(probe: probe)
                }
                .padding(14)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 240, maxHeight: .infinity)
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

    private func transportOverlay(probe: VideoTrimProbe) -> some View {
        HStack(spacing: 6) {
            transportButton(systemImage: "backward.end.fill", label: "Jump to In") {
                StudioHaptics.selection()
                model.seekPlayhead(to: model.trimRange.startSeconds)
            }
            transportButton(systemImage: "gobackward", label: "Step back 0.25 seconds") {
                StudioHaptics.selection()
                model.seekPlayhead(to: max(0, model.playheadSeconds - 0.25))
            }
            transportButton(systemImage: "goforward", label: "Step forward 0.25 seconds") {
                StudioHaptics.selection()
                model.seekPlayhead(to: min(probe.durationSeconds, model.playheadSeconds + 0.25))
            }
            transportButton(systemImage: "forward.end.fill", label: "Jump to Out") {
                StudioHaptics.selection()
                model.seekPlayhead(to: model.trimRange.endSeconds)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: .capsule)
        .overlay(
            Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
        )
    }

    private func transportButton(
        systemImage: String,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.isExporting)
        .help(label)
        .accessibilityLabel(label)
    }

    private var loadingCanvasPlaceholder: some View {
        VStack(spacing: 10) {
            if model.isLoading {
                ProgressView()
                    .controlSize(.regular)
                    .tint(.white)
                Text("Analyzing video & building filmstrip…")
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

    private func filmstripScrubberCard(probe: VideoTrimProbe) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Filmstrip Timeline", systemImage: "film.stack")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Drag handles to trim • Drag track to scrub playhead")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            filmstripTimeline(totalDuration: probe.durationSeconds)
                .frame(height: 64)
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 4)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private func filmstripTimeline(totalDuration: Double) -> some View {
        GeometryReader { geometry in
            let handleWidth: CGFloat = 18
            let trackInset = handleWidth
            let trackWidth = max(1, geometry.size.width - trackInset * 2)
            let safeDuration = max(0.001, totalDuration)
            let startFraction = CGFloat(min(max(model.trimRange.startSeconds / safeDuration, 0), 1))
            let endFraction = CGFloat(min(max(model.trimRange.endSeconds / safeDuration, 0), 1))
            let playheadFraction = CGFloat(min(max(model.playheadSeconds / safeDuration, 0), 1))

            let startX = trackInset + startFraction * trackWidth
            let endX = trackInset + endFraction * trackWidth
            let playheadX = trackInset + playheadFraction * trackWidth
            let trackHeight: CGFloat = 56
            let centerY = geometry.size.height / 2
            let leftExcludedWidth = max(0, startX - trackInset)
            let rightExcludedWidth = max(0, (trackInset + trackWidth) - endX)
            let selectedWidth = max(0, endX - startX)

            ZStack(alignment: .topLeading) {
                // Filmstrip frames strip
                filmstripFramesStrip(width: trackWidth, height: trackHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .position(x: trackInset + trackWidth / 2, y: centerY)

                // Left excluded dimmed region
                if leftExcludedWidth > 0 {
                    Rectangle()
                        .fill(Color.black.opacity(0.64))
                        .frame(width: leftExcludedWidth, height: trackHeight)
                        .position(x: trackInset + leftExcludedWidth / 2, y: centerY)
                        .allowsHitTesting(false)
                }

                // Right excluded dimmed region
                if rightExcludedWidth > 0 {
                    Rectangle()
                        .fill(Color.black.opacity(0.64))
                        .frame(width: rightExcludedWidth, height: trackHeight)
                        .position(x: endX + rightExcludedWidth / 2, y: centerY)
                        .allowsHitTesting(false)
                }

                // Interactive playhead scrub hit surface
                Rectangle()
                    .fill(Color.white.opacity(0.001))
                    .frame(width: trackWidth, height: trackHeight)
                    .position(x: trackInset + trackWidth / 2, y: centerY)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.filmstripSpace))
                            .onChanged { value in
                                guard !model.isExporting, trackWidth > 1 else { return }
                                let clampedX = min(max(value.location.x - trackInset, 0), trackWidth)
                                let targetSeconds = Double(clampedX / trackWidth) * totalDuration
                                model.seekPlayhead(to: targetSeconds)
                            }
                    )

                // Active trim top and bottom rails
                if selectedWidth > 0 {
                    Rectangle()
                        .fill(Self.accentColor)
                        .frame(width: selectedWidth, height: 3.5)
                        .position(x: startX + selectedWidth / 2, y: centerY - trackHeight / 2 + 1.75)
                        .allowsHitTesting(false)

                    Rectangle()
                        .fill(Self.accentColor)
                        .frame(width: selectedWidth, height: 3.5)
                        .position(x: startX + selectedWidth / 2, y: centerY + trackHeight / 2 - 1.75)
                        .allowsHitTesting(false)
                }

                // Playhead needle
                VStack(spacing: 0) {
                    Capsule()
                        .fill(Color.white)
                        .frame(width: 9, height: 5)
                    Rectangle()
                        .fill(Color.white)
                        .frame(width: 2.5, height: trackHeight + 2)
                }
                .shadow(color: .black.opacity(0.75), radius: 2, y: 1)
                .position(x: playheadX, y: centerY - 1)
                .allowsHitTesting(false)

                // Left In trim handle
                trimHandle(isLeading: true, width: handleWidth, height: trackHeight + 4)
                    .position(x: startX - handleWidth / 2, y: centerY)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.filmstripSpace))
                            .onChanged { value in
                                guard !model.isExporting, trackWidth > 1 else { return }
                                let anchor: Double
                                if let existing = inDragStartSeconds {
                                    anchor = existing
                                } else {
                                    anchor = model.trimRange.startSeconds
                                    inDragStartSeconds = anchor
                                    StudioHaptics.selection()
                                }
                                let deltaSeconds = Double(value.translation.width / trackWidth) * totalDuration
                                model.setStart(anchor + deltaSeconds)
                                model.seekPlayhead(to: model.trimRange.startSeconds)
                            }
                            .onEnded { _ in
                                inDragStartSeconds = nil
                            }
                    )
                    .accessibilityLabel("Trim start handle")
                    .accessibilityValue(VideoTrimRange.formatTimecode(model.trimRange.startSeconds))

                // Right Out trim handle
                trimHandle(isLeading: false, width: handleWidth, height: trackHeight + 4)
                    .position(x: endX + handleWidth / 2, y: centerY)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.filmstripSpace))
                            .onChanged { value in
                                guard !model.isExporting, trackWidth > 1 else { return }
                                let anchor: Double
                                if let existing = outDragStartSeconds {
                                    anchor = existing
                                } else {
                                    anchor = model.trimRange.endSeconds
                                    outDragStartSeconds = anchor
                                    StudioHaptics.selection()
                                }
                                let deltaSeconds = Double(value.translation.width / trackWidth) * totalDuration
                                model.setEnd(anchor + deltaSeconds)
                                model.seekPlayhead(to: model.trimRange.endSeconds)
                            }
                            .onEnded { _ in
                                outDragStartSeconds = nil
                            }
                    )
                    .accessibilityLabel("Trim end handle")
                    .accessibilityValue(VideoTrimRange.formatTimecode(model.trimRange.endSeconds))
            }
            .coordinateSpace(.named(Self.filmstripSpace))
        }
    }

    @ViewBuilder
    private func filmstripFramesStrip(width: CGFloat, height: CGFloat) -> some View {
        if model.filmstrip.isEmpty {
            Rectangle()
                .fill(Color.secondary.opacity(0.18))
                .frame(width: width, height: height)
        } else {
            let tileWidth = width / CGFloat(model.filmstrip.count)
            HStack(spacing: 0) {
                ForEach(Array(model.filmstrip.enumerated()), id: \.offset) { _, frame in
                    Image(decorative: frame, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: tileWidth, height: height)
                        .clipped()
                }
            }
            .frame(width: width, height: height)
        }
    }

    private func trimHandle(isLeading: Bool, width: CGFloat, height: CGFloat) -> some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: isLeading ? 7 : 2,
            bottomLeadingRadius: isLeading ? 7 : 2,
            bottomTrailingRadius: isLeading ? 2 : 7,
            topTrailingRadius: isLeading ? 2 : 7,
            style: .continuous
        )
        return ZStack {
            shape
                .fill(Self.accentColor)
            Image(systemName: isLeading ? "chevron.compact.left" : "chevron.compact.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
        }
        .frame(width: width, height: height)
        .shadow(color: .black.opacity(0.32), radius: 2, y: 1)
        .contentShape(Rectangle())
    }

    private var metricsCapsuleBar: some View {
        let estSize = ByteCountFormatter.string(
            fromByteCount: model.estimatedOutputBytes,
            countStyle: .file
        )
        return HStack(spacing: 12) {
            metricPill(label: "In", value: VideoTrimRange.formatTimecode(model.trimRange.startSeconds))
            Divider().frame(height: 18)
            metricPill(label: "Out", value: VideoTrimRange.formatTimecode(model.trimRange.endSeconds))
            Divider().frame(height: 18)
            metricPill(label: "Duration", value: VideoTrimRange.formatTimecode(model.trimRange.durationSeconds))
            Divider().frame(height: 18)
            metricPill(label: "Est. Size", value: estSize)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, 8)
        .studioGlassSurface(cornerRadius: 999)
    }

    private func metricPill(label: String, value: String) -> some View {
        VStack(spacing: 1) {
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private var inspectorForm: some View {
        Form {
            exportModeSection
            trimPointsSection
            exportActionsSection
        }
        .formStyle(.grouped)
        .tint(Self.accentColor)
    }

    private var exportModeSection: some View {
        Section("Export Mode") {
            Picker("Mode", selection: $model.exportMode) {
                ForEach(VideoTrimExportMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .disabled(model.isExporting)

            Text(model.exportMode.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var trimPointsSection: some View {
        Section("Trim Points") {
            LabeledContent("Playhead") {
                Text(VideoTrimRange.formatTimecode(model.playheadSeconds))
                    .font(.subheadline.weight(.medium).monospacedDigit())
            }

            LabeledContent("In Point") {
                Text(VideoTrimRange.formatTimecode(model.trimRange.startSeconds))
                    .font(.subheadline.weight(.medium).monospacedDigit())
            }

            LabeledContent("Out Point") {
                Text(VideoTrimRange.formatTimecode(model.trimRange.endSeconds))
                    .font(.subheadline.weight(.medium).monospacedDigit())
            }

            HStack(spacing: 8) {
                Button("Set In Here", systemImage: "arrow.right.to.line") {
                    StudioHaptics.selection()
                    model.setStartToPlayhead()
                    studioToast?.show(
                        "In point set to \(VideoTrimRange.formatTimecode(model.trimRange.startSeconds))",
                        systemImage: "arrow.right.to.line",
                        tint: Self.accentColor
                    )
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity)
                .disabled(model.isExporting || model.probe == nil)

                Button("Set Out Here", systemImage: "arrow.left.to.line") {
                    StudioHaptics.selection()
                    model.setEndToPlayhead()
                    studioToast?.show(
                        "Out point set to \(VideoTrimRange.formatTimecode(model.trimRange.endSeconds))",
                        systemImage: "arrow.left.to.line",
                        tint: Self.accentColor
                    )
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity)
                .disabled(model.isExporting || model.probe == nil)
            }

            Button("Reset Trim", systemImage: "arrow.counterclockwise") {
                StudioHaptics.selection()
                model.resetRange()
                studioToast?.show("Trim reset", systemImage: "arrow.counterclockwise", tint: Self.accentColor)
            }
            .buttonStyle(.bordered)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .disabled(model.isExporting || !model.isRangeModified)
        }
    }

    private var exportActionsSection: some View {
        Section("Export & Split") {
            if model.isExporting {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(model.statusText ?? "Exporting clip…")
                            .font(.caption.weight(.medium))
                        Spacer()
                        Text("\(Int((model.exportProgress * 100).rounded()))%")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: model.exportProgress)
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
                    pendingFolderAction = .trim
                    isPickingOutputFolder = true
                #else
                    isInspectorPresented = false
                    model.trimAndExportToTemporaryDirectory()
                #endif
            } label: {
                Label("Trim & Save Copy…", systemImage: "scissors")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!model.canExport)

            Button {
                StudioHaptics.lightImpact()
                #if os(macOS)
                    pendingFolderAction = .split
                    isPickingOutputFolder = true
                #else
                    isInspectorPresented = false
                    model.splitAtPlayheadToTemporaryDirectory()
                #endif
            } label: {
                Label("Split Into 2 Clips at Playhead…", systemImage: "rectangle.split.2x1")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(!model.canSplitAtPlayhead)

            if let probe = model.probe {
                let part1 = VideoTrimRange.formatTimecode(model.playheadSeconds)
                let part2 = VideoTrimRange.formatTimecode(max(0, probe.durationSeconds - model.playheadSeconds))
                Text(
                    model.canSplitAtPlayhead
                        ? "Part 1: \(part1) • Part 2: \(part2). Originals are never modified."
                        : "Move the playhead away from the edges to split into two clips."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var workingProgressBar: some View {
        let percent = Int((model.exportProgress * 100).rounded())
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text(model.statusText ?? "Exporting clip…")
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
            ProgressView(value: model.exportProgress)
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

    private func resultBar(_ result: VideoTrimResult) -> some View {
        let sizeString = ByteCountFormatter.string(
            fromByteCount: result.totalOutputBytes,
            countStyle: .file
        )
        let title: String
        if result.outputURLs.count == 1, let first = result.outputURLs.first {
            title = first.lastPathComponent
        } else {
            title = "Split into \(result.outputURLs.count) clips"
        }

        return StudioResultBar(
            title: title,
            subtitle: "\(result.mode.title) • \(sizeString)",
            tint: .green,
            outputURLs: result.outputURLs
        ) {
            #if os(macOS)
                Button("Reveal in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting(result.outputURLs)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                if result.outputURLs.count == 1 {
                    Button("Save Copy…", systemImage: "square.and.arrow.down") {
                        StudioHaptics.selection()
                        isSavingCopy = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                ShareLink(items: result.outputURLs) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            #else
                if result.outputURLs.count == 1 {
                    Button("Save…", systemImage: "square.and.arrow.down") {
                        StudioHaptics.selection()
                        isSavingCopy = true
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    ShareLink(items: result.outputURLs) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    ShareLink(items: result.outputURLs) {
                        Label("Share Clips", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            #endif
        }
    }

    private func sourceInfoCaption(_ probe: VideoTrimProbe) -> String {
        let width = Int(probe.pixelSize.width.rounded())
        let height = Int(probe.pixelSize.height.rounded())
        var parts = [
            VideoTrimRange.formatTimecode(probe.durationSeconds),
            "\(width) × \(height)",
        ]
        if probe.nominalFrameRate.isFinite, probe.nominalFrameRate > 0 {
            let formattedFPS: String
            if abs(probe.nominalFrameRate - probe.nominalFrameRate.rounded()) < 0.05 {
                formattedFPS = "\(Int(probe.nominalFrameRate.rounded())) fps"
            } else {
                formattedFPS = String(format: "%.2f fps", probe.nominalFrameRate)
            }
            parts.append(formattedFPS)
        }
        if probe.byteSize > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: probe.byteSize, countStyle: .file))
        }
        return parts.joined(separator: " • ")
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

private struct VideoTrimExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.mpeg4Movie, .quickTimeMovie, .movie] }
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
