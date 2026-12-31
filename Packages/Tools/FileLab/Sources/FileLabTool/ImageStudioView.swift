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
public final class ImageStudioModel {
    private struct RenderOutcome: Sendable {
        let preview: CGImage
        let newCutout: CGImage?
    }

    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var cutoutImage: CGImage?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var renderTask: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var copyTask: Task<Void, Never>?

    public private(set) var sourceImage: CGImage?
    public private(set) var previewImage: CGImage?
    public private(set) var sourceName = "Screenshot"
    public private(set) var lastSavedURL: URL?
    public private(set) var isWorking = false
    public private(set) var isRenderingPreview = false
    public private(set) var statusText: String?
    public private(set) var copiedRecently = false
    public var error: String?

    public var removeBackgroundEnabled = false {
        didSet {
            guard removeBackgroundEnabled != oldValue else { return }
            schedulePreviewRender(debounced: false)
        }
    }

    public var options = ScreenshotBeautifyOptions() {
        didSet {
            guard options != oldValue else { return }
            let debounce =
                options.paddingRatio != oldValue.paddingRatio
                || options.cornerRadiusRatio != oldValue.cornerRadiusRatio
                || options.shadowOpacity != oldValue.shadowOpacity
            schedulePreviewRender(debounced: debounce)
        }
    }

    public var isRedacting = false
    public var redactionStyle: RedactionStyle = .blur

    public init(relaunchGate: RelaunchGate? = nil, recentOutputs: RecentOutputsStore? = nil) {
        self.relaunchGate = relaunchGate
        self.recentOutputs = recentOutputs
    }

    public func loadImage(from url: URL) {
        loadTask?.cancel()
        renderTask?.cancel()
        error = nil
        lastSavedURL = nil
        cutoutImage = nil
        isWorking = true
        statusText = "Loading image…"

        let stem = url.deletingPathExtension().lastPathComponent
        let displayName = stem.isEmpty ? "Screenshot" : stem

        loadTask = Task { [weak self] in
            do {
                let loaded = try await Task.detached(priority: .userInitiated) {
                    try ImageStudioProcessor.loadCGImage(from: url)
                }.value
                guard !Task.isCancelled else { return }
                self?.applyLoadedImage(loaded, name: displayName)
            } catch is CancellationError {
                self?.isWorking = false
                self?.statusText = nil
            } catch {
                self?.error = error.localizedDescription
                self?.isWorking = false
                self?.statusText = nil
            }
        }
    }

    public func loadImage(from data: Data, suggestedName: String = "Clipboard") {
        loadTask?.cancel()
        renderTask?.cancel()
        error = nil
        lastSavedURL = nil
        cutoutImage = nil
        isWorking = true
        statusText = "Loading image…"

        let displayName = suggestedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Clipboard" : suggestedName

        loadTask = Task { [weak self] in
            do {
                let loaded = try await Task.detached(priority: .userInitiated) {
                    try ImageStudioProcessor.loadCGImage(from: data)
                }.value
                guard !Task.isCancelled else { return }
                self?.applyLoadedImage(loaded, name: displayName)
            } catch is CancellationError {
                self?.isWorking = false
                self?.statusText = nil
            } catch {
                self?.error = error.localizedDescription
                self?.isWorking = false
                self?.statusText = nil
            }
        }
    }

    public func pasteFromClipboard() {
        error = nil
        #if os(macOS)
            let pasteboard = NSPasteboard.general
            if let png = pasteboard.data(forType: .png), !png.isEmpty {
                loadImage(from: png, suggestedName: "Clipboard")
                return
            }
            if let tiff = pasteboard.data(forType: .tiff), !tiff.isEmpty {
                loadImage(from: tiff, suggestedName: "Clipboard")
                return
            }
            let jpegType = NSPasteboard.PasteboardType(UTType.jpeg.identifier)
            if let jpeg = pasteboard.data(forType: jpegType), !jpeg.isEmpty {
                loadImage(from: jpeg, suggestedName: "Clipboard")
                return
            }
            let heicType = NSPasteboard.PasteboardType(UTType.heic.identifier)
            if let heic = pasteboard.data(forType: heicType), !heic.isEmpty {
                loadImage(from: heic, suggestedName: "Clipboard")
                return
            }
            if let urls = pasteboard.readObjects(
                forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]
            ) as? [URL],
                let first = urls.first
            {
                loadImage(from: first)
                return
            }
            error = "Clipboard does not contain an image."
        #elseif canImport(UIKit)
            let pasteboard = UIPasteboard.general
            for type in [UTType.png, UTType.jpeg, UTType.heic] {
                if let data = pasteboard.data(forPasteboardType: type.identifier), !data.isEmpty {
                    loadImage(from: data, suggestedName: "Clipboard")
                    return
                }
            }
            if let image = pasteboard.image, let cgImage = image.cgImage {
                loadTask?.cancel()
                renderTask?.cancel()
                lastSavedURL = nil
                applyLoadedImage(cgImage, name: "Clipboard")
                return
            }
            error = "Clipboard does not contain an image."
        #endif
    }

    public func addRedaction(_ rect: BlurRedactionRect) {
        guard rect.width >= 0.01, rect.height >= 0.01 else { return }
        options.redactions.append(rect)
    }

    public func undoLastRedaction() {
        guard !options.redactions.isEmpty else { return }
        options.redactions.removeLast()
    }

    public func clearRedactions() {
        guard !options.redactions.isEmpty else { return }
        options.redactions.removeAll()
    }

    public func copyPreviewPNG() {
        guard let image = previewImage else { return }
        copyTask?.cancel()
        error = nil
        copyTask = Task { [weak self] in
            do {
                let pngData = try await Task.detached(priority: .userInitiated) {
                    try ImageStudioProcessor.encodePNG(image)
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

    public func savePNG(to directory: URL) {
        guard let image = previewImage, !isWorking else { return }
        saveTask?.cancel()
        error = nil
        lastSavedURL = nil
        isWorking = true
        statusText = "Saving PNG…"

        let baseName = sourceName
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        saveTask = Task { [weak self] in
            defer {
                if let token {
                    Task { @MainActor in gate?.endIndependentWork(token) }
                }
            }
            do {
                let savedURL = try await Task.detached(priority: .userInitiated) {
                    try ImageStudioProcessor.savePNG(image, to: directory, baseName: baseName)
                }.value
                guard !Task.isCancelled else { return }
                self?.lastSavedURL = savedURL
                self?.isWorking = false
                self?.statusText = nil
                self?.recentOutputs?.record(
                    toolID: FileLabTool().id,
                    actionTitle: FileLabAction.imageStudio.title,
                    outputs: [savedURL],
                    inputCount: 1
                )
            } catch is CancellationError {
                self?.isWorking = false
                self?.statusText = nil
            } catch {
                self?.error = error.localizedDescription
                self?.isWorking = false
                self?.statusText = nil
            }
        }
    }

    public func clear() {
        loadTask?.cancel()
        renderTask?.cancel()
        saveTask?.cancel()
        copyTask?.cancel()
        loadTask = nil
        renderTask = nil
        saveTask = nil
        copyTask = nil
        sourceImage = nil
        cutoutImage = nil
        previewImage = nil
        sourceName = "Screenshot"
        lastSavedURL = nil
        removeBackgroundEnabled = false
        isRedacting = false
        options.redactions = []
        copiedRecently = false
        isWorking = false
        isRenderingPreview = false
        statusText = nil
        error = nil
    }

    public func cancelWork() {
        loadTask?.cancel()
        renderTask?.cancel()
        saveTask?.cancel()
        loadTask = nil
        renderTask = nil
        saveTask = nil
        isWorking = false
        isRenderingPreview = false
        statusText = nil
    }

    public func cancelAndWait() async {
        loadTask?.cancel()
        renderTask?.cancel()
        saveTask?.cancel()
        copyTask?.cancel()
        await loadTask?.value
        await renderTask?.value
        await saveTask?.value
        await copyTask?.value
        loadTask = nil
        renderTask = nil
        saveTask = nil
        copyTask = nil
        isWorking = false
        isRenderingPreview = false
        statusText = nil
    }

    func waitForPendingTasks() async {
        await loadTask?.value
        await renderTask?.value
        await saveTask?.value
        await copyTask?.value
    }

    private func applyLoadedImage(_ image: CGImage, name: String) {
        sourceImage = image
        sourceName = name
        cutoutImage = nil
        options.redactions = []
        isWorking = false
        statusText = nil
        schedulePreviewRender(debounced: false)
    }

    private func schedulePreviewRender(debounced: Bool) {
        renderTask?.cancel()
        guard let source = sourceImage else {
            previewImage = nil
            isRenderingPreview = false
            return
        }

        let needsCutout = removeBackgroundEnabled
        let cachedCutout = cutoutImage
        let currentOptions = options

        error = nil
        isRenderingPreview = true
        let runningVision = needsCutout && cachedCutout == nil
        if runningVision {
            isWorking = true
            statusText = "Removing background…"
        }

        renderTask = Task { [weak self] in
            do {
                if debounced {
                    try await Task.sleep(for: .milliseconds(50))
                }
                let outcome = try await Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    let workingImage: CGImage
                    let computedCutout: CGImage?
                    if needsCutout {
                        if let cachedCutout {
                            workingImage = cachedCutout
                            computedCutout = nil
                        } else {
                            let cutout = try ImageStudioProcessor.removeBackground(from: source)
                            try Task.checkCancellation()
                            workingImage = cutout
                            computedCutout = cutout
                        }
                    } else {
                        workingImage = source
                        computedCutout = nil
                    }
                    let rendered = ImageStudioProcessor.beautify(workingImage, options: currentOptions)
                    return RenderOutcome(preview: rendered, newCutout: computedCutout)
                }.value

                guard !Task.isCancelled else { return }
                if let newCutout = outcome.newCutout {
                    self?.cutoutImage = newCutout
                }
                self?.previewImage = outcome.preview
                self?.isRenderingPreview = false
                if runningVision {
                    self?.isWorking = false
                    self?.statusText = nil
                }
            } catch is CancellationError {
                self?.isRenderingPreview = false
                if runningVision {
                    self?.isWorking = false
                    self?.statusText = nil
                }
            } catch {
                self?.error = error.localizedDescription
                self?.isRenderingPreview = false
                if runningVision {
                    self?.isWorking = false
                    self?.statusText = nil
                }
            }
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

public struct ImageStudioActionView: View {
    private enum CanvasMode: String, CaseIterable, Identifiable {
        case preview
        case compare

        var id: String { rawValue }
    }

    private static let accentColor: Color = FileLabAction.imageStudio.color

    @Bindable private var model: ImageStudioModel
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var isPickingImage = false
    @State private var isPickingSaveFolder = false
    @State private var isDropTargeted = false
    @State private var canvasMode: CanvasMode = .preview
    @State private var splitFraction: CGFloat = 0.5
    @State private var dragStartPoint: CGPoint?
    @State private var dragCurrentPoint: CGPoint?
    #if os(macOS)
        @State private var isInspectorPresented = true
    #else
        @State private var isInspectorPresented = false
    #endif

    public init(model: ImageStudioModel) {
        self.model = model
    }

    private var canCompare: Bool {
        model.sourceImage != nil && model.previewImage != nil
    }

    public var body: some View {
        Group {
            if model.sourceImage == nil {
                emptyDropStage
            } else {
                StudioCanvasInspectorLayout(
                    inspectorTitle: "Studio Controls",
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
            }
        }
        #if os(macOS)
            .toolbar {
                if model.sourceImage != nil {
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
            .navigationTitle(FileLabAction.imageStudio.title)
        #endif
        .dropDestination(for: URL.self) { urls, _ in
            guard let first = urls.first else { return false }
            model.loadImage(from: first)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .studioFileImporter(
            isPresented: $isPickingImage,
            allowedContentTypes: [.image]
        ) { result in
            if case .success(let url) = result {
                model.loadImage(from: url)
            }
        }
        .studioFileImporter(
            isPresented: $isPickingSaveFolder,
            allowedContentTypes: [.folder]
        ) { result in
            if case .success(let folder) = result {
                model.savePNG(to: folder)
            }
        }
        .onChange(of: model.copiedRecently) { _, isCopied in
            if isCopied {
                studioToast?.show("Copied to clipboard")
            }
        }
        .onChange(of: model.isRedacting) { _, isRedacting in
            if isRedacting && canvasMode != .preview {
                setCanvasMode(.preview)
            }
        }
        .onChange(of: model.sourceImage == nil) { _, isEmpty in
            if isEmpty {
                canvasMode = .preview
                splitFraction = 0.5
            }
        }
    }

    private var emptyDropStage: some View {
        VStack {
            Spacer(minLength: 16)
            VStack(spacing: density.sectionSpacing) {
                StudioHeroDropCanvas(
                    title: "Drop a Screenshot or Image",
                    subtitle:
                        "Remove backgrounds offline, frame screenshots with gradients and shadows, or blur redact.",
                    systemImage: FileLabAction.imageStudio.systemImage,
                    tint: Self.accentColor,
                    badges: ["BG Remove", "Frame", "Blur Redact", "PNG"],
                    primaryButtonTitle: "Choose Image…",
                    secondaryButtonTitle: "Paste Clipboard",
                    isTargeted: isDropTargeted,
                    onPrimaryAction: { isPickingImage = true },
                    onSecondaryAction: { model.pasteFromClipboard() }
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
            visualPreviewStage

            if let error = model.error {
                errorBanner(error)
            }

            if let savedURL = model.lastSavedURL, !model.isWorking {
                resultBar(savedURL)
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
            if canvasMode == .compare && model.isRenderingPreview {
                ProgressView()
                    .controlSize(.small)
                    .padding(6)
                    .studioGlassSurface(cornerRadius: 999)
                    .accessibilityLabel("Updating preview")
            }
        }
    }

    private var canvasModeToggle: some View {
        HStack(spacing: 3) {
            canvasModeButton(.preview, title: "Preview", systemImage: "eye")
            canvasModeButton(.compare, title: "Compare", systemImage: "rectangle.split.2x1")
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
            setCanvasMode(mode)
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

    private func setCanvasMode(_ mode: CanvasMode) {
        if reduceMotion {
            canvasMode = mode
        } else {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                canvasMode = mode
            }
        }
    }

    private var sourceToolbarStrip: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: FileLabAction.imageStudio.systemImage)
                    .foregroundStyle(Self.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.sourceName)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let preview = model.previewImage {
                        Text("\(preview.width) × \(preview.height) px")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else if let source = model.sourceImage {
                        Text("\(source.width) × \(source.height) px")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
            }

            HStack(spacing: 8) {
                Button("Paste", systemImage: "doc.on.clipboard") {
                    StudioHaptics.selection()
                    model.pasteFromClipboard()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.isWorking)

                Button("Replace…", systemImage: "photo.on.rectangle") {
                    isPickingImage = true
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

    @ViewBuilder
    private var visualPreviewStage: some View {
        let shape = RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)
        if canvasMode == .compare,
            let originalImage = model.sourceImage,
            let processedImage = model.previewImage
        {
            StudioBeforeAfterSlider(
                splitFraction: $splitFraction,
                metrics: StudioBeforeAfterMetrics(
                    beforeLabel: "Original",
                    afterLabel: "Edited",
                    beforeDimensions: "\(originalImage.width)×\(originalImage.height)",
                    afterDimensions: "\(processedImage.width)×\(processedImage.height)"
                ),
                allowsZoom: true
            ) {
                StudioComparisonImageLayer(image: originalImage, showsCheckerboard: true)
            } after: {
                StudioComparisonImageLayer(image: processedImage, showsCheckerboard: true)
            }
            .frame(maxWidth: .infinity, minHeight: 260, maxHeight: .infinity)
            .overlay {
                if isDropTargeted {
                    shape
                        .strokeBorder(Self.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [9, 5]))
                        .background(Self.accentColor.opacity(0.10), in: shape)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        } else {
            ZStack {
                CheckerboardBackground()

                if let preview = model.previewImage {
                    interactivePreview(preview)
                        .padding(14)
                } else {
                    loadingCanvasPlaceholder
                }

                if let preview = model.previewImage {
                    VStack {
                        HStack {
                            HStack(spacing: 6) {
                                Image(systemName: model.isRedacting ? "eye.slash.fill" : "aspectratio")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Self.accentColor)
                                Text("\(preview.width) × \(preview.height) px")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                if model.isRedacting {
                                    Text("• Drag to redact")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(Self.accentColor)
                                } else if model.removeBackgroundEnabled {
                                    Text("• Cutout")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(.ultraThinMaterial, in: .capsule)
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

                if model.isRenderingPreview {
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
                if isDropTargeted {
                    shape
                        .strokeBorder(Self.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [9, 5]))
                        .background(Self.accentColor.opacity(0.10), in: shape)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                } else {
                    shape
                        .strokeBorder(Color.secondary.opacity(0.22), lineWidth: 1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private var loadingCanvasPlaceholder: some View {
        VStack(spacing: 10) {
            ProgressView()
                .controlSize(.regular)
            Text("Rendering preview…")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(24)
    }

    private var inspectorForm: some View {
        Form {
            backgroundAndFrameSection
            redactionSection
            exportSection
        }
        .formStyle(.grouped)
        .tint(Self.accentColor)
    }

    private var workingProgressBar: some View {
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

    private func resultBar(_ savedURL: URL) -> some View {
        let subtitle: String? =
            if let preview = model.previewImage {
                "\(preview.width) × \(preview.height) px • PNG"
            } else {
                "Saved PNG"
            }
        return StudioResultBar(
            title: savedURL.lastPathComponent,
            subtitle: subtitle,
            tint: .green,
            outputURLs: [savedURL]
        ) {
            #if os(macOS)
                Button("Reveal in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([savedURL])
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                ShareLink(item: savedURL) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            #else
                ShareLink(item: savedURL) {
                    Label("Share PNG", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            #endif
        }
    }

    private func interactivePreview(_ preview: CGImage) -> some View {
        GeometryReader { proxy in
            let fitted = fittedImageSize(for: preview, inside: proxy.size)
            ZStack(alignment: .topLeading) {
                Image(decorative: preview, scale: 1)
                    .resizable()
                    .frame(width: fitted.width, height: fitted.height)

                if let activeRect = activeDragRect(in: fitted) {
                    Rectangle()
                        .fill(Self.accentColor.opacity(0.22))
                        .overlay(
                            Rectangle()
                                .strokeBorder(
                                    Self.accentColor,
                                    style: StrokeStyle(lineWidth: 2, dash: [5, 3])
                                )
                        )
                        .frame(width: activeRect.width, height: activeRect.height)
                        .offset(x: activeRect.minX, y: activeRect.minY)
                        .allowsHitTesting(false)
                }

                if model.isRedacting {
                    Color.clear
                        .frame(width: fitted.width, height: fitted.height)
                        .contentShape(.rect)
                        .gesture(
                            DragGesture(minimumDistance: 2, coordinateSpace: .local)
                                .onChanged { value in
                                    dragStartPoint = value.startLocation
                                    dragCurrentPoint = value.location
                                }
                                .onEnded { value in
                                    commitRedaction(
                                        from: value.startLocation,
                                        to: value.location,
                                        in: fitted
                                    )
                                    dragStartPoint = nil
                                    dragCurrentPoint = nil
                                }
                        )
                }
            }
            .frame(width: fitted.width, height: fitted.height)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
    }

    private var backgroundAndFrameSection: some View {
        Section("Background & Frame") {
            Toggle(isOn: $model.removeBackgroundEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Remove Background")
                    Text("Isolate the foreground subject offline with Vision.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(model.isWorking)

            VStack(alignment: .leading, spacing: 8) {
                Text("Backdrop")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(ImageBackdropStyle.allCases) { style in
                            backdropSwatch(style)
                        }
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 2)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Aspect Ratio")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ImageAspectRatioPreset.allCases) { preset in
                            aspectRatioPill(preset)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            sliderRow(
                title: "Padding",
                value: $model.options.paddingRatio,
                range: 0...0.35,
                formatted: "\(Int((model.options.paddingRatio * 100).rounded()))%"
            )
            sliderRow(
                title: "Corner Radius",
                value: $model.options.cornerRadiusRatio,
                range: 0...0.15,
                formatted: "\(Int((model.options.cornerRadiusRatio * 100).rounded()))%"
            )
            sliderRow(
                title: "Shadow",
                value: $model.options.shadowOpacity,
                range: 0...1,
                formatted: "\(Int((model.options.shadowOpacity * 100).rounded()))%"
            )
        }
    }

    private var redactionSection: some View {
        Section("Redaction") {
            Toggle(isOn: $model.isRedacting) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Blur Redact")
                    Text("Drag across the preview to obscure sensitive regions.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Picker("Redaction Style", selection: $model.redactionStyle) {
                ForEach(RedactionStyle.allCases) { style in
                    Label(style.title, systemImage: style.systemImage).tag(style)
                }
            }
            .pickerStyle(.segmented)

            HStack(spacing: 8) {
                Text(
                    model.options.redactions.count == 1
                        ? "1 redaction region"
                        : "\(model.options.redactions.count) redaction regions"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                Spacer()
                Button("Undo", systemImage: "arrow.uturn.backward") {
                    StudioHaptics.selection()
                    model.undoLastRedaction()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.options.redactions.isEmpty)

                Button("Clear", role: .destructive) {
                    StudioHaptics.selection()
                    model.clearRedactions()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.options.redactions.isEmpty)
            }
        }
    }

    private var exportSection: some View {
        Section("Export") {
            Button {
                StudioHaptics.lightImpact()
                model.copyPreviewPNG()
            } label: {
                Label(
                    model.copiedRecently ? "Copied PNG" : "Copy PNG",
                    systemImage: model.copiedRecently ? "checkmark" : "doc.on.clipboard"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(model.previewImage == nil || model.isWorking)

            Button {
                StudioHaptics.lightImpact()
                #if os(macOS)
                    isPickingSaveFolder = true
                #else
                    isInspectorPresented = false
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(350))
                        isPickingSaveFolder = true
                    }
                #endif
            } label: {
                Label("Save PNG…", systemImage: "square.and.arrow.down")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.previewImage == nil || model.isWorking)
        }
    }

    private func backdropSwatch(_ style: ImageBackdropStyle) -> some View {
        let isSelected = model.options.backdrop == style
        return Button {
            StudioHaptics.selection()
            model.options.backdrop = style
        } label: {
            VStack(spacing: 4) {
                ZStack {
                    if let rgb = style.gradientRGB {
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
                    } else {
                        CheckerboardBackground(tileSize: 6)
                            .clipShape(.circle)
                            .overlay(Circle().strokeBorder(Color.secondary.opacity(0.35), lineWidth: 1))
                    }
                }
                .frame(width: 28, height: 28)
                .overlay(
                    Circle()
                        .strokeBorder(
                            isSelected ? Self.accentColor : Color.clear,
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
        .accessibilityLabel(style.title)
    }

    private func aspectRatioPill(_ preset: ImageAspectRatioPreset) -> some View {
        let isSelected = model.options.aspectRatio == preset
        return Button {
            StudioHaptics.selection()
            model.options.aspectRatio = preset
        } label: {
            Text(preset.title)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(
                    isSelected ? Self.accentColor : Color.secondary.opacity(0.14),
                    in: .capsule
                )
        }
        .buttonStyle(.plain)
    }

    private func sliderRow(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        formatted: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text(formatted)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
        }
    }

    private func fittedImageSize(for image: CGImage, inside container: CGSize) -> CGSize {
        guard container.width > 0, container.height > 0, image.width > 0, image.height > 0 else {
            return .zero
        }
        let imageAspect = CGFloat(image.width) / CGFloat(image.height)
        let containerAspect = container.width / container.height
        if imageAspect > containerAspect {
            return CGSize(width: container.width, height: container.width / imageAspect)
        } else {
            return CGSize(width: container.height * imageAspect, height: container.height)
        }
    }

    private func activeDragRect(in bounds: CGSize) -> CGRect? {
        guard let start = dragStartPoint, let current = dragCurrentPoint, bounds.width > 0, bounds.height > 0 else {
            return nil
        }
        let minX = max(0, min(start.x, current.x))
        let maxX = min(bounds.width, max(start.x, current.x))
        let minY = max(0, min(start.y, current.y))
        let maxY = min(bounds.height, max(start.y, current.y))
        return CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
    }

    private func commitRedaction(from start: CGPoint, to end: CGPoint, in bounds: CGSize) {
        guard let source = model.sourceImage, bounds.width > 0, bounds.height > 0 else { return }

        let previewMinX = Double(min(max(min(start.x, end.x) / bounds.width, 0), 1))
        let previewMaxX = Double(min(max(max(start.x, end.x) / bounds.width, 0), 1))
        let previewMinY = Double(min(max(min(start.y, end.y) / bounds.height, 0), 1))
        let previewMaxY = Double(min(max(max(start.y, end.y) / bounds.height, 0), 1))

        let layout = ImageStudioProcessor.layoutMetrics(
            for: CGSize(width: source.width, height: source.height),
            options: model.options
        )
        let canvasW = Double(layout.canvasSize.width)
        let canvasH = Double(layout.canvasSize.height)
        guard canvasW > 0, canvasH > 0, layout.contentRect.width > 0, layout.contentRect.height > 0 else {
            return
        }

        let contentLeft = Double(layout.contentRect.minX) / canvasW
        let contentWidth = Double(layout.contentRect.width) / canvasW
        let contentTop = Double(layout.canvasSize.height - layout.contentRect.maxY) / canvasH
        let contentHeight = Double(layout.contentRect.height) / canvasH

        let srcMinX = min(max((previewMinX - contentLeft) / contentWidth, 0), 1)
        let srcMaxX = min(max((previewMaxX - contentLeft) / contentWidth, 0), 1)
        let srcMinY = min(max((previewMinY - contentTop) / contentHeight, 0), 1)
        let srcMaxY = min(max((previewMaxY - contentTop) / contentHeight, 0), 1)

        let rect = BlurRedactionRect(
            minX: srcMinX,
            minY: srcMinY,
            width: srcMaxX - srcMinX,
            height: srcMaxY - srcMinY,
            style: model.redactionStyle
        )
        model.addRedaction(rect)
    }
}

private struct CheckerboardBackground: View {
    var tileSize: CGFloat = 12

    var body: some View {
        Canvas { context, size in
            let cols = Int(ceil(size.width / tileSize))
            let rows = Int(ceil(size.height / tileSize))
            let light = Color.secondary.opacity(0.08)
            let dark = Color.secondary.opacity(0.18)
            for row in 0..<rows {
                for col in 0..<cols {
                    let rect = CGRect(
                        x: CGFloat(col) * tileSize,
                        y: CGFloat(row) * tileSize,
                        width: tileSize,
                        height: tileSize
                    )
                    context.fill(Path(rect), with: .color((row + col).isMultiple(of: 2) ? light : dark))
                }
            }
        }
    }
}
