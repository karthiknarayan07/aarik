import AppCore
import AppKit
import AppUI
import FileLabTool
import Foundation
import MediaEngine
import MetadataTool
import Observation
import PDFTool
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Floating Controller & Panel

/// Borderless, zero-window floating HUD for 1-click file actions from the menu bar or Finder.
@MainActor
final class InstantActionHUDController: NSObject, NSWindowDelegate {
    private static let panelSize = NSSize(width: 396, height: 336)

    private let shell: MacShell
    private let model: InstantActionHUDModel
    private var panel: OverlayPanel?

    init(shell: MacShell) {
        self.shell = shell
        self.model = InstantActionHUDModel(shell: shell)
        super.init()
    }

    var isVisible: Bool { panel?.isVisible == true }

    /// Loads `urls` directly into the mini HUD and presents it without opening `MainWindow`.
    func present(with urls: [URL]) {
        if !model.isRunning {
            model.loadFiles(urls)
        }
        show()
    }

    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        let hudPanel = makeOrReusePanel()
        if hudPanel.contentView == nil {
            hudPanel.contentView = makeHostingView()
        }
        positionPanel(hudPanel)
        hudPanel.invalidateShadow()
        hudPanel.orderFrontRegardless()
        hudPanel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        if model.isRunning {
            model.cancel()
        }
        if model.completion != nil {
            model.reset()
        }
        panel.orderOut(nil)
        panel.contentView = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        guard !model.isRunning, !model.isPickingFiles, panel?.attachedSheet == nil else { return }
        hide()
    }

    func windowWillClose(_ notification: Notification) {
        if model.isRunning {
            model.cancel()
        }
        panel?.contentView = nil
    }

    private func makeOrReusePanel() -> OverlayPanel {
        if let panel {
            return panel
        }
        let newPanel = OverlayPanel.makeHUDPanel(size: Self.panelSize)
        newPanel.delegate = self
        newPanel.dismissOnSpaceOrScreenChange = true
        newPanel.dismissOnClickOutside = true
        newPanel.shouldDismissOnOutsideClick = { [weak self] in
            guard let self else { return false }
            return !self.model.isRunning && !self.model.isPickingFiles
        }
        newPanel.onCancel = { [weak self] in
            guard let self else { return }
            if self.model.isRunning {
                self.model.cancel()
            } else {
                self.hide()
            }
        }
        panel = newPanel
        return newPanel
    }

    private func makeHostingView() -> NSHostingView<InstantActionHUDHostView> {
        let hostingView = NSHostingView(
            rootView: InstantActionHUDHostView(
                shell: shell,
                model: model,
                onDismiss: { [weak self] in self?.hide() },
                onRefocus: { [weak self] in self?.refocusPanelIfVisible() }
            )
        )
        hostingView.frame = NSRect(origin: .zero, size: Self.panelSize)
        return hostingView
    }

    private func refocusPanelIfVisible() {
        guard let panel, panel.isVisible else { return }
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
    }

    private func screenContainingCursor() -> NSScreen? {
        let cursor = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(cursor, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private func positionPanel(_ panel: NSPanel) {
        guard let screen = screenContainingCursor() else { return }
        let visible = screen.visibleFrame
        let size = panel.frame.size
        let inset: CGFloat = 16
        let minX = visible.minX + inset
        let maxX = max(minX, visible.maxX - size.width - inset)
        let minY = visible.minY + inset
        let maxY = max(minY, visible.maxY - size.height - inset)

        let cursor = NSEvent.mouseLocation
        let idealX: CGFloat
        let idealY: CGFloat
        if NSMouseInRect(cursor, screen.frame, false) {
            idealX = cursor.x - (size.width / 2)
            // Anchor cleanly below the menu bar when invoked from the top edge; otherwise near the cursor.
            if cursor.y >= visible.maxY - 64 {
                idealY = maxY
            } else {
                idealY = cursor.y - (size.height / 2)
            }
        } else {
            idealX = maxX
            idealY = maxY
        }

        let clampedX = min(max(idealX, minX), maxX)
        let clampedY = min(max(idealY, minY), maxY)
        panel.setFrameOrigin(NSPoint(x: clampedX.rounded(), y: clampedY.rounded()))
    }
}

// MARK: - HUD Options & Result Models

enum HUDImageFormat: String, CaseIterable, Identifiable, Sendable {
    case heic
    case jpeg
    case png

    var id: Self { self }

    var title: String {
        switch self {
        case .heic: "HEIC"
        case .jpeg: "JPEG"
        case .png: "PNG"
        }
    }

    var outputFormat: ImageOutputFormat {
        switch self {
        case .heic: .heic
        case .jpeg: .jpeg
        case .png: .png
        }
    }

    var fileExtension: String {
        switch self {
        case .heic: "heic"
        case .jpeg: "jpg"
        case .png: "png"
        }
    }
}

enum HUDImageQuality: String, CaseIterable, Identifiable, Sendable {
    case high
    case balanced
    case compact

    var id: Self { self }

    var title: String {
        switch self {
        case .high: "High 90%"
        case .balanced: "Balanced 80%"
        case .compact: "Compact 65%"
        }
    }

    var value: Double {
        switch self {
        case .high: 0.90
        case .balanced: 0.80
        case .compact: 0.65
        }
    }
}

struct HUDCompletion: Equatable, Sendable {
    let title: String
    let outputURLs: [URL]
    let bytesSaved: Int64
    let note: String?
    let customSummary: String?

    var summaryText: String {
        if let customSummary {
            return customSummary
        }
        let count = outputURLs.count
        var base = count == 1 ? "Created 1 file" : "Created \(count) files"
        if bytesSaved > 0 {
            base += " · Saved \(ByteFormat.string(bytesSaved))"
        }
        if let note, !note.isEmpty {
            base += " · \(note)"
        }
        return base
    }

    var primaryFileSummary: String? {
        guard let first = outputURLs.first else { return nil }
        if outputURLs.count == 1 {
            return first.lastPathComponent
        }
        return "\(first.lastPathComponent) and \(outputURLs.count - 1) more"
    }

    var destinationFolderName: String? {
        outputURLs.first?.deletingLastPathComponent().lastPathComponent
    }
}

private struct HUDAnalysis: Sendable {
    let partition: UniversalDropPartition
    let totalByteCount: Int64
    let formattedTotalSize: String
    let scrubbableURLs: [URL]
}

private struct HUDOperationOutcome: Sendable {
    let toolID: String
    let actionTitle: String
    let outputURLs: [URL]
    let inputCount: Int
    let bytesSaved: Int64
    let note: String?
}

private enum HUDExecutionError: LocalizedError, Sendable {
    case emptyInputs
    case noSupportedFiles(String)

    var errorDescription: String? {
        switch self {
        case .emptyInputs:
            "Drop or choose at least one file first."
        case .noSupportedFiles(let action):
            "None of the loaded files support \(action)."
        }
    }
}

// MARK: - HUD Model

@MainActor
@Observable
final class InstantActionHUDModel {
    var urls: [URL] = []
    var partition = UniversalDropPartition()
    var scrubbableURLs: [URL] = []
    var totalByteCount: Int64 = 0
    var formattedTotalSize = ""
    var isAnalyzing = false

    var selectedImageFormat: HUDImageFormat = .heic
    var selectedImageQuality: HUDImageQuality = .balanced

    var isRunning = false
    var activeActionTitle = ""
    var statusDetail = ""
    var progress: Double = 0
    var errorMessage: String?
    var completion: HUDCompletion?
    var didCopyOutputs = false
    var isPickingFiles = false

    @ObservationIgnored private weak var shell: MacShell?
    @ObservationIgnored private var analysisTask: Task<Void, Never>?
    @ObservationIgnored private var analysisRevision = 0
    @ObservationIgnored private var operationTask: Task<Void, Never>?
    @ObservationIgnored private var copyFeedbackTask: Task<Void, Never>?
    @ObservationIgnored private var activeRunID: UUID?

    init(shell: MacShell) {
        self.shell = shell
    }

    var hasImages: Bool { !partition.images.isEmpty }
    var hasPDFs: Bool { !partition.pdfs.isEmpty }
    var hasVideos: Bool { !partition.videos.isEmpty }
    var canMergePDFs: Bool { partition.pdfs.count >= 2 }
    var hasScrubbable: Bool { !scrubbableURLs.isEmpty }

    var headerTitle: String {
        if completion != nil {
            return "Done"
        }
        if urls.isEmpty {
            return "Quick Actions"
        }
        if urls.count == 1, let first = urls.first {
            return first.lastPathComponent
        }
        return "\(urls.count) Files"
    }

    var headerSubtitle: String? {
        if completion != nil {
            return nil
        }
        guard !urls.isEmpty else { return nil }
        if isAnalyzing {
            return "Inspecting files…"
        }
        var parts: [String] = []
        if !formattedTotalSize.isEmpty {
            parts.append(formattedTotalSize)
        }
        if partition.hasAnySupported {
            parts.append(partition.summaryText)
        } else {
            parts.append("Ready for Clean ZIP")
        }
        return parts.joined(separator: " · ")
    }

    var headerSymbol: String {
        if completion != nil { return "checkmark.circle.fill" }
        if urls.isEmpty { return "bolt.fill" }
        if hasImages && !hasPDFs && !hasVideos { return "photo.fill" }
        if hasPDFs && !hasImages && !hasVideos { return "doc.richtext.fill" }
        if hasVideos && !hasImages && !hasPDFs { return "film.fill" }
        return "doc.on.doc.fill"
    }

    var headerTint: Color {
        if completion != nil { return .green }
        if urls.isEmpty { return .accentColor }
        if hasImages && !hasPDFs && !hasVideos { return .cyan }
        if hasPDFs && !hasImages && !hasVideos { return .orange }
        if hasVideos && !hasImages && !hasPDFs { return .blue }
        return .accentColor
    }

    /// Replaces the staged files with `newURLs` and classifies them off `@MainActor`.
    func loadFiles(_ newURLs: [URL]) {
        guard !isRunning else { return }
        let unique = Self.deduplicatedFileURLs(newURLs)
        guard !unique.isEmpty else { return }
        completion = nil
        errorMessage = nil
        didCopyOutputs = false
        urls = unique
        scheduleAnalysis()
    }

    /// Handles files dropped or picked while the HUD is open.
    func handleIncomingFiles(_ newURLs: [URL]) {
        guard !isRunning else { return }
        if completion != nil || urls.isEmpty {
            loadFiles(newURLs)
            return
        }
        let merged = Self.deduplicatedFileURLs(urls + newURLs)
        guard merged.count != urls.count else { return }
        errorMessage = nil
        urls = merged
        scheduleAnalysis()
    }

    func reset() {
        guard !isRunning else { return }
        analysisTask?.cancel()
        analysisTask = nil
        analysisRevision += 1
        copyFeedbackTask?.cancel()
        copyFeedbackTask = nil
        urls = []
        partition = UniversalDropPartition()
        scrubbableURLs = []
        totalByteCount = 0
        formattedTotalSize = ""
        isAnalyzing = false
        errorMessage = nil
        completion = nil
        didCopyOutputs = false
        statusDetail = ""
        progress = 0
    }

    func cancel() {
        operationTask?.cancel()
    }

    func copyOutputsToPasteboard() {
        guard let outputs = completion?.outputURLs, !outputs.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects(outputs.map { $0 as NSURL })
        didCopyOutputs = true
        copyFeedbackTask?.cancel()
        copyFeedbackTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled, let self else { return }
            self.didCopyOutputs = false
        }
    }

    func revealOutputsInFinder() {
        guard let outputs = completion?.outputURLs, !outputs.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(outputs)
    }

    // MARK: - Actions

    func convertImages() {
        let images = partition.images
        let format = selectedImageFormat
        let quality = selectedImageQuality
        let convertToolID = shell?.convert.tool.id ?? "convert"
        let actionLabel = "Convert to \(format.title)"

        runOperation(title: "Converting to \(format.title)…", inputs: images) { outputDir, reportProgress in
            try await Self.executeImageConversion(
                images: images,
                format: format,
                quality: quality,
                toolID: convertToolID,
                actionTitle: actionLabel,
                outputDirectory: outputDir,
                reportProgress: reportProgress
            )
        }
    }

    func convertImagesToPDF() {
        let images = partition.images
        let pdfToolID = DocumentTool().id

        runOperation(title: "Creating PDF from Images…", inputs: images) { outputDir, reportProgress in
            try await Self.executeImagesToPDF(
                images: images,
                toolID: pdfToolID,
                outputDirectory: outputDir,
                reportProgress: reportProgress
            )
        }
    }

    func compressPDFs(preset: PDFCompressionPreset) {
        let pdfs = partition.pdfs
        let pdfToolID = DocumentTool().id
        let title = preset == .smaller ? "Compressing (Smaller)…" : "Compressing (Balanced)…"
        let actionTitle = preset == .smaller ? "Compress PDF (Smaller)" : "Compress PDF (Balanced)"

        runOperation(title: title, inputs: pdfs) { outputDir, reportProgress in
            try await Self.executePDFCompress(
                pdfs: pdfs,
                preset: preset,
                toolID: pdfToolID,
                actionTitle: actionTitle,
                outputDirectory: outputDir,
                reportProgress: reportProgress
            )
        }
    }

    func ocrPDFs() {
        let pdfs = partition.pdfs
        let pdfToolID = DocumentTool().id

        runOperation(title: "Running OCR…", inputs: pdfs) { outputDir, reportProgress in
            try await Self.executePDFOCR(
                pdfs: pdfs,
                toolID: pdfToolID,
                outputDirectory: outputDir,
                reportProgress: reportProgress
            )
        }
    }

    func mergePDFs() {
        let pdfs = partition.pdfs
        guard pdfs.count >= 2 else { return }
        let pdfToolID = DocumentTool().id

        runOperation(title: "Merging PDFs…", inputs: pdfs) { outputDir, reportProgress in
            try await Self.executePDFMerge(
                pdfs: pdfs,
                toolID: pdfToolID,
                outputDirectory: outputDir,
                reportProgress: reportProgress
            )
        }
    }

    func stripMetadata() {
        let targets = scrubbableURLs
        let metadataToolID = MetadataTool().id

        runOperation(title: "Stripping Metadata…", inputs: targets) { outputDir, reportProgress in
            try await Self.executeStripMetadata(
                inputs: targets,
                toolID: metadataToolID,
                outputDirectory: outputDir,
                reportProgress: reportProgress
            )
        }
    }

    func shrinkVideosInBackground() {
        guard !isRunning else { return }
        let videos = partition.videos
        guard !videos.isEmpty, let shell else { return }
        shell.toolUsage.recordLaunch(toolID: shell.convert.tool.id)
        shell.runFromMenuBar(videos)
        let count = videos.count
        let summary = count == 1 ? "Queued 1 video in background" : "Queued \(count) videos in background"
        completion = HUDCompletion(
            title: "Shrinking in Background",
            outputURLs: [],
            bytesSaved: 0,
            note: nil,
            customSummary: summary
        )
        errorMessage = nil
    }

    func createCleanZip() {
        let allFiles = urls
        let fileLabToolID = FileLabTool().id

        runOperation(title: "Creating Clean ZIP…", inputs: allFiles) { outputDir, reportProgress in
            try await Self.executeCleanZip(
                inputs: allFiles,
                toolID: fileLabToolID,
                outputDirectory: outputDir,
                reportProgress: reportProgress
            )
        }
    }

    // MARK: - Execution Harness

    private typealias ProgressReporter = @Sendable (Double, String) -> Void

    private func runOperation(
        title: String,
        inputs: [URL],
        work: @escaping @Sendable (URL, @escaping ProgressReporter) async throws -> HUDOperationOutcome
    ) {
        guard !isRunning else { return }
        guard !inputs.isEmpty else {
            errorMessage = HUDExecutionError.emptyInputs.localizedDescription
            return
        }

        let runID = UUID()
        activeRunID = runID
        isRunning = true
        activeActionTitle = title
        statusDetail = "Preparing…"
        progress = 0
        errorMessage = nil
        completion = nil
        didCopyOutputs = false

        let relaunchGate = shell?.services.relaunchGate
        let gateToken = relaunchGate?.beginIndependentWork()

        let reportProgress: @Sendable (Double, String) -> Void = { [weak self] value, detail in
            Task { @MainActor in
                guard let self, self.activeRunID == runID else { return }
                self.progress = min(1, max(0, value))
                self.statusDetail = detail
            }
        }

        operationTask = Task { [weak self] in
            defer {
                if let gateToken {
                    relaunchGate?.endIndependentWork(gateToken)
                }
                if let self, self.activeRunID == runID {
                    self.isRunning = false
                    self.operationTask = nil
                }
            }

            do {
                let outputDirectory = try await Self.runOffMain {
                    Self.resolveOutputDirectory(for: inputs)
                }

                let outcome = try await Self.runOffMain {
                    let scopedOutput = outputDirectory.startAccessingSecurityScopedResource()
                    let scopedInputs = inputs.map { ($0, $0.startAccessingSecurityScopedResource()) }
                    defer {
                        if scopedOutput { outputDirectory.stopAccessingSecurityScopedResource() }
                        for (url, started) in scopedInputs where started {
                            url.stopAccessingSecurityScopedResource()
                        }
                    }
                    try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
                    return try await work(outputDirectory, reportProgress)
                }

                guard let self, self.activeRunID == runID else { return }
                self.progress = 1
                self.completion = HUDCompletion(
                    title: outcome.actionTitle,
                    outputURLs: outcome.outputURLs,
                    bytesSaved: outcome.bytesSaved,
                    note: outcome.note,
                    customSummary: nil
                )
                if !outcome.outputURLs.isEmpty {
                    self.shell?.recentOutputs.record(
                        toolID: outcome.toolID,
                        actionTitle: outcome.actionTitle,
                        outputs: outcome.outputURLs,
                        inputCount: outcome.inputCount,
                        bytesSaved: outcome.bytesSaved
                    )
                }
            } catch is CancellationError {
                guard let self, self.activeRunID == runID else { return }
                self.statusDetail = ""
                self.progress = 0
            } catch {
                guard let self, self.activeRunID == runID else { return }
                self.errorMessage = error.localizedDescription
                self.statusDetail = ""
                self.progress = 0
            }
        }
    }

    // MARK: - Analysis

    private func scheduleAnalysis() {
        analysisTask?.cancel()
        analysisRevision += 1
        let revision = analysisRevision
        let snapshot = urls
        isAnalyzing = true

        analysisTask = Task { [weak self] in
            let analysis = await Task.detached(priority: .userInitiated) {
                Self.analyze(urls: snapshot)
            }.value
            guard !Task.isCancelled, let self, self.analysisRevision == revision else { return }
            self.partition = analysis.partition
            self.scrubbableURLs = analysis.scrubbableURLs
            self.totalByteCount = analysis.totalByteCount
            self.formattedTotalSize = analysis.formattedTotalSize
            self.isAnalyzing = false
        }
    }

    nonisolated private static func deduplicatedFileURLs(_ input: [URL]) -> [URL] {
        var seen: Set<String> = []
        var result: [URL] = []
        result.reserveCapacity(input.count)
        for url in input where url.isFileURL {
            let key = url.standardizedFileURL.path(percentEncoded: false)
            if seen.insert(key).inserted {
                result.append(url)
            }
        }
        return result
    }

    nonisolated private static func analyze(urls: [URL]) -> HUDAnalysis {
        let scoped = urls.map { ($0, $0.startAccessingSecurityScopedResource()) }
        defer {
            for (url, started) in scoped where started {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let partition = UniversalDropClassifier.partition(urls)
        let scrubbable = urls.filter { url in
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            guard values?.isDirectory != true, values?.isPackage != true else { return false }
            return MetadataTool.supportedExtensions.contains(url.pathExtension.lowercased())
        }

        var totalBytes: Int64 = 0
        for url in urls {
            totalBytes += measureByteSize(of: url)
        }
        let formatted = totalBytes > 0 ? ByteFormat.string(totalBytes) : ""
        return HUDAnalysis(
            partition: partition,
            totalByteCount: totalBytes,
            formattedTotalSize: formatted,
            scrubbableURLs: scrubbable
        )
    }

    // MARK: - Off-Main Workers

    nonisolated private static func executeImageConversion(
        images: [URL],
        format: HUDImageFormat,
        quality: HUDImageQuality,
        toolID: String,
        actionTitle: String,
        outputDirectory: URL,
        reportProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> HUDOperationOutcome {
        guard !images.isEmpty else { throw HUDExecutionError.noSupportedFiles("image conversion") }

        let stageDir = try makeStageDirectory()
        defer { try? FileManager.default.removeItem(at: stageDir) }

        let converter = ImageConverter()
        let spec = ImageSpec(
            resize: .keepOriginal,
            format: format.outputFormat,
            quality: quality.value,
            isLossless: format == .png
        )

        var staged: [(url: URL, stem: String, ext: String)] = []
        var bytesBefore: Int64 = 0
        var bytesAfter: Int64 = 0
        let total = Double(images.count)

        for (index, source) in images.enumerated() {
            try Task.checkCancellation()
            let name = source.lastPathComponent
            reportProgress(Double(index) / total, "Image \(index + 1) of \(images.count) · \(name)")

            let sourceSize = fileSize(of: source)
            let baseStem = sanitizedStem(source.deletingPathExtension().lastPathComponent, fallback: "Image")
            let ext = format.fileExtension
            let stagedURL = uniqueStageURL(stem: baseStem, ext: ext, in: stageDir)

            let result = try await converter.convert(source: source, to: stagedURL, spec: spec) { itemProgress in
                let combined = (Double(index) + itemProgress) / total
                reportProgress(combined * 0.92, "Image \(index + 1) of \(images.count) · \(name)")
            }

            bytesBefore += sourceSize
            bytesAfter += result.byteSize
            staged.append((result.output, baseStem, ext))
        }

        reportProgress(0.95, "Saving outputs…")
        var published: [URL] = []
        for item in staged {
            let finalURL = try publishAtomically(item.url, stem: item.stem, ext: item.ext, into: outputDirectory)
            published.append(finalURL)
        }

        return HUDOperationOutcome(
            toolID: toolID,
            actionTitle: actionTitle,
            outputURLs: published,
            inputCount: images.count,
            bytesSaved: max(0, bytesBefore - bytesAfter),
            note: nil
        )
    }

    nonisolated private static func executeImagesToPDF(
        images: [URL],
        toolID: String,
        outputDirectory: URL,
        reportProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> HUDOperationOutcome {
        guard !images.isEmpty else { throw HUDExecutionError.noSupportedFiles("Images → PDF") }

        let stageDir = try makeStageDirectory()
        defer { try? FileManager.default.removeItem(at: stageDir) }

        let firstStem = sanitizedStem(images[0].deletingPathExtension().lastPathComponent, fallback: "Images")
        let stem = images.count == 1 ? firstStem : "\(firstStem) (Images)"
        let stagedOut = uniqueStageURL(stem: stem, ext: "pdf", in: stageDir)

        reportProgress(0.05, "Combining \(images.count == 1 ? "1 image" : "\(images.count) images")…")
        try PDFImageConverter.imagesToPDF(
            images: images,
            output: stagedOut,
            pageSize: .fitImage,
            progress: { pdfProgress in
                let ratio = Double(pdfProgress.completed) / Double(max(1, pdfProgress.total))
                reportProgress(ratio * 0.92, "Page \(pdfProgress.completed) of \(pdfProgress.total)")
            }
        )

        reportProgress(0.95, "Saving PDF…")
        let published = try publishAtomically(stagedOut, stem: stem, ext: "pdf", into: outputDirectory)
        return HUDOperationOutcome(
            toolID: toolID,
            actionTitle: "Images → PDF",
            outputURLs: [published],
            inputCount: images.count,
            bytesSaved: 0,
            note: nil
        )
    }

    nonisolated private static func executePDFCompress(
        pdfs: [URL],
        preset: PDFCompressionPreset,
        toolID: String,
        actionTitle: String,
        outputDirectory: URL,
        reportProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> HUDOperationOutcome {
        guard !pdfs.isEmpty else { throw HUDExecutionError.noSupportedFiles("PDF compression") }

        let stageDir = try makeStageDirectory()
        defer { try? FileManager.default.removeItem(at: stageDir) }

        let options = PDFCompressOptions(preset: preset, keepSearchableText: true)
        var staged: [(url: URL, stem: String)] = []
        var bytesBefore: Int64 = 0
        var bytesAfter: Int64 = 0
        var skippedAlreadySmall = 0
        let total = Double(pdfs.count)

        for (index, source) in pdfs.enumerated() {
            try Task.checkCancellation()
            let name = source.lastPathComponent
            reportProgress(Double(index) / total, "PDF \(index + 1) of \(pdfs.count) · \(name)")

            let baseStem = sanitizedStem(source.deletingPathExtension().lastPathComponent, fallback: "Document")
            let outStem = "\(baseStem) (Compressed)"
            let stagedOut = uniqueStageURL(stem: outStem, ext: "pdf", in: stageDir)
            let beforeSize = fileSize(of: source)

            do {
                try PDFProcessor.run(
                    inputs: [source],
                    output: stagedOut,
                    operation: .compress(options),
                    flattenUnsupported: true,
                    progress: { pdfProgress in
                        let frac = Double(pdfProgress.completed) / Double(max(1, pdfProgress.total))
                        let combined = (Double(index) + frac) / total
                        reportProgress(combined * 0.92, "PDF \(index + 1) of \(pdfs.count) · \(name)")
                    }
                )
                bytesBefore += beforeSize
                bytesAfter += fileSize(of: stagedOut)
                staged.append((stagedOut, outStem))
            } catch PDFError.alreadySmall {
                skippedAlreadySmall += 1
            }
        }

        if staged.isEmpty {
            throw PDFError.alreadySmall
        }

        reportProgress(0.95, "Saving outputs…")
        var published: [URL] = []
        for item in staged {
            let finalURL = try publishAtomically(item.url, stem: item.stem, ext: "pdf", into: outputDirectory)
            published.append(finalURL)
        }

        let note = skippedAlreadySmall > 0 ? "\(skippedAlreadySmall) already small" : nil
        return HUDOperationOutcome(
            toolID: toolID,
            actionTitle: actionTitle,
            outputURLs: published,
            inputCount: pdfs.count,
            bytesSaved: max(0, bytesBefore - bytesAfter),
            note: note
        )
    }

    nonisolated private static func executePDFOCR(
        pdfs: [URL],
        toolID: String,
        outputDirectory: URL,
        reportProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> HUDOperationOutcome {
        guard !pdfs.isEmpty else { throw HUDExecutionError.noSupportedFiles("OCR") }

        let stageDir = try makeStageDirectory()
        defer { try? FileManager.default.removeItem(at: stageDir) }

        var staged: [(url: URL, stem: String)] = []
        let total = Double(pdfs.count)

        for (index, source) in pdfs.enumerated() {
            try Task.checkCancellation()
            let name = source.lastPathComponent
            reportProgress(Double(index) / total, "OCR \(index + 1) of \(pdfs.count) · \(name)")

            let baseStem = sanitizedStem(source.deletingPathExtension().lastPathComponent, fallback: "Document")
            let outStem = "\(baseStem) (OCR)"
            let stagedOut = uniqueStageURL(stem: outStem, ext: "pdf", in: stageDir)

            try PDFProcessor.run(
                inputs: [source],
                output: stagedOut,
                operation: .ocr(.accurate),
                flattenUnsupported: true,
                progress: { pdfProgress in
                    let frac = Double(pdfProgress.completed) / Double(max(1, pdfProgress.total))
                    let combined = (Double(index) + frac) / total
                    reportProgress(combined * 0.92, "Page \(pdfProgress.completed) of \(pdfProgress.total) · \(name)")
                }
            )
            staged.append((stagedOut, outStem))
        }

        reportProgress(0.95, "Saving OCR copies…")
        var published: [URL] = []
        for item in staged {
            let finalURL = try publishAtomically(item.url, stem: item.stem, ext: "pdf", into: outputDirectory)
            published.append(finalURL)
        }

        return HUDOperationOutcome(
            toolID: toolID,
            actionTitle: "OCR Text",
            outputURLs: published,
            inputCount: pdfs.count,
            bytesSaved: 0,
            note: nil
        )
    }

    nonisolated private static func executePDFMerge(
        pdfs: [URL],
        toolID: String,
        outputDirectory: URL,
        reportProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> HUDOperationOutcome {
        guard pdfs.count >= 2 else { throw HUDExecutionError.noSupportedFiles("PDF merge") }

        let stageDir = try makeStageDirectory()
        defer { try? FileManager.default.removeItem(at: stageDir) }

        let firstStem = sanitizedStem(pdfs[0].deletingPathExtension().lastPathComponent, fallback: "Merged")
        let outStem = "\(firstStem) (Merged)"
        let stagedOut = uniqueStageURL(stem: outStem, ext: "pdf", in: stageDir)

        reportProgress(0.05, "Merging \(pdfs.count) PDFs…")
        try PDFProcessor.run(
            inputs: pdfs,
            output: stagedOut,
            operation: .merge,
            flattenUnsupported: true,
            progress: { pdfProgress in
                let frac = Double(pdfProgress.completed) / Double(max(1, pdfProgress.total))
                reportProgress(frac * 0.92, "Page \(pdfProgress.completed) of \(pdfProgress.total)")
            }
        )

        reportProgress(0.95, "Saving merged PDF…")
        let published = try publishAtomically(stagedOut, stem: outStem, ext: "pdf", into: outputDirectory)
        return HUDOperationOutcome(
            toolID: toolID,
            actionTitle: "Merge All PDFs",
            outputURLs: [published],
            inputCount: pdfs.count,
            bytesSaved: 0,
            note: nil
        )
    }

    nonisolated private static func executeStripMetadata(
        inputs: [URL],
        toolID: String,
        outputDirectory: URL,
        reportProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> HUDOperationOutcome {
        guard !inputs.isEmpty else { throw HUDExecutionError.noSupportedFiles("metadata scrubbing") }

        let stageDir = try makeStageDirectory()
        defer { try? FileManager.default.removeItem(at: stageDir) }

        var staged: [(url: URL, stem: String, ext: String)] = []
        var bytesBefore: Int64 = 0
        var bytesAfter: Int64 = 0
        let total = Double(inputs.count)

        for (index, source) in inputs.enumerated() {
            try Task.checkCancellation()
            let name = source.lastPathComponent
            reportProgress((Double(index) / total) * 0.9, "File \(index + 1) of \(inputs.count) · \(name)")

            let result = try await MetadataScrubber.scrub(
                sourceURL: source,
                destinationDirectory: stageDir,
                options: .shareSafe
            )
            bytesBefore += result.originalBytes
            bytesAfter += result.outputBytes
            let outStem = sanitizedStem(result.outputURL.deletingPathExtension().lastPathComponent, fallback: "Clean")
            staged.append((result.outputURL, outStem, result.outputURL.pathExtension))
        }

        reportProgress(0.95, "Saving clean copies…")
        var published: [URL] = []
        for item in staged {
            let finalURL = try publishAtomically(item.url, stem: item.stem, ext: item.ext, into: outputDirectory)
            published.append(finalURL)
        }

        return HUDOperationOutcome(
            toolID: toolID,
            actionTitle: "Strip Metadata",
            outputURLs: published,
            inputCount: inputs.count,
            bytesSaved: max(0, bytesBefore - bytesAfter),
            note: nil
        )
    }

    nonisolated private static func executeCleanZip(
        inputs: [URL],
        toolID: String,
        outputDirectory: URL,
        reportProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> HUDOperationOutcome {
        guard !inputs.isEmpty else { throw HUDExecutionError.emptyInputs }

        let stageDir = try makeStageDirectory()
        defer { try? FileManager.default.removeItem(at: stageDir) }

        let firstStem = sanitizedStem(inputs[0].deletingPathExtension().lastPathComponent, fallback: "Archive")
        let outStem = inputs.count == 1 ? firstStem : "\(firstStem) Archive"
        let stagedOut = uniqueStageURL(stem: outStem, ext: "zip", in: stageDir)

        var bytesBefore: Int64 = 0
        for url in inputs {
            bytesBefore += measureByteSize(of: url)
        }

        reportProgress(0.15, "Packing \(inputs.count == 1 ? "1 item" : "\(inputs.count) items")…")
        try await ArchiveService.createCleanZip(inputs: inputs, output: stagedOut)

        reportProgress(0.92, "Saving Clean ZIP…")
        let published = try publishAtomically(stagedOut, stem: outStem, ext: "zip", into: outputDirectory)
        let bytesAfter = fileSize(of: published)

        return HUDOperationOutcome(
            toolID: toolID,
            actionTitle: "Clean ZIP",
            outputURLs: [published],
            inputCount: inputs.count,
            bytesSaved: max(0, bytesBefore - bytesAfter),
            note: nil
        )
    }

    // MARK: - Safe File Helpers

    nonisolated private static func runOffMain<T: Sendable>(
        _ work: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try Task.checkCancellation()
        let worker = Task.detached(priority: .userInitiated) {
            try await work()
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    nonisolated private static func makeStageDirectory() throws -> URL {
        let dir = URL.temporaryDirectory.appending(
            path: "instant-hud-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    nonisolated private static func resolveOutputDirectory(for inputs: [URL]) -> URL {
        if let first = inputs.first {
            let accessed = first.startAccessingSecurityScopedResource()
            defer { if accessed { first.stopAccessingSecurityScopedResource() } }
            let parent = first.deletingLastPathComponent()
            if FileManager.default.isWritableFile(atPath: parent.path(percentEncoded: false)) {
                return parent
            }
        }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL.temporaryDirectory
    }

    /// Publishes `source` into `outputDirectory` via a sibling partial and exclusive rename so existing files are
    /// never overwritten.
    nonisolated private static func publishAtomically(
        _ source: URL,
        stem: String,
        ext: String,
        into outputDirectory: URL
    ) throws -> URL {
        try Task.checkCancellation()
        let safeStem = sanitizedStem(stem, fallback: "Output")
        let suffix = ext.isEmpty ? "" : ".\(ext)"
        let partial = outputDirectory.appending(
            path: ".\(safeStem).partial-\(UUID().uuidString)\(suffix)")
        defer { try? FileManager.default.removeItem(at: partial) }
        try FileManager.default.copyItem(at: source, to: partial)

        var counter = 1
        while true {
            try Task.checkCancellation()
            let candidateStem = counter == 1 ? safeStem : "\(safeStem)-\(counter)"
            let name = ext.isEmpty ? candidateStem : "\(candidateStem).\(ext)"
            let candidate = outputDirectory.appending(path: name)
            do {
                try AtomicOutput.moveWithoutReplacing(partial, to: candidate)
                return candidate
            } catch let error as POSIXError where error.code == .EEXIST {
                counter += 1
            }
        }
    }

    nonisolated private static func uniqueStageURL(stem: String, ext: String, in dir: URL) -> URL {
        let safeStem = sanitizedStem(stem, fallback: "Output")
        var candidate = dir.appending(path: ext.isEmpty ? safeStem : "\(safeStem).\(ext)")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path(percentEncoded: false)) {
            let name = ext.isEmpty ? "\(safeStem)-\(counter)" : "\(safeStem)-\(counter).\(ext)"
            candidate = dir.appending(path: name)
            counter += 1
        }
        return candidate
    }

    nonisolated private static func sanitizedStem(_ raw: String, fallback: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix(".") else { return fallback }
        return trimmed
    }

    nonisolated private static func fileSize(of url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    nonisolated private static func measureByteSize(of url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
        if values?.isDirectory != true {
            return Int64(values?.fileSize ?? 0)
        }
        guard
            let enumerator = FileManager.default.enumerator(
                at: url,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            )
        else { return 0 }

        var total: Int64 = 0
        var visited = 0
        let maxEntries = 2_000
        while let child = enumerator.nextObject() as? URL {
            visited += 1
            if visited > maxEntries { break }
            let childValues = try? child.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
            )
            if childValues?.isSymbolicLink == true { continue }
            if childValues?.isRegularFile == true {
                total += Int64(childValues?.fileSize ?? 0)
            }
        }
        return total
    }
}

// MARK: - SwiftUI HUD Views

private struct InstantActionHUDHostView: View {
    let shell: MacShell
    @Bindable var model: InstantActionHUDModel
    let onDismiss: @MainActor () -> Void
    let onRefocus: @MainActor () -> Void

    @State private var isDropTargeted = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var density: StudioDensity { shell.density }

    private var headerDetailSubtitle: String? {
        guard model.completion == nil, !model.urls.isEmpty else { return nil }
        if model.isAnalyzing {
            return "Inspecting files…"
        }
        return model.partition.hasAnySupported ? model.partition.summaryText : "Ready for Clean ZIP"
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let showDropHighlight = isDropTargeted && !model.isRunning

        ZStack {
            VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
                headerRow
                contentArea
            }
            .padding(density == .compact ? 12 : 14)
            .frame(width: 396, height: 336, alignment: .topLeading)

            if showDropHighlight {
                dropHighlightOverlay
            }
        }
        .studioGlassSurface(
            cornerRadius: 18,
            tint: showDropHighlight ? .accentColor : nil,
            interactive: false
        )
        .overlay {
            if showDropHighlight {
                shape.strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            }
        }
        .environment(\.studioDensity, shell.density)
        .preferredColorScheme(shell.appearance.preferredColorScheme)
        .dropDestination(for: URL.self) { droppedURLs, _ in
            guard !model.isRunning, !droppedURLs.isEmpty else { return false }
            model.handleIncomingFiles(droppedURLs)
            return true
        } isTargeted: { targeted in
            if reduceMotion {
                isDropTargeted = targeted
            } else {
                withAnimation(.snappy(duration: 0.18)) {
                    isDropTargeted = targeted
                }
            }
        }
        .onExitCommand {
            if model.isRunning {
                model.cancel()
            } else {
                onDismiss()
            }
        }
    }

    // MARK: - Header

    private var headerRow: some View {
        let badgeSize: CGFloat = density == .compact ? 24 : 26
        return HStack(spacing: 8) {
            Image(systemName: model.headerSymbol)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: badgeSize, height: badgeSize)
                .background(model.headerTint.gradient, in: .circle)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(model.headerTitle)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if !model.urls.isEmpty && model.completion == nil && !model.formattedTotalSize.isEmpty {
                        monospacedPill(model.formattedTotalSize)
                            .layoutPriority(1)
                    }
                }
                if let subtitle = headerDetailSubtitle {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            if !model.urls.isEmpty && !model.isRunning && model.completion == nil {
                HUDHeaderIconButton(
                    systemImage: "plus",
                    label: "Add more files",
                    reduceMotion: reduceMotion,
                    action: chooseFiles
                )

                Button("Clear") {
                    model.reset()
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .help("Clear loaded files")
            }

            if !model.isRunning {
                HUDHeaderIconButton(
                    systemImage: "xmark",
                    label: "Close Quick Actions",
                    iconSize: 10,
                    iconWeight: .bold,
                    reduceMotion: reduceMotion,
                    action: onDismiss
                )
            }
        }
    }

    // MARK: - Content Switching

    @ViewBuilder
    private var contentArea: some View {
        if model.isRunning {
            runningView
        } else if let completion = model.completion {
            doneView(completion)
        } else if model.urls.isEmpty {
            emptyDropView
        } else {
            actionsListView
        }
    }

    private var emptyDropView: some View {
        VStack(spacing: density == .compact ? 8 : 10) {
            Spacer(minLength: 0)
            VStack(spacing: density == .compact ? 6 : 8) {
                Image(systemName: isDropTargeted ? "plus.circle.fill" : "arrow.down.circle.fill")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)
                Text(isDropTargeted ? "Release to Load" : "Drop Files for Instant Actions")
                    .font(.subheadline.weight(.semibold))
                Text("Convert images, compress or OCR PDFs, strip metadata, or pack a clean ZIP.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: chooseFiles) {
                    Label("Choose Files…", systemImage: "folder.badge.plus")
                        .font(.callout.weight(.medium))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .padding(.top, 2)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, density == .compact ? 16 : 20)
            .frame(maxWidth: .infinity)
            .studioGlassSurface(
                cornerRadius: 14,
                tint: isDropTargeted ? .accentColor : nil,
                interactive: false
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isDropTargeted ? Color.accentColor.opacity(0.75) : Color.primary.opacity(0.10),
                        style: StrokeStyle(lineWidth: isDropTargeted ? 1.5 : 1, dash: [5, 4])
                    )
            )
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var runningView: some View {
        VStack(spacing: density == .compact ? 10 : 12) {
            Spacer(minLength: 0)
            VStack(spacing: density == .compact ? 8 : 10) {
                HStack(spacing: 6) {
                    Text(model.activeActionTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if model.progress > 0 {
                        monospacedPill("\(Int((model.progress * 100).rounded()))%", tint: .accentColor)
                    }
                }

                if model.progress > 0 {
                    ProgressView(value: model.progress)
                        .progressViewStyle(.linear)
                        .frame(maxWidth: 260)
                } else {
                    ProgressView()
                        .controlSize(.regular)
                }

                if !model.statusDetail.isEmpty {
                    Text(model.statusDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Button("Cancel") {
                    model.cancel()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.top, 2)
            }
            .padding(density == .compact ? 14 : 18)
            .frame(maxWidth: .infinity)
            .studioGlassSurface(cornerRadius: 14, tint: .accentColor, interactive: false)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func doneView(_ completion: HUDCompletion) -> some View {
        VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
            VStack(alignment: .leading, spacing: density == .compact ? 7 : 9) {
                HStack(alignment: .center, spacing: 9) {
                    ZStack {
                        Circle()
                            .fill(Color.green.opacity(reduceTransparency ? 0.22 : 0.14))
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                    .frame(width: 30, height: 30)
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(completion.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(completionSubtitle(completion))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }

                    Spacer(minLength: 4)

                    if completion.bytesSaved > 0 {
                        let savedText = ByteFormat.string(completion.bytesSaved)
                        monospacedPill("−\(savedText)", tint: .green)
                            .accessibilityLabel("Saved \(savedText)")
                            .layoutPriority(1)
                    } else if completion.outputURLs.count > 1 {
                        monospacedPill("\(completion.outputURLs.count) files", tint: .green)
                            .layoutPriority(1)
                    }
                }

                if let fileSummary = completion.primaryFileSummary {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.green)
                            .accessibilityHidden(true)
                        Text(fileSummary)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        if let folder = completion.destinationFolderName {
                            Text(folder)
                                .font(.caption2.monospaced().weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    Color.primary.opacity(reduceTransparency ? 0.10 : 0.06),
                                    in: Capsule()
                                )
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, density == .compact ? 5 : 6)
                    .background(
                        Color.green.opacity(reduceTransparency ? 0.14 : 0.09),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.green.opacity(0.22), lineWidth: 0.75)
                    }
                }
            }
            .padding(density == .compact ? 10 : 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGlassSurface(cornerRadius: 14, tint: .green, interactive: false)

            if !completion.outputURLs.isEmpty {
                HStack(spacing: density == .compact ? 6 : 8) {
                    Button {
                        model.copyOutputsToPasteboard()
                    } label: {
                        Label(
                            model.didCopyOutputs ? "Copied" : "Copy File",
                            systemImage: model.didCopyOutputs ? "checkmark" : "doc.on.clipboard"
                        )
                        .font(.callout.weight(.semibold))
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(model.didCopyOutputs ? .green : .accentColor)
                    .controlSize(.regular)

                    Button {
                        model.revealOutputsInFinder()
                    } label: {
                        Label("Reveal in Finder", systemImage: "folder.fill")
                            .font(.callout.weight(.medium))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                }
            }

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                Button("More Files") {
                    model.reset()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer(minLength: 0)

                Button("Done") {
                    model.reset()
                    onDismiss()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func completionSubtitle(_ completion: HUDCompletion) -> String {
        if let customSummary = completion.customSummary {
            return customSummary
        }
        let count = completion.outputURLs.count
        var base = count == 1 ? "Created 1 file" : "Created \(count) files"
        if let note = completion.note, !note.isEmpty {
            base += " · \(note)"
        }
        return base
    }

    // MARK: - Contextual Action Surface

    private var actionsListView: some View {
        let gridSpacing: CGFloat = density == .compact ? 6 : 7
        return ScrollView {
            VStack(alignment: .leading, spacing: density == .compact ? 6 : 8) {
                if let error = model.errorMessage {
                    errorBanner(error)
                }

                if model.hasImages {
                    imageConversionCard
                }

                let chips = quickActionChips
                if !chips.isEmpty {
                    let columns = [
                        GridItem(.flexible(), spacing: gridSpacing),
                        GridItem(.flexible(), spacing: gridSpacing),
                    ]
                    LazyVGrid(columns: columns, spacing: gridSpacing) {
                        ForEach(chips) { chip in
                            HUDActionChipButton(
                                chip: chip,
                                density: density,
                                reduceMotion: reduceMotion
                            )
                        }
                    }
                }
            }
            .padding(.vertical, 1)
        }
        .scrollIndicators(.hidden)
    }

    private var imageConversionCard: some View {
        let isLosslessPNG = model.selectedImageFormat == .png
        return VStack(alignment: .leading, spacing: density == .compact ? 5 : 7) {
            HStack(spacing: 6) {
                Text("Format")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .leading)
                HStack(spacing: 5) {
                    ForEach(HUDImageFormat.allCases) { format in
                        pillButton(
                            title: format.title,
                            isSelected: model.selectedImageFormat == format
                        ) {
                            model.selectedImageFormat = format
                        }
                    }
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                Text("Quality")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .leading)
                HStack(spacing: 5) {
                    ForEach(HUDImageQuality.allCases) { quality in
                        pillButton(
                            title: quality.title,
                            isSelected: !isLosslessPNG && model.selectedImageQuality == quality,
                            isDisabled: isLosslessPNG
                        ) {
                            model.selectedImageQuality = quality
                        }
                    }
                }
                Spacer(minLength: 0)
            }

            Button {
                model.convertImages()
            } label: {
                Label("Convert Now", systemImage: "arrow.triangle.2.circlepath.circle.fill")
                    .font(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .padding(.top, 2)
        }
        .padding(density == .compact ? 8 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGlassSurface(cornerRadius: 12, interactive: false)
    }

    private func pillButton(
        title: String,
        isSelected: Bool,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.monospacedDigit().weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .padding(.horizontal, 8)
                .padding(.vertical, density == .compact ? 3 : 4)
                .background(
                    isSelected
                        ? AnyShapeStyle(Color.accentColor)
                        : AnyShapeStyle(Color.primary.opacity(reduceTransparency ? 0.12 : 0.07)),
                    in: Capsule()
                )
                .overlay {
                    if !isSelected {
                        Capsule()
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
                    }
                }
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
    }

    private func monospacedPill(_ text: String, tint: Color? = nil) -> some View {
        let foreground = tint ?? .secondary
        let fillBase = tint ?? .primary
        let fillOpacity: Double =
            tint == nil ? (reduceTransparency ? 0.11 : 0.07) : (reduceTransparency ? 0.20 : 0.13)
        let strokeOpacity: Double = tint == nil ? 0.14 : 0.28
        return Text(text)
            .font(.caption2.monospaced().weight(.semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(fillBase.opacity(fillOpacity), in: Capsule())
            .overlay {
                Capsule().strokeBorder(fillBase.opacity(strokeOpacity), lineWidth: 0.75)
            }
    }

    private var quickActionChips: [HUDActionChip] {
        var chips: [HUDActionChip] = []

        if model.hasImages {
            chips.append(
                HUDActionChip(
                    id: "images-to-pdf",
                    title: "Images → PDF",
                    systemImage: "photo.on.rectangle.angled",
                    tint: .blue
                ) {
                    model.convertImagesToPDF()
                }
            )
        }

        if model.hasPDFs {
            chips.append(
                HUDActionChip(
                    id: "pdf-compress-balanced",
                    title: "Compress (Balanced)",
                    systemImage: "arrow.down.doc.fill",
                    tint: .orange
                ) {
                    model.compressPDFs(preset: .balanced)
                }
            )
            chips.append(
                HUDActionChip(
                    id: "pdf-compress-smaller",
                    title: "Compress (Smaller)",
                    systemImage: "arrow.down.circle.fill",
                    tint: .orange
                ) {
                    model.compressPDFs(preset: .smaller)
                }
            )
            chips.append(
                HUDActionChip(
                    id: "pdf-ocr",
                    title: "OCR Text",
                    systemImage: "doc.text.viewfinder",
                    tint: .indigo
                ) {
                    model.ocrPDFs()
                }
            )
            if model.canMergePDFs {
                chips.append(
                    HUDActionChip(
                        id: "pdf-merge",
                        title: "Merge All",
                        systemImage: "doc.on.doc.fill",
                        tint: .red
                    ) {
                        model.mergePDFs()
                    }
                )
            }
        }

        if model.hasVideos {
            chips.append(
                HUDActionChip(
                    id: "video-shrink",
                    title: "Shrink in Background",
                    systemImage: "film.fill",
                    tint: .blue
                ) {
                    model.shrinkVideosInBackground()
                }
            )
        }

        if model.hasScrubbable {
            chips.append(
                HUDActionChip(
                    id: "strip-metadata",
                    title: "Strip Metadata",
                    systemImage: "shield.checkered",
                    tint: .green
                ) {
                    model.stripMetadata()
                }
            )
        }

        chips.append(
            HUDActionChip(
                id: "clean-zip",
                title: "Clean ZIP",
                systemImage: "archivebox.fill",
                tint: .indigo
            ) {
                model.createCleanZip()
            }
        )

        return chips
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                model.errorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss error")
        }
        .padding(density == .compact ? 7 : 8)
        .studioGlassSurface(cornerRadius: 10, tint: .orange, interactive: false)
    }

    private var dropHighlightOverlay: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return ZStack {
            if !reduceTransparency {
                RadialGradient(
                    colors: [Color.accentColor.opacity(0.18), Color.accentColor.opacity(0.05)],
                    center: .center,
                    startRadius: 10,
                    endRadius: 220
                )
                .clipShape(shape)
            } else {
                shape.fill(Color.accentColor.opacity(0.12))
            }
            if !model.urls.isEmpty {
                Label("Drop Files to Load", systemImage: "plus.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.accentColor, in: Capsule())
                    .shadow(
                        color: reduceTransparency ? .clear : Color.accentColor.opacity(0.32),
                        radius: 8,
                        y: 2
                    )
            }
        }
        .padding(6)
        .allowsHitTesting(false)
    }

    private func chooseFiles() {
        guard !model.isRunning else { return }
        let openPanel = NSOpenPanel()
        openPanel.allowedContentTypes = [.item]
        openPanel.allowsMultipleSelection = true
        openPanel.canChooseFiles = true
        openPanel.canChooseDirectories = true
        let hudModel = model
        let refocus = onRefocus
        hudModel.isPickingFiles = true
        NSApp.activate()
        openPanel.begin { response in
            let pickedURLs = response == .OK ? openPanel.urls : []
            Task { @MainActor in
                hudModel.isPickingFiles = false
                if !pickedURLs.isEmpty {
                    hudModel.handleIncomingFiles(pickedURLs)
                }
                refocus()
            }
        }
    }
}

private struct HUDPressButtonStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(reduceMotion ? nil : .snappy(duration: 0.14), value: configuration.isPressed)
    }
}

private struct HUDHeaderIconButton: View {
    let systemImage: String
    let label: String
    var iconSize: CGFloat = 11
    var iconWeight: Font.Weight = .semibold
    let reduceMotion: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: iconWeight))
                .foregroundStyle(isHovered ? Color.primary : Color.secondary)
                .frame(width: 22, height: 22)
                .studioGlassSurface(
                    cornerRadius: 11,
                    tint: isHovered ? .accentColor : nil,
                    interactive: true
                )
                .contentShape(Circle())
        }
        .buttonStyle(HUDPressButtonStyle(reduceMotion: reduceMotion))
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeOut(duration: 0.14)) {
                    isHovered = hovering
                }
            }
        }
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct HUDActionChipButton: View {
    let chip: HUDActionChip
    let density: StudioDensity
    let reduceMotion: Bool

    @State private var isHovered = false

    private var cornerRadius: CGFloat { 12 }

    var body: some View {
        Button(action: chip.action) {
            HStack(spacing: 6) {
                Image(systemName: chip.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(chip.tint)
                    .frame(width: 14)
                Text(chip.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, density == .compact ? 8 : 10)
            .padding(.vertical, density == .compact ? 7 : 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGlassSurface(
                cornerRadius: cornerRadius,
                tint: chip.tint,
                interactive: true
            )
            .overlay {
                if isHovered {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(chip.tint.opacity(0.48), lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
        .buttonStyle(HUDPressButtonStyle(reduceMotion: reduceMotion))
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeOut(duration: 0.14)) {
                    isHovered = hovering
                }
            }
        }
    }
}

private struct HUDActionChip: Identifiable {
    let id: String
    let title: String
    let systemImage: String
    let tint: Color
    let action: @MainActor () -> Void
}
