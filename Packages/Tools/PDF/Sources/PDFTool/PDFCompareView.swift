import AppCore
import CoreGraphics
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Which document slot a PDF belongs to in the comparison view.
enum PDFCompareSide: String, Hashable, Sendable {
    case left
    case right
}

/// State and off-main work coordinator for offline side-by-side PDF comparison and text diffing.
@MainActor
@Observable
final class PDFCompareViewModel {
    private(set) var leftURL: URL?
    private(set) var rightURL: URL?
    private(set) var leftByteSize: Int64 = 0
    private(set) var rightByteSize: Int64 = 0
    private(set) var report: PDFComparisonReport?
    private(set) var isComparing = false
    private(set) var completedPages = 0
    private(set) var totalPages = 0
    private(set) var leftThumbnails: [Int: CGImage] = [:]
    private(set) var rightThumbnails: [Int: CGImage] = [:]
    private(set) var didCopyMarkdown = false
    var onlyChangedPages = false
    var showThumbnails = true
    var errorMessage: String?

    @ObservationIgnored private let coordinator: PDFWorkCoordinator
    @ObservationIgnored private var compareTaskID: UUID?
    @ObservationIgnored private var copyResetTask: Task<Void, Never>?
    @ObservationIgnored private var leftSizeTask: Task<Void, Never>?
    @ObservationIgnored private var rightSizeTask: Task<Void, Never>?

    init(coordinator: PDFWorkCoordinator) {
        self.coordinator = coordinator
    }

    var canCompare: Bool {
        leftURL != nil && rightURL != nil && !isComparing
    }

    var canSwap: Bool {
        (leftURL != nil || rightURL != nil) && !isComparing
    }

    var displayedPages: [PDFPageDiff] {
        guard let report else { return [] }
        return onlyChangedPages ? report.pages.filter(\.isChanged) : report.pages
    }

    var progressText: String {
        guard totalPages > 0 else { return "Reading PDFs…" }
        let step = min(completedPages + 1, totalPages)
        return "Comparing page \(step) of \(totalPages)…"
    }

    func setLeft(_ url: URL) {
        guard !isComparing else {
            errorMessage = "Wait for the current comparison to finish or cancel it before changing PDFs."
            return
        }
        leftURL = url
        leftByteSize = 0
        leftThumbnails = [:]
        report = nil
        errorMessage = nil
        didCopyMarkdown = false
        loadByteSize(for: url, side: .left)
    }

    func setRight(_ url: URL) {
        guard !isComparing else {
            errorMessage = "Wait for the current comparison to finish or cancel it before changing PDFs."
            return
        }
        rightURL = url
        rightByteSize = 0
        rightThumbnails = [:]
        report = nil
        errorMessage = nil
        didCopyMarkdown = false
        loadByteSize(for: url, side: .right)
    }

    /// Loads one or two dropped/received PDFs into the Original (left) and Updated (right) slots.
    func loadPair(_ urls: [URL]) {
        guard !isComparing else {
            errorMessage = "Wait for the current comparison to finish or cancel it before changing PDFs."
            return
        }
        let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
        guard !pdfs.isEmpty else { return }
        if pdfs.count >= 2 {
            leftURL = pdfs[0]
            rightURL = pdfs[1]
            leftByteSize = 0
            rightByteSize = 0
            leftThumbnails = [:]
            rightThumbnails = [:]
            report = nil
            errorMessage = nil
            didCopyMarkdown = false
            loadByteSize(for: pdfs[0], side: .left)
            loadByteSize(for: pdfs[1], side: .right)
        } else if leftURL == nil {
            setLeft(pdfs[0])
        } else {
            setRight(pdfs[0])
        }
    }

    func swapDocuments() {
        guard canSwap else { return }
        leftSizeTask?.cancel()
        leftSizeTask = nil
        rightSizeTask?.cancel()
        rightSizeTask = nil
        swap(&leftURL, &rightURL)
        swap(&leftByteSize, &rightByteSize)
        swap(&leftThumbnails, &rightThumbnails)
        report = nil
        errorMessage = nil
        didCopyMarkdown = false
        if let leftURL, leftByteSize == 0 {
            loadByteSize(for: leftURL, side: .left)
        }
        if let rightURL, rightByteSize == 0 {
            loadByteSize(for: rightURL, side: .right)
        }
    }

    func clear(_ side: PDFCompareSide) {
        guard !isComparing else {
            errorMessage = "Wait for the current comparison to finish or cancel it before changing PDFs."
            return
        }
        switch side {
        case .left:
            leftSizeTask?.cancel()
            leftSizeTask = nil
            leftURL = nil
            leftByteSize = 0
            leftThumbnails = [:]
        case .right:
            rightSizeTask?.cancel()
            rightSizeTask = nil
            rightURL = nil
            rightByteSize = 0
            rightThumbnails = [:]
        }
        report = nil
        errorMessage = nil
        didCopyMarkdown = false
    }

    var markdownExportFilename: String {
        let leftStem = leftURL?.deletingPathExtension().lastPathComponent ?? "original"
        let rightStem = rightURL?.deletingPathExtension().lastPathComponent ?? "revised"
        return "\(leftStem)-vs-\(rightStem)-diff.md"
    }

    func compare() {
        guard let left = leftURL, let right = rightURL, !isComparing else { return }
        report = nil
        errorMessage = nil
        isComparing = true
        completedPages = 0
        totalPages = 0
        didCopyMarkdown = false

        let onProgress: @Sendable (Int, Int) -> Void = { [weak self] completed, total in
            Task { @MainActor [weak self] in
                self?.updateProgress(completed: completed, total: total)
            }
        }

        guard
            let id = coordinator.start({ [weak self] in
                var finished: PDFComparisonReport?
                var failure: String?
                do {
                    let worker = Task.detached(priority: .userInitiated) {
                        try PDFComparator.compare(left: left, right: right, progress: onProgress)
                    }
                    finished = try await withTaskCancellationHandler {
                        try await worker.value
                    } onCancel: {
                        worker.cancel()
                    }
                    try Task.checkCancellation()
                } catch {
                    finished = nil
                    failure = error is CancellationError ? "Cancelled." : error.localizedDescription
                }

                guard let self else { return }
                self.report = finished
                self.errorMessage = failure
                self.isComparing = false
                self.compareTaskID = nil
            })
        else {
            isComparing = false
            errorMessage = "The app is closing."
            return
        }
        compareTaskID = id
    }

    func cancelComparison() {
        if let compareTaskID {
            coordinator.cancel(compareTaskID)
        }
    }

    func cancelAndCleanUp() {
        cancelComparison()
        copyResetTask?.cancel()
        copyResetTask = nil
        leftSizeTask?.cancel()
        leftSizeTask = nil
        rightSizeTask?.cancel()
        rightSizeTask = nil
        leftThumbnails = [:]
        rightThumbnails = [:]
    }

    func resetForReentry() {
        cancelAndCleanUp()
        leftURL = nil
        rightURL = nil
        leftByteSize = 0
        rightByteSize = 0
        report = nil
        completedPages = 0
        totalPages = 0
        didCopyMarkdown = false
        onlyChangedPages = false
        errorMessage = nil
    }

    private func loadByteSize(for url: URL, side: PDFCompareSide) {
        switch side {
        case .left:
            leftSizeTask?.cancel()
        case .right:
            rightSizeTask?.cancel()
        }
        let task = Task { [weak self] in
            let worker = Task.detached(priority: .utility) { () -> Int64 in
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                return Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
            let bytes = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled, let self else { return }
            switch side {
            case .left:
                if self.leftURL == url { self.leftByteSize = bytes }
                self.leftSizeTask = nil
            case .right:
                if self.rightURL == url { self.rightByteSize = bytes }
                self.rightSizeTask = nil
            }
        }
        switch side {
        case .left:
            leftSizeTask = task
        case .right:
            rightSizeTask = task
        }
    }

    func loadThumbnail(side: PDFCompareSide, pageIndex: Int, maxDimension: CGFloat) async {
        guard !Task.isCancelled, pageIndex >= 0, maxDimension > 0 else { return }
        let targetURL: URL?
        switch side {
        case .left:
            guard leftThumbnails[pageIndex] == nil else { return }
            targetURL = leftURL
        case .right:
            guard rightThumbnails[pageIndex] == nil else { return }
            targetURL = rightURL
        }
        guard let url = targetURL else { return }

        let worker = Task.detached(priority: .utility) {
            PDFPageOrganizer.renderThumbnail(of: url, pageIndex: pageIndex, maxDimension: maxDimension)
        }
        let rendered = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled, let rendered else { return }
        switch side {
        case .left:
            if leftURL == url { leftThumbnails[pageIndex] = rendered }
        case .right:
            if rightURL == url { rightThumbnails[pageIndex] = rendered }
        }
    }

    func copyMarkdownReport() {
        guard let markdown = report?.markdownSummary() else { return }
        SystemPasteboard().copy(text: markdown)
        didCopyMarkdown = true
        copyResetTask?.cancel()
        copyResetTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            self.didCopyMarkdown = false
        }
    }

    private func updateProgress(completed: Int, total: Int) {
        guard isComparing else { return }
        if completed >= completedPages || total != totalPages {
            completedPages = completed
            totalPages = total
        }
    }
}

/// Markdown file wrapper for exporting offline PDF comparison reports.
private struct PDFCompareMarkdownDocument: FileDocument {
    static let readableContentTypes: [UTType] = [
        UTType(filenameExtension: "md") ?? .plainText,
        .plainText,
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

/// Interactive offline PDF comparison screen with dual pick/drop cards, thumbnails, and unified line-level text diff.
public struct PDFCompareView: View {
    private let model: PDFCompareViewModel
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @State private var importTarget: PDFCompareSide?
    @State private var isImportingPDF = false
    @State private var isExportingMarkdown = false
    @State private var isDropTargeted = false

    public init(workspace: PDFWorkspace) {
        self.model = workspace.compareModel
    }

    private var showsHeroEmptyState: Bool {
        model.leftURL == nil && model.rightURL == nil && model.report == nil && !model.isComparing
    }

    private var subtitleText: String {
        switch (model.leftURL, model.rightURL) {
        case (let left?, let right?):
            "\(left.lastPathComponent) vs \(right.lastPathComponent)"
        case (let left?, nil):
            left.lastPathComponent
        case (nil, let right?):
            right.lastPathComponent
        case (nil, nil):
            ""
        }
    }

    public var body: some View {
        Group {
            if showsHeroEmptyState {
                emptyState
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: density.sectionSpacing) {
                        headerCards
                        actionControls
                        if let errorMessage = model.errorMessage {
                            PDFNoticeBanner(notice: PDFNotice(kind: .failure, text: errorMessage))
                        }
                        if let report = model.report {
                            if report.changedPageCount == 0 {
                                identicalStatusCard(report: report)
                            }
                            summaryBar(report: report)
                            comparisonBody(report: report)
                        } else if !model.isComparing {
                            emptyHintCard
                        }
                    }
                    .padding(density.cardPadding)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(PDFAction.compare.color)
        .overlay { dropHighlight }
        .dropDestination(for: URL.self) { urls, _ in
            let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
            guard !pdfs.isEmpty else { return false }
            model.loadPair(pdfs)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .navigationTitle(PDFAction.compare.title)
        #if os(macOS)
            .navigationSubtitle(subtitleText)
        #endif
        .studioFileImporter(
            isPresented: $isImportingPDF,
            allowedContentTypes: [.pdf],
            allowsMultipleSelection: false
        ) { result in
            let target = importTarget
            importTarget = nil
            switch result {
            case .success(let urls):
                guard let url = urls.first, let target else { return }
                switch target {
                case .left: model.setLeft(url)
                case .right: model.setRight(url)
                }
            case .failure(let failure):
                model.errorMessage = failure.localizedDescription
            }
        }
        .fileExporter(
            isPresented: $isExportingMarkdown,
            document: PDFCompareMarkdownDocument(text: model.report?.markdownSummary() ?? ""),
            contentType: UTType(filenameExtension: "md") ?? .plainText,
            defaultFilename: model.markdownExportFilename
        ) { result in
            switch result {
            case .success(let url):
                StudioHaptics.success()
                studioToast?.show(
                    "Exported \(url.lastPathComponent)",
                    systemImage: "checkmark.circle.fill",
                    tint: .green
                )
            case .failure(let failure):
                if (failure as? CocoaError)?.code != .userCancelled {
                    model.errorMessage = failure.localizedDescription
                }
            }
        }
        .onChange(of: model.report) { _, newReport in
            guard let report = newReport else { return }
            StudioHaptics.success()
            if report.changedPageCount == 0 {
                studioToast?.show(
                    "PDFs are identical",
                    systemImage: "checkmark.seal.fill",
                    tint: .green
                )
            } else {
                let pageWord = report.changedPageCount == 1 ? "page" : "pages"
                studioToast?.show(
                    "Found \(report.changedPageCount) changed \(pageWord)",
                    systemImage: "doc.text.magnifyingglass",
                    tint: PDFAction.compare.color
                )
            }
        }
    }

    // MARK: Empty State

    private var emptyState: some View {
        VStack {
            Spacer(minLength: 16)
            VStack(spacing: density.sectionSpacing) {
                StudioHeroDropCanvas(
                    title: "Compare Two PDFs Side-by-Side",
                    subtitle:
                        "Extracts page text locally and highlights added lines, removed lines, "
                        + "and visual page changes completely offline.",
                    systemImage: PDFAction.compare.systemImage,
                    tint: PDFAction.compare.color,
                    badges: ["Text Diff", "Side-by-Side", "Markdown Export", "Offline"],
                    primaryButtonTitle: "Choose Original PDF…",
                    secondaryButtonTitle: "Choose Revised PDF…",
                    isTargeted: isDropTargeted,
                    onPrimaryAction: {
                        importTarget = .left
                        isImportingPDF = true
                    },
                    onSecondaryAction: {
                        importTarget = .right
                        isImportingPDF = true
                    }
                )
                .frame(maxWidth: 640)

                if let errorMessage = model.errorMessage {
                    PDFNoticeBanner(notice: PDFNotice(kind: .failure, text: errorMessage))
                        .frame(maxWidth: 640)
                }
            }
            .padding(density.cardPadding)
            Spacer(minLength: 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Header Cards & Controls

    @ViewBuilder private var headerCards: some View {
        #if os(macOS)
            HStack(spacing: density.gridSpacing) {
                PDFCompareDropCard(
                    label: "Original (v1)",
                    badgeColor: .secondary,
                    url: model.leftURL,
                    pageCount: model.report?.leftPageCount,
                    byteSize: model.leftByteSize,
                    isDisabled: model.isComparing,
                    onChoose: {
                        importTarget = .left
                        isImportingPDF = true
                    },
                    onClear: { model.clear(.left) },
                    onDropPDF: { model.setLeft($0) }
                )
                PDFCompareDropCard(
                    label: "Updated (v2)",
                    badgeColor: PDFAction.compare.color,
                    url: model.rightURL,
                    pageCount: model.report?.rightPageCount,
                    byteSize: model.rightByteSize,
                    isDisabled: model.isComparing,
                    onChoose: {
                        importTarget = .right
                        isImportingPDF = true
                    },
                    onClear: { model.clear(.right) },
                    onDropPDF: { model.setRight($0) }
                )
            }
        #else
            VStack(spacing: density.gridSpacing) {
                PDFCompareDropCard(
                    label: "Original (v1)",
                    badgeColor: .secondary,
                    url: model.leftURL,
                    pageCount: model.report?.leftPageCount,
                    byteSize: model.leftByteSize,
                    isDisabled: model.isComparing,
                    onChoose: {
                        importTarget = .left
                        isImportingPDF = true
                    },
                    onClear: { model.clear(.left) },
                    onDropPDF: { model.setLeft($0) }
                )
                PDFCompareDropCard(
                    label: "Updated (v2)",
                    badgeColor: PDFAction.compare.color,
                    url: model.rightURL,
                    pageCount: model.report?.rightPageCount,
                    byteSize: model.rightByteSize,
                    isDisabled: model.isComparing,
                    onChoose: {
                        importTarget = .right
                        isImportingPDF = true
                    },
                    onClear: { model.clear(.right) },
                    onDropPDF: { model.setRight($0) }
                )
            }
        #endif
    }

    @ViewBuilder private var actionControls: some View {
        if model.isComparing {
            let fraction =
                model.totalPages > 0
                ? min(max(Double(model.completedPages) / Double(model.totalPages), 0), 1)
                : 0
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(model.progressText)
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                    Spacer()
                    if model.totalPages > 0 {
                        Text("\(Int((fraction * 100).rounded()))%")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Button("Cancel") { model.cancelComparison() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .keyboardShortcut(.cancelAction)
                }
                if model.totalPages > 0 {
                    ProgressView(value: fraction)
                        .progressViewStyle(.linear)
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                }
            }
            .padding(density.cardPadding)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: PDFAction.compare.color)
            .accessibilityIdentifier("pdf.compare.progress")
        } else {
            HStack(spacing: 10) {
                Button {
                    StudioHaptics.selection()
                    model.swapDocuments()
                } label: {
                    Label("Swap", systemImage: "arrow.left.arrow.right")
                }
                .buttonStyle(.bordered)
                .disabled(!model.canSwap)
                .help("Swap Original and Revised PDFs")
                .accessibilityLabel("Swap Original and Revised PDFs")
                .accessibilityIdentifier("pdf.compare.swap")

                Spacer()

                Button {
                    StudioHaptics.lightImpact()
                    model.compare()
                } label: {
                    Label("Compare", systemImage: "doc.on.doc.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canCompare)
                .accessibilityIdentifier("pdf.compare.run")
            }
        }
    }

    // MARK: Summary Metrics Bar

    private func identicalStatusCard(report: PDFComparisonReport) -> some View {
        let pageWord = report.pages.count == 1 ? "page" : "pages"
        return HStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill")
                .font(.title2)
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("PDFs Match · 0 differences across \(report.pages.count) \(pageWord)")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.primary)
                Text("Both documents stayed completely offline and unchanged.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(density.cardPadding)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .green)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pdf.compare.identicalBanner")
    }

    private func summaryBar(report: PDFComparisonReport) -> some View {
        @Bindable var bindableModel = model
        let totalPageWord = report.pages.count == 1 ? "page" : "pages"
        let changedPageWord = report.changedPageCount == 1 ? "page" : "pages"
        return VStack(alignment: .leading, spacing: density == .compact ? 8 : 12) {
            if report.changedPageCount == 0 {
                Label(
                    "PDFs Match · 0 differences across \(report.pages.count) \(totalPageWord)",
                    systemImage: "checkmark.circle.fill"
                )
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.green)
            } else {
                Label(
                    "Found \(report.changedPageCount) changed \(changedPageWord)"
                        + " across \(report.pages.count) \(totalPageWord)",
                    systemImage: "doc.text.magnifyingglass"
                )
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    PDFCompareMetricPill(
                        title: "Changed Pages",
                        value: "\(report.changedPageCount) / \(report.pages.count)",
                        tint: report.changedPageCount > 0 ? .orange : .green
                    )
                    PDFCompareMetricPill(
                        title: "+Added Lines",
                        value: "+\(report.totalAddedLines)",
                        tint: .green
                    )
                    PDFCompareMetricPill(
                        title: "-Removed Lines",
                        value: "-\(report.totalRemovedLines)",
                        tint: .red
                    )
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    Toggle("Only Changed Pages", isOn: $bindableModel.onlyChangedPages)
                    Toggle("Show Thumbnails", isOn: $bindableModel.showThumbnails)
                    Spacer()
                    reportActionButtons
                }
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Only Changed Pages", isOn: $bindableModel.onlyChangedPages)
                    Toggle("Show Thumbnails", isOn: $bindableModel.showThumbnails)
                    reportActionButtons
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .padding(density.cardPadding)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
        .accessibilityIdentifier("pdf.compare.summary")
    }

    private var reportActionButtons: some View {
        HStack(spacing: 8) {
            copyMarkdownButton
            exportMarkdownButton
        }
    }

    private var copyMarkdownButton: some View {
        Button {
            model.copyMarkdownReport()
            StudioHaptics.success()
            studioToast?.show("Copied Markdown diff", systemImage: "doc.on.clipboard", tint: .green)
        } label: {
            Label(
                model.didCopyMarkdown ? "Copied Report" : "Copy Markdown Report",
                systemImage: model.didCopyMarkdown ? "checkmark" : "doc.on.clipboard"
            )
        }
        .buttonStyle(.bordered)
        .help("Copy the Markdown diff report to the clipboard")
        .accessibilityIdentifier("pdf.compare.copyMarkdown")
    }

    private var exportMarkdownButton: some View {
        Button {
            StudioHaptics.selection()
            isExportingMarkdown = true
        } label: {
            Label("Export Markdown…", systemImage: "square.and.arrow.up")
        }
        .buttonStyle(.bordered)
        .help("Export the Markdown diff report to a file")
        .accessibilityIdentifier("pdf.compare.exportMarkdown")
    }

    // MARK: Comparison Results

    @ViewBuilder private func comparisonBody(report: PDFComparisonReport) -> some View {
        let pages = model.displayedPages
        if pages.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                Text(
                    report.changedPageCount == 0
                        ? "No differences found between these two PDFs."
                        : "No pages match the current filter."
                )
                .font(.headline)
                Text("Both documents stayed completely offline and unchanged.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius)
        } else {
            LazyVStack(spacing: density.gridSpacing) {
                ForEach(pages) { pageDiff in
                    PDFPageDiffCard(model: model, pageDiff: pageDiff)
                }
            }
            .accessibilityIdentifier("pdf.compare.pages")
        }
    }

    private var emptyHintCard: some View {
        VStack(spacing: 10) {
            Image(systemName: PDFAction.compare.systemImage)
                .font(.largeTitle)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(PDFAction.compare.color)
                .accessibilityHidden(true)
            Text("Choose or drop a second PDF to compare")
                .font(.headline)
            Text("Extracts page text locally and highlights added lines, removed lines, and page changes.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    @ViewBuilder private var dropHighlight: some View {
        if isDropTargeted && !showsHeroEmptyState {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(PDFAction.compare.color, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                .background(PDFAction.compare.color.opacity(0.08), in: .rect(cornerRadius: 14))
                .padding(8)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// Drop and file-chooser card for one side of the PDF comparison header.
private struct PDFCompareDropCard: View {
    let label: String
    let badgeColor: Color
    let url: URL?
    let pageCount: Int?
    let byteSize: Int64
    let isDisabled: Bool
    let onChoose: () -> Void
    let onClear: () -> Void
    let onDropPDF: (URL) -> Void

    @Environment(\.studioDensity) private var density
    @State private var isCardDropTargeted = false

    private var fileDetail: String? {
        guard url != nil else { return nil }
        return pdfDetail(pageCount: pageCount, byteSize: byteSize)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
            HStack(spacing: 8) {
                Text(label)
                    .font(.caption.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(badgeColor.opacity(0.16), in: .capsule)
                    .foregroundStyle(badgeColor == .secondary ? Color.primary : badgeColor)
                Spacer()
                if url != nil {
                    Button {
                        StudioHaptics.selection()
                        onClear()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(isDisabled)
                    .help("Clear \(label) PDF")
                    .accessibilityLabel("Clear \(label) PDF")
                }
                Button(url == nil ? "Choose…" : "Replace…", action: onChoose)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isDisabled)
            }

            if let url {
                HStack(spacing: 10) {
                    Image(systemName: "doc.richtext.fill")
                        .font(.title3)
                        .foregroundStyle(badgeColor)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(url.lastPathComponent)
                            .font(.headline)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let fileDetail {
                            Text(fileDetail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.doc")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text("Drop a PDF here or choose a file")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(density.cardPadding)
        .studioGlassSurface(
            cornerRadius: density.cardCornerRadius,
            tint: isCardDropTargeted ? PDFAction.compare.color : nil
        )
        .overlay {
            if isCardDropTargeted {
                RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)
                    .strokeBorder(PDFAction.compare.color, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let pdf = urls.first(where: { $0.pathExtension.lowercased() == "pdf" }) else { return false }
            onDropPDF(pdf)
            return true
        } isTargeted: { targeted in
            isCardDropTargeted = targeted
        }
    }
}

/// Compact summary badge for changed page and line counts.
private struct PDFCompareMetricPill: View {
    let title: String
    let value: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(tint.opacity(0.1), in: .rect(cornerRadius: 10))
    }
}

/// Groups unchanged runs into collapsible chunks while keeping surrounding context lines visible.
private enum PDFDiffDisplayBlock: Identifiable {
    case line(PDFDiffLine)
    case unchangedGroup(id: Int, lines: [PDFDiffLine])

    var id: String {
        switch self {
        case .line(let line): "line-\(line.id)"
        case .unchangedGroup(let id, _): "group-\(id)"
        }
    }

    static func build(from lines: [PDFDiffLine], isChanged: Bool) -> [PDFDiffDisplayBlock] {
        guard !lines.isEmpty else { return [] }
        if !isChanged {
            return [.unchangedGroup(id: lines[0].id, lines: lines)]
        }

        var blocks: [PDFDiffDisplayBlock] = []
        var index = 0
        while index < lines.count {
            if lines[index].kind != .unchanged {
                blocks.append(.line(lines[index]))
                index += 1
                continue
            }

            let runStart = index
            while index < lines.count && lines[index].kind == .unchanged {
                index += 1
            }
            let run = Array(lines[runStart..<index])
            let leading = runStart > 0 ? 1 : 0
            let trailing = index < lines.count ? 1 : 0

            if run.count <= leading + trailing + 1 {
                for item in run { blocks.append(.line(item)) }
            } else {
                for item in run.prefix(leading) { blocks.append(.line(item)) }
                let middle = Array(run.dropFirst(leading).dropLast(trailing))
                blocks.append(.unchangedGroup(id: middle[0].id, lines: middle))
                for item in run.suffix(trailing) { blocks.append(.line(item)) }
            }
        }
        return blocks
    }
}

/// Per-page comparison card displaying optional side-by-side thumbnails and a color-coded unified text diff.
private struct PDFPageDiffCard: View {
    let model: PDFCompareViewModel
    let pageDiff: PDFPageDiff

    @Environment(\.displayScale) private var displayScale
    @State private var expandedGroups: Set<Int> = []

    private var statusTitle: String {
        if !pageDiff.leftExists && pageDiff.rightExists { return "Added Page" }
        if pageDiff.leftExists && !pageDiff.rightExists { return "Removed Page" }
        return pageDiff.isChanged ? "Modified" : "Unchanged"
    }

    private var statusColor: Color {
        if !pageDiff.leftExists && pageDiff.rightExists { return .green }
        if pageDiff.leftExists && !pageDiff.rightExists { return .red }
        return pageDiff.isChanged ? .orange : .secondary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            cardHeader
            if model.showThumbnails {
                thumbnailComparisonRow
            }
            diffLinesSection
        }
        .padding(14)
        .background(.background, in: .rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(
                    pageDiff.isChanged ? statusColor.opacity(0.35) : Color.secondary.opacity(0.2),
                    lineWidth: 1
                )
        }
        .accessibilityIdentifier("pdf.compare.page.\(pageDiff.pageNumber)")
    }

    private var cardHeader: some View {
        HStack(spacing: 8) {
            Text("Page \(pageDiff.pageNumber)")
                .font(.headline.monospacedDigit())
            Text(statusTitle)
                .font(.caption.bold())
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(statusColor.opacity(0.15), in: .capsule)
                .foregroundStyle(statusColor)
            Spacer()
            if pageDiff.addedCount > 0 {
                Text("+\(pageDiff.addedCount)")
                    .font(.caption.bold().monospacedDigit())
                    .foregroundStyle(.green)
            }
            if pageDiff.removedCount > 0 {
                Text("-\(pageDiff.removedCount)")
                    .font(.caption.bold().monospacedDigit())
                    .foregroundStyle(.red)
            }
        }
    }

    private var thumbnailComparisonRow: some View {
        HStack(spacing: 12) {
            thumbnailSlot(
                title: "Original (v1)",
                side: .left,
                exists: pageDiff.leftExists,
                url: model.leftURL,
                image: model.leftThumbnails[pageDiff.id]
            )
            thumbnailSlot(
                title: "Updated (v2)",
                side: .right,
                exists: pageDiff.rightExists,
                url: model.rightURL,
                image: model.rightThumbnails[pageDiff.id]
            )
        }
    }

    private func thumbnailSlot(
        title: String,
        side: PDFCompareSide,
        exists: Bool,
        url: URL?,
        image: CGImage?
    ) -> some View {
        let sideLength: CGFloat = 128
        return VStack(spacing: 6) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            ZStack {
                if !exists {
                    VStack(spacing: 4) {
                        Image(systemName: "doc.badge.ellipsis")
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                        Text("No page")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                } else if let image {
                    let fitted = PDFThumbnailLayout.fittedSize(
                        aspect: CGFloat(image.width) / CGFloat(max(image.height, 1)),
                        side: sideLength
                    )
                    Image(decorative: image, scale: displayScale)
                        .resizable()
                        .frame(width: fitted.width, height: fitted.height)
                        .background(.white)
                        .clipShape(.rect(cornerRadius: 4))
                        .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: sideLength + 12)
            .background(Color.secondary.opacity(0.06), in: .rect(cornerRadius: 8))
        }
        .task(id: "\(url?.path ?? "")#\(side.rawValue)#\(pageDiff.id)#\(exists)") {
            guard exists else { return }
            await model.loadThumbnail(
                side: side,
                pageIndex: pageDiff.id,
                maxDimension: sideLength * max(displayScale, 2)
            )
        }
    }

    @ViewBuilder private var diffLinesSection: some View {
        let blocks = PDFDiffDisplayBlock.build(from: pageDiff.lines, isChanged: pageDiff.isChanged)
        if blocks.isEmpty {
            Text("No extractable text on this page.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(blocks) { block in
                    switch block {
                    case .line(let line):
                        diffLineRow(line)
                    case .unchangedGroup(let groupID, let lines):
                        if expandedGroups.contains(groupID) {
                            Button {
                                expandedGroups.remove(groupID)
                            } label: {
                                Label(
                                    "Hide \(lines.count) unchanged \(lines.count == 1 ? "line" : "lines")",
                                    systemImage: "chevron.up"
                                )
                                .font(.caption2)
                            }
                            .buttonStyle(.borderless)
                            .padding(.vertical, 2)

                            ForEach(lines) { line in
                                diffLineRow(line)
                            }
                        } else {
                            Button {
                                expandedGroups.insert(groupID)
                            } label: {
                                Label(
                                    "Show \(lines.count) unchanged \(lines.count == 1 ? "line" : "lines")",
                                    systemImage: "chevron.down"
                                )
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.secondary.opacity(0.08), in: .rect(cornerRadius: 6))
                            }
                            .buttonStyle(.plain)
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .textSelection(.enabled)
        }
    }

    private func diffLineRow(_ line: PDFDiffLine) -> some View {
        let prefix: String
        let prefixColor: Color
        let backgroundColor: Color
        switch line.kind {
        case .added:
            prefix = "+"
            prefixColor = .green
            backgroundColor = .green.opacity(0.14)
        case .removed:
            prefix = "-"
            prefixColor = .red
            backgroundColor = .red.opacity(0.14)
        case .unchanged:
            prefix = " "
            prefixColor = .secondary
            backgroundColor = .clear
        }

        return HStack(alignment: .top, spacing: 6) {
            Text(prefix)
                .font(.system(.caption, design: .monospaced).bold())
                .foregroundStyle(prefixColor)
                .frame(width: 12, alignment: .leading)
            Text(line.text.isEmpty ? " " : line.text)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(line.kind == .unchanged ? Color.secondary : Color.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(backgroundColor, in: .rect(cornerRadius: 4))
    }
}
