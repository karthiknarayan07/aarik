import AppCore
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

#if canImport(AppKit)
    import AppKit
#endif

/// Cross-platform `FileDocument` wrapper used by `.fileExporter` for CSV, TSV, JSON, or Markdown table exports.
struct PDFTableTextDocument: FileDocument, Sendable {
    static let readableContentTypes: [UTType] = [
        .commaSeparatedText,
        .tabSeparatedText,
        .json,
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

/// State and off-main work coordinator for the interactive PDF Table & Invoice Extractor workbench.
@MainActor
@Observable
final class PDFTableExtractorViewModel {
    static let actionTitle = "PDF Table Extractor"

    private(set) var sourceURL: URL?
    private(set) var sourceByteSize: Int64 = 0
    private(set) var pageCount = 0
    private(set) var tables: [ExtractedPDFTable] = []
    var selectedTableIndex = 0
    var options = PDFTableExtractionOptions()
    var exportFormat: PDFTableExportFormat = .csv
    var exportAllTables = false

    private(set) var isExtracting = false
    private(set) var isExporting = false
    private(set) var exportedURL: URL?
    private(set) var exportedSummary: String?
    var notice: PDFNotice?

    @ObservationIgnored private let coordinator: PDFWorkCoordinator
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var extractTaskID: UUID?
    @ObservationIgnored private var exportTaskID: UUID?
    @ObservationIgnored private var extractGeneration = 0

    init(coordinator: PDFWorkCoordinator, recentOutputs: RecentOutputsStore? = nil) {
        self.coordinator = coordinator
        self.recentOutputs = recentOutputs
    }

    var isBusy: Bool {
        isExtracting || isExporting
    }

    var selectedTable: ExtractedPDFTable? {
        guard !tables.isEmpty else { return nil }
        if tables.indices.contains(selectedTableIndex) {
            return tables[selectedTableIndex]
        }
        return tables[0]
    }

    var activeTableIndex: Int? {
        guard !tables.isEmpty else { return nil }
        return tables.indices.contains(selectedTableIndex) ? selectedTableIndex : 0
    }

    var currentExportText: String {
        if exportAllTables && tables.count > 1 {
            return PDFTableExtractor.renderAll(tables, format: exportFormat)
        }
        guard let table = selectedTable else {
            return exportFormat == .json ? "[]" : ""
        }
        return PDFTableExtractor.render(table, format: exportFormat)
    }

    var defaultExportFilename: String {
        let stem = sourceURL?.deletingPathExtension().lastPathComponent ?? "extracted-table"
        if exportAllTables && tables.count > 1 {
            return "\(stem)-tables"
        }
        if let table = selectedTable, tables.count > 1 {
            return "\(stem)-page-\(table.pageIndex + 1)"
        }
        return "\(stem)-table"
    }

    func loadPDF(_ url: URL) {
        guard !isExporting else {
            notice = PDFNotice(
                kind: .warning,
                text: "Wait for the current export to finish before switching PDFs."
            )
            return
        }

        if let extractTaskID {
            coordinator.cancel(extractTaskID)
            self.extractTaskID = nil
        }

        sourceURL = url
        sourceByteSize = 0
        pageCount = 0
        tables = []
        selectedTableIndex = 0
        exportAllTables = false
        exportedURL = nil
        exportedSummary = nil
        notice = nil
        reextract()
    }

    func reextract() {
        guard let url = sourceURL, !isExporting else { return }

        if let extractTaskID {
            coordinator.cancel(extractTaskID)
            self.extractTaskID = nil
        }

        extractGeneration += 1
        let generation = extractGeneration
        let currentOptions = options

        isExtracting = true
        notice = nil
        exportedURL = nil
        exportedSummary = nil

        guard
            let id = coordinator.start({ [weak self] in
                var report: PDFTableExtractionReport?
                var measuredByteSize: Int64?
                var failureNotice: PDFNotice?
                let sizeWorker = Task.detached(priority: .utility) { () -> Int64 in
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    return Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                }
                do {
                    let extracted = try await withTaskCancellationHandler {
                        try await PDFTableExtractor.extract(from: url, options: currentOptions)
                    } onCancel: {
                        sizeWorker.cancel()
                    }
                    try Task.checkCancellation()
                    report = extracted
                } catch is CancellationError {
                    sizeWorker.cancel()
                    report = nil
                    failureNotice = nil
                } catch let error as PDFTableExtractorError where error == .noTablesFound {
                    report = nil
                    failureNotice = PDFNotice(kind: .warning, text: error.localizedDescription)
                } catch {
                    report = nil
                    failureNotice = PDFNotice(kind: .failure, text: error.localizedDescription)
                }
                if !Task.isCancelled {
                    measuredByteSize = await sizeWorker.value
                }

                guard let self, self.extractGeneration == generation else { return }

                if let measuredByteSize {
                    self.sourceByteSize = measuredByteSize
                }
                if let report {
                    self.pageCount = report.pageCount
                    self.tables = report.tables
                    self.selectedTableIndex = 0
                    self.notice = nil
                } else {
                    self.tables = []
                    self.selectedTableIndex = 0
                    self.notice = failureNotice
                }
                self.isExtracting = false
                self.extractTaskID = nil
            })
        else {
            isExtracting = false
            notice = PDFNotice(kind: .failure, text: "The app is closing.")
            return
        }
        extractTaskID = id
    }

    func selectTable(at index: Int) {
        guard tables.indices.contains(index) else { return }
        selectedTableIndex = index
    }

    func setFirstRowIsHeader(_ enabled: Bool) {
        options.firstRowIsHeader = enabled
        for index in tables.indices {
            tables[index].firstRowIsHeader = enabled
        }
    }

    func updateCell(row: Int, column: Int, value: String, tableIndex: Int? = nil) {
        guard !isBusy else { return }
        let resolvedIndex = tableIndex ?? activeTableIndex
        guard let index = resolvedIndex, tables.indices.contains(index) else { return }
        tables[index].updateCell(row: row, column: column, value: value)
    }

    func deleteRow(at row: Int, tableIndex: Int? = nil) {
        guard !isBusy else { return }
        let resolvedIndex = tableIndex ?? activeTableIndex
        guard let index = resolvedIndex, tables.indices.contains(index) else { return }
        tables[index].deleteRow(at: row)
    }

    @discardableResult
    func copyTableTSV(pasteboard: (any Pasteboarding)? = nil) -> Bool {
        guard !tables.isEmpty else { return false }
        let rendered: String
        if exportAllTables && tables.count > 1 {
            rendered = PDFTableExtractor.renderAll(tables, format: .tsv)
        } else if let table = selectedTable {
            rendered = PDFTableExtractor.render(table, format: .tsv)
        } else {
            return false
        }
        (pasteboard ?? SystemPasteboard()).copy(text: rendered)
        return true
    }

    @discardableResult
    func copyTableFormatted(pasteboard: (any Pasteboarding)? = nil) -> Bool {
        guard !tables.isEmpty else { return false }
        (pasteboard ?? SystemPasteboard()).copy(text: currentExportText)
        return true
    }

    func exportToFolder(_ directory: URL) {
        guard !tables.isEmpty, !isBusy else { return }
        let content = currentExportText
        let baseName = defaultExportFilename
        let format = exportFormat

        isExporting = true
        notice = nil
        exportedURL = nil
        exportedSummary = nil

        guard
            let id = coordinator.start({ [weak self] in
                var writtenURL: URL?
                var failureNotice: PDFNotice?
                do {
                    let worker = Task.detached(priority: .userInitiated) { () throws -> URL in
                        try PDFTableExtractor.writeExport(
                            content,
                            baseName: baseName,
                            format: format,
                            into: directory
                        )
                    }
                    writtenURL = try await withTaskCancellationHandler {
                        try await worker.value
                    } onCancel: {
                        worker.cancel()
                    }
                    try Task.checkCancellation()
                } catch is CancellationError {
                    writtenURL = nil
                    failureNotice = PDFNotice(kind: .warning, text: "Export was cancelled.")
                } catch {
                    writtenURL = nil
                    failureNotice = PDFNotice(
                        kind: .failure,
                        text: "Could not export table: \(error.localizedDescription)"
                    )
                }

                guard let self else { return }
                if let writtenURL {
                    self.exportedURL = writtenURL
                    self.exportedSummary =
                        "Saved \(format.title) to \(directory.lastPathComponent) without overwriting existing files."
                    self.notice = nil
                    self.recentOutputs?.record(
                        toolID: DocumentTool().id,
                        actionTitle: Self.actionTitle,
                        outputs: [writtenURL],
                        inputCount: 1
                    )
                } else {
                    self.notice = failureNotice
                }
                self.isExporting = false
                self.exportTaskID = nil
            })
        else {
            isExporting = false
            notice = PDFNotice(kind: .failure, text: "The app is closing.")
            return
        }
        exportTaskID = id
    }

    func recordFileExport(url: URL) {
        exportedURL = url
        exportedSummary = "Exported \(exportFormat.title) copy."
        notice = nil
        recentOutputs?.record(
            toolID: DocumentTool().id,
            actionTitle: Self.actionTitle,
            outputs: [url],
            inputCount: 1
        )
    }

    func dismissExportedResult() {
        exportedURL = nil
        exportedSummary = nil
    }

    func cancelActiveWork() {
        extractGeneration += 1
        if let extractTaskID {
            coordinator.cancel(extractTaskID)
            self.extractTaskID = nil
        }
        if let exportTaskID {
            coordinator.cancel(exportTaskID)
            self.exportTaskID = nil
        }
        isExtracting = false
        isExporting = false
    }

    func clear() {
        cancelActiveWork()
        sourceURL = nil
        sourceByteSize = 0
        pageCount = 0
        tables = []
        selectedTableIndex = 0
        exportAllTables = false
        exportedURL = nil
        exportedSummary = nil
        notice = nil
    }

    func cancelAndCleanUp() {
        cancelActiveWork()
    }
}

/// Interactive preview-first workbench for extracting, editing, copying, and exporting PDF tables and invoices.
public struct PDFTableExtractorView: View {
    private static let accentColor: Color = .teal
    private static let minCellWidth: CGFloat = 152

    @Bindable private var model: PDFTableExtractorViewModel
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast

    @State private var isImportingPDF = false
    @State private var isExportingFile = false
    @State private var isPickingExportFolder = false
    @State private var isDropTargeted = false

    #if os(macOS)
        @State private var isInspectorPresented = true
    #else
        @State private var isInspectorPresented = false
    #endif

    public init(workspace: PDFWorkspace) {
        self.model = workspace.tableExtractorModel
    }

    init(model: PDFTableExtractorViewModel) {
        self.model = model
    }

    private var subtitleText: String {
        guard let url = model.sourceURL else { return "" }
        if !model.tables.isEmpty {
            let tableWord = model.tables.count == 1 ? "table" : "tables"
            return "\(url.lastPathComponent) · \(model.tables.count) \(tableWord)"
        }
        return url.lastPathComponent
    }

    public var body: some View {
        Group {
            if model.sourceURL == nil {
                emptyState
            } else {
                StudioCanvasInspectorLayout(
                    inspectorTitle: "Table Settings & Export",
                    isInspectorPresented: $isInspectorPresented
                ) {
                    canvasWorkspace
                } inspector: {
                    inspectorForm
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(Self.accentColor)
        #if os(macOS)
            .toolbar {
                if model.sourceURL != nil {
                    ToolbarItem(placement: .automatic) {
                        Button {
                            StudioHaptics.selection()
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
        .navigationTitle("Table Extractor")
        #if os(macOS)
            .navigationSubtitle(subtitleText)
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
                model.exportToFolder(folderURL)
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    model.notice = PDFNotice(kind: .failure, text: error.localizedDescription)
                }
            }
        }
        .fileExporter(
            isPresented: $isExportingFile,
            document: PDFTableTextDocument(text: model.currentExportText),
            contentType: model.exportFormat.contentType,
            defaultFilename: model.defaultExportFilename
        ) { result in
            switch result {
            case .success(let url):
                model.recordFileExport(url: url)
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    model.notice = PDFNotice(
                        kind: .failure,
                        text: "The table export could not be saved: \(error.localizedDescription)"
                    )
                }
            }
        }
        .onChange(of: model.exportedURL) { _, newURL in
            guard let newURL else { return }
            StudioHaptics.success()
            studioToast?.show(
                "Exported \(newURL.lastPathComponent)",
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
                    title: "Extract Tables & Invoices from PDF",
                    subtitle: "Detect native or scanned tables offline, edit cells inline, copy straight to Excel or "
                        + "Numbers, and export without overwriting originals.",
                    systemImage: "tablecells",
                    tint: Self.accentColor,
                    badges: ["CSV", "TSV", "Excel", "JSON", "OCR"],
                    primaryButtonTitle: "Choose PDF…",
                    isTargeted: isDropTargeted,
                    onPrimaryAction: { isImportingPDF = true }
                )
                .frame(maxWidth: 640)
                .accessibilityIdentifier("pdf.tableExtractor.chooseEmpty")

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

    // MARK: Canvas Workspace

    private var canvasWorkspace: some View {
        VStack(spacing: density.sectionSpacing) {
            fileHeaderStrip

            if let notice = model.notice {
                PDFNoticeBanner(notice: notice)
            }

            if model.isExtracting {
                extractingStateView
            } else if let table = model.selectedTable, !table.rows.isEmpty {
                tableSelectorStrip
                tableMetaBar(for: table)
                editableGridSurface(for: table)
            } else {
                noTablesStateView
            }

            if let exportedURL = model.exportedURL, !model.isBusy {
                exportedResultBar(exportedURL)
            }
        }
        .padding(density.cardPadding)
        #if os(iOS)
            .padding(.bottom, 64)
        #endif
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { dropOverlay }
    }

    private var fileHeaderStrip: some View {
        HStack(spacing: 12) {
            Image(systemName: "tablecells.fill")
                .font(.title3)
                .foregroundStyle(Self.accentColor)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(model.sourceURL?.lastPathComponent ?? "")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)

                let detail = pdfDetail(
                    pageCount: model.pageCount > 0 ? model.pageCount : nil,
                    byteSize: model.sourceByteSize
                )
                if model.isExtracting {
                    Text("Scanning tables… · \(detail)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                } else {
                    let count = model.tables.count
                    let tableLabel = count == 1 ? "1 table" : "\(count) tables"
                    Text("\(tableLabel) · \(detail)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            Spacer(minLength: 8)

            Button("Choose Another…", systemImage: "doc.badge.plus") {
                StudioHaptics.selection()
                isImportingPDF = true
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .keyboardShortcut("o")
            .disabled(model.isExporting)

            Button("Clear", role: .destructive) {
                StudioHaptics.selection()
                model.clear()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(model.isExporting)
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 2)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private var extractingStateView: some View {
        VStack(spacing: 14) {
            ProgressView("Scanning PDF for tables…")
                .controlSize(.regular)
            Text("Checking native text bounds and Vision OCR layout offline.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Cancel", role: .cancel) {
                StudioHaptics.selection()
                model.cancelActiveWork()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .keyboardShortcut(.cancelAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(density.cardPadding)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
        .accessibilityIdentifier("pdf.tableExtractor.progress")
    }

    private var noTablesStateView: some View {
        ContentUnavailableView {
            Label("No Tables Detected", systemImage: "tablecells")
        } description: {
            Text(
                "No aligned rows were found with the current tolerances. Try widening Row Tolerance or running "
                    + "Vision OCR on scanned pages."
            )
        } actions: {
            HStack(spacing: 10) {
                Button("Try Vision OCR", systemImage: "text.viewfinder") {
                    StudioHaptics.selection()
                    model.options.mode = .visionOCR
                    model.reextract()
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isBusy)

                Button("Choose Another…") {
                    StudioHaptics.selection()
                    isImportingPDF = true
                }
                .buttonStyle(.bordered)
                .disabled(model.isBusy)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
        .accessibilityIdentifier("pdf.tableExtractor.empty")
    }

    private var tableSelectorStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(model.tables.enumerated()), id: \.element.id) { index, table in
                    let isSelected = index == (model.activeTableIndex ?? 0)
                    Button {
                        StudioHaptics.selection()
                        model.selectTable(at: index)
                    } label: {
                        HStack(spacing: 6) {
                            Text(table.title)
                                .font(.caption.weight(isSelected ? .semibold : .medium))
                            Text("\(table.rowCount)×\(table.columnCount)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            if table.usedOCR {
                                Text("OCR")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Self.accentColor)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Self.accentColor.opacity(0.14), in: Capsule())
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            isSelected ? Self.accentColor.opacity(0.16) : Color.primary.opacity(0.05),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule().strokeBorder(
                                isSelected ? Self.accentColor.opacity(0.55) : Color.primary.opacity(0.10),
                                lineWidth: 1
                            )
                        }
                    }
                    .buttonStyle(.plain)
                    .contentShape(Capsule())
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.vertical, 2)
        }
        .accessibilityIdentifier("pdf.tableExtractor.tablePills")
    }

    private func tableMetaBar(for table: ExtractedPDFTable) -> some View {
        HStack(spacing: 10) {
            let rowWord = table.rowCount == 1 ? "row" : "rows"
            let colWord = table.columnCount == 1 ? "column" : "columns"
            Text("\(table.rowCount) \(rowWord) × \(table.columnCount) \(colWord)")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)

            if table.usedOCR {
                Label("Vision OCR", systemImage: "text.viewfinder")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Self.accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Self.accentColor.opacity(0.14), in: Capsule())
            } else {
                Label("Native PDF Text", systemImage: "doc.plaintext")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.quaternary.opacity(0.5), in: Capsule())
            }

            Spacer(minLength: 8)

            Text("Click any cell to edit inline")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 4)
    }

    private func editableGridSurface(for table: ExtractedPDFTable) -> some View {
        let columnCount = max(table.columnCount, 1)
        return ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(0..<table.rows.count, id: \.self) { rowIndex in
                    let isHeader = table.firstRowIsHeader && rowIndex == 0
                    editableGridRow(
                        rowIndex: rowIndex,
                        columnCount: columnCount,
                        isHeader: isHeader
                    )
                    if rowIndex + 1 < table.rows.count {
                        Divider()
                    }
                }
            }
            .padding(.bottom, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
        .disabled(model.isBusy)
        .accessibilityIdentifier("pdf.tableExtractor.grid")
    }

    private func editableGridRow(rowIndex: Int, columnCount: Int, isHeader: Bool) -> some View {
        let rowBackground: Color =
            if isHeader {
                Self.accentColor.opacity(0.14)
            } else if rowIndex.isMultiple(of: 2) {
                Color.primary.opacity(0.025)
            } else {
                .clear
            }

        return HStack(spacing: 0) {
            Text(isHeader ? "H" : "\(rowIndex + 1)")
                .font(.caption2.monospacedDigit().weight(isHeader ? .bold : .medium))
                .foregroundStyle(isHeader ? Self.accentColor : .secondary)
                .frame(width: 34, alignment: .center)
                .padding(.vertical, 8)

            Divider()

            ForEach(0..<columnCount, id: \.self) { colIndex in
                TextField(
                    "Row \(rowIndex + 1), Column \(colIndex + 1)",
                    text: cellBinding(row: rowIndex, column: colIndex)
                )
                .labelsHidden()
                .textFieldStyle(.plain)
                .font(isHeader ? .subheadline.weight(.semibold) : .subheadline)
                .foregroundStyle(.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(minWidth: Self.minCellWidth, alignment: .leading)

                Divider()
            }

            Button(role: .destructive) {
                StudioHaptics.selection()
                model.deleteRow(at: rowIndex)
            } label: {
                Image(systemName: "trash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 30)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Delete Row \(rowIndex + 1)")
            .accessibilityLabel("Delete Row \(rowIndex + 1)")
        }
        .background(rowBackground)
    }

    private func cellBinding(row: Int, column: Int) -> Binding<String> {
        Binding(
            get: {
                guard let table = model.selectedTable,
                    table.rows.indices.contains(row),
                    table.rows[row].indices.contains(column)
                else {
                    return ""
                }
                return table.rows[row][column]
            },
            set: { newValue in
                model.updateCell(row: row, column: column, value: newValue)
            }
        )
    }

    private func exportedResultBar(_ url: URL) -> some View {
        StudioResultBar(
            title: url.lastPathComponent,
            subtitle: model.exportedSummary,
            tint: .green,
            outputURLs: [url]
        ) {
            #if os(macOS)
                Button("Reveal in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                ShareLink(item: url) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Dismiss") {
                    model.dismissExportedResult()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            #else
                ShareLink(item: url) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("Done") {
                    model.dismissExportedResult()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            #endif
        }
        .accessibilityIdentifier("pdf.tableExtractor.result")
    }

    @ViewBuilder private var dropOverlay: some View {
        if isDropTargeted {
            RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)
                .strokeBorder(Self.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [9, 5]))
                .background(Self.accentColor.opacity(0.08), in: .rect(cornerRadius: density.cardCornerRadius))
                .padding(density.cardPadding)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    // MARK: Inspector

    private var inspectorForm: some View {
        Form {
            detectionSection
            exportSection
        }
        .formStyle(.grouped)
        .tint(Self.accentColor)
    }

    private var detectionSection: some View {
        let headerBinding = Binding<Bool>(
            get: { model.options.firstRowIsHeader },
            set: { newValue in
                StudioHaptics.selection()
                model.setFirstRowIsHeader(newValue)
            }
        )

        return Section("Detection") {
            Picker("Detection Mode", selection: $model.options.mode) {
                ForEach(PDFTableDetectionMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .disabled(model.isBusy)

            Toggle("First Row Is Header", isOn: headerBinding)
                .disabled(model.isBusy)

            Toggle("Trim Empty Columns", isOn: $model.options.trimEmptyColumns)
                .disabled(model.isBusy)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Row Tolerance")
                        .font(.subheadline)
                    Spacer()
                    Text("\(Int(model.options.rowTolerancePoints.rounded())) pt")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: $model.options.rowTolerancePoints,
                    in: PDFTableExtractionOptions.rowToleranceRange,
                    step: 1
                )
                .disabled(model.isBusy)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Column Gap")
                        .font(.subheadline)
                    Spacer()
                    Text("\(Int(model.options.columnGapPoints.rounded())) pt")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: $model.options.columnGapPoints,
                    in: PDFTableExtractionOptions.columnGapRange,
                    step: 2
                )
                .disabled(model.isBusy)
            }

            Button {
                StudioHaptics.selection()
                model.reextract()
            } label: {
                Label("Re-Scan Tables", systemImage: "arrow.clockwise")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .disabled(model.sourceURL == nil || model.isBusy)
            .accessibilityIdentifier("pdf.tableExtractor.rescan")
        }
    }

    private var exportSection: some View {
        let hasRows = !(model.selectedTable?.rows.isEmpty ?? true)

        return Section("Export") {
            Picker("Export Format", selection: $model.exportFormat) {
                ForEach(PDFTableExportFormat.allCases) { format in
                    Text(format.title).tag(format)
                }
            }
            .disabled(model.isBusy)

            if model.tables.count > 1 {
                Toggle("Include All Tables (\(model.tables.count))", isOn: $model.exportAllTables)
                    .disabled(model.isBusy)
            }

            Button {
                StudioHaptics.selection()
                if model.copyTableTSV() {
                    studioToast?.show(
                        "Copied TSV for Excel / Numbers",
                        systemImage: "doc.on.clipboard.fill",
                        tint: Self.accentColor
                    )
                }
            } label: {
                Label("Copy TSV (Excel / Numbers)", systemImage: "doc.on.clipboard")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .disabled(!hasRows || model.isBusy)
            .accessibilityIdentifier("pdf.tableExtractor.copyTSV")

            Button {
                StudioHaptics.selection()
                if model.copyTableFormatted() {
                    studioToast?.show(
                        "Copied \(model.exportFormat.title)",
                        systemImage: "doc.on.clipboard.fill",
                        tint: Self.accentColor
                    )
                }
            } label: {
                Label("Copy Formatted", systemImage: "square.on.square")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .disabled(!hasRows || model.isBusy)
            .accessibilityIdentifier("pdf.tableExtractor.copyFormatted")

            Button {
                StudioHaptics.selection()
                #if os(iOS)
                    isInspectorPresented = false
                #endif
                isExportingFile = true
            } label: {
                Label("Export…", systemImage: "square.and.arrow.down")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!hasRows || model.isBusy)
            .accessibilityIdentifier("pdf.tableExtractor.export")

            Button {
                StudioHaptics.selection()
                #if os(iOS)
                    isInspectorPresented = false
                #endif
                isPickingExportFolder = true
            } label: {
                Label("Export to Folder…", systemImage: "folder.badge.plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .disabled(!hasRows || model.isBusy)
            .accessibilityIdentifier("pdf.tableExtractor.exportFolder")
        }
    }
}
