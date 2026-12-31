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

public struct PhotoCollageItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let url: URL
    public var caption: String

    public init(id: UUID = UUID(), url: URL, caption: String? = nil) {
        self.id = id
        self.url = url
        let rawCaption = caption ?? url.deletingPathExtension().lastPathComponent
        self.caption = rawCaption.isEmpty ? url.lastPathComponent : rawCaption
    }
}

@MainActor
@Observable
public final class PhotoCollageModel {
    private struct LoadedThumbnail: Sendable {
        let id: UUID
        let image: CGImage
    }

    private struct FailedThumbnail: Sendable {
        let id: UUID
        let message: String
    }

    private struct LoadedThumbnails: Sendable {
        let images: [LoadedThumbnail]
        let failed: [FailedThumbnail]
    }

    private struct ExportOutcome: Sendable {
        let url: URL
        let bytes: Int64
    }

    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var renderTask: Task<Void, Never>?
    @ObservationIgnored private var exportTask: Task<Void, Never>?
    @ObservationIgnored private var copyTask: Task<Void, Never>?
    @ObservationIgnored private var temporaryExportDir: URL?

    public private(set) var items: [PhotoCollageItem] = []
    public private(set) var thumbnails: [UUID: CGImage] = [:]
    public private(set) var previewImage: CGImage?
    public private(set) var lastExportedURL: URL?
    public private(set) var lastExportedBytes: Int64?
    public private(set) var isWorking = false
    public private(set) var isRenderingPreview = false
    public private(set) var statusText: String?
    public private(set) var copiedRecently = false
    public var error: String?

    public var options = CollageOptions() {
        didSet {
            guard options != oldValue else { return }
            let previewRelevantChanged =
                options.layout != oldValue.layout
                || options.aspect != oldValue.aspect
                || options.background != oldValue.background
                || options.outerPadding != oldValue.outerPadding
                || options.spacing != oldValue.spacing
                || options.cornerRadius != oldValue.cornerRadius
                || options.showCaptions != oldValue.showCaptions
            guard previewRelevantChanged else { return }
            let debounce =
                options.outerPadding != oldValue.outerPadding
                || options.spacing != oldValue.spacing
                || options.cornerRadius != oldValue.cornerRadius
            schedulePreviewRender(debounced: debounce)
        }
    }

    public init(relaunchGate: RelaunchGate? = nil, recentOutputs: RecentOutputsStore? = nil) {
        self.relaunchGate = relaunchGate
        self.recentOutputs = recentOutputs
    }

    public var canExport: Bool {
        !isWorking && items.count >= 2
    }

    public var canAddMore: Bool {
        items.count < PhotoCollageRenderer.maxImages
    }

    public func addFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        error = nil

        var seen = Set(items.map { $0.url.standardizedFileURL.path })
        var appended = false
        var hitLimit = false

        for url in urls {
            let path = url.standardizedFileURL.path
            guard seen.insert(path).inserted else { continue }
            if items.count >= PhotoCollageRenderer.maxImages {
                hitLimit = true
                break
            }
            items.append(PhotoCollageItem(url: url))
            appended = true
        }

        if hitLimit {
            error = "Up to \(PhotoCollageRenderer.maxImages) photos can be included in a collage."
        }
        guard appended else { return }

        clearPreviousExport()
        loadMissingThumbnails()
    }

    public func moveItemLeft(id: UUID) {
        guard !isWorking, let index = items.firstIndex(where: { $0.id == id }), index > 0 else { return }
        items.swapAt(index, index - 1)
        clearPreviousExport()
        schedulePreviewRender(debounced: false)
    }

    public func moveItemRight(id: UUID) {
        guard
            !isWorking,
            let index = items.firstIndex(where: { $0.id == id }),
            index + 1 < items.count
        else { return }
        items.swapAt(index, index + 1)
        clearPreviousExport()
        schedulePreviewRender(debounced: false)
    }

    public func removeItem(id: UUID) {
        guard !isWorking else { return }
        items.removeAll { $0.id == id }
        thumbnails.removeValue(forKey: id)
        clearPreviousExport()
        schedulePreviewRender(debounced: false)
    }

    public func copyPreviewImage() {
        guard let image = previewImage else { return }
        copyTask?.cancel()
        error = nil
        copyTask = Task { [weak self] in
            do {
                let pngData = try await Task.detached(priority: .userInitiated) {
                    try PhotoCollageRenderer.encodePNG(image)
                }.value
                guard !Task.isCancelled else { return }
                Self.writePNGToClipboard(pngData)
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

    public func exportCollage(to directory: URL) {
        startExport(to: directory, isTemporary: false)
    }

    public func exportToTemporaryDirectory() {
        guard canExport else { return }
        let tempDir = URL.temporaryDirectory.appending(
            path: "filelab-collage-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        startExport(to: tempDir, isTemporary: true)
    }

    public func clear() {
        loadTask?.cancel()
        renderTask?.cancel()
        exportTask?.cancel()
        copyTask?.cancel()
        loadTask = nil
        renderTask = nil
        exportTask = nil
        copyTask = nil
        items = []
        thumbnails = [:]
        previewImage = nil
        clearPreviousExport()
        copiedRecently = false
        isWorking = false
        isRenderingPreview = false
        statusText = nil
        error = nil
    }

    public func cancelWork() {
        loadTask?.cancel()
        renderTask?.cancel()
        exportTask?.cancel()
        loadTask = nil
        renderTask = nil
        exportTask = nil
        isWorking = false
        isRenderingPreview = false
        statusText = nil
    }

    public func cancelAndWait() async {
        loadTask?.cancel()
        renderTask?.cancel()
        exportTask?.cancel()
        copyTask?.cancel()
        await loadTask?.value
        await renderTask?.value
        await exportTask?.value
        await copyTask?.value
        loadTask = nil
        renderTask = nil
        exportTask = nil
        copyTask = nil
        isWorking = false
        isRenderingPreview = false
        statusText = nil
        cleanupTemporaryExportDir()
    }

    func waitForPendingTasks() async {
        await loadTask?.value
        await renderTask?.value
        await exportTask?.value
        await copyTask?.value
    }

    private func loadMissingThumbnails() {
        let missing = items.compactMap { item -> (UUID, URL)? in
            thumbnails[item.id] == nil ? (item.id, item.url) : nil
        }
        guard !missing.isEmpty else {
            schedulePreviewRender(debounced: false)
            return
        }

        loadTask?.cancel()
        isWorking = true
        statusText = "Loading photos…"

        loadTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) { () -> LoadedThumbnails in
                var images: [LoadedThumbnail] = []
                var failed: [FailedThumbnail] = []
                for (id, url) in missing {
                    if Task.isCancelled { break }
                    do {
                        let cgImage = try PhotoCollageRenderer.loadOrientedImage(from: url, maxPixelSize: 800)
                        images.append(LoadedThumbnail(id: id, image: cgImage))
                    } catch {
                        failed.append(FailedThumbnail(id: id, message: error.localizedDescription))
                    }
                }
                return LoadedThumbnails(images: images, failed: failed)
            }
            let result = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else {
                self?.isWorking = false
                self?.statusText = nil
                return
            }
            self?.applyLoadedThumbnails(result)
        }
    }

    private func applyLoadedThumbnails(_ batch: LoadedThumbnails) {
        let validIDs = Set(items.map(\.id))
        for entry in batch.images where validIDs.contains(entry.id) {
            thumbnails[entry.id] = entry.image
        }
        if !batch.failed.isEmpty {
            let failedIDs = Set(batch.failed.map(\.id))
            items.removeAll { failedIDs.contains($0.id) }
            for id in failedIDs {
                thumbnails.removeValue(forKey: id)
            }
            if let firstError = batch.failed.first?.message {
                error = firstError
            }
        }
        isWorking = false
        statusText = nil
        schedulePreviewRender(debounced: false)
    }

    private func schedulePreviewRender(debounced: Bool) {
        renderTask?.cancel()
        let entries: [(image: CGImage, caption: String)] = items.compactMap { item in
            guard let image = thumbnails[item.id] else { return nil }
            return (image: image, caption: item.caption)
        }
        guard entries.count >= 2 else {
            previewImage = nil
            isRenderingPreview = false
            return
        }

        let currentOptions = options
        isRenderingPreview = true

        renderTask = Task { [weak self] in
            do {
                if debounced {
                    try await Task.sleep(for: .milliseconds(60))
                }
                try Task.checkCancellation()
                let worker = Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    return try PhotoCollageRenderer.render(
                        images: entries,
                        options: currentOptions,
                        scaleFactor: 0.35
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

    private func startExport(to directory: URL, isTemporary: Bool) {
        guard canExport else { return }
        exportTask?.cancel()
        error = nil
        clearPreviousExport()
        if isTemporary {
            temporaryExportDir = directory
        }

        let urls = items.map(\.url)
        let currentOptions = options
        let baseName = items.first.map { "\($0.caption)_collage" } ?? "Collage"
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        isWorking = true
        statusText = "Exporting collage…"

        exportTask = Task { [weak self] in
            defer {
                if let token {
                    Task { @MainActor in gate?.endIndependentWork(token) }
                }
            }
            do {
                let savedURL = try await PhotoCollageRenderer.exportToDirectory(
                    urls: urls,
                    directory: directory,
                    baseName: baseName,
                    options: currentOptions
                )
                guard !Task.isCancelled else {
                    if isTemporary {
                        try? FileManager.default.removeItem(at: directory)
                    }
                    self?.finishExportCancelled(isTemporary: isTemporary)
                    return
                }
                let bytes = (try? savedURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                self?.finishExportSuccess(
                    ExportOutcome(url: savedURL, bytes: bytes),
                    inputCount: urls.count
                )
            } catch is CancellationError {
                if isTemporary {
                    try? FileManager.default.removeItem(at: directory)
                }
                self?.finishExportCancelled(isTemporary: isTemporary)
            } catch {
                if isTemporary {
                    try? FileManager.default.removeItem(at: directory)
                }
                self?.finishExportFailure(error.localizedDescription, isTemporary: isTemporary)
            }
        }
    }

    private func finishExportSuccess(_ outcome: ExportOutcome, inputCount: Int) {
        lastExportedURL = outcome.url
        lastExportedBytes = outcome.bytes
        isWorking = false
        statusText = nil
        recentOutputs?.record(
            toolID: FileLabTool().id,
            actionTitle: "Photo Collage",
            outputs: [outcome.url],
            inputCount: inputCount
        )
    }

    private func finishExportCancelled(isTemporary: Bool) {
        if isTemporary {
            temporaryExportDir = nil
        }
        isWorking = false
        statusText = nil
    }

    private func finishExportFailure(_ message: String, isTemporary: Bool) {
        if isTemporary {
            temporaryExportDir = nil
        }
        error = message
        isWorking = false
        statusText = nil
    }

    private func clearPreviousExport() {
        lastExportedURL = nil
        lastExportedBytes = nil
        cleanupTemporaryExportDir()
    }

    private func cleanupTemporaryExportDir() {
        if let dir = temporaryExportDir {
            try? FileManager.default.removeItem(at: dir)
            temporaryExportDir = nil
        }
    }

    private static func writePNGToClipboard(_ pngData: Data) {
        #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setData(pngData, forType: .png)
        #elseif canImport(UIKit)
            if let image = UIImage(data: pngData) {
                UIPasteboard.general.image = image
            }
        #endif
    }
}

public struct PhotoCollageView: View {
    @Bindable private var model: PhotoCollageModel
    private let accentColor: Color
    @State private var isPickingImages = false
    @State private var isDropTargeted = false
    #if os(macOS)
        @State private var isPickingExportFolder = false
    #endif

    public init(model: PhotoCollageModel, accentColor: Color = .pink) {
        self.model = model
        self.accentColor = accentColor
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
            photosStripSection
            layoutAndCanvasSection
            frameAndCaptionsSection
            exportFormatSection
        }
        .formStyle(.grouped)
        .tint(accentColor)
        .safeAreaBar(edge: .bottom) {
            if model.isWorking {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text(model.statusText ?? "Working…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel", role: .cancel) { model.cancelWork() }
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal)
                .padding(.vertical, 12)
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(
                        accentColor,
                        style: StrokeStyle(lineWidth: 3, dash: [10, 6])
                    )
                    .background(accentColor.opacity(0.08), in: .rect(cornerRadius: 14))
                    .padding(8)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        #if os(iOS)
            .navigationTitle("Photo Collage")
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
                isPresented: $isPickingExportFolder,
                allowedContentTypes: [.folder]
            ) { result in
                if case .success(let folder) = result {
                    model.exportCollage(to: folder)
                }
            }
        #endif
    }

    private var previewSection: some View {
        Section {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.secondary.opacity(0.08))
                if let preview = model.previewImage {
                    Image(decorative: preview, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .padding(12)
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
            .frame(minHeight: 260, maxHeight: 380)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.secondary.opacity(0.2))
            )

            actionBar

            if let exportedURL = model.lastExportedURL {
                HStack(spacing: 10) {
                    Label("Exported \(exportedURL.lastPathComponent)", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let bytes = model.lastExportedBytes, bytes > 0 {
                        Text(bytes.formatted(.byteCount(style: .file)))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    ShareLink(item: exportedURL)
                        .font(.caption)
                    #if os(macOS)
                        Button("Reveal in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([exportedURL])
                        }
                        .font(.caption)
                    #endif
                }
            }
        } header: {
            HStack {
                Text("Preview")
                Spacer()
                Text("\(model.options.aspect.dimensionsLabel) px")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var emptyCanvasPlaceholder: some View {
        VStack(spacing: 10) {
            Image(systemName: "square.grid.2x2.fill")
                .font(.largeTitle)
                .foregroundStyle(accentColor)
            Text(
                model.items.count == 1
                    ? "Add at least 1 more photo to compose a collage."
                    : "Drop 2 to \(PhotoCollageRenderer.maxImages) photos here or choose files to build a collage."
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 340)
        }
        .padding(24)
    }

    private var actionBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button("Add Photos…", systemImage: "photo.badge.plus") {
                    isPickingImages = true
                }
                .buttonStyle(.bordered)
                .disabled(model.isWorking || !model.canAddMore)

                Spacer()

                if !model.items.isEmpty {
                    Button("Clear", role: .destructive) {
                        model.clear()
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.isWorking)
                }
            }

            if model.items.count >= 2 {
                HStack(spacing: 8) {
                    Button(
                        model.copiedRecently ? "Copied" : "Copy Image",
                        systemImage: model.copiedRecently ? "checkmark" : "doc.on.clipboard"
                    ) {
                        model.copyPreviewImage()
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.isWorking || model.previewImage == nil)

                    Button("Export Collage…", systemImage: "square.and.arrow.down") {
                        #if os(macOS)
                            isPickingExportFolder = true
                        #else
                            model.exportToTemporaryDirectory()
                        #endif
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canExport)

                    Spacer()
                }
            }
        }
    }

    private var photosStripSection: some View {
        Section("Photos (\(model.items.count)/\(PhotoCollageRenderer.maxImages))") {
            if model.items.isEmpty {
                Text("Photos appear here in collage order. Reorder or remove any image before exporting.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                            photoStripCard(item: item, index: index, total: model.items.count)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private func photoStripCard(item: PhotoCollageItem, index: Int, total: Int) -> some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topLeading) {
                if let thumb = model.thumbnails[item.id] {
                    Image(decorative: thumb, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 78, height: 78)
                        .clipShape(.rect(cornerRadius: 8))
                } else {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.secondary.opacity(0.14))
                        .frame(width: 78, height: 78)
                        .overlay(ProgressView().controlSize(.small))
                }

                Text("\(index + 1)")
                    .font(.caption2.bold().monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.65), in: .capsule)
                    .padding(4)
            }

            Text(item.caption)
                .font(.caption2)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 78)

            HStack(spacing: 6) {
                Button {
                    model.moveItemLeft(id: item.id)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(model.isWorking || index == 0)
                .accessibilityLabel("Move \(item.caption) left")

                Button {
                    model.moveItemRight(id: item.id)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(model.isWorking || index + 1 >= total)
                .accessibilityLabel("Move \(item.caption) right")

                Button(role: .destructive) {
                    model.removeItem(id: item.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(model.isWorking)
                .accessibilityLabel("Remove \(item.caption)")
            }
        }
        .padding(8)
        .background(Color.secondary.opacity(0.08), in: .rect(cornerRadius: 10))
    }

    private var layoutAndCanvasSection: some View {
        Section("Layout & Canvas") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Layout")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(CollageLayoutStyle.allCases) { style in
                            layoutPill(style)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Aspect Ratio")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(CollageAspectPreset.allCases) { preset in
                            aspectPill(preset)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Background")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(CollageBackgroundStyle.allCases) { style in
                            backgroundSwatch(style)
                        }
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 2)
                }
            }
        }
    }

    private var frameAndCaptionsSection: some View {
        Section("Spacing & Captions") {
            integerSliderRow(
                title: "Outer Padding",
                value: $model.options.outerPadding,
                range: 0...120,
                suffix: "px"
            )
            integerSliderRow(
                title: "Cell Spacing",
                value: $model.options.spacing,
                range: 0...80,
                suffix: "px"
            )
            integerSliderRow(
                title: "Corner Radius",
                value: $model.options.cornerRadius,
                range: 0...64,
                suffix: "px"
            )

            Toggle(isOn: $model.options.showCaptions) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Show Captions")
                    Text("Render clean filename labels along the bottom of each photo.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(model.isWorking)
        }
    }

    private var exportFormatSection: some View {
        Section("Export Format") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Format")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(CollageExportFormat.allCases) { format in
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
                        Text("\(Int((model.options.jpegQuality * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $model.options.jpegQuality, in: 0.5...1.0, step: 0.05)
                        .disabled(model.isWorking)
                }
            }

            Text("Exports render a clean metadata-free image without EXIF or GPS tags.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func layoutPill(_ style: CollageLayoutStyle) -> some View {
        let isSelected = model.options.layout == style
        return Button {
            model.options.layout = style
        } label: {
            Label(style.title, systemImage: style.systemImage)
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

    private func aspectPill(_ preset: CollageAspectPreset) -> some View {
        let isSelected = model.options.aspect == preset
        return Button {
            model.options.aspect = preset
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(preset.title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                Text(preset.dimensionsLabel)
                    .font(.caption2.monospacedDigit())
                    .opacity(isSelected ? 0.9 : 0.7)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .background(
                isSelected ? accentColor : Color.secondary.opacity(0.14),
                in: .rect(cornerRadius: 10)
            )
        }
        .buttonStyle(.plain)
        .disabled(model.isWorking)
        .accessibilityLabel("\(preset.title), \(preset.dimensionsLabel)")
    }

    private func backgroundSwatch(_ style: CollageBackgroundStyle) -> some View {
        let isSelected = model.options.background == style
        let rgb = style.colorsRGB
        return Button {
            model.options.background = style
        } label: {
            VStack(spacing: 4) {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: rgb.start.0, green: rgb.start.1, blue: rgb.start.2),
                                Color(red: rgb.end.0, green: rgb.end.1, blue: rgb.end.2),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 28, height: 28)
                    .overlay(
                        Circle()
                            .strokeBorder(Color.secondary.opacity(0.35), lineWidth: 1)
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(
                                isSelected ? accentColor : Color.clear,
                                lineWidth: 2.5
                            )
                            .padding(-3)
                    )
                Text(style.title)
                    .font(.caption2)
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
        }
        .buttonStyle(.plain)
        .disabled(model.isWorking)
        .accessibilityLabel(style.title)
    }

    private func formatPill(_ format: CollageExportFormat) -> some View {
        let isSelected = model.options.format == format
        return Button {
            model.options.format = format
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

    private func integerSliderRow(
        title: String,
        value: Binding<Int>,
        range: ClosedRange<Int>,
        suffix: String
    ) -> some View {
        let doubleBinding = Binding<Double>(
            get: { Double(value.wrappedValue) },
            set: { value.wrappedValue = Int($0.rounded()) }
        )
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text("\(value.wrappedValue) \(suffix)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(
                value: doubleBinding,
                in: Double(range.lowerBound)...Double(range.upperBound),
                step: 1
            )
            .disabled(model.isWorking)
        }
    }
}
