import AppCore
import CoreGraphics
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

#if canImport(AppKit)
    import AppKit
#endif

/// The kind of export triggered from the visual page organizer.
enum PDFOrganizerExportKind: Equatable, Sendable {
    case saveOrganized
    case extractSelected

    var fileNameSuffix: String {
        switch self {
        case .saveOrganized: "organized"
        case .extractSelected: "extracted"
        }
    }

    var verb: String {
        switch self {
        case .saveOrganized: "Saving"
        case .extractSelected: "Extracting"
        }
    }

    var summarySentence: String {
        switch self {
        case .saveOrganized: "Organized PDF saved. The original is unchanged."
        case .extractSelected: "Selected pages extracted. The original is unchanged."
        }
    }
}

/// Verified export metadata shown in the organizer's result bar.
struct PDFOrganizerExportResult: Equatable, Sendable {
    let url: URL
    let pageCount: Int
    let byteSize: Int64
    let kind: PDFOrganizerExportKind
    let temporaryDirectory: URL?
}

/// State and off-main work coordinator for the interactive visual PDF page organizer.
@MainActor
@Observable
final class PDFPageOrganizerViewModel {
    private(set) var sourceURL: URL?
    private(set) var sourceByteSize: Int64 = 0
    private(set) var originalPageCount: Int = 0
    private(set) var pages: [PDFPageSpec] = []
    private(set) var selectedIDs: Set<UUID> = []
    private(set) var thumbnails: [Int: CGImage] = [:]
    private(set) var isLoadingPages = false
    private(set) var isExporting = false
    private(set) var exportKind: PDFOrganizerExportKind?
    private(set) var exportProgress: PDFProgress?
    private(set) var exportResult: PDFOrganizerExportResult?
    var errorMessage: String?

    @ObservationIgnored private let coordinator: PDFWorkCoordinator
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private let thumbnailCache = PDFOrganizerThumbnailCache()
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var exportTaskID: UUID?

    init(coordinator: PDFWorkCoordinator, recentOutputs: RecentOutputsStore? = nil) {
        self.coordinator = coordinator
        self.recentOutputs = recentOutputs
    }

    var selectedPages: [PDFPageSpec] {
        pages.filter { selectedIDs.contains($0.id) }
    }

    var hasChanges: Bool {
        guard originalPageCount > 0 else { return false }
        if pages.count != originalPageCount { return true }
        return pages.enumerated().contains { index, spec in
            spec.sourcePageIndex != index || spec.rotationDegrees != 0
        }
    }

    var rotatedPageCount: Int {
        pages.filter { $0.rotationDegrees != 0 }.count
    }

    var deletedPageCount: Int {
        max(0, originalPageCount - pages.count)
    }

    var isReordered: Bool {
        guard originalPageCount > 0 else { return false }
        if pages.count == originalPageCount {
            return pages.enumerated().contains { index, spec in spec.sourcePageIndex != index }
        }
        return zip(pages, pages.dropFirst()).contains { $0.sourcePageIndex > $1.sourcePageIndex }
    }

    var pendingEditsSummary: String? {
        var parts: [String] = []
        if rotatedPageCount > 0 {
            let pageWord = rotatedPageCount == 1 ? "page" : "pages"
            parts.append("\(rotatedPageCount) \(pageWord) rotated")
        }
        if deletedPageCount > 0 {
            parts.append("\(deletedPageCount) deleted")
        }
        if isReordered {
            parts.append(parts.isEmpty ? "Pages reordered" : "reordered")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var canSaveOrganized: Bool {
        sourceURL != nil && !pages.isEmpty && !isLoadingPages && !isExporting
    }

    var canExtractSelected: Bool {
        sourceURL != nil && !selectedIDs.isEmpty && !isLoadingPages && !isExporting
    }

    var exportProgressFraction: Double {
        guard let progress = exportProgress, progress.total > 0 else { return 0 }
        return min(max(Double(progress.completed) / Double(progress.total), 0), 1)
    }

    var progressText: String {
        let verb = exportKind?.verb ?? "Saving"
        guard let progress = exportProgress, progress.total > 0 else { return "\(verb)…" }
        let step = min(progress.completed + 1, progress.total)
        return "\(verb) page \(step) of \(progress.total)…"
    }

    // MARK: Loading & Thumbnails

    func loadPDF(_ url: URL) {
        guard !isExporting else {
            errorMessage = "Wait for the current export to finish or cancel it before switching PDFs."
            return
        }
        let previousURL = sourceURL
        loadTask?.cancel()
        loadTask = nil
        clearTemporaryExport()
        exportResult = nil
        errorMessage = nil
        sourceURL = url
        sourceByteSize = 0
        originalPageCount = 0
        pages = []
        selectedIDs = []
        thumbnails = [:]
        isLoadingPages = true

        if let previousURL, previousURL != url {
            let cache = thumbnailCache
            Task { await cache.drop(previousURL) }
        }

        loadTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                let count = try PDFPageOrganizer.loadPageCount(of: url)
                let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                return (count, size)
            }
            let outcome: Result<(Int, Int64), any Error>
            do {
                let value = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                outcome = .success(value)
            } catch {
                outcome = .failure(error)
            }
            guard !Task.isCancelled, let self, self.sourceURL == url else { return }
            self.isLoadingPages = false
            self.loadTask = nil
            switch outcome {
            case .success(let pair):
                self.originalPageCount = pair.0
                self.sourceByteSize = pair.1
                self.pages = (0..<pair.0).map { PDFPageSpec(sourcePageIndex: $0) }
            case .failure(let error):
                if !(error is CancellationError) {
                    self.sourceURL = nil
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func loadThumbnail(for pageIndex: Int, maxDimension: CGFloat) async {
        guard let url = sourceURL, thumbnails[pageIndex] == nil, !Task.isCancelled else { return }
        let cache = thumbnailCache
        let worker = Task.detached(priority: .utility) {
            await cache.thumbnail(for: url, pageIndex: pageIndex, maxDimension: maxDimension)
        }
        let image = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled, sourceURL == url, let image else { return }
        thumbnails[pageIndex] = image
    }

    // MARK: Per-Page Mutations

    func toggleSelection(_ id: UUID) {
        guard !isExporting, pages.contains(where: { $0.id == id }) else { return }
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    func rotatePage(_ id: UUID) {
        guard !isExporting, let index = pages.firstIndex(where: { $0.id == id }) else { return }
        pages[index].rotateClockwise()
    }

    func movePageLeft(_ id: UUID) {
        guard !isExporting, let index = pages.firstIndex(where: { $0.id == id }), index > 0 else { return }
        pages.swapAt(index, index - 1)
    }

    func movePageRight(_ id: UUID) {
        guard !isExporting, let index = pages.firstIndex(where: { $0.id == id }), index + 1 < pages.count else {
            return
        }
        pages.swapAt(index, index + 1)
    }

    func movePage(_ id: UUID, before targetID: UUID) {
        guard !isExporting, id != targetID,
            let sourceIndex = pages.firstIndex(where: { $0.id == id }),
            let targetIndex = pages.firstIndex(where: { $0.id == targetID })
        else { return }
        let item = pages.remove(at: sourceIndex)
        let insertionIndex = sourceIndex < targetIndex ? targetIndex - 1 : targetIndex
        pages.insert(item, at: insertionIndex)
    }

    func deletePage(_ id: UUID) {
        guard !isExporting, let index = pages.firstIndex(where: { $0.id == id }) else { return }
        pages.remove(at: index)
        selectedIDs.remove(id)
    }

    // MARK: Bulk Toolbar Actions

    func selectAll() {
        guard !isExporting else { return }
        selectedIDs = Set(pages.map(\.id))
    }

    func selectOdd() {
        guard !isExporting else { return }
        selectedIDs = Set(
            pages.enumerated().compactMap { offset, spec in
                offset.isMultiple(of: 2) ? spec.id : nil
            })
    }

    func selectEven() {
        guard !isExporting else { return }
        selectedIDs = Set(
            pages.enumerated().compactMap { offset, spec in
                offset.isMultiple(of: 2) ? nil : spec.id
            })
    }

    func invertSelection() {
        guard !isExporting else { return }
        let allIDs = Set(pages.map(\.id))
        selectedIDs = allIDs.subtracting(selectedIDs)
    }

    func clearSelection() {
        guard !isExporting else { return }
        selectedIDs.removeAll()
    }

    func rotateSelected() {
        guard !isExporting, !selectedIDs.isEmpty else { return }
        for index in pages.indices where selectedIDs.contains(pages[index].id) {
            pages[index].rotateClockwise()
        }
    }

    func rotateSelectedCounterclockwise() {
        guard !isExporting, !selectedIDs.isEmpty else { return }
        for index in pages.indices where selectedIDs.contains(pages[index].id) {
            pages[index].rotationDegrees -= 90
        }
    }

    func deleteSelected() {
        guard !isExporting, !selectedIDs.isEmpty else { return }
        pages.removeAll { selectedIDs.contains($0.id) }
        selectedIDs.removeAll()
    }

    func reverseOrder() {
        guard !isExporting, pages.count > 1 else { return }
        pages.reverse()
    }

    func reset() {
        guard !isExporting, originalPageCount > 0 else { return }
        pages = (0..<originalPageCount).map { PDFPageSpec(sourcePageIndex: $0) }
        selectedIDs = []
        errorMessage = nil
    }

    // MARK: Export

    func saveOrganizedPDF(to outputDirectory: URL? = nil) {
        startExport(kind: .saveOrganized, specs: pages, outputDirectory: outputDirectory)
    }

    func extractSelected(to outputDirectory: URL? = nil) {
        startExport(kind: .extractSelected, specs: selectedPages, outputDirectory: outputDirectory)
    }

    func cancelExport() {
        if let exportTaskID {
            coordinator.cancel(exportTaskID)
        }
    }

    func dismissResult() {
        guard !isExporting else { return }
        clearTemporaryExport()
        exportResult = nil
    }

    func cancelAndCleanUp() {
        loadTask?.cancel()
        loadTask = nil
        cancelExport()
        clearTemporaryExport()
        exportResult = nil
        let cache = thumbnailCache
        Task { await cache.dropAll() }
    }

    func resetForReentry() {
        loadTask?.cancel()
        loadTask = nil
        cancelExport()
        if let dir = exportResult?.temporaryDirectory, recentOutputs?.containsAnyFile(in: dir) != true {
            Task.detached(priority: .utility) {
                try? FileManager.default.removeItem(at: dir)
            }
        }
        exportResult = nil
        sourceURL = nil
        sourceByteSize = 0
        originalPageCount = 0
        pages = []
        selectedIDs = []
        thumbnails = [:]
        isLoadingPages = false
        isExporting = false
        exportKind = nil
        exportProgress = nil
        errorMessage = nil
        let cache = thumbnailCache
        Task { await cache.dropAll() }
    }

    private func startExport(kind: PDFOrganizerExportKind, specs: [PDFPageSpec], outputDirectory: URL?) {
        guard let source = sourceURL, !specs.isEmpty, !isExporting, !isLoadingPages else { return }
        clearTemporaryExport()
        exportResult = nil
        errorMessage = nil
        isExporting = true
        exportKind = kind
        exportProgress = PDFProgress(completed: 0, total: specs.count)

        let explicitDirectory = outputDirectory
        let suffix = kind.fileNameSuffix
        let report: @Sendable (PDFProgress) -> Void = { [weak self] value in
            Task { @MainActor [weak self] in
                self?.advanceProgress(to: value)
            }
        }

        guard
            let id = coordinator.start({ [weak self] in
                var finished: PDFOrganizerExportResult?
                var failure: String?
                do {
                    let worker = Task.detached(priority: .userInitiated) { () -> PDFOrganizerExportResult in
                        try Task.checkCancellation()
                        let target = Self.resolveOutputDirectory(explicit: explicitDirectory, source: source)
                        do {
                            let outputURL = try PDFPageOrganizer.buildOrganizedPDF(
                                source: source,
                                pages: specs,
                                outputDirectory: target.directory,
                                fileNameSuffix: suffix,
                                progress: report)
                            let bytes = Int64((try? outputURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                            return PDFOrganizerExportResult(
                                url: outputURL,
                                pageCount: specs.count,
                                byteSize: bytes,
                                kind: kind,
                                temporaryDirectory: target.temporaryDirectory)
                        } catch {
                            if let tempDir = target.temporaryDirectory {
                                try? FileManager.default.removeItem(at: tempDir)
                            }
                            throw error
                        }
                    }
                    finished = try await withTaskCancellationHandler {
                        try await worker.value
                    } onCancel: {
                        worker.cancel()
                    }
                    try Task.checkCancellation()
                } catch {
                    if let tempDir = finished?.temporaryDirectory {
                        await Task.detached(priority: .utility) {
                            try? FileManager.default.removeItem(at: tempDir)
                        }.value
                    }
                    finished = nil
                    failure = error is CancellationError ? "Cancelled." : error.localizedDescription
                }

                guard let self else {
                    if let tempDir = finished?.temporaryDirectory {
                        await Task.detached(priority: .utility) {
                            try? FileManager.default.removeItem(at: tempDir)
                        }.value
                    }
                    return
                }
                self.exportResult = finished
                self.errorMessage = failure
                self.isExporting = false
                self.exportKind = nil
                self.exportProgress = nil
                if let finished {
                    self.recentOutputs?.record(
                        toolID: DocumentTool().id,
                        actionTitle: finished.kind == .extractSelected ? "Extract PDF Pages" : "Organize PDF Pages",
                        outputs: [finished.url],
                        inputCount: 1
                    )
                }
                self.exportTaskID = nil
            })
        else {
            isExporting = false
            exportKind = nil
            exportProgress = nil
            errorMessage = "The app is closing."
            return
        }
        exportTaskID = id
    }

    private func advanceProgress(to value: PDFProgress) {
        guard isExporting else { return }
        if value.completed >= (exportProgress?.completed ?? 0) || value.total != exportProgress?.total {
            exportProgress = value
        }
    }

    private nonisolated static func resolveOutputDirectory(
        explicit: URL?, source: URL
    ) -> (directory: URL, temporaryDirectory: URL?) {
        if let explicit { return (explicit, nil) }
        #if os(macOS)
            let parent = source.deletingLastPathComponent()
            if FileManager.default.isWritableFile(atPath: parent.path) {
                return (parent, nil)
            }
        #endif
        let tempDir = FileManager.default.temporaryDirectory.appending(
            path: "PDFOrganizer-\(UUID().uuidString)", directoryHint: .isDirectory)
        return (tempDir, tempDir)
    }

    private func clearTemporaryExport() {
        if let tempDir = exportResult?.temporaryDirectory {
            Task.detached(priority: .utility) {
                try? FileManager.default.removeItem(at: tempDir)
            }
        }
    }
}

/// Interactive visual PDF page organizer: pick or drop a PDF, reorder, rotate, delete, or extract pages visually.
public struct PDFPageOrganizerView: View {
    private let workspace: PDFWorkspace
    private let model: PDFPageOrganizerViewModel
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isImporting = false
    @State private var isExportingCopy = false
    @State private var isTargeted = false

    #if os(macOS)
        @State private var isInspectorPresented = true
        private let cardSide: CGFloat = 136
    #else
        @State private var isInspectorPresented = false
        @ScaledMetric(relativeTo: .body) private var cardSide: CGFloat = 112
    #endif

    public init(workspace: PDFWorkspace) {
        self.workspace = workspace
        self.model = workspace.organizerModel
    }

    public var body: some View {
        Group {
            if model.sourceURL == nil {
                emptyDropStage
            } else {
                StudioCanvasInspectorLayout(
                    inspectorTitle: "Pages & Actions",
                    isInspectorPresented: $isInspectorPresented
                ) {
                    canvasWorkspace
                } inspector: {
                    inspectorForm
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(PDFAction.organize.color)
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
        #endif
        .dropDestination(for: URL.self) { urls, _ in
            guard let pdf = urls.first(where: { $0.pathExtension.lowercased() == "pdf" }) else { return false }
            model.loadPDF(pdf)
            return true
        } isTargeted: { targeted in
            isTargeted = targeted
        }
        .navigationTitle(PDFAction.organize.title)
        #if os(macOS)
            .navigationSubtitle(model.sourceURL?.lastPathComponent ?? "")
        #endif
        .studioFileImporter(
            isPresented: $isImporting,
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
        .fileExporter(
            isPresented: $isExportingCopy,
            document: PDFCopyDocument(url: model.exportResult?.url),
            contentType: .pdf,
            defaultFilename: model.exportResult?.url.deletingPathExtension().lastPathComponent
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
                    model.errorMessage = "The copy could not be saved: \(error.localizedDescription)"
                }
            }
        }
        .onChange(of: model.exportResult) { _, newResult in
            guard let result = newResult else { return }
            StudioHaptics.success()
            let toastTitle =
                result.kind == .extractSelected
                ? "Extracted \(result.url.lastPathComponent)"
                : "Created \(result.url.lastPathComponent)"
            studioToast?.show(toastTitle, systemImage: "checkmark.circle.fill", tint: .green)
        }
        .onAppear {
            if model.sourceURL == nil, let existing = workspace.preferredDocumentURL {
                model.loadPDF(existing)
            }
        }
        .onChange(of: workspace.model(for: .organize).document?.url) { _, newURL in
            if let newURL, newURL != model.sourceURL, !model.isExporting {
                model.loadPDF(newURL)
            }
        }
    }

    // MARK: Empty State

    private var emptyDropStage: some View {
        VStack {
            Spacer(minLength: 16)
            VStack(spacing: density.sectionSpacing) {
                StudioHeroDropCanvas(
                    title: "Drop a PDF to Organize Pages",
                    subtitle: "Drag thumbnails to reorder, rotate sideways pages, delete blanks, "
                        + "or extract a subset offline.",
                    systemImage: PDFAction.organize.systemImage,
                    tint: PDFAction.organize.color,
                    badges: ["Reorder", "Rotate", "Delete", "Extract"],
                    primaryButtonTitle: "Choose PDF…",
                    isTargeted: isTargeted,
                    onPrimaryAction: { isImporting = true }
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

    // MARK: Canvas Workspace

    private var canvasWorkspace: some View {
        VStack(spacing: density.sectionSpacing) {
            fileHeaderStrip

            if let errorMessage = model.errorMessage {
                PDFNoticeBanner(notice: PDFNotice(kind: .failure, text: errorMessage))
            }

            ScrollView {
                VStack(alignment: .leading, spacing: density.sectionSpacing) {
                    if model.isLoadingPages {
                        ProgressView("Loading pages…")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 48)
                    } else if model.pages.isEmpty {
                        emptyPagesNotice
                    } else if let url = model.sourceURL {
                        pageGrid(for: url)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .disabled(model.isExporting)

            if let result = model.exportResult, !model.isExporting {
                exportResultBar(result)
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
                        PDFAction.organize.color,
                        style: StrokeStyle(lineWidth: 2.5, dash: [9, 5])
                    )
                    .background(
                        PDFAction.organize.color.opacity(0.08),
                        in: .rect(cornerRadius: density.cardCornerRadius)
                    )
                    .padding(density.cardPadding)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private var fileHeaderStrip: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "doc.richtext.fill")
                    .font(.title3)
                    .foregroundStyle(PDFAction.organize.color)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(model.sourceURL?.lastPathComponent ?? "")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if model.isLoadingPages {
                        Text("Reading PDF…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        let countText = "\(model.pages.count) of \(model.originalPageCount) pages"
                        let sizeText = model.sourceByteSize.formatted(.byteCount(style: .file))
                        Text("\(countText) · \(sizeText)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                Spacer(minLength: 8)
            }

            if let editsSummary = model.pendingEditsSummary {
                Label(editsSummary, systemImage: "pencil.circle.fill")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.orange.opacity(0.14), in: Capsule())
                    .lineLimit(1)
                    .accessibilityIdentifier("pdf.organizer.pendingEdits")
            }

            if !model.selectedIDs.isEmpty {
                Text("\(model.selectedIDs.count) selected")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(PDFAction.organize.color)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(PDFAction.organize.color.opacity(0.14), in: Capsule())
            }

            Button("Replace…", systemImage: "doc.badge.plus") {
                isImporting = true
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .keyboardShortcut("o")
            .disabled(model.isExporting)
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 2)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
        .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: model.pendingEditsSummary)
    }

    private var emptyPagesNotice: some View {
        VStack(spacing: 12) {
            Text("All pages have been removed.")
                .font(.headline)
                .foregroundStyle(.secondary)
            Button("Restore Original Pages", systemImage: "arrow.uturn.backward") {
                StudioHaptics.lightImpact()
                model.reset()
                studioToast?.show(
                    "Restored original pages",
                    systemImage: "arrow.uturn.backward.circle.fill",
                    tint: PDFAction.organize.color
                )
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    private func pageGrid(for url: URL) -> some View {
        let columns = [GridItem(.adaptive(minimum: cardSide + 36), spacing: 14)]
        return LazyVGrid(columns: columns, spacing: 14) {
            ForEach(Array(model.pages.enumerated()), id: \.element.id) { position, spec in
                PDFOrganizerPageCard(
                    model: model,
                    url: url,
                    spec: spec,
                    position: position,
                    totalCount: model.pages.count,
                    side: cardSide
                )
            }
        }
        .accessibilityIdentifier("pdf.organizer.grid")
    }

    // MARK: Inspector

    private var inspectorForm: some View {
        Form {
            quickSelectionSection
            pageActionsSection
            exportSection
        }
        .formStyle(.grouped)
        .tint(PDFAction.organize.color)
    }

    private var quickSelectionSection: some View {
        Section("Quick Selection") {
            LabeledContent("Selected") {
                Text("\(model.selectedIDs.count) of \(model.pages.count)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        StudioHaptics.selection()
                        model.selectAll()
                    } label: {
                        Text("All").frame(maxWidth: .infinity)
                    }
                    .keyboardShortcut("a")
                    .disabled(model.pages.isEmpty || model.isExporting)

                    Button {
                        StudioHaptics.selection()
                        model.selectOdd()
                    } label: {
                        Text("Odd").frame(maxWidth: .infinity)
                    }
                    .disabled(model.pages.isEmpty || model.isExporting)

                    Button {
                        StudioHaptics.selection()
                        model.selectEven()
                    } label: {
                        Text("Even").frame(maxWidth: .infinity)
                    }
                    .disabled(model.pages.count < 2 || model.isExporting)
                }

                HStack(spacing: 8) {
                    Button {
                        StudioHaptics.selection()
                        model.invertSelection()
                    } label: {
                        Text("Invert").frame(maxWidth: .infinity)
                    }
                    .disabled(model.pages.isEmpty || model.isExporting)

                    Button {
                        StudioHaptics.selection()
                        model.clearSelection()
                    } label: {
                        Text("Clear").frame(maxWidth: .infinity)
                    }
                    .disabled(model.selectedIDs.isEmpty || model.isExporting)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityIdentifier("pdf.organizer.toolbar")
        }
    }

    private var pageActionsSection: some View {
        Section("Page Actions") {
            HStack(spacing: 8) {
                Button {
                    StudioHaptics.lightImpact()
                    model.rotateSelectedCounterclockwise()
                } label: {
                    Label("Rotate Left", systemImage: "rotate.left")
                        .frame(maxWidth: .infinity)
                }
                .disabled(model.selectedIDs.isEmpty || model.isExporting)

                Button {
                    StudioHaptics.lightImpact()
                    model.rotateSelected()
                } label: {
                    Label("Rotate Right", systemImage: "rotate.right")
                        .frame(maxWidth: .infinity)
                }
                .disabled(model.selectedIDs.isEmpty || model.isExporting)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            HStack(spacing: 8) {
                Button(role: .destructive) {
                    StudioHaptics.lightImpact()
                    model.deleteSelected()
                } label: {
                    Label("Delete", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                }
                .disabled(model.selectedIDs.isEmpty || model.isExporting)

                Button {
                    StudioHaptics.lightImpact()
                    model.reset()
                    studioToast?.show(
                        "Restored original pages",
                        systemImage: "arrow.uturn.backward.circle.fill",
                        tint: PDFAction.organize.color
                    )
                } label: {
                    Label("Restore", systemImage: "arrow.uturn.backward")
                        .frame(maxWidth: .infinity)
                }
                .disabled((!model.hasChanges && model.selectedIDs.isEmpty) || model.isExporting)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                StudioHaptics.lightImpact()
                model.reverseOrder()
            } label: {
                Label("Reverse Order", systemImage: "arrow.up.arrow.down")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(model.pages.count < 2 || model.isExporting)
        }
    }

    private var exportSection: some View {
        let summaryText =
            model.selectedIDs.isEmpty
            ? "\(model.pages.count) \(model.pages.count == 1 ? "page" : "pages") ready"
            : "\(model.pages.count) pages · \(model.selectedIDs.count) selected"

        return Section("Export") {
            VStack(alignment: .leading, spacing: 3) {
                Text(summaryText)
                    .font(.subheadline)
                    .monospacedDigit()
                if let editsSummary = model.pendingEditsSummary {
                    Text(editsSummary)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.orange)
                        .monospacedDigit()
                }
                Text("The original PDF is never modified.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if model.isExporting {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(model.progressText)
                            .font(.caption.weight(.medium))
                            .monospacedDigit()
                        Spacer()
                        Text("\(Int((model.exportProgressFraction * 100).rounded()))%")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: model.exportProgressFraction)
                        .progressViewStyle(.linear)
                }
                .padding(.vertical, 2)
            }

            Button {
                StudioHaptics.lightImpact()
                #if os(iOS)
                    isInspectorPresented = false
                #endif
                model.saveOrganizedPDF()
            } label: {
                Label("Save Organized Copy", systemImage: "square.and.arrow.down")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!model.canSaveOrganized)
            .accessibilityIdentifier("pdf.organizer.save")

            Button {
                StudioHaptics.lightImpact()
                #if os(iOS)
                    isInspectorPresented = false
                #endif
                model.extractSelected()
            } label: {
                Label("Extract Selected Pages", systemImage: "doc.on.doc")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(!model.canExtractSelected)
            .accessibilityIdentifier("pdf.organizer.extract")
        }
    }

    // MARK: Progress & Result Bars

    private var workingProgressBar: some View {
        let percent = Int((model.exportProgressFraction * 100).rounded())
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text(model.progressText)
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                Spacer(minLength: 8)
                Text("\(percent)%")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                Button("Cancel", role: .cancel) { model.cancelExport() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
            }
            ProgressView(value: model.exportProgressFraction)
                .progressViewStyle(.linear)
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 4)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: PDFAction.organize.color)
        .accessibilityIdentifier("pdf.organizer.progress")
    }

    private func exportResultBar(_ result: PDFOrganizerExportResult) -> some View {
        let infoText = pdfDetail(pageCount: result.pageCount, byteSize: result.byteSize)
        return StudioResultBar(
            title: result.url.lastPathComponent,
            subtitle: "\(result.kind.summarySentence) · \(infoText)",
            tint: .green,
            outputURLs: [result.url]
        ) {
            #if os(macOS)
                Button("Reveal in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([result.url])
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                ShareLink(item: result.url) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Dismiss") {
                    model.dismissResult()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            #else
                ShareLink(item: result.url) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("Save…", systemImage: "square.and.arrow.down") {
                    isExportingCopy = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Done") {
                    model.dismissResult()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            #endif
        }
        .accessibilityIdentifier("pdf.organizer.result")
    }
}

/// One visual page card in the organizer grid: thumbnail, badges, selection checkbox, and per-page controls.
private struct PDFOrganizerPageCard: View {
    let model: PDFPageOrganizerViewModel
    let url: URL
    let spec: PDFPageSpec
    let position: Int
    let totalCount: Int
    let side: CGFloat

    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDropTargeted = false

    private var isSelected: Bool { model.selectedIDs.contains(spec.id) }
    private var tint: Color { PDFAction.organize.color }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                thumbnailPreview
                    .frame(width: side, height: side)
            }
            .padding(8)
            .background(isSelected ? tint.opacity(0.14) : Color.secondary.opacity(0.06), in: .rect(cornerRadius: 12))
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(.primary, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                } else if isSelected {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(tint, lineWidth: 2.5)
                } else {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(.quaternary, lineWidth: 1)
                }
            }
            .overlay(alignment: .topLeading) {
                pageNumberBadge
                    .padding(6)
            }
            .overlay(alignment: .topTrailing) {
                selectionCheckbox
                    .padding(6)
            }
            .overlay(alignment: .bottomLeading) {
                if spec.rotationDegrees != 0 {
                    Label("\(spec.rotationDegrees)°", systemImage: "rotate.right")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.regularMaterial, in: .capsule)
                        .padding(6)
                }
            }
            .contentShape(.rect)
            .onTapGesture {
                StudioHaptics.selection()
                model.toggleSelection(spec.id)
            }
            .draggable(spec.id.uuidString)
            .dropDestination(for: String.self) { items, _ in
                guard let raw = items.first, let draggedID = UUID(uuidString: raw) else { return false }
                StudioHaptics.lightImpact()
                model.movePage(draggedID, before: spec.id)
                return true
            } isTargeted: { targeted in
                isDropTargeted = targeted
            }

            perPageControls
        }
        .task(id: "\(url.path)#\(spec.sourcePageIndex)") {
            await model.loadThumbnail(for: spec.sourcePageIndex, maxDimension: side * max(displayScale, 2))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pdf.organizer.card.\(position + 1)")
    }

    @ViewBuilder private var thumbnailPreview: some View {
        if let cgImage = model.thumbnails[spec.sourcePageIndex] {
            let fitted = PDFThumbnailLayout.fittedSize(
                aspect: CGFloat(cgImage.width) / CGFloat(max(cgImage.height, 1)), side: side)
            Image(decorative: cgImage, scale: displayScale)
                .resizable()
                .frame(width: fitted.width, height: fitted.height)
                .background(.white)
                .clipShape(.rect(cornerRadius: 4))
                .shadow(color: .black.opacity(0.16), radius: 2, y: 1)
                .rotationEffect(.degrees(Double(spec.rotationDegrees)))
                .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: spec.rotationDegrees)
        } else {
            ProgressView()
                .controlSize(.small)
        }
    }

    private var pageNumberBadge: some View {
        HStack(spacing: 3) {
            Text("\(position + 1)")
                .font(.caption.bold())
                .monospacedDigit()
            if spec.sourcePageIndex != position {
                Text("(\(spec.sourcePageIndex + 1))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(.regularMaterial, in: .capsule)
    }

    private var selectionCheckbox: some View {
        Button {
            StudioHaptics.selection()
            model.toggleSelection(spec.id)
        } label: {
            Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                .font(.body)
                .foregroundStyle(isSelected ? tint : .secondary)
                .padding(3)
                .background(.regularMaterial, in: .rect(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isSelected ? "Deselect page \(position + 1)" : "Select page \(position + 1)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var perPageControls: some View {
        HStack(spacing: 6) {
            Button {
                StudioHaptics.lightImpact()
                model.movePageLeft(spec.id)
            } label: {
                Image(systemName: "arrow.left")
            }
            .disabled(position == 0 || model.isExporting)
            .help("Move page left")
            .accessibilityLabel("Move page \(position + 1) left")

            Button {
                StudioHaptics.lightImpact()
                model.rotatePage(spec.id)
            } label: {
                Image(systemName: "rotate.right")
            }
            .disabled(model.isExporting)
            .help("Rotate 90° clockwise")
            .accessibilityLabel("Rotate page \(position + 1) 90 degrees")

            Button {
                StudioHaptics.lightImpact()
                model.movePageRight(spec.id)
            } label: {
                Image(systemName: "arrow.right")
            }
            .disabled(position + 1 >= totalCount || model.isExporting)
            .help("Move page right")
            .accessibilityLabel("Move page \(position + 1) right")

            Button(role: .destructive) {
                StudioHaptics.lightImpact()
                model.deletePage(spec.id)
            } label: {
                Image(systemName: "trash")
            }
            .disabled(model.isExporting)
            .help("Delete page")
            .accessibilityLabel("Delete page \(position + 1)")
        }
        .buttonStyle(.bordered)
        .controlSize(.mini)
    }
}
