import AppCore
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

#if canImport(AppKit)
    import AppKit
#endif

/// Entity category filter for browsing extracted OCR vault badges.
enum BatchOCREntityFilter: String, CaseIterable, Identifiable, Sendable {
    case emails
    case urls
    case dates
    case amounts

    var id: String { rawValue }

    var title: String {
        switch self {
        case .emails: "Emails"
        case .urls: "URLs"
        case .dates: "Dates"
        case .amounts: "Amounts"
        }
    }

    var systemImage: String {
        switch self {
        case .emails: "envelope.fill"
        case .urls: "link"
        case .dates: "calendar"
        case .amounts: "banknote.fill"
        }
    }

    var tint: Color {
        switch self {
        case .emails: .blue
        case .urls: .indigo
        case .dates: .orange
        case .amounts: .green
        }
    }
}

/// Which clipboard action recently succeeded for transient button feedback.
enum BatchOCRCopyFeedback: Equatable, Sendable {
    case allMarkdown
    case allPlain
    case singleDocument(UUID)
    case singleEntity(String)
}

/// Confirmed export summary shown after writing a combined file or per-file `.txt` folder.
struct BatchOCRExportSummary: Equatable, Sendable {
    let title: String
    let detail: String
    let urls: [URL]
}

/// Cross-platform `FileDocument` wrapper used by `.fileExporter` for combined Markdown, TXT, JSON, or CSV exports.
struct BatchOCRTextDocument: FileDocument {
    static let readableContentTypes: [UTType] = [
        .plainText,
        .json,
        .commaSeparatedText,
        UTType(filenameExtension: "md") ?? .plainText,
    ]

    let text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        if let data = configuration.file.regularFileContents,
            let decoded = String(data: data, encoding: .utf8)
        {
            self.text = decoded
        } else {
            self.text = ""
        }
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

/// State and off-main work coordinator for the Offline Batch Vision OCR Vault.
@MainActor
@Observable
final class BatchVisionOCRViewModel {
    static let actionTitle = "Batch Vision OCR"

    private(set) var inputURLs: [URL] = []
    private(set) var results: [BatchOCRDocumentResult] = []
    var accuracy: BatchOCRAccuracy = .accurate
    var usesLanguageCorrection = true
    var exportFormat: BatchOCRExportFormat = .markdown
    var searchQuery = ""
    var activeEntityFilter: BatchOCREntityFilter?
    var expandedResultIDs: Set<UUID> = []

    private(set) var isRunning = false
    private(set) var isExportingFolder = false
    private(set) var progress: BatchOCRProgress?
    private(set) var copyFeedback: BatchOCRCopyFeedback?
    private(set) var lastExportSummary: BatchOCRExportSummary?
    var notice: PDFNotice?

    @ObservationIgnored private let coordinator: PDFWorkCoordinator
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var runTaskID: UUID?
    @ObservationIgnored private var exportTaskID: UUID?
    @ObservationIgnored private var copyResetTask: Task<Void, Never>?

    init(coordinator: PDFWorkCoordinator, recentOutputs: RecentOutputsStore? = nil) {
        self.coordinator = coordinator
        self.recentOutputs = recentOutputs
    }

    var isBusy: Bool {
        isRunning || isExportingFolder
    }

    var canRun: Bool {
        !inputURLs.isEmpty && !isBusy
    }

    var progressFraction: Double {
        progress?.fraction ?? 0
    }

    var totalPages: Int {
        results.reduce(0) { $0 + $1.pageCount }
    }

    var totalWords: Int {
        results.reduce(0) { $0 + $1.wordCount }
    }

    var aggregateEntities: BatchOCREntities {
        var emails: [String] = []
        var urls: [String] = []
        var dates: [String] = []
        var amounts: [String] = []
        var seenEmails: Set<String> = []
        var seenURLs: Set<String> = []
        var seenDates: Set<String> = []
        var seenAmounts: Set<String> = []

        for result in results {
            for item in result.entities.emails where seenEmails.insert(item).inserted { emails.append(item) }
            for item in result.entities.urls where seenURLs.insert(item).inserted { urls.append(item) }
            for item in result.entities.dates where seenDates.insert(item).inserted { dates.append(item) }
            for item in result.entities.amounts where seenAmounts.insert(item).inserted { amounts.append(item) }
        }
        return BatchOCREntities(emails: emails, urls: urls, dates: dates, amounts: amounts)
    }

    var filteredResults: [BatchOCRDocumentResult] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return results.filter { result in
            if let filter = activeEntityFilter, !matches(result, entityFilter: filter) {
                return false
            }
            guard !query.isEmpty else { return true }
            if result.fileName.localizedCaseInsensitiveContains(query) { return true }
            if result.extractedText.localizedCaseInsensitiveContains(query) { return true }
            if result.entities.emails.contains(where: { $0.localizedCaseInsensitiveContains(query) }) { return true }
            if result.entities.urls.contains(where: { $0.localizedCaseInsensitiveContains(query) }) { return true }
            if result.entities.dates.contains(where: { $0.localizedCaseInsensitiveContains(query) }) { return true }
            if result.entities.amounts.contains(where: { $0.localizedCaseInsensitiveContains(query) }) { return true }
            return false
        }
    }

    var combinedExportText: String {
        BatchVisionOCRService.renderExport(results, format: exportFormat)
    }

    var combinedDefaultFilename: String {
        "Batch-OCR-Vault"
    }

    func entityCount(for filter: BatchOCREntityFilter) -> Int {
        switch filter {
        case .emails: aggregateEntities.emails.count
        case .urls: aggregateEntities.urls.count
        case .dates: aggregateEntities.dates.count
        case .amounts: aggregateEntities.amounts.count
        }
    }

    func toggleEntityFilter(_ filter: BatchOCREntityFilter) {
        if activeEntityFilter == filter {
            activeEntityFilter = nil
        } else {
            activeEntityFilter = filter
        }
    }

    func toggleExpanded(_ id: UUID) {
        if expandedResultIDs.contains(id) {
            expandedResultIDs.remove(id)
        } else {
            expandedResultIDs.insert(id)
        }
    }

    @discardableResult
    func addInputs(_ urls: [URL]) -> Bool {
        guard !isBusy else {
            notice = PDFNotice(
                kind: .warning,
                text: "Wait for the current OCR job to finish or cancel it before changing files."
            )
            return false
        }

        var existingPaths = Set(inputURLs.map { $0.standardizedFileURL.path(percentEncoded: false) })
        var addedCount = 0
        var unsupportedCount = 0
        var truncatedCount = 0

        for url in urls {
            guard BatchVisionOCRService.isSupportedInput(url) else {
                unsupportedCount += 1
                continue
            }
            let normalizedPath = url.standardizedFileURL.path(percentEncoded: false)
            guard existingPaths.insert(normalizedPath).inserted else { continue }

            if inputURLs.count >= BatchVisionOCRService.maxBatchFiles {
                truncatedCount += 1
                continue
            }
            inputURLs.append(url)
            addedCount += 1
        }

        if truncatedCount > 0 {
            notice = PDFNotice(
                kind: .warning,
                text: "Batches are capped at \(BatchVisionOCRService.maxBatchFiles) files."
                    + " \(truncatedCount) extra \(truncatedCount == 1 ? "file was" : "files were") skipped."
            )
        } else if unsupportedCount > 0 && addedCount == 0 {
            notice = PDFNotice(
                kind: .warning,
                text: "Choose images (PNG, JPEG, HEIC, TIFF) or PDF files."
            )
        } else if unsupportedCount > 0 {
            notice = PDFNotice(
                kind: .warning,
                text: "Skipped \(unsupportedCount) unsupported \(unsupportedCount == 1 ? "file" : "files")."
            )
        } else if addedCount > 0 {
            notice = nil
        }

        return addedCount > 0
    }

    func removeInput(_ url: URL) {
        guard !isBusy else { return }
        let targetPath = url.standardizedFileURL.path(percentEncoded: false)
        inputURLs.removeAll { $0.standardizedFileURL.path(percentEncoded: false) == targetPath }
        notice = nil
    }

    func clearAll() {
        guard !isBusy else { return }
        inputURLs = []
        results = []
        searchQuery = ""
        activeEntityFilter = nil
        expandedResultIDs = []
        lastExportSummary = nil
        notice = nil
    }

    func runBatchOCR() {
        guard canRun else { return }
        let urlsToProcess = inputURLs
        let selectedAccuracy = accuracy
        let languageCorrection = usesLanguageCorrection

        notice = nil
        lastExportSummary = nil
        results = []
        expandedResultIDs = []
        activeEntityFilter = nil
        isRunning = true
        progress = BatchOCRProgress(
            completedCount: 0,
            totalCount: urlsToProcess.count,
            currentFileName: urlsToProcess.first?.lastPathComponent ?? "",
            fraction: 0
        )

        let onProgress: @Sendable (BatchOCRProgress) -> Void = { [weak self] update in
            Task { @MainActor [weak self] in
                self?.applyProgress(update)
            }
        }

        guard
            let id = coordinator.start({ [weak self] in
                var finished: [BatchOCRDocumentResult]?
                var failureNotice: PDFNotice?
                do {
                    let processed = try await BatchVisionOCRService.process(
                        urls: urlsToProcess,
                        accuracy: selectedAccuracy,
                        usesLanguageCorrection: languageCorrection,
                        onProgress: onProgress
                    )
                    try Task.checkCancellation()
                    finished = processed
                } catch is CancellationError {
                    finished = nil
                    failureNotice = PDFNotice(kind: .warning, text: "Batch OCR was cancelled.")
                } catch {
                    finished = nil
                    failureNotice = PDFNotice(kind: .failure, text: error.localizedDescription)
                }

                guard let self else { return }
                if let finished {
                    self.results = finished
                    let failedCount = finished.filter { $0.errorMessage != nil }.count
                    if failedCount > 0 {
                        let word = failedCount == 1 ? "file" : "files"
                        self.notice = PDFNotice(
                            kind: .warning,
                            text: "Completed with \(failedCount) unreadable \(word)."
                        )
                    } else {
                        self.notice = nil
                    }
                } else {
                    self.notice = failureNotice
                }
                self.isRunning = false
                self.progress = nil
                self.runTaskID = nil
            })
        else {
            isRunning = false
            progress = nil
            notice = PDFNotice(kind: .failure, text: "The app is closing.")
            return
        }
        runTaskID = id
    }

    func cancelActiveWork() {
        if let runTaskID {
            coordinator.cancel(runTaskID)
        }
        if let exportTaskID {
            coordinator.cancel(exportTaskID)
        }
    }

    func copyAll(format: BatchOCRExportFormat, pasteboard: (any Pasteboarding)? = nil) {
        guard !results.isEmpty else { return }
        let rendered = BatchVisionOCRService.renderExport(results, format: format)
        (pasteboard ?? SystemPasteboard()).copy(text: rendered)
        let feedback: BatchOCRCopyFeedback = format == .markdown ? .allMarkdown : .allPlain
        showCopyFeedback(feedback)
    }

    func copyDocumentText(_ result: BatchOCRDocumentResult, pasteboard: (any Pasteboarding)? = nil) {
        guard !result.extractedText.isEmpty else { return }
        (pasteboard ?? SystemPasteboard()).copy(text: result.extractedText)
        showCopyFeedback(.singleDocument(result.id))
    }

    func copyEntityValue(_ value: String, pasteboard: (any Pasteboarding)? = nil) {
        guard !value.isEmpty else { return }
        (pasteboard ?? SystemPasteboard()).copy(text: value)
        showCopyFeedback(.singleEntity(value))
    }

    func recordCombinedExport(url: URL) {
        recentOutputs?.record(
            toolID: DocumentTool().id,
            actionTitle: Self.actionTitle,
            outputs: [url],
            inputCount: max(results.count, 1)
        )
        lastExportSummary = BatchOCRExportSummary(
            title: url.lastPathComponent,
            detail: "Saved combined \(exportFormat.shortTitle) export.",
            urls: [url]
        )
        notice = nil
    }

    func exportPerFileText(to directory: URL) {
        guard !results.isEmpty, !isBusy else { return }
        let currentResults = results
        notice = nil
        lastExportSummary = nil
        isExportingFolder = true

        guard
            let id = coordinator.start({ [weak self] in
                var written: [URL]?
                var failureNotice: PDFNotice?
                do {
                    let worker = Task.detached(priority: .userInitiated) { () throws -> [URL] in
                        try BatchVisionOCRService.writePerFileTextExports(currentResults, into: directory)
                    }
                    written = try await withTaskCancellationHandler {
                        try await worker.value
                    } onCancel: {
                        worker.cancel()
                    }
                    try Task.checkCancellation()
                } catch is CancellationError {
                    written = nil
                    failureNotice = PDFNotice(kind: .warning, text: "Export was cancelled.")
                } catch {
                    written = nil
                    failureNotice = PDFNotice(
                        kind: .failure,
                        text: "Could not export text files: \(error.localizedDescription)"
                    )
                }

                guard let self else { return }
                if let written {
                    self.recentOutputs?.record(
                        toolID: DocumentTool().id,
                        actionTitle: Self.actionTitle,
                        outputs: written,
                        inputCount: currentResults.count
                    )
                    let fileWord = written.count == 1 ? "file" : "files"
                    self.lastExportSummary = BatchOCRExportSummary(
                        title: "Exported \(written.count) .txt \(fileWord)",
                        detail: "Saved to \(directory.lastPathComponent) without overwriting existing files.",
                        urls: written
                    )
                    self.notice = nil
                } else {
                    self.notice = failureNotice
                }
                self.isExportingFolder = false
                self.exportTaskID = nil
            })
        else {
            isExportingFolder = false
            notice = PDFNotice(kind: .failure, text: "The app is closing.")
            return
        }
        exportTaskID = id
    }

    func dismissExportSummary() {
        lastExportSummary = nil
    }

    func cancelAndCleanUp() {
        cancelActiveWork()
        copyResetTask?.cancel()
        copyResetTask = nil
    }

    func resetForReentry() {
        cancelAndCleanUp()
        isRunning = false
        isExportingFolder = false
        runTaskID = nil
        exportTaskID = nil
        progress = nil
        inputURLs = []
        results = []
        searchQuery = ""
        activeEntityFilter = nil
        expandedResultIDs = []
        lastExportSummary = nil
        notice = nil
    }

    private func applyProgress(_ update: BatchOCRProgress) {
        guard isRunning else { return }
        if let current = progress {
            if update.fraction >= current.fraction || update.completedCount >= current.completedCount {
                progress = update
            }
        } else {
            progress = update
        }
    }

    private func matches(_ result: BatchOCRDocumentResult, entityFilter: BatchOCREntityFilter) -> Bool {
        switch entityFilter {
        case .emails: !result.entities.emails.isEmpty
        case .urls: !result.entities.urls.isEmpty
        case .dates: !result.entities.dates.isEmpty
        case .amounts: !result.entities.amounts.isEmpty
        }
    }

    private func showCopyFeedback(_ feedback: BatchOCRCopyFeedback) {
        copyFeedback = feedback
        copyResetTask?.cancel()
        copyResetTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            self.copyFeedback = nil
        }
    }
}

/// Cross-platform offline Batch Vision OCR Vault screen for images and PDFs.
public struct BatchVisionOCRView: View {
    private static let accentColor: Color = .indigo
    private static let previewCharacterLimit = 600

    @Bindable private var model: BatchVisionOCRViewModel
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @State private var isImportingInputs = false
    @State private var isExportingCombined = false
    @State private var isPickingExportFolder = false
    @State private var isDropTargeted = false

    public init(workspace: PDFWorkspace) {
        self.model = workspace.batchOCRModel
    }

    public init(workspace: PDFWorkspace, recentOutputs: RecentOutputsStore?) {
        self.model = BatchVisionOCRViewModel(
            coordinator: workspace.coordinator,
            recentOutputs: recentOutputs
        )
    }

    init(model: BatchVisionOCRViewModel) {
        self.model = model
    }

    private var subtitleText: String {
        if !model.results.isEmpty {
            let fileWord = model.results.count == 1 ? "file" : "files"
            let wordLabel = model.totalWords == 1 ? "word" : "words"
            return "\(model.results.count) \(fileWord) · \(model.totalWords) \(wordLabel)"
        }
        if !model.inputURLs.isEmpty {
            let fileWord = model.inputURLs.count == 1 ? "file" : "files"
            return "\(model.inputURLs.count) \(fileWord) ready"
        }
        return ""
    }

    public var body: some View {
        Group {
            if model.inputURLs.isEmpty && model.results.isEmpty {
                emptyState
            } else {
                vaultForm
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(Self.accentColor)
        .safeAreaBar(edge: .bottom) {
            if !model.inputURLs.isEmpty || model.isBusy {
                bottomBar
                    .padding(.horizontal)
                    .padding(.vertical, 12)
            }
        }
        .overlay { dropHighlight }
        .dropDestination(for: URL.self) { urls, _ in
            model.addInputs(urls)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .navigationTitle("Batch Vision OCR")
        #if os(macOS)
            .navigationSubtitle(subtitleText)
        #endif
        .studioFileImporter(
            isPresented: $isImportingInputs,
            allowedContentTypes: [.image, .pdf],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                model.addInputs(urls)
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    model.notice = PDFNotice(kind: .failure, text: error.localizedDescription)
                }
            }
        }
        .studioFileImporter(
            isPresented: $isPickingExportFolder,
            allowedContentTypes: [.folder]
        ) { result in
            switch result {
            case .success(let folderURL):
                model.exportPerFileText(to: folderURL)
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    model.notice = PDFNotice(kind: .failure, text: error.localizedDescription)
                }
            }
        }
        .fileExporter(
            isPresented: $isExportingCombined,
            document: BatchOCRTextDocument(text: model.combinedExportText),
            contentType: model.exportFormat.contentType,
            defaultFilename: model.combinedDefaultFilename
        ) { result in
            switch result {
            case .success(let url):
                model.recordCombinedExport(url: url)
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    model.notice = PDFNotice(
                        kind: .failure,
                        text: "The combined export could not be saved: \(error.localizedDescription)"
                    )
                }
            }
        }
        .onChange(of: model.isRunning) { wasRunning, isRunning in
            guard wasRunning && !isRunning && !model.results.isEmpty else { return }
            let fileWord = model.results.count == 1 ? "file" : "files"
            if model.totalWords == 0 {
                StudioHaptics.selection()
                studioToast?.show(
                    "Finished scanning \(model.results.count) \(fileWord) · No readable text detected",
                    systemImage: "doc.text.magnifyingglass",
                    tint: .orange
                )
            } else {
                StudioHaptics.success()
                let wordLabel = model.totalWords == 1 ? "word" : "words"
                studioToast?.show(
                    "Extracted \(model.totalWords) \(wordLabel) from \(model.results.count) \(fileWord)",
                    systemImage: "checkmark.circle.fill",
                    tint: .green
                )
            }
        }
        .onChange(of: model.lastExportSummary) { _, newValue in
            guard let summary = newValue else { return }
            StudioHaptics.success()
            let toastTitle =
                summary.title.hasPrefix("Exported ")
                ? summary.title
                : "Exported \(summary.title)"
            studioToast?.show(
                toastTitle,
                systemImage: "checkmark.circle.fill",
                tint: .green
            )
        }
    }

    // MARK: Empty State

    private var emptyState: some View {
        VStack {
            Spacer(minLength: 16)
            VStack(spacing: density.sectionSpacing) {
                StudioHeroDropCanvas(
                    title: "Batch Vision OCR Vault",
                    subtitle:
                        "Extract searchable text, emails, links, dates, and currency amounts from up to "
                        + "\(BatchVisionOCRService.maxBatchFiles) images and PDFs completely offline.",
                    systemImage: "doc.text.viewfinder",
                    tint: .indigo,
                    badges: ["Up to 50 Files", "PDF", "PNG / HEIC", "Entities", "CSV / MD"],
                    primaryButtonTitle: "Choose Images or PDFs…",
                    isTargeted: isDropTargeted,
                    onPrimaryAction: { isImportingInputs = true }
                )
                .frame(maxWidth: 640)
                .accessibilityIdentifier("pdf.batchOCR.chooseEmpty")

                if let notice = model.notice {
                    PDFNoticeBanner(notice: notice)
                        .frame(maxWidth: 640)
                }
            }
            .padding(density.cardPadding)
            Spacer(minLength: 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var dropHighlight: some View {
        if isDropTargeted && (!model.inputURLs.isEmpty || !model.results.isEmpty) {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Self.accentColor, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                .background(Self.accentColor.opacity(0.08), in: .rect(cornerRadius: 14))
                .padding(8)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    // MARK: Main Vault Form

    private var vaultForm: some View {
        Form {
            if let notice = model.notice {
                Section {
                    PDFNoticeBanner(notice: notice)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(.init())
            }

            if let exportSummary = model.lastExportSummary {
                Section {
                    exportSummaryBanner(exportSummary)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(.init())
            } else if !model.results.isEmpty && !model.isRunning {
                Section {
                    ocrCompletionBanner
                }
                .listRowBackground(Color.clear)
                .listRowInsets(.init())
            }

            inputQueueSection
            optionsSection

            if !model.results.isEmpty {
                vaultActionsSection
                resultsSection
            }
        }
        .formStyle(.grouped)
    }

    private var inputQueueSection: some View {
        Section {
            HStack(spacing: 10) {
                Label(
                    "\(model.inputURLs.count) of \(BatchVisionOCRService.maxBatchFiles) files",
                    systemImage: "square.stack.3d.up"
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                Spacer()
                Button("Add Files…", systemImage: "plus") {
                    isImportingInputs = true
                }
                .keyboardShortcut("o")
                .disabled(model.isBusy || model.inputURLs.count >= BatchVisionOCRService.maxBatchFiles)
                .accessibilityIdentifier("pdf.batchOCR.addFiles")

                Button("Clear", role: .destructive) {
                    model.clearAll()
                }
                .disabled(model.isBusy)
                .accessibilityIdentifier("pdf.batchOCR.clear")
            }

            ForEach(model.inputURLs, id: \.self) { url in
                HStack(spacing: 10) {
                    Image(systemName: url.pathExtension.lowercased() == "pdf" ? "doc.richtext" : "photo")
                        .foregroundStyle(Self.accentColor)
                        .frame(width: 20)
                    Text(url.lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text(url.pathExtension.uppercased())
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary.opacity(0.6), in: .capsule)
                    if !model.isBusy {
                        Button {
                            model.removeInput(url)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(url.lastPathComponent)")
                    }
                }
            }
        } header: {
            Text("Input Queue")
        }
    }

    private var optionsSection: some View {
        @Bindable var bindableModel = model
        return Section {
            Picker("Accuracy", selection: $bindableModel.accuracy) {
                ForEach(BatchOCRAccuracy.allCases) { level in
                    Text(level.title).tag(level)
                }
            }
            .pickerStyle(.segmented)
            .disabled(model.isBusy)
            .accessibilityIdentifier("pdf.batchOCR.accuracy")

            Toggle("Language Correction", isOn: $bindableModel.usesLanguageCorrection)
                .disabled(model.isBusy)
                .accessibilityIdentifier("pdf.batchOCR.languageCorrection")
        } header: {
            Text("Recognition")
        } footer: {
            Text("\(model.accuracy.detail). All recognition runs privately on this device; originals are untouched.")
        }
    }

    private var vaultActionsSection: some View {
        @Bindable var bindableModel = model
        let entities = model.aggregateEntities
        let fileWord = model.results.count == 1 ? "file" : "files"
        let pageWord = model.totalPages == 1 ? "page" : "pages"
        let wordLabel = model.totalWords == 1 ? "word" : "words"

        return Section {
            VStack(alignment: .leading, spacing: 10) {
                Text(
                    "\(model.results.count) \(fileWord) · \(model.totalPages) \(pageWord)"
                        + " · \(model.totalWords) \(wordLabel)"
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()

                if !entities.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(BatchOCREntityFilter.allCases) { filter in
                                let count = model.entityCount(for: filter)
                                if count > 0 {
                                    entityFilterPill(filter: filter, count: count)
                                }
                            }
                        }
                    }
                    .accessibilityIdentifier("pdf.batchOCR.entitySummary")
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        copyAllMarkdownButton
                        copyAllPlainButton
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        copyAllMarkdownButton
                        copyAllPlainButton
                    }
                }
            }
            .padding(.vertical, 4)

            Picker("Combined Format", selection: $bindableModel.exportFormat) {
                ForEach(BatchOCRExportFormat.allCases) { format in
                    Text(format.title).tag(format)
                }
            }
            .disabled(model.isBusy)
            .accessibilityIdentifier("pdf.batchOCR.exportFormat")

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    exportCombinedButton
                    exportPerFileFolderButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    exportCombinedButton
                    exportPerFileFolderButton
                }
            }
        } header: {
            Text("Vault Summary & Export")
        }
    }

    private var copyAllMarkdownButton: some View {
        let copied = model.copyFeedback == .allMarkdown
        return Button {
            model.copyAll(format: .markdown)
            StudioHaptics.selection()
            studioToast?.show("Copied Markdown", systemImage: "doc.on.doc.fill", tint: .green)
        } label: {
            Label(
                copied ? "Copied Markdown" : "Copy All (Markdown)",
                systemImage: copied ? "checkmark" : "doc.on.doc"
            )
        }
        .buttonStyle(.bordered)
        .tint(copied ? .green : Self.accentColor)
        .accessibilityIdentifier("pdf.batchOCR.copyAllMarkdown")
    }

    private var copyAllPlainButton: some View {
        let copied = model.copyFeedback == .allPlain
        return Button {
            model.copyAll(format: .plainText)
            StudioHaptics.selection()
            studioToast?.show("Copied Text", systemImage: "doc.on.doc.fill", tint: .green)
        } label: {
            Label(
                copied ? "Copied Plain Text" : "Copy All (Plain)",
                systemImage: copied ? "checkmark" : "text.alignleft"
            )
        }
        .buttonStyle(.bordered)
        .tint(copied ? .green : Self.accentColor)
        .accessibilityIdentifier("pdf.batchOCR.copyAllPlain")
    }

    private var exportCombinedButton: some View {
        Button {
            StudioHaptics.selection()
            isExportingCombined = true
        } label: {
            Label("Export Combined File…", systemImage: "square.and.arrow.down")
        }
        .buttonStyle(.borderedProminent)
        .disabled(model.isBusy || model.results.isEmpty)
        .accessibilityIdentifier("pdf.batchOCR.exportCombined")
    }

    private var exportPerFileFolderButton: some View {
        Button {
            StudioHaptics.selection()
            isPickingExportFolder = true
        } label: {
            Label("Export Per-File .txt Folder…", systemImage: "folder.badge.plus")
        }
        .buttonStyle(.bordered)
        .disabled(model.isBusy || model.results.isEmpty)
        .accessibilityIdentifier("pdf.batchOCR.exportFolder")
    }

    private func entityFilterPill(filter: BatchOCREntityFilter, count: Int) -> some View {
        let isSelected = model.activeEntityFilter == filter
        return Button {
            model.toggleEntityFilter(filter)
        } label: {
            Label("\(count) \(filter.title)", systemImage: filter.systemImage)
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    isSelected ? filter.tint.opacity(0.24) : filter.tint.opacity(0.12),
                    in: .capsule
                )
                .overlay {
                    if isSelected {
                        Capsule().strokeBorder(filter.tint, lineWidth: 1.5)
                    }
                }
                .foregroundStyle(filter.tint)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var resultsSection: some View {
        @Bindable var bindableModel = model
        let displayed = model.filteredResults
        return Section {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(
                    "Search recognized text, filenames, or entities…",
                    text: $bindableModel.searchQuery
                )
                .textFieldStyle(.plain)
                .accessibilityIdentifier("pdf.batchOCR.search")
                if !model.searchQuery.isEmpty {
                    Button {
                        model.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }

            if displayed.isEmpty {
                VStack(spacing: 8) {
                    Text("No recognized documents match the current filter.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Clear Search & Filters") {
                        model.searchQuery = ""
                        model.activeEntityFilter = nil
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            } else {
                ForEach(displayed) { result in
                    documentResultCard(result)
                }
            }
        } header: {
            if displayed.count != model.results.count {
                Text("Extracted Vault (\(displayed.count) of \(model.results.count))")
            } else {
                Text("Extracted Vault (\(model.results.count))")
            }
        }
    }

    private func documentResultCard(_ result: BatchOCRDocumentResult) -> some View {
        let isCopied = model.copyFeedback == .singleDocument(result.id)
        let isExpanded = model.expandedResultIDs.contains(result.id)
        let needsTruncation = result.extractedText.count > Self.previewCharacterLimit
        let displayedText =
            needsTruncation && !isExpanded
            ? String(result.extractedText.prefix(Self.previewCharacterLimit)) + "…"
            : result.extractedText
        let pageWord = result.pageCount == 1 ? "page" : "pages"
        let wordLabel = result.wordCount == 1 ? "word" : "words"

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(result.fileName)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(result.pageCount) \(pageWord) · \(result.wordCount) \(wordLabel)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer(minLength: 8)
                Button {
                    model.copyDocumentText(result)
                    StudioHaptics.selection()
                    studioToast?.show("Copied Text", systemImage: "doc.on.doc.fill", tint: .green)
                } label: {
                    Label(isCopied ? "Copied" : "Copy", systemImage: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(isCopied ? .green : Self.accentColor)
                .disabled(result.extractedText.isEmpty)
            }

            if let errorMessage = result.errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if !result.entities.isEmpty {
                documentEntityPills(result.entities)
            }

            if result.extractedText.isEmpty {
                if result.errorMessage == nil {
                    Text("No readable text detected in this file.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .italic()
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text(displayedText)
                        .font(.callout)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(.quaternary.opacity(0.28), in: .rect(cornerRadius: 8))

                    if needsTruncation {
                        Button(isExpanded ? "Show Less" : "Show Full Text") {
                            model.toggleExpanded(result.id)
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                }
            }
        }
        .padding(.vertical, 6)
    }

    private func documentEntityPills(_ entities: BatchOCREntities) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(entities.emails, id: \.self) { email in
                    copyableEntityPill(value: email, systemImage: "envelope.fill", tint: .blue)
                }
                ForEach(entities.urls, id: \.self) { url in
                    copyableEntityPill(value: url, systemImage: "link", tint: .indigo)
                }
                ForEach(entities.dates, id: \.self) { date in
                    copyableEntityPill(value: date, systemImage: "calendar", tint: .orange)
                }
                ForEach(entities.amounts, id: \.self) { amount in
                    copyableEntityPill(value: amount, systemImage: "banknote.fill", tint: .green)
                }
            }
        }
    }

    private func copyableEntityPill(value: String, systemImage: String, tint: Color) -> some View {
        let copied = model.copyFeedback == .singleEntity(value)
        return Button {
            model.copyEntityValue(value)
            StudioHaptics.selection()
            studioToast?.show("Copied Text", systemImage: "doc.on.doc.fill", tint: .green)
        } label: {
            Label(copied ? "Copied" : value, systemImage: copied ? "checkmark" : systemImage)
                .font(.caption2)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background((copied ? Color.green : tint).opacity(0.14), in: .capsule)
                .foregroundStyle(copied ? Color.green : tint)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Copy \(value)")
    }

    @ViewBuilder
    private var ocrCompletionBanner: some View {
        let fileWord = model.results.count == 1 ? "file" : "files"
        if model.totalWords == 0 {
            HStack(spacing: 12) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.title3)
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Finished scanning \(model.results.count) \(fileWord) · No readable text detected")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                    Text("Try Accurate mode or choose sharper images and PDFs with visible text.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
            }
            .padding(density.cardPadding)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .orange)
            .accessibilityIdentifier("pdf.batchOCR.zeroTextBanner")
        } else {
            let pageWord = model.totalPages == 1 ? "page" : "pages"
            let wordLabel = model.totalWords == 1 ? "word" : "words"
            StudioResultBar(
                title: "Finished scanning \(model.results.count) \(fileWord)",
                subtitle: "\(model.totalPages) \(pageWord) · \(model.totalWords) \(wordLabel) extracted",
                tint: .green
            ) {
                Button("Copy All", systemImage: "doc.on.doc") {
                    model.copyAll(format: .markdown)
                    StudioHaptics.selection()
                    studioToast?.show("Copied Markdown", systemImage: "doc.on.doc.fill", tint: .green)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Export…", systemImage: "square.and.arrow.down") {
                    StudioHaptics.selection()
                    isExportingCombined = true
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .accessibilityIdentifier("pdf.batchOCR.completionBanner")
        }
    }

    private func exportSummaryBanner(_ summary: BatchOCRExportSummary) -> some View {
        StudioResultBar(
            title: summary.title,
            subtitle: summary.detail,
            tint: .green,
            outputURLs: summary.urls
        ) {
            #if os(macOS)
                if !summary.urls.isEmpty {
                    Button("Reveal in Finder", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting(summary.urls)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            #endif
            if let firstURL = summary.urls.first {
                ShareLink(item: firstURL) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            Button("Dismiss") {
                model.dismissExportSummary()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .accessibilityIdentifier("pdf.batchOCR.exportSummary")
    }

    // MARK: Bottom Bar

    @ViewBuilder private var bottomBar: some View {
        if model.isRunning {
            let completed = model.progress?.completedCount ?? 0
            let total = max(model.progress?.totalCount ?? model.inputURLs.count, 1)
            let currentIndex = min(completed + 1, total)
            let percent = Int((model.progressFraction * 100).rounded())
            let currentName = model.progress?.currentFileName ?? ""
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Scanning file \(currentIndex) of \(total)…")
                            .font(.subheadline.weight(.medium))
                            .monospacedDigit()
                        if !currentName.isEmpty {
                            Text(currentName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    Spacer()
                    Text("\(percent)%")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Button("Cancel") { model.cancelActiveWork() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("pdf.batchOCR.cancel")
                }
                ProgressView(value: model.progressFraction)
                    .progressViewStyle(.linear)
            }
            .padding(.horizontal, density.cardPadding)
            .padding(.vertical, density.rowVerticalPadding + 4)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: Self.accentColor)
            .accessibilityIdentifier("pdf.batchOCR.progress")
        } else if model.isExportingFolder {
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                Text("Writing per-file .txt exports…")
                    .font(.subheadline)
                Spacer()
                Button("Cancel") { model.cancelActiveWork() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, density.cardPadding)
            .padding(.vertical, density.rowVerticalPadding + 4)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: Self.accentColor)
        } else {
            let queuedWord = model.inputURLs.count == 1 ? "file" : "files"
            let scannedWord = model.results.count == 1 ? "file" : "files"
            let wordLabel = model.totalWords == 1 ? "word" : "words"
            let statusText =
                model.results.isEmpty
                ? "\(model.inputURLs.count) \(queuedWord) queued"
                : "\(model.results.count) \(scannedWord) scanned · \(model.totalWords) \(wordLabel)"
            HStack(spacing: 12) {
                Text(statusText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Button("Run Batch OCR") {
                    StudioHaptics.lightImpact()
                    model.runBatchOCR()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canRun)
                .accessibilityIdentifier("pdf.batchOCR.run")
            }
        }
    }
}
