import AppCore
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

#if canImport(AppKit)
    import AppKit
#endif

/// Summary of the most recent verified output produced by the outline editor.
enum PDFOutlineExportOutput: Equatable, Sendable {
    case outline(url: URL, bookmarkCount: Int, pageCount: Int)
    case chapters(PDFChapterSplitResult)

    var urls: [URL] {
        switch self {
        case .outline(let url, _, _):
            [url]
        case .chapters(let result):
            result.chapterFiles
        }
    }

    var title: String {
        switch self {
        case .outline(let url, _, _):
            return url.lastPathComponent
        case .chapters(let result):
            let word = result.chapterCount == 1 ? "Chapter PDF" : "Chapter PDFs"
            return "\(result.chapterCount) \(word) Saved"
        }
    }

    var subtitle: String {
        switch self {
        case .outline(_, let bookmarkCount, let pageCount):
            let bookmarkWord = bookmarkCount == 1 ? "bookmark" : "bookmarks"
            let pageWord = pageCount == 1 ? "page" : "pages"
            return "\(bookmarkCount) \(bookmarkWord) · \(pageCount) \(pageWord)"
        case .chapters(let result):
            let pageWord = result.totalPagesWritten == 1 ? "page" : "pages"
            let folderName = result.chapterFiles.first?.deletingLastPathComponent().lastPathComponent ?? ""
            if folderName.isEmpty {
                return "\(result.totalPagesWritten) \(pageWord) written"
            }
            return "\(result.totalPagesWritten) \(pageWord) · \(folderName)"
        }
    }

    var toastMessage: String {
        switch self {
        case .outline:
            return "Saved PDF with outline"
        case .chapters(let result):
            let word = result.chapterCount == 1 ? "chapter PDF" : "chapter PDFs"
            return "Split into \(result.chapterCount) \(word)"
        }
    }
}

/// State and off-main work coordinator for the interactive PDF outline editor and chapter splitter.
@MainActor
@Observable
final class PDFOutlineEditorViewModel {
    private(set) var sourceURL: URL?
    private(set) var fileName: String = ""
    private(set) var sourceByteSize: Int64 = 0
    private(set) var pageCount: Int = 0
    private(set) var items: [PDFOutlineItem] = []
    var includeFrontMatter = false
    private(set) var isLoading = false
    private(set) var isDetecting = false
    private(set) var isSaving = false
    private(set) var isSplitting = false
    private(set) var lastSavedOutlineURL: URL?
    private(set) var lastSplitResult: PDFChapterSplitResult?
    private(set) var lastOutput: PDFOutlineExportOutput?
    private(set) var lastDetectionSummary: String?
    private(set) var detectionCounter = 0
    var errorMessage: String?

    @ObservationIgnored private let coordinator: PDFWorkCoordinator
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var detectTask: Task<Void, Never>?
    @ObservationIgnored private var activeWorkID: UUID?

    init(coordinator: PDFWorkCoordinator, recentOutputs: RecentOutputsStore? = nil) {
        self.coordinator = coordinator
        self.recentOutputs = recentOutputs
    }

    var isBusy: Bool {
        isLoading || isDetecting || isSaving || isSplitting
    }

    var isExporting: Bool {
        isSaving || isSplitting
    }

    var chapterRanges: [PDFChapterRange] {
        PDFOutlineEditor.chapterRanges(
            from: items,
            totalPages: pageCount,
            includeFrontMatter: includeFrontMatter
        )
    }

    var markdownTOC: String {
        PDFOutlineEditor.renderMarkdownTOC(items)
    }

    var canSaveOutline: Bool {
        sourceURL != nil && pageCount > 0 && !isBusy
    }

    var canSplitByChapters: Bool {
        sourceURL != nil && !chapterRanges.isEmpty && !isBusy
    }

    var canCopyMarkdown: Bool {
        !items.isEmpty
    }

    func loadPDF(_ url: URL) {
        guard !isExporting else {
            errorMessage = "Wait for the current export to finish or cancel it before switching PDFs."
            return
        }
        loadTask?.cancel()
        loadTask = nil
        detectTask?.cancel()
        detectTask = nil

        sourceURL = url
        fileName = url.lastPathComponent
        sourceByteSize = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        pageCount = 0
        items = []
        lastSavedOutlineURL = nil
        lastSplitResult = nil
        lastOutput = nil
        lastDetectionSummary = nil
        errorMessage = nil
        isLoading = true
        isDetecting = false

        loadTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) { () -> (PDFOutlineInspection, Int64) in
                let inspection = try PDFOutlineEditor.inspect(url: url)
                let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                return (inspection, size)
            }
            let outcome: Result<(PDFOutlineInspection, Int64), any Error>
            do {
                let loaded = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                outcome = .success(loaded)
            } catch {
                outcome = .failure(error)
            }

            guard !Task.isCancelled, let self, self.sourceURL == url else { return }
            self.isLoading = false
            self.loadTask = nil

            switch outcome {
            case .success(let loaded):
                self.fileName = loaded.0.fileName
                self.pageCount = loaded.0.pageCount
                self.items = loaded.0.items
                self.sourceByteSize = loaded.1
            case .failure(let error):
                if !(error is CancellationError) {
                    self.sourceURL = nil
                    self.fileName = ""
                    self.sourceByteSize = 0
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func autoDetectHeadings() {
        guard let url = sourceURL, !isBusy else { return }
        detectTask?.cancel()
        detectTask = nil
        errorMessage = nil
        isDetecting = true

        detectTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                try PDFOutlineEditor.autoDetectHeadings(in: url, maxLevel: 1)
            }
            let outcome: Result<[PDFOutlineItem], any Error>
            do {
                let detected = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                outcome = .success(detected)
            } catch {
                outcome = .failure(error)
            }

            guard !Task.isCancelled, let self, self.sourceURL == url else { return }
            self.isDetecting = false
            self.detectTask = nil

            switch outcome {
            case .success(let detected):
                if detected.isEmpty {
                    self.lastDetectionSummary = "No headings detected automatically"
                    self.detectionCounter += 1
                } else {
                    self.items = detected
                    self.lastOutput = nil
                    let word = detected.count == 1 ? "heading" : "headings"
                    self.lastDetectionSummary = "Detected \(detected.count) \(word)"
                    self.detectionCounter += 1
                }
            case .failure(let error):
                if !(error is CancellationError) {
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func addItem() {
        guard pageCount > 0, !isBusy else { return }
        let nextPage: Int
        if let last = items.last {
            nextPage = min(last.pageIndex + 1, pageCount - 1)
        } else {
            nextPage = 0
        }
        let nextLevel = items.last?.level ?? 0
        items.append(
            PDFOutlineItem(
                title: "Bookmark \(items.count + 1)",
                pageIndex: nextPage,
                level: nextLevel
            )
        )
        lastOutput = nil
        errorMessage = nil
    }

    func updateTitle(id: UUID, title: String) {
        guard !isExporting, let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].title = title
        lastOutput = nil
    }

    func updatePage(id: UUID, pageIndex: Int) {
        guard pageCount > 0, !isExporting, let index = items.firstIndex(where: { $0.id == id }) else { return }
        let clamped = min(max(0, pageIndex), pageCount - 1)
        items[index].pageIndex = clamped
        lastOutput = nil
    }

    func indent(id: UUID) {
        guard !isExporting, let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].level = PDFOutlineItem.clampLevel(items[index].level + 1)
        lastOutput = nil
    }

    func outdent(id: UUID) {
        guard !isExporting, let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].level = PDFOutlineItem.clampLevel(items[index].level - 1)
        lastOutput = nil
    }

    func moveUp(id: UUID) {
        guard !isExporting, let index = items.firstIndex(where: { $0.id == id }), index > 0 else { return }
        items.swapAt(index, index - 1)
        lastOutput = nil
    }

    func moveDown(id: UUID) {
        guard !isExporting,
            let index = items.firstIndex(where: { $0.id == id }),
            index + 1 < items.count
        else { return }
        items.swapAt(index, index + 1)
        lastOutput = nil
    }

    func delete(id: UUID) {
        guard !isExporting else { return }
        items.removeAll { $0.id == id }
        lastOutput = nil
    }

    func copyMarkdownTOC() {
        let markdown = markdownTOC
        guard !markdown.isEmpty else { return }
        SystemPasteboard().copy(text: markdown)
    }

    func saveOutlineCopy(to directory: URL) {
        guard let source = sourceURL, pageCount > 0, !isBusy else { return }
        errorMessage = nil
        lastOutput = nil
        isSaving = true

        let stem = PDFOutlineEditor.sanitizeFileComponent(
            source.deletingPathExtension().lastPathComponent,
            fallback: "Document"
        )
        let preferredURL = directory.appending(path: "\(stem) (Outlined).pdf")
        let snapshotItems = items
        let snapshotPages = pageCount

        guard
            let taskID = coordinator.start({ [weak self] in
                var savedURL: URL?
                var failure: String?
                do {
                    savedURL = try await PDFOutlineEditor.saveWithOutline(
                        from: source,
                        items: snapshotItems,
                        to: preferredURL
                    )
                    try Task.checkCancellation()
                } catch {
                    savedURL = nil
                    failure = error is CancellationError ? "Cancelled." : error.localizedDescription
                }

                guard let self else { return }
                self.isSaving = false
                self.activeWorkID = nil
                self.errorMessage = failure

                if let savedURL {
                    self.lastSavedOutlineURL = savedURL
                    self.lastOutput = .outline(
                        url: savedURL,
                        bookmarkCount: snapshotItems.count,
                        pageCount: snapshotPages
                    )
                    self.recentOutputs?.record(
                        toolID: DocumentTool().id,
                        actionTitle: "Save PDF Outline",
                        outputs: [savedURL],
                        inputCount: 1
                    )
                }
            })
        else {
            isSaving = false
            errorMessage = "The app is closing."
            return
        }
        activeWorkID = taskID
    }

    func splitByChapters(into directory: URL) {
        guard let source = sourceURL, !chapterRanges.isEmpty, !isBusy else { return }
        errorMessage = nil
        lastOutput = nil
        isSplitting = true

        let snapshotItems = items
        let frontMatter = includeFrontMatter

        guard
            let taskID = coordinator.start({ [weak self] in
                var splitResult: PDFChapterSplitResult?
                var failure: String?
                do {
                    splitResult = try await PDFOutlineEditor.splitByChapters(
                        from: source,
                        items: snapshotItems,
                        includeFrontMatter: frontMatter,
                        into: directory
                    )
                    try Task.checkCancellation()
                } catch {
                    splitResult = nil
                    failure = error is CancellationError ? "Cancelled." : error.localizedDescription
                }

                guard let self else { return }
                self.isSplitting = false
                self.activeWorkID = nil
                self.errorMessage = failure

                if let splitResult {
                    self.lastSplitResult = splitResult
                    self.lastOutput = .chapters(splitResult)
                    self.recentOutputs?.record(
                        toolID: DocumentTool().id,
                        actionTitle: "Split PDF by Chapter",
                        outputs: splitResult.chapterFiles,
                        inputCount: 1
                    )
                }
            })
        else {
            isSplitting = false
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

    func dismissOutput() {
        guard !isExporting else { return }
        lastOutput = nil
    }

    func clear() {
        guard !isExporting else { return }
        loadTask?.cancel()
        loadTask = nil
        detectTask?.cancel()
        detectTask = nil
        sourceURL = nil
        fileName = ""
        sourceByteSize = 0
        pageCount = 0
        items = []
        includeFrontMatter = false
        isLoading = false
        isDetecting = false
        lastSavedOutlineURL = nil
        lastSplitResult = nil
        lastOutput = nil
        lastDetectionSummary = nil
        errorMessage = nil
    }

    func cancelAndCleanUp() {
        loadTask?.cancel()
        loadTask = nil
        detectTask?.cancel()
        detectTask = nil
        cancelActiveExport()
    }
}

/// Interactive workbench for editing PDF outline bookmarks, copying Markdown TOCs, and splitting chapters.
public struct PDFOutlineEditorView: View {
    private enum FolderPickerAction {
        case saveOutline
        case splitChapters
    }

    private static let accentColor: Color = .purple

    @Bindable private var model: PDFOutlineEditorViewModel
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @State private var isImportingPDF = false
    @State private var isPickingFolder = false
    @State private var folderPickerAction: FolderPickerAction = .saveOutline
    @State private var isDropTargeted = false

    #if os(macOS)
        @State private var isInspectorPresented = true
    #else
        @State private var isInspectorPresented = false
    #endif

    public init(workspace: PDFWorkspace) {
        self.model = workspace.outlineEditorModel
    }

    init(model: PDFOutlineEditorViewModel) {
        self.model = model
    }

    public var body: some View {
        Group {
            if model.sourceURL == nil {
                emptyStage
            } else {
                StudioCanvasInspectorLayout(
                    inspectorTitle: "Chapters & Export",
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
        .navigationTitle("Outline & Chapters")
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
                switch folderPickerAction {
                case .saveOutline:
                    model.saveOutlineCopy(to: folderURL)
                case .splitChapters:
                    model.splitByChapters(into: folderURL)
                }
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    model.errorMessage = error.localizedDescription
                }
            }
        }
        .onChange(of: model.lastOutput) { _, newValue in
            guard let newValue else { return }
            StudioHaptics.success()
            studioToast?.show(
                newValue.toastMessage,
                systemImage: "checkmark.circle.fill",
                tint: .green
            )
        }
        .onChange(of: model.detectionCounter) { _, _ in
            guard let summary = model.lastDetectionSummary else { return }
            StudioHaptics.selection()
            studioToast?.show(
                summary,
                systemImage: "sparkles",
                tint: Self.accentColor
            )
        }
    }

    // MARK: Empty State

    private var emptyStage: some View {
        VStack {
            Spacer(minLength: 16)
            VStack(spacing: density.sectionSpacing) {
                StudioHeroDropCanvas(
                    title: "Edit Outline & Split by Chapter",
                    subtitle: "Inspect or build bookmark trees, auto-detect headings, copy a Markdown TOC, "
                        + "or split a PDF into verified chapter files offline.",
                    systemImage: "list.bullet.indent",
                    tint: Self.accentColor,
                    badges: ["Bookmarks", "Auto-Detect", "Markdown TOC", "Split Chapters"],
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
                    ProgressView("Inspecting PDF outline…")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.items.isEmpty {
                emptyBookmarksState
            } else {
                bookmarkTreeList
            }

            if model.isExporting {
                exportProgressBar
                    .padding(.horizontal, density.cardPadding)
                    .padding(.vertical, 12)
            } else if let output = model.lastOutput {
                resultBar(for: output)
                    .padding(.horizontal, density.cardPadding)
                    .padding(.vertical, 12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var canvasHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "list.bullet.indent")
                    .font(.title2)
                    .foregroundStyle(Self.accentColor)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(model.fileName)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    let bookmarkWord = model.items.count == 1 ? "bookmark" : "bookmarks"
                    let detail = pdfDetail(
                        pageCount: model.pageCount > 0 ? model.pageCount : nil,
                        byteSize: model.sourceByteSize
                    )
                    Text("\(model.items.count) \(bookmarkWord) · \(detail)")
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

            HStack(spacing: 10) {
                Button {
                    StudioHaptics.selection()
                    model.addItem()
                } label: {
                    Label("Add Bookmark", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .tint(Self.accentColor)
                .controlSize(.small)
                .disabled(model.pageCount == 0 || model.isBusy)
                .accessibilityIdentifier("pdf.outline.addBookmark")

                Button {
                    StudioHaptics.lightImpact()
                    model.autoDetectHeadings()
                } label: {
                    if model.isDetecting {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Detecting…")
                        }
                    } else {
                        Label("Auto-Detect Headings", systemImage: "sparkles")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.pageCount == 0 || model.isBusy)
                .accessibilityIdentifier("pdf.outline.autoDetect")

                Spacer(minLength: 4)
            }
        }
    }

    private var emptyBookmarksState: some View {
        VStack(spacing: 14) {
            Spacer()
            ContentUnavailableView {
                Label("No Bookmarks Yet", systemImage: "bookmark.slash")
            } description: {
                Text(
                    "This PDF has no outline bookmarks. Auto-detect headings from page text or add bookmarks manually."
                )
            } actions: {
                HStack(spacing: 10) {
                    Button {
                        StudioHaptics.lightImpact()
                        model.autoDetectHeadings()
                    } label: {
                        Label("Auto-Detect Headings", systemImage: "sparkles")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Self.accentColor)
                    .disabled(model.isBusy)

                    Button {
                        StudioHaptics.selection()
                        model.addItem()
                    } label: {
                        Label("Add Bookmark", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.isBusy)
                }
            }
            Spacer()
        }
        .padding(density.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var bookmarkTreeList: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                    bookmarkRow(item: item, index: index)
                }
            }
            .padding(density.cardPadding)
        }
        .accessibilityIdentifier("pdf.outline.tree")
    }

    private func bookmarkRow(item: PDFOutlineItem, index: Int) -> some View {
        let indentWidth = CGFloat(item.level) * 20
        let levelOpacity = max(0.28, 1.0 - Double(item.level) * 0.16)

        return Group {
            #if os(macOS)
                HStack(spacing: 10) {
                    bookmarkTitleField(item: item, index: index, levelOpacity: levelOpacity)
                    bookmarkPageStepper(item: item)
                    rowActionButtons(item: item, index: index)
                }
            #else
                VStack(alignment: .leading, spacing: 8) {
                    bookmarkTitleField(item: item, index: index, levelOpacity: levelOpacity)
                    HStack(spacing: 8) {
                        bookmarkPageStepper(item: item)
                        Spacer(minLength: 4)
                        rowActionButtons(item: item, index: index)
                    }
                }
            #endif
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .studioGlassSurface(cornerRadius: 12, tint: item.level == 0 ? Self.accentColor : nil)
        .padding(.leading, indentWidth)
        .accessibilityElement(children: .contain)
    }

    private func bookmarkTitleField(item: PDFOutlineItem, index: Int, levelOpacity: Double) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Self.accentColor.opacity(levelOpacity))
                .frame(width: 3, height: 22)
                .accessibilityHidden(true)

            Text("L\(item.level + 1)")
                .font(.caption2.monospaced().weight(.semibold))
                .foregroundStyle(Self.accentColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Self.accentColor.opacity(0.12), in: Capsule())

            TextField(
                "Bookmark title",
                text: titleBinding(for: item),
                prompt: Text("Bookmark title")
            )
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .disabled(model.isExporting)
            .accessibilityLabel("Bookmark \(index + 1) title")
        }
    }

    private func bookmarkPageStepper(item: PDFOutlineItem) -> some View {
        Stepper(
            value: pageBinding(for: item),
            in: 1...max(1, model.pageCount)
        ) {
            Text("p. \(item.pageIndex + 1)")
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, alignment: .trailing)
        }
        .fixedSize()
        .disabled(model.isExporting)
        .accessibilityLabel("Page number for \(item.title)")
    }

    private func rowActionButtons(item: PDFOutlineItem, index: Int) -> some View {
        HStack(spacing: 4) {
            Button {
                StudioHaptics.selection()
                model.outdent(id: item.id)
            } label: {
                Image(systemName: "decrease.indent")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(item.level <= 0 || model.isExporting)
            .help("Outdent bookmark")
            .accessibilityLabel("Outdent")

            Button {
                StudioHaptics.selection()
                model.indent(id: item.id)
            } label: {
                Image(systemName: "increase.indent")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(item.level >= PDFOutlineItem.maxLevel || model.isExporting)
            .help("Indent bookmark")
            .accessibilityLabel("Indent")

            Button {
                StudioHaptics.selection()
                model.moveUp(id: item.id)
            } label: {
                Image(systemName: "chevron.up")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(index == 0 || model.isExporting)
            .help("Move up")
            .accessibilityLabel("Move Up")

            Button {
                StudioHaptics.selection()
                model.moveDown(id: item.id)
            } label: {
                Image(systemName: "chevron.down")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(index + 1 >= model.items.count || model.isExporting)
            .help("Move down")
            .accessibilityLabel("Move Down")

            Button(role: .destructive) {
                StudioHaptics.selection()
                model.delete(id: item.id)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(model.isExporting)
            .help("Delete bookmark")
            .accessibilityLabel("Delete")
        }
    }

    private func titleBinding(for item: PDFOutlineItem) -> Binding<String> {
        Binding(
            get: { model.items.first(where: { $0.id == item.id })?.title ?? item.title },
            set: { model.updateTitle(id: item.id, title: $0) }
        )
    }

    private func pageBinding(for item: PDFOutlineItem) -> Binding<Int> {
        Binding(
            get: { (model.items.first(where: { $0.id == item.id })?.pageIndex ?? item.pageIndex) + 1 },
            set: { model.updatePage(id: item.id, pageIndex: $0 - 1) }
        )
    }

    // MARK: Progress & Result Bar

    private var exportProgressBar: some View {
        HStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
            Text(model.isSplitting ? "Splitting into chapter PDFs…" : "Saving PDF with outline…")
                .font(.subheadline)
            Spacer()
            Button("Cancel", role: .cancel) {
                model.cancelActiveExport()
            }
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: Self.accentColor)
        .accessibilityIdentifier("pdf.outline.progress")
    }

    private func resultBar(for output: PDFOutlineExportOutput) -> some View {
        StudioResultBar(
            title: output.title,
            subtitle: output.subtitle,
            tint: .green,
            outputURLs: output.urls
        ) {
            #if os(macOS)
                Button("Reveal in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting(output.urls)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            #endif

            ShareLink(items: output.urls) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button("Dismiss") {
                model.dismissOutput()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .accessibilityIdentifier("pdf.outline.result")
    }

    // MARK: Inspector Panel

    private var inspectorPanel: some View {
        @Bindable var bindableModel = model
        let ranges = model.chapterRanges
        let splitCount = ranges.count
        let splitWord = splitCount == 1 ? "Chapter PDF" : "Chapter PDFs"
        let splitButtonTitle =
            splitCount > 0
            ? "Split Into \(splitCount) \(splitWord)…"
            : "Split Into Chapter PDFs…"

        return Form {
            Section {
                if ranges.isEmpty {
                    Text("Add or auto-detect at least one bookmark to preview chapter split ranges.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(ranges.enumerated()), id: \.element.id) { index, range in
                            chapterBadge(range: range, index: index)
                        }
                    }
                    .padding(.vertical, 2)
                }

                Toggle("Include Front Matter", isOn: $bindableModel.includeFrontMatter)
                    .disabled(model.isExporting)
                    .accessibilityIdentifier("pdf.outline.includeFrontMatter")
            } header: {
                Text("Chapter Split Preview")
            } footer: {
                Text(
                    "Top-level bookmarks define chapter boundaries. Existing files are never overwritten; "
                        + "collisions receive -2, -3, … suffixes."
                )
            }

            Section("Actions") {
                Button {
                    StudioHaptics.lightImpact()
                    folderPickerAction = .saveOutline
                    isPickingFolder = true
                } label: {
                    Label("Save PDF with Outline…", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Self.accentColor)
                .controlSize(.large)
                .disabled(!model.canSaveOutline)
                .accessibilityIdentifier("pdf.outline.saveOutline")

                Button {
                    StudioHaptics.lightImpact()
                    folderPickerAction = .splitChapters
                    isPickingFolder = true
                } label: {
                    Label(splitButtonTitle, systemImage: "rectangle.split.3x1")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(!model.canSplitByChapters)
                .accessibilityIdentifier("pdf.outline.splitChapters")

                Button {
                    model.copyMarkdownTOC()
                    StudioHaptics.success()
                    studioToast?.show(
                        "Copied Markdown TOC",
                        systemImage: "doc.on.clipboard",
                        tint: Self.accentColor
                    )
                } label: {
                    Label("Copy Markdown TOC", systemImage: "doc.on.clipboard")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(!model.canCopyMarkdown)
                .accessibilityIdentifier("pdf.outline.copyMarkdown")
            }

            if !model.items.isEmpty {
                Section("Markdown TOC Preview") {
                    Text(model.markdownTOC)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func chapterBadge(range: PDFChapterRange, index: Int) -> some View {
        let numberLabel = index + 1 < 10 ? "0\(index + 1)" : "\(index + 1)"
        let badgeText = "\(numberLabel) · \(range.title) (\(range.pageSpanDescription))"

        return HStack(spacing: 6) {
            Text(badgeText)
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Self.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Self.accentColor.opacity(0.24), lineWidth: 1)
        }
    }
}
