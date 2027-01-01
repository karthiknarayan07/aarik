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

public enum ColorPaletteAndSlicerTab: String, CaseIterable, Identifiable, Sendable {
    case paletteContrast = "palette-contrast"
    case assetSlicer = "asset-slicer"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .paletteContrast: "Palette & Contrast"
        case .assetSlicer: "Asset Slicer"
        }
    }

    public var systemImage: String {
        switch self {
        case .paletteContrast: "paintpalette"
        case .assetSlicer: "square.grid.2x2"
        }
    }
}

@MainActor
@Observable
public final class ColorPaletteAndSlicerModel {
    private struct LoadedImageOutcome: Sendable {
        let image: CGImage
        let swatches: [ExtractedColorSwatch]
    }

    public static let actionTitle = "Palette & Asset Slicer"
    public static let tintColor: Color = .pink

    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var currentTask: Task<Void, Never>?
    @ObservationIgnored private var temporaryExportDir: URL?

    public var selectedTab: ColorPaletteAndSlicerTab = .paletteContrast
    public private(set) var sourceURL: URL?
    public private(set) var previewImage: CGImage?
    public private(set) var sourceName = "Image"
    public private(set) var swatches: [ExtractedColorSwatch] = []
    public var foregroundSwatchID: String?
    public var backgroundSwatchID: String?
    public var selectedTokenFormat: PaletteTokenFormat = .cssVariables
    public var selectedPreset: AssetSlicePreset = .appleAppIcon
    public private(set) var sliceResult: AssetSliceResult?
    public private(set) var isWorking = false
    public private(set) var statusText: String?
    public var error: String?

    public var swatchCount = 6 {
        didSet {
            let clamped = min(max(swatchCount, 2), 12)
            if swatchCount != clamped {
                swatchCount = clamped
                return
            }
            guard swatchCount != oldValue else { return }
            reextractPaletteIfLoaded()
        }
    }

    public init(relaunchGate: RelaunchGate? = nil, recentOutputs: RecentOutputsStore? = nil) {
        self.relaunchGate = relaunchGate
        self.recentOutputs = recentOutputs
    }

    public var foregroundSwatch: ExtractedColorSwatch? {
        if let foregroundSwatchID, let match = swatches.first(where: { $0.id == foregroundSwatchID }) {
            return match
        }
        return swatches.first
    }

    public var backgroundSwatch: ExtractedColorSwatch? {
        if let backgroundSwatchID, let match = swatches.first(where: { $0.id == backgroundSwatchID }) {
            return match
        }
        if swatches.count > 1 {
            return swatches[1]
        }
        return swatches.first
    }

    public var contrastReport: WCAGContrastReport? {
        guard let fg = foregroundSwatch, let bg = backgroundSwatch else { return nil }
        return ColorPaletteAnalyzer.contrastReport(foreground: fg, background: bg)
    }

    public var exportedTokens: String {
        ColorPaletteAnalyzer.exportPaletteTokens(swatches, format: selectedTokenFormat)
    }

    public var previewSpecs: [AssetSliceSpec] {
        AssetSlicerService.specs(for: selectedPreset, baseName: sourceName)
    }

    public var canSlice: Bool {
        !isWorking && sourceURL != nil
    }

    public func loadImage(from url: URL) {
        currentTask?.cancel()
        error = nil
        clearPreviousSliceResult()
        isWorking = true
        statusText = "Analyzing image colors…"

        let requestedCount = swatchCount
        let stem = url.deletingPathExtension().lastPathComponent
        let displayName = stem.isEmpty ? "Image" : stem

        currentTask = Task { [weak self] in
            do {
                let worker = Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    let image = try ColorPaletteAnalyzer.loadUprightCGImage(from: url)
                    try Task.checkCancellation()
                    let palette = ColorPaletteAnalyzer.extractPalette(from: image, count: requestedCount)
                    return LoadedImageOutcome(image: image, swatches: palette)
                }
                let outcome = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard !Task.isCancelled else {
                    self?.finishCancelled(isTemporary: false)
                    return
                }
                self?.applyLoadedOutcome(outcome, url: url, name: displayName)
            } catch is CancellationError {
                self?.finishCancelled(isTemporary: false)
            } catch {
                self?.finishFailure(error.localizedDescription, isTemporary: false)
            }
        }
    }

    public func swapContrastSwatches() {
        let currentFG = foregroundSwatch?.id
        let currentBG = backgroundSwatch?.id
        foregroundSwatchID = currentBG
        backgroundSwatchID = currentFG
    }

    public func sliceAssets(to destinationDirectory: URL) {
        startSlicing(to: destinationDirectory, isTemporary: false)
    }

    public func sliceAssetsToTemporaryDirectory() {
        guard canSlice else { return }
        let tempDir = URL.temporaryDirectory.appending(
            path: "filelab-slicer-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        startSlicing(to: tempDir, isTemporary: true)
    }

    public func clear() {
        guard !isWorking else { return }
        sourceURL = nil
        previewImage = nil
        sourceName = "Image"
        swatches = []
        foregroundSwatchID = nil
        backgroundSwatchID = nil
        error = nil
        clearPreviousSliceResult()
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

    private func reextractPaletteIfLoaded() {
        guard let image = previewImage, !isWorking else { return }
        currentTask?.cancel()
        error = nil
        isWorking = true
        statusText = "Updating color palette…"

        let requestedCount = swatchCount
        currentTask = Task { [weak self] in
            do {
                let worker = Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    return ColorPaletteAnalyzer.extractPalette(from: image, count: requestedCount)
                }
                let updated = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard !Task.isCancelled else {
                    self?.finishCancelled(isTemporary: false)
                    return
                }
                self?.applyExtractedPalette(updated)
            } catch is CancellationError {
                self?.finishCancelled(isTemporary: false)
            } catch {
                self?.finishFailure(error.localizedDescription, isTemporary: false)
            }
        }
    }

    private func startSlicing(to destination: URL, isTemporary: Bool) {
        guard let inputURL = sourceURL, !isWorking else { return }

        error = nil
        clearPreviousSliceResult()
        if isTemporary {
            temporaryExportDir = destination
        }

        let preset = selectedPreset
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        isWorking = true
        statusText = "Generating \(preset.title) assets…"

        currentTask = Task { [weak self] in
            defer {
                if let token {
                    Task { @MainActor in gate?.endIndependentWork(token) }
                }
            }
            do {
                let worker = Task.detached(priority: .userInitiated) {
                    try AssetSlicerService.slice(
                        sourceURL: inputURL,
                        preset: preset,
                        destinationDirectory: destination
                    )
                }
                let result = try await withTaskCancellationHandler {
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
                self?.finishSliceSuccess(result)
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

    private func applyLoadedOutcome(_ outcome: LoadedImageOutcome, url: URL, name: String) {
        sourceURL = url
        previewImage = outcome.image
        sourceName = name
        applyExtractedPalette(outcome.swatches)
    }

    private func applyExtractedPalette(_ extracted: [ExtractedColorSwatch]) {
        swatches = extracted
        selectDefaultContrastPair(from: extracted)
        isWorking = false
        statusText = nil
    }

    private func selectDefaultContrastPair(from extracted: [ExtractedColorSwatch]) {
        guard let dominant = extracted.first else {
            foregroundSwatchID = nil
            backgroundSwatchID = nil
            return
        }
        backgroundSwatchID = dominant.id
        if extracted.count == 1 {
            foregroundSwatchID = dominant.id
            return
        }
        let bestForeground = extracted.dropFirst().max { lhs, rhs in
            let lhsRatio = ColorPaletteAnalyzer.contrastReport(foreground: lhs, background: dominant).ratio
            let rhsRatio = ColorPaletteAnalyzer.contrastReport(foreground: rhs, background: dominant).ratio
            return lhsRatio < rhsRatio
        }
        foregroundSwatchID = bestForeground?.id ?? dominant.id
    }

    private func finishSliceSuccess(_ result: AssetSliceResult) {
        sliceResult = result
        isWorking = false
        statusText = nil
        recentOutputs?.record(
            toolID: FileLabTool().id,
            actionTitle: Self.actionTitle,
            outputs: result.producedURLs,
            inputCount: 1
        )
    }

    private func finishCancelled(isTemporary: Bool) {
        if isTemporary {
            temporaryExportDir = nil
        }
        isWorking = false
        statusText = nil
    }

    private func finishFailure(_ message: String, isTemporary: Bool) {
        if isTemporary {
            temporaryExportDir = nil
        }
        error = message
        isWorking = false
        statusText = nil
    }

    private func clearPreviousSliceResult() {
        sliceResult = nil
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

public struct ColorPaletteAndSlicerView: View {
    @Bindable private var model: ColorPaletteAndSlicerModel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @State private var isImportingImage = false
    @State private var isTargeted = false
    @State private var copiedKey: String?
    #if os(macOS)
        @State private var isPickingOutputFolder = false
        @State private var isInspectorPresented = true
    #else
        @State private var isInspectorPresented = false
    #endif

    public init(model: ColorPaletteAndSlicerModel) {
        self.model = model
    }

    public var body: some View {
        Group {
            if model.sourceURL == nil {
                emptyDropStage
            } else {
                StudioCanvasInspectorLayout(
                    inspectorTitle: "Tokens & Slicer",
                    isInspectorPresented: $isInspectorPresented
                ) {
                    canvasWorkspace
                } inspector: {
                    inspectorForm
                }
            }
        }
        .tint(ColorPaletteAndSlicerModel.tintColor)
        .safeAreaBar(edge: .bottom) {
            if model.isWorking {
                workingProgressBar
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
            .navigationTitle(ColorPaletteAndSlicerModel.actionTitle)
        #endif
        .dropDestination(for: URL.self) { urls, _ in
            guard let first = urls.first else { return false }
            model.loadImage(from: first)
            return true
        } isTargeted: { targeted in
            isTargeted = targeted
        }
        .studioFileImporter(
            isPresented: $isImportingImage,
            allowedContentTypes: [.image]
        ) { result in
            if case .success(let url) = result {
                model.loadImage(from: url)
            }
        }
        #if os(macOS)
            .studioFileImporter(
                isPresented: $isPickingOutputFolder,
                allowedContentTypes: [.folder]
            ) { result in
                if case .success(let folder) = result {
                    model.sliceAssets(to: folder)
                }
            }
        #endif
    }

    private var emptyDropStage: some View {
        VStack {
            Spacer(minLength: 16)
            VStack(spacing: density.sectionSpacing) {
                StudioHeroDropCanvas(
                    title: "Drop an Image for Palette & Icons",
                    subtitle: "Extract dominant colors, audit WCAG contrast, copy design tokens, "
                        + "or slice multi-size app icons offline.",
                    systemImage: "paintpalette.fill",
                    tint: .pink,
                    badges: ["HEX / HSL", "WCAG AA/AAA", "App Icon", "Favicon"],
                    primaryButtonTitle: "Choose Image…",
                    isTargeted: isTargeted,
                    onPrimaryAction: { isImportingImage = true }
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
            sourceHeaderStrip

            ScrollView {
                VStack(alignment: .leading, spacing: density.sectionSpacing) {
                    switch model.selectedTab {
                    case .paletteContrast:
                        paletteSwatchesCard
                        contrastPreviewCard
                    case .assetSlicer:
                        assetSlicePreviewCard
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let error = model.error {
                errorBanner(error)
            }

            if let result = model.sliceResult, !model.isWorking {
                resultBar(result)
            }
        }
        .padding(density.cardPadding)
        #if os(iOS)
            .padding(.bottom, 64)
        #endif
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if isTargeted {
                RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)
                    .strokeBorder(
                        ColorPaletteAndSlicerModel.tintColor,
                        style: StrokeStyle(lineWidth: 2.5, dash: [9, 5])
                    )
                    .background(
                        ColorPaletteAndSlicerModel.tintColor.opacity(0.08),
                        in: .rect(cornerRadius: density.cardCornerRadius)
                    )
                    .padding(density.cardPadding)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private var sourceHeaderStrip: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                if let image = model.previewImage {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 44, height: 44)
                        .clipShape(.rect(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(Color.secondary.opacity(0.25))
                        )
                } else {
                    Image(systemName: "paintpalette.fill")
                        .font(.title3)
                        .foregroundStyle(ColorPaletteAndSlicerModel.tintColor)
                        .frame(width: 44, height: 44)
                        .background(
                            ColorPaletteAndSlicerModel.tintColor.opacity(0.14),
                            in: .rect(cornerRadius: 8)
                        )
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(model.sourceURL?.lastPathComponent ?? model.sourceName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let image = model.previewImage {
                        Text("\(image.width) × \(image.height) px · \(model.swatches.count) swatches")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Analyzing image…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
            }

            HStack(spacing: 8) {
                Button("Replace…", systemImage: "photo.on.rectangle") {
                    isImportingImage = true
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

    private var paletteSwatchesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Extracted Swatches", systemImage: "paintpalette")
                    .font(.headline)
                Spacer()
                if !model.swatches.isEmpty {
                    Text("\(model.swatches.count) dominant colors")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if model.swatches.isEmpty {
                Text("Analyzing dominant colors from the loaded image…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 165), spacing: density.gridSpacing)],
                    spacing: density.gridSpacing
                ) {
                    ForEach(model.swatches) { swatch in
                        swatchCard(swatch)
                    }
                }
            }
        }
        .padding(density.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private var contrastPreviewCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("WCAG 2.1 Contrast Preview", systemImage: "circle.lefthalf.filled")
                    .font(.headline)
                Spacer()
                if !model.swatches.isEmpty {
                    Button("Swap", systemImage: "arrow.left.arrow.right") {
                        StudioHaptics.selection()
                        model.swapContrastSwatches()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    #if os(macOS)
                        .help("Swap foreground and background swatches")
                    #endif
                }
            }

            if model.swatches.isEmpty {
                Text("Extract a palette to compare foreground and background swatches for WCAG AA and AAA compliance.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    swatchPickerRow(
                        title: "Foreground",
                        selectedID: model.foregroundSwatch?.id
                    ) { swatch in
                        StudioHaptics.selection()
                        model.foregroundSwatchID = swatch.id
                    }

                    swatchPickerRow(
                        title: "Background",
                        selectedID: model.backgroundSwatch?.id
                    ) { swatch in
                        StudioHaptics.selection()
                        model.backgroundSwatchID = swatch.id
                    }
                }

                if let fg = model.foregroundSwatch,
                    let bg = model.backgroundSwatch,
                    let report = model.contrastReport
                {
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Large Display Text 18pt+")
                                .font(.title3.bold())
                            Text("Body text sample evaluating readability on the chosen background swatch.")
                                .font(.subheadline)
                            HStack(spacing: 8) {
                                Text("FG \(fg.hexString)")
                                Text("·")
                                Text("BG \(bg.hexString)")
                            }
                            .font(.caption2.monospaced())
                            .opacity(0.85)
                        }
                        .foregroundStyle(swatchColor(fg))
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(swatchColor(bg), in: .rect(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .strokeBorder(Color.secondary.opacity(0.25))
                        )

                        HStack(alignment: .firstTextBaseline) {
                            Text("Contrast Ratio")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(report.formattedRatio)
                                .font(.title2.bold().monospacedDigit())
                        }

                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 140), spacing: 8)],
                            spacing: 8
                        ) {
                            complianceBadge(title: "AA Normal", threshold: "4.5:1", passes: report.passesAA)
                            complianceBadge(title: "AA Large", threshold: "3.0:1", passes: report.passesAALarge)
                            complianceBadge(title: "AAA Normal", threshold: "7.0:1", passes: report.passesAAA)
                            complianceBadge(title: "AAA Large", threshold: "4.5:1", passes: report.passesAAALarge)
                        }
                    }
                }
            }
        }
        .padding(density.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private var assetSlicePreviewCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Label(model.selectedPreset.title, systemImage: "square.grid.2x2")
                        .font(.headline)
                    Text(model.selectedPreset.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text("\(model.previewSpecs.count) PNGs")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(ColorPaletteAndSlicerModel.tintColor)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(ColorPaletteAndSlicerModel.tintColor.opacity(0.14), in: Capsule())
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 155), spacing: density.gridSpacing)],
                spacing: density.gridSpacing
            ) {
                ForEach(model.previewSpecs) { spec in
                    assetSliceTile(spec)
                }
            }
        }
        .padding(density.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private func assetSliceTile(_ spec: AssetSliceSpec) -> some View {
        let previewBox = fittedSlicePreviewSize(width: spec.width, height: spec.height, maxBox: 82)
        let cornerRadius: CGFloat = model.selectedPreset == .appleAppIcon ? max(6, previewBox.width * 0.22) : 8

        return VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.secondary.opacity(0.08))

                if let image = model.previewImage {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: previewBox.width, height: previewBox.height)
                        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
                        )
                        .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
                } else {
                    Image(systemName: "photo")
                        .font(.title3)
                        .foregroundStyle(ColorPaletteAndSlicerModel.tintColor)
                        .accessibilityHidden(true)
                }
            }
            .frame(height: 98)
            .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: 2) {
                Text(spec.fileName)
                    .font(.caption.monospaced().weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(spec.width) × \(spec.height) px")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .background(Color.secondary.opacity(0.07), in: .rect(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.secondary.opacity(0.16), lineWidth: 1)
        )
    }

    private func fittedSlicePreviewSize(width: Int, height: Int, maxBox: CGFloat) -> CGSize {
        let w = CGFloat(max(width, 1))
        let h = CGFloat(max(height, 1))
        let maxDim = max(w, h)
        let scaleFactor: CGFloat
        if model.selectedPreset == .appleAppIcon || model.selectedPreset == .webFavicon {
            let rootProgress = min(max((maxDim.squareRoot() - 4) / 28, 0), 1)
            let normalized = 0.36 + 0.64 * rootProgress
            scaleFactor = (maxBox * normalized) / maxDim
        } else {
            scaleFactor = maxBox / maxDim
        }
        return CGSize(width: max(22, w * scaleFactor), height: max(22, h * scaleFactor))
    }

    private var inspectorForm: some View {
        Form {
            Section("Mode") {
                Picker("Mode", selection: $model.selectedTab) {
                    ForEach(ColorPaletteAndSlicerTab.allCases) { tab in
                        Text(tab.title).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            switch model.selectedTab {
            case .paletteContrast:
                paletteInspectorSections
            case .assetSlicer:
                slicerInspectorSections
            }
        }
        .formStyle(.grouped)
        .tint(ColorPaletteAndSlicerModel.tintColor)
    }

    @ViewBuilder
    private var paletteInspectorSections: some View {
        Section("Palette") {
            Stepper(value: $model.swatchCount, in: 2...12) {
                LabeledContent("Swatch Count") {
                    Text("\(model.swatchCount)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(model.isWorking)
        }

        Section("Design Tokens") {
            Picker("Token Format", selection: $model.selectedTokenFormat) {
                ForEach(PaletteTokenFormat.allCases) { format in
                    Text(format.title).tag(format)
                }
            }
            .pickerStyle(.segmented)

            if !model.swatches.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(model.exportedTokens)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Color.secondary.opacity(0.08), in: .rect(cornerRadius: 8))
            }

            Button {
                StudioHaptics.lightImpact()
                copyText(model.exportedTokens)
                markCopied("tokens")
            } label: {
                Label(
                    copiedKey == "tokens" ? "Copied Tokens" : "Copy Tokens",
                    systemImage: copiedKey == "tokens" ? "checkmark" : "doc.on.clipboard"
                )
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.return, modifiers: .command)
            #if os(macOS)
                .help("Copy design tokens (⌘↩)")
            #endif
            .disabled(model.swatches.isEmpty || model.isWorking)
        }
    }

    @ViewBuilder
    private var slicerInspectorSections: some View {
        Section("Asset Preset") {
            Picker("Preset", selection: $model.selectedPreset) {
                ForEach(AssetSlicePreset.allCases) { preset in
                    Text(preset.title).tag(preset)
                }
            }
            .disabled(model.isWorking)

            Text(model.selectedPreset.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        Section("Export") {
            LabeledContent("Output Files") {
                Text("\(model.previewSpecs.count) PNGs")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Button {
                StudioHaptics.lightImpact()
                #if os(macOS)
                    isPickingOutputFolder = true
                #else
                    isInspectorPresented = false
                    model.sliceAssetsToTemporaryDirectory()
                #endif
            } label: {
                Label("Slice Assets…", systemImage: "square.grid.2x2")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.return, modifiers: .command)
            #if os(macOS)
                .help("Slice and export assets (⌘↩)")
            #endif
            .disabled(!model.canSlice)
        }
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

    private func resultBar(_ result: AssetSliceResult) -> some View {
        StudioResultBar(
            title: "Created \(result.producedURLs.count) PNG assets",
            subtitle: result.outputDirectory.lastPathComponent,
            tint: .green,
            outputURLs: result.producedURLs
        ) {
            #if os(macOS)
                Button("Reveal in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([result.outputDirectory])
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                ShareLink(items: result.producedURLs) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            #else
                ShareLink(items: result.producedURLs) {
                    Label("Share Asset Pack", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            #endif
        }
    }

    private func swatchCard(_ swatch: ExtractedColorSwatch) -> some View {
        let coverage = String(
            format: "%.1f%%",
            locale: Locale(identifier: "en_US_POSIX"),
            swatch.coveragePercent
        )
        let isFG = model.foregroundSwatch?.id == swatch.id
        let isBG = model.backgroundSwatch?.id == swatch.id

        return VStack(alignment: .leading, spacing: 8) {
            RoundedRectangle(cornerRadius: 8)
                .fill(swatchColor(swatch))
                .frame(height: 52)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.secondary.opacity(0.25))
                )
                .overlay(alignment: .topTrailing) {
                    if isFG || isBG {
                        Text(isFG && isBG ? "FG / BG" : (isFG ? "FG" : "BG"))
                            .font(.caption2.bold().monospaced())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                reduceTransparency
                                    ? AnyShapeStyle(BackgroundStyle())
                                    : AnyShapeStyle(Material.ultraThinMaterial),
                                in: Capsule()
                            )
                            .padding(5)
                    }
                }

            HStack {
                Text(swatch.hexString)
                    .font(.caption.bold().monospaced())
                Spacer()
                Text(coverage)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 4) {
                copyChip(label: "HEX", value: swatch.hexString, key: "hex-\(swatch.id)")
                copyChip(label: "RGB", value: swatch.rgbString, key: "rgb-\(swatch.id)")
                copyChip(label: "SwiftUI", value: swatch.swiftUICode, key: "swiftui-\(swatch.id)")
            }
        }
        .padding(8)
        .background(Color.secondary.opacity(0.08), in: .rect(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(
                    (isFG || isBG) ? ColorPaletteAndSlicerModel.tintColor.opacity(0.45) : Color.secondary.opacity(0.14),
                    lineWidth: (isFG || isBG) ? 1.5 : 1
                )
        )
    }

    private func copyChip(label: String, value: String, key: String) -> some View {
        let isCopied = copiedKey == key
        return Button {
            StudioHaptics.selection()
            copyText(value)
            markCopied(key)
        } label: {
            Text(isCopied ? "Copied" : label)
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    isCopied
                        ? Color.green.opacity(0.18)
                        : Color.secondary.opacity(0.14),
                    in: .capsule
                )
        }
        .buttonStyle(.plain)
        #if os(macOS)
            .help("Copy \(label) (\(value))")
        #endif
        .accessibilityLabel("Copy \(label) \(value)")
    }

    private func swatchPickerRow(
        title: String,
        selectedID: String?,
        onSelect: @escaping (ExtractedColorSwatch) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(model.swatches) { swatch in
                        let isSelected = swatch.id == selectedID
                        Button {
                            onSelect(swatch)
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(swatchColor(swatch))
                                    .frame(width: 18, height: 18)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(Color.secondary.opacity(0.35), lineWidth: 1)
                                    )
                                Text(swatch.hexString)
                                    .font(.caption2.monospaced())
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                isSelected
                                    ? ColorPaletteAndSlicerModel.tintColor.opacity(0.18)
                                    : Color.secondary.opacity(0.10),
                                in: .capsule
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(
                                        isSelected ? ColorPaletteAndSlicerModel.tintColor : Color.clear,
                                        lineWidth: 1.5
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                        #if os(macOS)
                            .help("Use \(swatch.hexString) as \(title.lowercased())")
                        #endif
                        .accessibilityLabel("\(title) \(swatch.hexString)")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func complianceBadge(title: String, threshold: String, passes: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: passes ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(passes ? Color.green : Color.red)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption.weight(.semibold))
                Text("\(passes ? "Pass" : "Fail") · \(threshold)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            (passes ? Color.green : Color.red).opacity(0.10),
            in: .rect(cornerRadius: 8)
        )
        .accessibilityElement(children: .combine)
    }

    private func swatchColor(_ swatch: ExtractedColorSwatch) -> Color {
        Color(red: swatch.red, green: swatch.green, blue: swatch.blue)
    }

    private func markCopied(_ key: String) {
        copiedKey = key
        Task {
            try? await Task.sleep(for: .seconds(2))
            if copiedKey == key {
                copiedKey = nil
            }
        }
    }

    private func copyText(_ text: String) {
        #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        #elseif canImport(UIKit)
            UIPasteboard.general.string = text
        #endif
        studioToast?.show("Copied to clipboard")
    }
}
