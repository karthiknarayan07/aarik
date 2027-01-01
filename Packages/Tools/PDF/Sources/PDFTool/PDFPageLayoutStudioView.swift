import AppCore
import CoreGraphics
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

#if canImport(AppKit)
    import AppKit
#endif

/// State and off-main work coordinator for the interactive N-Up page layout, auto-crop, and header/footer studio.
@MainActor
@Observable
final class PDFPageLayoutStudioViewModel {
    private(set) var sourceURL: URL?
    private(set) var fileName: String = ""
    private(set) var sourceByteSize: Int64 = 0
    private(set) var inputPageCount: Int = 0
    var options = PDFPageLayoutOptions() {
        didSet {
            clampPreviewSheetIndex()
        }
    }
    private(set) var previewSheetIndex: Int = 0
    private(set) var previewImage: CGImage?
    private(set) var isLoading = false
    private(set) var isRenderingPreview = false
    private(set) var isExporting = false
    private(set) var exportProgressText: String = ""
    private(set) var lastResult: PDFPageLayoutResult?
    var errorMessage: String?

    @ObservationIgnored private let coordinator: PDFWorkCoordinator
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var activePreviewToken = UUID()
    @ObservationIgnored private var activeWorkID: UUID?

    init(coordinator: PDFWorkCoordinator, recentOutputs: RecentOutputsStore? = nil) {
        self.coordinator = coordinator
        self.recentOutputs = recentOutputs
    }

    var outputSheetCount: Int {
        PDFPageLayoutEngine.outputSheetCount(inputPages: inputPageCount, layout: options.nUp)
    }

    var canExport: Bool {
        sourceURL != nil && inputPageCount > 0 && !isLoading && !isExporting
    }

    var canGoPreviousSheet: Bool {
        previewSheetIndex > 0 && outputSheetCount > 1 && !isExporting
    }

    var canGoNextSheet: Bool {
        previewSheetIndex + 1 < outputSheetCount && !isExporting
    }

    func loadPDF(_ url: URL) {
        guard !isExporting else {
            errorMessage = "Wait for the current export to finish or cancel it before switching PDFs."
            return
        }
        loadTask?.cancel()
        loadTask = nil
        previewTask?.cancel()
        previewTask = nil

        sourceURL = url
        fileName = url.lastPathComponent
        sourceByteSize = 0
        inputPageCount = 0
        previewSheetIndex = 0
        previewImage = nil
        lastResult = nil
        errorMessage = nil
        isLoading = true
        isRenderingPreview = false

        loadTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) { () throws -> PDFPageLayoutInspection in
                try PDFPageLayoutEngine.inspect(url: url)
            }
            let outcome: Result<PDFPageLayoutInspection, any Error>
            do {
                let inspection = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                outcome = .success(inspection)
            } catch {
                outcome = .failure(error)
            }

            guard !Task.isCancelled, let self, self.sourceURL == url else { return }
            self.isLoading = false
            self.loadTask = nil

            switch outcome {
            case .success(let inspection):
                self.fileName = inspection.fileName
                self.sourceByteSize = inspection.byteSize
                self.inputPageCount = inspection.pageCount
                self.previewSheetIndex = 0
                self.schedulePreviewRender()
            case .failure(let error):
                if !(error is CancellationError) {
                    self.sourceURL = nil
                    self.fileName = ""
                    self.sourceByteSize = 0
                    self.inputPageCount = 0
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func schedulePreviewRender() {
        startPreviewRender(delayMilliseconds: 0)
    }

    func scheduleDebouncedPreviewRender() {
        startPreviewRender(delayMilliseconds: 100)
    }

    func nextSheet() {
        guard previewSheetIndex + 1 < outputSheetCount else { return }
        previewSheetIndex += 1
        schedulePreviewRender()
    }

    func previousSheet() {
        guard previewSheetIndex > 0 else { return }
        previewSheetIndex -= 1
        schedulePreviewRender()
    }

    func export(to directory: URL) {
        guard let source = sourceURL, inputPageCount > 0, !isLoading, !isExporting else { return }
        errorMessage = nil
        lastResult = nil
        isExporting = true
        let expectedSheets = max(1, outputSheetCount)
        exportProgressText = "Preparing 0 of \(expectedSheets)…"

        let snapshotOptions = options

        guard
            let taskID = coordinator.start({ [weak self] in
                var exportedResult: PDFPageLayoutResult?
                var failure: String?
                do {
                    exportedResult = try await PDFPageLayoutEngine.process(
                        url: source,
                        options: snapshotOptions,
                        outputDirectory: directory,
                        onProgress: { [weak self] completed, total in
                            await MainActor.run {
                                guard let self, self.isExporting else { return }
                                self.exportProgressText = "Composing sheet \(completed) of \(total)…"
                            }
                        }
                    )
                    try Task.checkCancellation()
                } catch {
                    exportedResult = nil
                    failure = error is CancellationError ? "Cancelled." : error.localizedDescription
                }

                guard let self else { return }
                self.isExporting = false
                self.exportProgressText = ""
                self.activeWorkID = nil
                self.errorMessage = failure

                if let exportedResult {
                    self.lastResult = exportedResult
                    self.recentOutputs?.record(
                        toolID: DocumentTool().id,
                        actionTitle: "Compose Page Layout",
                        outputs: [exportedResult.outputURL],
                        inputCount: 1
                    )
                }
            })
        else {
            isExporting = false
            exportProgressText = ""
            errorMessage = "The app is closing."
            return
        }
        activeWorkID = taskID
    }

    func cancelActiveExport() {
        if let activeWorkID {
            coordinator.cancel(activeWorkID)
        }
    }

    func dismissResult() {
        guard !isExporting else { return }
        lastResult = nil
    }

    func clear() {
        guard !isExporting else { return }
        loadTask?.cancel()
        loadTask = nil
        previewTask?.cancel()
        previewTask = nil
        sourceURL = nil
        fileName = ""
        sourceByteSize = 0
        inputPageCount = 0
        previewSheetIndex = 0
        previewImage = nil
        isLoading = false
        isRenderingPreview = false
        exportProgressText = ""
        lastResult = nil
        errorMessage = nil
    }

    func cancelAndCleanUp() {
        loadTask?.cancel()
        loadTask = nil
        previewTask?.cancel()
        previewTask = nil
        cancelActiveExport()
    }

    // MARK: Private Helpers

    private func clampPreviewSheetIndex() {
        let maxIndex = max(0, outputSheetCount - 1)
        let clamped = min(max(0, previewSheetIndex), maxIndex)
        if previewSheetIndex != clamped {
            previewSheetIndex = clamped
        }
    }

    private func startPreviewRender(delayMilliseconds: Int) {
        guard let url = sourceURL, inputPageCount > 0 else { return }
        previewTask?.cancel()
        previewTask = nil
        clampPreviewSheetIndex()

        let token = UUID()
        activePreviewToken = token
        let sheetIndex = previewSheetIndex
        let snapshotOptions = options
        isRenderingPreview = true

        previewTask = Task { [weak self] in
            if delayMilliseconds > 0 {
                do {
                    try await Task.sleep(for: .milliseconds(delayMilliseconds))
                } catch {
                    return
                }
            }
            guard !Task.isCancelled else { return }

            let outcome: Result<CGImage, any Error>
            do {
                let rendered = try await PDFPageLayoutEngine.renderPreviewSheet(
                    url: url,
                    sheetIndex: sheetIndex,
                    options: snapshotOptions,
                    maxDimension: 960
                )
                outcome = .success(rendered)
            } catch {
                outcome = .failure(error)
            }

            guard !Task.isCancelled,
                let self,
                self.sourceURL == url,
                self.activePreviewToken == token
            else {
                return
            }

            self.isRenderingPreview = false
            self.previewTask = nil

            switch outcome {
            case .success(let image):
                self.previewImage = image
            case .failure(let error):
                if !(error is CancellationError) {
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }
}

/// Interactive workbench for N-Up sheet composition, white-margin auto-crop, and vector headers/footers.
public struct PDFPageLayoutStudioView: View {
    private static let accentColor: Color = .orange

    @Bindable private var model: PDFPageLayoutStudioViewModel
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @Environment(\.displayScale) private var displayScale
    @State private var isImportingPDF = false
    @State private var isPickingFolder = false
    @State private var isDropTargeted = false

    #if os(macOS)
        @State private var isInspectorPresented = true
    #else
        @State private var isInspectorPresented = false
    #endif

    public init(workspace: PDFWorkspace) {
        self.model = workspace.pageLayoutModel
    }

    init(model: PDFPageLayoutStudioViewModel) {
        self.model = model
    }

    public var body: some View {
        Group {
            if model.sourceURL == nil {
                emptyStage
            } else {
                StudioCanvasInspectorLayout(
                    inspectorTitle: "Layout & Export",
                    isInspectorPresented: $isInspectorPresented
                ) {
                    canvasWorkspace
                } inspector: {
                    inspectorPanel
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(Self.accentColor)
        .overlay { dropHighlight }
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
        #endif
        .dropDestination(for: URL.self) { urls, _ in
            guard let pdf = urls.first(where: { $0.pathExtension.lowercased() == "pdf" }) else { return false }
            model.loadPDF(pdf)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .navigationTitle("Page Layout")
        #if os(macOS)
            .navigationSubtitle(model.fileName)
        #endif
        .studioFileImporter(
            isPresented: $isImportingPDF,
            allowedContentTypes: [.pdf]
        ) { result in
            switch result {
            case .success(let url):
                model.loadPDF(url)
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    model.errorMessage = error.localizedDescription
                }
            }
        }
        .studioFileImporter(
            isPresented: $isPickingFolder,
            allowedContentTypes: [.folder]
        ) { result in
            switch result {
            case .success(let folderURL):
                model.export(to: folderURL)
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    model.errorMessage = error.localizedDescription
                }
            }
        }
        .onChange(of: model.options) { _, _ in
            model.scheduleDebouncedPreviewRender()
        }
        .onChange(of: model.lastResult) { _, newValue in
            guard let newValue else { return }
            StudioHaptics.success()
            let sheetWord = newValue.outputSheetCount == 1 ? "sheet" : "sheets"
            studioToast?.show(
                "Exported \(newValue.outputSheetCount) \(sheetWord)",
                systemImage: "checkmark.circle.fill",
                tint: .green
            )
        }
    }

    // MARK: Empty State

    private var emptyStage: some View {
        VStack {
            Spacer(minLength: 16)
            VStack(spacing: density.sectionSpacing) {
                StudioHeroDropCanvas(
                    title: "N-Up Sheets, Auto-Crop & Stamps",
                    subtitle: "Compose multi-up handout grids, automatically trim scanner margins, "
                        + "and add vector headers and footers completely offline.",
                    systemImage: "rectangle.grid.2x2",
                    tint: Self.accentColor,
                    badges: ["2-Up / 4-Up / 6-Up", "Auto-Crop Margins", "Headers & Footers", "Vector PDF"],
                    primaryButtonTitle: "Choose PDF…",
                    isTargeted: isDropTargeted,
                    onPrimaryAction: { isImportingPDF = true }
                )
                .frame(maxWidth: 620)

                if let errorMessage = model.errorMessage {
                    PDFNoticeBanner(notice: PDFNotice(kind: .failure, text: errorMessage))
                        .frame(maxWidth: 620)
                }
            }
            .padding(density.cardPadding)
            Spacer(minLength: 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var dropHighlight: some View {
        if isDropTargeted && model.sourceURL != nil {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Self.accentColor, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                .background(Self.accentColor.opacity(0.08), in: .rect(cornerRadius: 14))
                .padding(8)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    // MARK: Canvas Workspace

    private var canvasWorkspace: some View {
        VStack(spacing: 0) {
            canvasHeader
                .padding(.horizontal, density.cardPadding)
                .padding(.top, density.cardPadding)
                .padding(.bottom, 10)

            Divider()

            if let errorMessage = model.errorMessage {
                PDFNoticeBanner(notice: PDFNotice(kind: .failure, text: errorMessage))
                    .padding(.horizontal, density.cardPadding)
                    .padding(.top, 12)
            }

            if model.isLoading {
                VStack(spacing: 12) {
                    ProgressView("Inspecting PDF…")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                sheetPreviewStage
            }

            if model.isExporting {
                exportProgressBar
                    .padding(.horizontal, density.cardPadding)
                    .padding(.vertical, 12)
            } else if let result = model.lastResult {
                resultBar(for: result)
                    .padding(.horizontal, density.cardPadding)
                    .padding(.vertical, 12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var canvasHeader: some View {
        HStack(spacing: 12) {
            Image(systemName: "rectangle.grid.2x2")
                .font(.title2)
                .foregroundStyle(Self.accentColor)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(model.fileName)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                let sheetCount = model.outputSheetCount
                let sheetWord = sheetCount == 1 ? "sheet" : "sheets"
                let detail = pdfDetail(
                    pageCount: model.inputPageCount > 0 ? model.inputPageCount : nil,
                    byteSize: model.sourceByteSize
                )
                Text("\(detail) → \(sheetCount) \(sheetWord) (\(model.options.nUp.fileSuffix))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer(minLength: 8)

            Button("Choose Another…") {
                isImportingPDF = true
            }
            .keyboardShortcut("o")
            .disabled(model.isExporting)

            Button("Clear", role: .destructive) {
                StudioHaptics.selection()
                model.clear()
            }
            .disabled(model.isExporting)
        }
    }

    private var sheetPreviewStage: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.secondary.opacity(0.08))

                if let image = model.previewImage {
                    Image(decorative: image, scale: displayScale)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .background(.white)
                        .clipShape(.rect(cornerRadius: 6))
                        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                        .padding(18)
                } else if model.isRenderingPreview {
                    ProgressView("Rendering sheet preview…")
                } else {
                    ContentUnavailableView(
                        "Preview Unavailable",
                        systemImage: "doc.richtext",
                        description: Text("Adjust layout settings to refresh the preview.")
                    )
                }

                if model.isRenderingPreview && model.previewImage != nil {
                    VStack {
                        HStack {
                            Spacer()
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Updating…")
                                    .font(.caption.weight(.medium))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .studioGlassSurface(cornerRadius: 10, tint: Self.accentColor)
                            .padding(12)
                        }
                        Spacer()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            sheetSwitcherBar
        }
        .padding(density.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var sheetSwitcherBar: some View {
        let totalSheets = max(1, model.outputSheetCount)
        let currentSheet = min(model.previewSheetIndex + 1, totalSheets)

        return HStack(spacing: 12) {
            Button {
                StudioHaptics.selection()
                model.previousSheet()
            } label: {
                Label("Previous", systemImage: "chevron.left")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!model.canGoPreviousSheet)
            .accessibilityIdentifier("pdf.pageLayout.previousSheet")

            Text("Sheet \(currentSheet) of \(totalSheets)")
                .font(.subheadline.monospacedDigit().weight(.medium))
                .foregroundStyle(.secondary)
                .frame(minWidth: 110)
                .accessibilityIdentifier("pdf.pageLayout.sheetCounter")

            Button {
                StudioHaptics.selection()
                model.nextSheet()
            } label: {
                Label("Next", systemImage: "chevron.right")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!model.canGoNextSheet)
            .accessibilityIdentifier("pdf.pageLayout.nextSheet")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .studioGlassSurface(cornerRadius: 12, tint: nil)
    }

    // MARK: Progress & Result Bar

    private var exportProgressBar: some View {
        HStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
            Text(model.exportProgressText.isEmpty ? "Composing layout PDF…" : model.exportProgressText)
                .font(.subheadline)
                .monospacedDigit()
            Spacer()
            Button("Cancel", role: .cancel) {
                model.cancelActiveExport()
            }
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: Self.accentColor)
        .accessibilityIdentifier("pdf.pageLayout.progress")
    }

    private func resultBar(for result: PDFPageLayoutResult) -> some View {
        let sheetWord = result.outputSheetCount == 1 ? "sheet" : "sheets"
        let sizeText = result.byteSize.formatted(.byteCount(style: .file))
        let subtitle = "\(result.outputSheetCount) \(sheetWord) · \(sizeText)"

        return StudioResultBar(
            title: result.outputURL.lastPathComponent,
            subtitle: subtitle,
            tint: .green,
            outputURLs: [result.outputURL]
        ) {
            #if os(macOS)
                Button("Reveal in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([result.outputURL])
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            #endif

            ShareLink(items: [result.outputURL]) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button("Dismiss") {
                model.dismissResult()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .accessibilityIdentifier("pdf.pageLayout.result")
    }

    // MARK: Inspector Panel

    private var inspectorPanel: some View {
        @Bindable var bindableModel = model
        let orientationDisabled =
            model.isExporting || (model.options.paperSize == .matchSource && model.options.nUp == .oneUp)

        return Form {
            Section("Sheet Layout") {
                Picker("N-Up Layout", selection: $bindableModel.options.nUp) {
                    ForEach(PDFNUpLayout.allCases) { layout in
                        Text(layout.title).tag(layout)
                    }
                }
                .disabled(model.isExporting)
                .accessibilityIdentifier("pdf.pageLayout.nUpPicker")

                Picker("Paper Size", selection: $bindableModel.options.paperSize) {
                    ForEach(PDFSheetPaperSize.allCases) { paper in
                        Text(paper.title).tag(paper)
                    }
                }
                .disabled(model.isExporting)
                .accessibilityIdentifier("pdf.pageLayout.paperPicker")

                Picker("Orientation", selection: $bindableModel.options.landscape) {
                    Text("Portrait").tag(false)
                    Text("Landscape").tag(true)
                }
                .pickerStyle(.segmented)
                .disabled(orientationDisabled)
                .accessibilityIdentifier("pdf.pageLayout.orientationPicker")

                Toggle("Draw Cell Borders", isOn: $bindableModel.options.drawCellBorders)
                    .disabled(model.isExporting)
                    .accessibilityIdentifier("pdf.pageLayout.cellBorders")
            }

            Section("Spacing") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Page Margin")
                        Spacer()
                        Text("\(Int(model.options.marginPoints.rounded())) pt")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: $bindableModel.options.marginPoints,
                        in: PDFPageLayoutOptions.marginRange,
                        step: 2
                    )
                    .disabled(model.isExporting)
                    .accessibilityIdentifier("pdf.pageLayout.marginSlider")
                }

                if model.options.nUp != .oneUp {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Cell Gutter")
                            Spacer()
                            Text("\(Int(model.options.gutterPoints.rounded())) pt")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(
                            value: $bindableModel.options.gutterPoints,
                            in: PDFPageLayoutOptions.gutterRange,
                            step: 2
                        )
                        .disabled(model.isExporting)
                        .accessibilityIdentifier("pdf.pageLayout.gutterSlider")
                    }
                }
            }

            Section {
                Toggle("Auto-Crop White Margins", isOn: $bindableModel.options.autoCropMargins)
                    .disabled(model.isExporting)
                    .accessibilityIdentifier("pdf.pageLayout.autoCropToggle")

                if model.options.autoCropMargins {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Crop Padding")
                            Spacer()
                            Text("\(Int(model.options.cropPaddingPoints.rounded())) pt")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(
                            value: $bindableModel.options.cropPaddingPoints,
                            in: PDFPageLayoutOptions.cropPaddingRange,
                            step: 2
                        )
                        .disabled(model.isExporting)
                        .accessibilityIdentifier("pdf.pageLayout.cropPaddingSlider")
                    }
                }
            } header: {
                Text("Smart Margin Auto-Crop")
            } footer: {
                Text("Detects ink bounds on each page and trims empty scanner or slide margins before placing.")
            }

            Section {
                TextField(
                    "Header",
                    text: $bindableModel.options.headerText,
                    prompt: Text("{title} — {date}")
                )
                .textFieldStyle(.roundedBorder)
                .disabled(model.isExporting)
                .accessibilityIdentifier("pdf.pageLayout.headerField")

                TextField(
                    "Footer",
                    text: $bindableModel.options.footerText,
                    prompt: Text("Sheet {page} of {total}")
                )
                .textFieldStyle(.roundedBorder)
                .disabled(model.isExporting)
                .accessibilityIdentifier("pdf.pageLayout.footerField")
            } header: {
                Text("Headers & Footers")
            } footer: {
                Text("Tokens: {title} {page} {total} {date}")
            }

            Section {
                Button {
                    StudioHaptics.lightImpact()
                    isPickingFolder = true
                } label: {
                    Label("Export Layout PDF…", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Self.accentColor)
                .controlSize(.large)
                .disabled(!model.canExport)
                .accessibilityIdentifier("pdf.pageLayout.exportButton")
            } header: {
                Text("Export")
            } footer: {
                let pageWord = model.inputPageCount == 1 ? "page" : "pages"
                let sheetWord = model.outputSheetCount == 1 ? "sheet" : "sheets"
                Text(
                    "\(model.inputPageCount) \(pageWord) → \(model.outputSheetCount) \(sheetWord). "
                        + "Originals are never modified; collisions receive -2, -3, … suffixes."
                )
            }
        }
        .formStyle(.grouped)
    }
}
