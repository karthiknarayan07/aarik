#if os(macOS)
    import AppKit
#elseif canImport(UIKit)
    import UIKit
#endif
import AppCore
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
public final class DataTableStudioModel {
    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var currentTask: Task<Void, Never>?
    @ObservationIgnored private var temporaryExportDir: URL?

    public private(set) var document: DataTableDocument?
    public var searchQuery = ""
    public private(set) var sortColumn: Int?
    public private(set) var sortDirection: DataTableSortDirection = .ascending
    public var exportFormat: DataTableFormat = .csv
    public var exportFilteredOnly = true
    public private(set) var isWorking = false
    public private(set) var statusText: String?
    public private(set) var lastExportURL: URL?
    var lastExportSummary: String?
    public var error: String?

    public init(relaunchGate: RelaunchGate? = nil, recentOutputs: RecentOutputsStore? = nil) {
        self.relaunchGate = relaunchGate
        self.recentOutputs = recentOutputs
    }

    public var displayedRows: [[String]] {
        guard let document else { return [] }
        return DataTableStudioService.filterAndSort(
            rows: document.rows,
            query: searchQuery,
            sortColumn: sortColumn,
            direction: sortDirection
        )
    }

    public var canExport: Bool {
        guard !isWorking, let document else { return false }
        return !document.headers.isEmpty
    }

    var exportRowCount: Int {
        rowsForExport.count
    }

    private var rowsForExport: [[String]] {
        guard let document else { return [] }
        return exportFilteredOnly ? displayedRows : document.rows
    }

    public func loadFile(from url: URL) {
        currentTask?.cancel()
        currentTask = nil
        cleanupTemporaryExportDir()

        error = nil
        lastExportURL = nil
        lastExportSummary = nil
        searchQuery = ""
        sortColumn = nil
        sortDirection = .ascending
        isWorking = true
        statusText = "Loading table…"

        currentTask = Task { @MainActor [weak self] in
            do {
                let loaded = try await DataTableStudioService.load(from: url)
                guard !Task.isCancelled else {
                    self?.finishLoadCancelled()
                    return
                }
                self?.finishLoadSuccess(loaded)
            } catch is CancellationError {
                self?.finishLoadCancelled()
            } catch {
                self?.finishLoadFailure(error.localizedDescription)
            }
        }
    }

    public func toggleSort(column: Int) {
        guard !isWorking, let document, column >= 0, column < document.columnCount else { return }
        if sortColumn != column {
            sortColumn = column
            sortDirection = .ascending
        } else if sortDirection == .ascending {
            sortDirection = .descending
        } else {
            sortColumn = nil
            sortDirection = .ascending
        }
    }

    public func clearSort() {
        guard !isWorking else { return }
        sortColumn = nil
        sortDirection = .ascending
    }

    public func copyFormatted() {
        guard canExport, let document else { return }
        let rendered = DataTableStudioService.render(
            headers: document.headers,
            rows: rowsForExport,
            format: exportFormat
        )
        Self.writeToPasteboard(rendered)
    }

    public func export(to directory: URL) {
        startExport(to: directory, isTemporary: false)
    }

    public func exportToTemporaryDirectory() {
        guard canExport else { return }
        let tempDir = URL.temporaryDirectory.appending(
            path: "filelab-datatable-export-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        startExport(to: tempDir, isTemporary: true)
    }

    public func clear() {
        currentTask?.cancel()
        currentTask = nil
        cleanupTemporaryExportDir()
        document = nil
        searchQuery = ""
        sortColumn = nil
        sortDirection = .ascending
        lastExportURL = nil
        lastExportSummary = nil
        error = nil
        isWorking = false
        statusText = nil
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

    private func startExport(to directory: URL, isTemporary: Bool) {
        guard canExport, let document else { return }

        error = nil
        lastExportURL = nil
        lastExportSummary = nil
        cleanupTemporaryExportDir()
        if isTemporary {
            temporaryExportDir = directory
        }

        let headers = document.headers
        let rows = rowsForExport
        let exportedRowCount = rows.count
        let format = exportFormat
        let baseName = Self.exportBaseName(for: document)
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        isWorking = true
        statusText = "Exporting \(format.title)…"

        currentTask = Task { @MainActor [weak self] in
            defer {
                if let token {
                    gate?.endIndependentWork(token)
                }
            }
            do {
                let outputURL = try await DataTableStudioService.writeExport(
                    headers: headers,
                    rows: rows,
                    baseName: baseName,
                    format: format,
                    into: directory
                )
                guard !Task.isCancelled else {
                    if isTemporary {
                        try? FileManager.default.removeItem(at: directory)
                    }
                    self?.finishExportCancelled(isTemporary: isTemporary)
                    return
                }
                self?.finishExportSuccess(outputURL, format: format, rowCount: exportedRowCount)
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

    private func finishLoadSuccess(_ loaded: DataTableDocument) {
        document = loaded
        exportFormat = loaded.detectedFormat
        isWorking = false
        statusText = nil
    }

    private func finishLoadCancelled() {
        isWorking = false
        statusText = nil
    }

    private func finishLoadFailure(_ message: String) {
        error = message
        isWorking = false
        statusText = nil
    }

    private func finishExportSuccess(_ outputURL: URL, format: DataTableFormat, rowCount: Int) {
        lastExportURL = outputURL
        let rowsLabel = rowCount == 1 ? "1 row" : "\(rowCount) rows"
        lastExportSummary = "\(format.title) · \(rowsLabel)"
        isWorking = false
        statusText = nil
        recentOutputs?.record(
            toolID: FileLabTool().id,
            actionTitle: "Data Table Studio",
            outputs: [outputURL],
            inputCount: 1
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

    private func cleanupTemporaryExportDir() {
        if let dir = temporaryExportDir {
            if recentOutputs?.containsAnyFile(in: dir) != true {
                try? FileManager.default.removeItem(at: dir)
            }
            temporaryExportDir = nil
        }
    }

    private static func exportBaseName(for document: DataTableDocument) -> String {
        let stem = URL(filePath: document.fileName).deletingPathExtension().lastPathComponent
        return stem.isEmpty ? "table" : stem
    }

    private static func writeToPasteboard(_ text: String) {
        #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        #elseif canImport(UIKit)
            UIPasteboard.general.string = text
        #endif
    }
}

public struct DataTableStudioView: View {
    private static let accentColor: Color = .teal
    private static let indexColumnWidth: CGFloat = 52
    private static let dataColumnWidth: CGFloat = 164
    private static let supportedImportTypes: [UTType] = [
        .commaSeparatedText,
        .tabSeparatedText,
        .json,
        .plainText,
    ]

    @Bindable private var model: DataTableStudioModel
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @State private var isPickingFile = false
    @State private var isDropTargeted = false
    #if os(macOS)
        @State private var isInspectorPresented = true
        @State private var isPickingOutputFolder = false
    #else
        @State private var isInspectorPresented = false
    #endif

    public init(model: DataTableStudioModel) {
        self.model = model
    }

    public var body: some View {
        Group {
            if let document = model.document {
                StudioCanvasInspectorLayout(
                    inspectorTitle: "Stats & Export",
                    isInspectorPresented: $isInspectorPresented
                ) {
                    canvasWorkspace(document)
                } inspector: {
                    inspectorForm(document)
                }
            } else {
                emptyDropStage
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(Self.accentColor)
        .safeAreaBar(edge: .bottom) {
            if model.isWorking {
                workingProgressBar
            }
        }
        #if os(macOS)
            .toolbar {
                if model.document != nil {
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
            .navigationTitle("Data Table Studio")
        #endif
        .dropDestination(for: URL.self) { urls, _ in
            guard let first = urls.first(where: Self.isSupportedDataURL) else { return false }
            model.loadFile(from: first)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .studioFileImporter(
            isPresented: $isPickingFile,
            allowedContentTypes: Self.supportedImportTypes
        ) { result in
            if case .success(let url) = result {
                model.loadFile(from: url)
            }
        }
        #if os(macOS)
            .studioFileImporter(
                isPresented: $isPickingOutputFolder,
                allowedContentTypes: [.folder]
            ) { result in
                if case .success(let folder) = result {
                    model.export(to: folder)
                }
            }
        #endif
        .onChange(of: model.lastExportURL) { _, newURL in
            guard let newURL else { return }
            StudioHaptics.success()
            studioToast?.show(
                "Exported \(newURL.lastPathComponent)",
                systemImage: "checkmark.circle.fill",
                tint: .green
            )
        }
    }

    // MARK: - Empty State

    private var emptyDropStage: some View {
        VStack {
            Spacer(minLength: 16)
            VStack(spacing: density.sectionSpacing) {
                StudioHeroDropCanvas(
                    title: "Structured Data Studio",
                    subtitle:
                        "Inspect CSV, TSV, and JSON tables offline, filter and sort thousands of rows, "
                        + "profile column stats, and export to any format.",
                    systemImage: "tablecells",
                    tint: Self.accentColor,
                    badges: ["CSV", "TSV", "JSON", "Filter & Sort", "Column Stats"],
                    primaryButtonTitle: "Choose CSV, TSV, or JSON…",
                    isTargeted: isDropTargeted,
                    onPrimaryAction: { isPickingFile = true }
                )
                .frame(maxWidth: 640)

                if let error = model.error {
                    errorBanner(error)
                        .frame(maxWidth: 640)
                }
            }
            .padding(density.cardPadding)
            Spacer(minLength: 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Canvas Workspace

    private func canvasWorkspace(_ document: DataTableDocument) -> some View {
        let rows = model.displayedRows
        return VStack(spacing: density.sectionSpacing) {
            summaryHeader(document)
            searchFilterBar(document: document, visibleRowCount: rows.count)
            tableCard(document: document, displayedRows: rows)

            if let error = model.error {
                errorBanner(error)
            }

            if let exportURL = model.lastExportURL, !model.isWorking {
                resultBar(exportURL)
            }
        }
        .padding(density.cardPadding)
        #if os(iOS)
            .padding(.bottom, 64)
        #endif
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if isDropTargeted {
                let shape = RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)
                shape
                    .strokeBorder(Self.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [9, 5]))
                    .background(Self.accentColor.opacity(0.08), in: shape)
                    .padding(8)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func summaryHeader(_ document: DataTableDocument) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "tablecells")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Self.accentColor)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(document.fileName)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text("Detected \(document.detectedFormat.title) table")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    Button("Open…", systemImage: "folder") {
                        isPickingFile = true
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

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    statPill(
                        label: document.detectedFormat.title,
                        systemImage: "doc.plaintext",
                        tint: Self.accentColor
                    )

                    statPill(
                        label: document.rowCount == 1 ? "1 row" : "\(document.rowCount) rows",
                        systemImage: "list.bullet",
                        tint: .secondary
                    )

                    statPill(
                        label: document.columnCount == 1 ? "1 column" : "\(document.columnCount) columns",
                        systemImage: "rectangle.split.3x1",
                        tint: .secondary
                    )

                    let numericCount = document.columnStats.count { $0.kind == .number }
                    if numericCount > 0 {
                        statPill(
                            label: numericCount == 1 ? "1 numeric col" : "\(numericCount) numeric cols",
                            systemImage: "number",
                            tint: .teal
                        )
                    }
                }
            }
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 4)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private func statPill(label: String, systemImage: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage)
                .font(.caption2.weight(.semibold))
            Text(label)
                .font(.caption.monospacedDigit().weight(.medium))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(tint.opacity(0.12), in: Capsule())
        .overlay {
            Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 0.75)
        }
    }

    private func searchFilterBar(document: DataTableDocument, visibleRowCount: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField("Filter rows across all columns…", text: $model.searchQuery)
                .textFieldStyle(.plain)
                .disabled(model.isWorking)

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

            if let sortColumn = model.sortColumn, sortColumn < document.headers.count {
                Button {
                    StudioHaptics.selection()
                    model.clearSort()
                } label: {
                    HStack(spacing: 4) {
                        Image(
                            systemName: model.sortDirection == .ascending ? "chevron.up" : "chevron.down"
                        )
                        .font(.caption2.weight(.bold))
                        Text(document.headers[sortColumn])
                            .lineLimit(1)
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.semibold))
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Self.accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Self.accentColor.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Clear column sort")
                .accessibilityLabel("Clear sort on \(document.headers[sortColumn])")
            }

            Text("\(visibleRowCount) of \(document.rowCount)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.secondary.opacity(0.12), in: Capsule())
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 2)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private func tableCard(document: DataTableDocument, displayedRows: [[String]]) -> some View {
        let totalWidth =
            Self.indexColumnWidth + CGFloat(max(1, document.columnCount)) * Self.dataColumnWidth

        return Group {
            if displayedRows.isEmpty {
                VStack(spacing: 8) {
                    Image(
                        systemName: document.rowCount == 0
                            ? "tablecells"
                            : "line.3.horizontal.decrease.circle"
                    )
                    .font(.title2)
                    .foregroundStyle(.secondary)
                    Text(
                        document.rowCount == 0
                            ? "This table contains headers but no data rows."
                            : "No rows match your current filter."
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
            } else {
                ScrollView(.horizontal, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 0) {
                        tableHeaderRow(document)
                        Divider()
                        ScrollView(.vertical, showsIndicators: true) {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(displayedRows.indices, id: \.self) { rowIndex in
                                    tableDataRow(
                                        rowIndex: rowIndex,
                                        row: displayedRows[rowIndex],
                                        stats: document.columnStats
                                    )
                                }
                            }
                        }
                    }
                    .frame(minWidth: totalWidth, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 240, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous))
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private func tableHeaderRow(_ document: DataTableDocument) -> some View {
        HStack(spacing: 0) {
            Text("#")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: Self.indexColumnWidth, alignment: .trailing)
                .padding(.trailing, 10)

            ForEach(Array(document.headers.enumerated()), id: \.offset) { colIndex, header in
                let isSorted = model.sortColumn == colIndex
                let isNumeric =
                    colIndex < document.columnStats.count
                    && document.columnStats[colIndex].kind == .number

                Button {
                    StudioHaptics.selection()
                    model.toggleSort(column: colIndex)
                } label: {
                    HStack(spacing: 5) {
                        if isNumeric {
                            Spacer(minLength: 0)
                        }
                        Text(header.isEmpty ? "Column \(colIndex + 1)" : header)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isSorted ? Self.accentColor : .primary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if isSorted {
                            Image(
                                systemName: model.sortDirection == .ascending
                                    ? "chevron.up"
                                    : "chevron.down"
                            )
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Self.accentColor)
                        }
                        if !isNumeric {
                            Spacer(minLength: 0)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, density.rowVerticalPadding + 2)
                    .frame(width: Self.dataColumnWidth, alignment: isNumeric ? .trailing : .leading)
                    .background(isSorted ? Self.accentColor.opacity(0.10) : Color.clear)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.isWorking)
                .help("Sort by \(header)")
                .accessibilityLabel(sortHeaderAccessibilityLabel(header: header, columnIndex: colIndex))
            }
        }
        .background(Color.primary.opacity(0.04))
    }

    private func sortHeaderAccessibilityLabel(header: String, columnIndex: Int) -> String {
        let name = header.isEmpty ? "Column \(columnIndex + 1)" : header
        guard model.sortColumn == columnIndex else {
            return "Sort by \(name)"
        }
        let dir = model.sortDirection == .ascending ? "ascending" : "descending"
        return "\(name), sorted \(dir)"
    }

    private func tableDataRow(
        rowIndex: Int,
        row: [String],
        stats: [DataTableColumnStats]
    ) -> some View {
        HStack(spacing: 0) {
            Text("\(rowIndex + 1)")
                .font(.caption2.monospacedDigit().weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.secondary.opacity(0.10), in: Capsule())
                .frame(width: Self.indexColumnWidth, alignment: .trailing)
                .padding(.trailing, 10)

            ForEach(0..<stats.count, id: \.self) { colIndex in
                let rawValue = colIndex < row.count ? row[colIndex] : ""
                let displayValue = rawValue.replacingOccurrences(of: "\n", with: " ")
                let isNumeric = stats[colIndex].kind == .number

                Text(displayValue.isEmpty ? "—" : displayValue)
                    .font(isNumeric ? .subheadline.monospacedDigit() : .subheadline)
                    .foregroundStyle(displayValue.isEmpty ? .tertiary : .primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 10)
                    .padding(.vertical, density.rowVerticalPadding)
                    .frame(
                        width: Self.dataColumnWidth,
                        alignment: isNumeric ? .trailing : .leading
                    )
            }
        }
        .background(rowIndex.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.025))
    }

    // MARK: - Inspector Form

    private func inspectorForm(_ document: DataTableDocument) -> some View {
        Form {
            Section("Export") {
                Picker("Export Format", selection: $model.exportFormat) {
                    ForEach(DataTableFormat.allCases) { format in
                        Text(format.title).tag(format)
                    }
                }
                .disabled(model.isWorking)

                Toggle(isOn: $model.exportFilteredOnly) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Export Filtered Rows Only")
                        Text("Will export \(model.exportRowCount) of \(document.rowCount) rows.")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(model.isWorking)

                Button {
                    StudioHaptics.selection()
                    model.copyFormatted()
                    studioToast?.show(
                        "Copied \(model.exportFormat.title) to clipboard",
                        systemImage: "doc.on.clipboard",
                        tint: Self.accentColor
                    )
                } label: {
                    Label("Copy Formatted", systemImage: "doc.on.clipboard")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(!model.canExport)
                .help("Copy formatted table to clipboard")

                Button {
                    StudioHaptics.lightImpact()
                    #if os(macOS)
                        isPickingOutputFolder = true
                    #else
                        model.exportToTemporaryDirectory()
                    #endif
                } label: {
                    Label("Export File…", systemImage: "square.and.arrow.down")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Self.accentColor)
                .controlSize(.large)
                .disabled(!model.canExport)
                .help("Export table to a new file without overwriting existing files")
            }

            Section("Column Profile Stats") {
                ForEach(document.columnStats) { stat in
                    columnStatRow(stat)
                }
            }
        }
        .formStyle(.grouped)
        .tint(Self.accentColor)
    }

    private func columnStatRow(_ stat: DataTableColumnStats) -> some View {
        let kindColor = Self.color(for: stat.kind)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(stat.name.isEmpty ? "Column \(stat.id + 1)" : stat.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                Text(stat.kind.title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(kindColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(kindColor.opacity(0.14), in: Capsule())
            }

            HStack(spacing: 12) {
                Text("\(stat.nonEmptyCount) filled")
                Text("\(stat.uniqueCount) unique")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)

            if stat.kind == .number,
                let minVal = stat.numericMin,
                let maxVal = stat.numericMax,
                let sumVal = stat.numericSum,
                let meanVal = stat.numericMean
            {
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        metricChip(label: "Min", value: Self.formatMetric(minVal))
                        Spacer(minLength: 8)
                        metricChip(label: "Max", value: Self.formatMetric(maxVal))
                    }
                    HStack {
                        metricChip(label: "Sum", value: Self.formatMetric(sumVal))
                        Spacer(minLength: 8)
                        metricChip(label: "Mean", value: Self.formatMetric(meanVal))
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 2)
    }

    private func metricChip(label: String, value: String) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
    }

    // MARK: - Status, Error & Result Chrome

    private var workingProgressBar: some View {
        HStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
            Text(model.statusText ?? "Working…")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Cancel", role: .cancel) {
                model.cancelWork()
            }
            .keyboardShortcut(.cancelAction)
            .help("Cancel current table operation")
            .accessibilityLabel("Cancel current table operation")
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 4)
    }

    private func resultBar(_ exportURL: URL) -> some View {
        StudioResultBar(
            title: "Exported \(exportURL.lastPathComponent)",
            subtitle: model.lastExportSummary,
            tint: .green,
            outputURLs: [exportURL]
        ) {
            #if os(macOS)
                Button("Reveal in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([exportURL])
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("Reveal exported file in Finder")
                .accessibilityLabel("Reveal exported file in Finder")

                ShareLink(item: exportURL) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Share exported file")
                .accessibilityLabel("Share exported file")
            #else
                ShareLink(item: exportURL) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityLabel("Share exported file")
            #endif
        }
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
        .padding(density.cardPadding)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .red)
    }

    private static func color(for kind: DataTableColumnKind) -> Color {
        switch kind {
        case .number: .teal
        case .boolean: .purple
        case .date: .orange
        case .text: .blue
        case .empty: .secondary
        }
    }

    private static func formatMetric(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...3)))
    }

    private static func isSupportedDataURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ["csv", "tsv", "tab", "json", "md", "markdown", "txt"].contains(ext) {
            return true
        }
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .commaSeparatedText)
            || type.conforms(to: .tabSeparatedText)
            || type.conforms(to: .json)
            || type.conforms(to: .plainText)
    }
}
