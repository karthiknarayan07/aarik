import AppCore
import SwiftUI

/// Multi-file side-by-side media & document specification comparison matrix shared across Mac and iPhone.
struct MediaSpecMatrixView: View {
    @Bindable var model: MetadataToolModel
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @State private var isImporting = false
    @State private var isDropTargeted = false
    @State private var searchText = ""
    @FocusState private var isSearchFocused: Bool

    private let headerHeight: CGFloat = 56
    private let rowHeight: CGFloat = 42
    private let labelColumnWidth: CGFloat = 148
    private let valueColumnWidth: CGFloat = 184

    private var canAddMoreFiles: Bool {
        model.inputURLs.count < MediaSpecMatrixAnalyzer.maxFiles
    }

    private var analyzingStatusText: String {
        let count = min(model.inputURLs.count, MediaSpecMatrixAnalyzer.maxFiles)
        let fileWord = count == 1 ? "file" : "files"
        return "Analyzing \(count) \(fileWord)…"
    }

    var body: some View {
        Group {
            if model.inputURLs.isEmpty {
                emptyState
            } else {
                contentBody
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(model.action.color)
        .overlay { dropHighlight }
        .dropDestination(for: URL.self) { urls, _ in
            let valid = urls.filter(MetadataWorkspace.isSupported)
            guard !valid.isEmpty else { return false }
            StudioHaptics.selection()
            model.addFiles(valid)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        #if os(iOS)
            .navigationTitle(model.action.title)
        #endif
        .studioFileImporter(
            isPresented: $isImporting,
            allowedContentTypes: MetadataAction.allowedContentTypes,
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result, !urls.isEmpty {
                StudioHaptics.selection()
                model.addFiles(urls)
            }
        }
        .onChange(of: model.specMatrixReport) { _, newReport in
            guard let newReport, !newReport.columns.isEmpty else { return }
            let count = newReport.columns.count
            let fileWord = count == 1 ? "file" : "files"
            StudioHaptics.success()
            studioToast?.show(
                "Compared \(count) \(fileWord)",
                systemImage: "checkmark.circle.fill",
                tint: .green
            )
        }
        .onChange(of: model.specMatrixOnlyDifferences) {
            StudioHaptics.selection()
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack {
            Spacer(minLength: 16)
            VStack(spacing: density.sectionSpacing) {
                StudioHeroDropCanvas(
                    title: model.action.title,
                    subtitle: model.action.summary,
                    systemImage: model.action.systemImage,
                    tint: .green,
                    badges: ["Up to 10 Files", "Video", "Image", "PDF", "CSV / MD"],
                    primaryButtonTitle: "Choose Photos or Files…",
                    isTargeted: isDropTargeted,
                    onPrimaryAction: { isImporting = true }
                )
                .frame(maxWidth: 640)
                .accessibilityIdentifier("metadata.specMatrix.chooseFiles")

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

    // MARK: - Populated Workspace

    private var contentBody: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 16) {
                fileChipsHeader

                if let error = model.error {
                    errorBanner(error)
                }

                if let report = model.specMatrixReport {
                    controlsBar(for: report)

                    if report.columns.count == 1 {
                        Label(
                            "Add another file to highlight differences side by side.",
                            systemImage: "plus.rectangle.on.rectangle"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }

                    matrixSection(for: report)
                } else if model.isWorking {
                    HStack(spacing: 12) {
                        ProgressView().controlSize(.small)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(analyzingStatusText)
                                .font(.callout.weight(.semibold).monospacedDigit())
                            Text("Reading codecs, dimensions, color profiles, and document metadata locally.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button("Cancel", role: .cancel) {
                            StudioHaptics.selection()
                            model.cancelWork()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .keyboardShortcut(.cancelAction)
                    }
                    .padding(density.cardPadding)
                    .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: model.action.color)
                }
            }
            .padding()
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.callout)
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
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 2)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .red)
    }

    // MARK: - File Chips Bar

    private var fileChipsHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("Files (\(model.inputURLs.count) of \(MediaSpecMatrixAnalyzer.maxFiles))")
                    .font(.headline.monospacedDigit())

                if model.isWorking {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(analyzingStatusText)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if model.isWorking && model.specMatrixReport != nil {
                    Button("Cancel", role: .cancel) {
                        StudioHaptics.selection()
                        model.cancelWork()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
                }

                Button {
                    isImporting = true
                } label: {
                    Label("Add Files…", systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!canAddMoreFiles)
                .accessibilityIdentifier("metadata.specMatrix.addFiles")

                Button("Clear", role: .destructive) {
                    StudioHaptics.selection()
                    searchText = ""
                    model.clearAll()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("metadata.specMatrix.clear")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(model.inputURLs, id: \.standardizedFileURL.path) { url in
                        fileChip(for: url)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func fileChip(for url: URL) -> some View {
        HStack(spacing: 6) {
            Image(systemName: iconName(for: MetadataFileKind.detect(for: url)))
                .font(.caption)
                .foregroundStyle(model.action.color)
                .accessibilityHidden(true)
            Text(url.lastPathComponent)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 170, alignment: .leading)
            Button {
                StudioHaptics.selection()
                model.removeFile(url: url)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            #if os(macOS)
                .help("Remove \(url.lastPathComponent)")
            #endif
            .accessibilityLabel("Remove \(url.lastPathComponent)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.secondary.opacity(0.12), in: .capsule)
    }

    // MARK: - Controls & Export Bar

    private func controlsBar(for report: MediaSpecMatrixReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    differencesToggle(for: report)
                    Spacer(minLength: 12)
                    exportButtons(for: report)
                }
                VStack(alignment: .leading, spacing: 10) {
                    differencesToggle(for: report)
                    HStack(spacing: 8) {
                        exportButtons(for: report)
                    }
                }
            }

            specFilterField
        }
        .padding(density.cardPadding)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private var specFilterField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField("Filter specifications…", text: $searchText)
                .textFieldStyle(.plain)
                .font(.subheadline)
                .focused($isSearchFocused)
                .onSubmit {}
                .onKeyPress(.escape) {
                    guard !searchText.isEmpty || isSearchFocused else { return .ignored }
                    if !searchText.isEmpty {
                        StudioHaptics.selection()
                        searchText = ""
                    } else {
                        isSearchFocused = false
                    }
                    return .handled
                }

            if !searchText.isEmpty {
                Button {
                    StudioHaptics.selection()
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                #if os(macOS)
                    .help("Clear filter (Esc)")
                #endif
                .accessibilityLabel("Clear filter")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.secondary.opacity(0.08), in: .rect(cornerRadius: 8))
        #if os(macOS)
            .background {
                Button("") {
                    isSearchFocused = true
                }
                .keyboardShortcut("f", modifiers: .command)
                .hidden()
            }
        #endif
    }

    private func differencesToggle(for report: MediaSpecMatrixReport) -> some View {
        HStack(spacing: 8) {
            Toggle(isOn: $model.specMatrixOnlyDifferences) {
                HStack(spacing: 6) {
                    Text("Only Differences")
                        .font(.callout.weight(.medium))
                    Text("\(report.differingRowCount)")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            report.differingRowCount > 0 ? Color.orange.opacity(0.2) : Color.secondary.opacity(0.16),
                            in: .capsule
                        )
                        .foregroundStyle(report.differingRowCount > 0 ? Color.orange : Color.secondary)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .accessibilityIdentifier("metadata.specMatrix.onlyDifferences")
        }
    }

    @ViewBuilder private func exportButtons(for report: MediaSpecMatrixReport) -> some View {
        let isDisabled = report.columns.isEmpty
        let copiedMarkdown = model.copiedMatrixExportFormat == .markdown
        let copiedCSV = model.copiedMatrixExportFormat == .csv

        Button {
            model.copySpecMatrix(as: .markdown)
            StudioHaptics.selection()
            studioToast?.show("Copied Markdown table", systemImage: "doc.on.doc.fill", tint: .green)
        } label: {
            Label(
                copiedMarkdown ? "Copied Markdown" : "Copy Markdown",
                systemImage: copiedMarkdown ? "checkmark" : "doc.plaintext"
            )
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .tint(copiedMarkdown ? .green : model.action.color)
        .disabled(isDisabled)
        .keyboardShortcut(.return, modifiers: .command)
        #if os(macOS)
            .help("Copy Markdown table (⌘↩)")
        #endif
        .accessibilityIdentifier("metadata.specMatrix.copyMarkdown")

        Button {
            model.copySpecMatrix(as: .csv)
            StudioHaptics.selection()
            studioToast?.show("Copied CSV table", systemImage: "doc.on.doc.fill", tint: .green)
        } label: {
            Label(
                copiedCSV ? "Copied CSV" : "Copy CSV",
                systemImage: copiedCSV ? "checkmark" : "tablecells"
            )
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .tint(copiedCSV ? .green : model.action.color)
        .disabled(isDisabled)
        #if os(macOS)
            .help("Copy CSV table")
        #endif
        .accessibilityIdentifier("metadata.specMatrix.copyCSV")
    }

    // MARK: - Comparison Table

    @ViewBuilder private func matrixSection(for report: MediaSpecMatrixReport) -> some View {
        let baseRows = report.rows(onlyDifferences: model.specMatrixOnlyDifferences)
        let trimmedQuery = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayedRows =
            trimmedQuery.isEmpty
            ? baseRows
            : baseRows.filter { row in
                row.label.localizedCaseInsensitiveContains(trimmedQuery)
                    || row.values.contains { $0.localizedCaseInsensitiveContains(trimmedQuery) }
            }

        if displayedRows.isEmpty {
            let isAllMatch = trimmedQuery.isEmpty && model.specMatrixOnlyDifferences
            HStack(spacing: 10) {
                Image(systemName: trimmedQuery.isEmpty ? "checkmark.circle.fill" : "magnifyingglass")
                    .foregroundStyle(trimmedQuery.isEmpty ? Color.green : Color.secondary)
                    .accessibilityHidden(true)
                Text(
                    !trimmedQuery.isEmpty
                        ? "No specifications match \"\(trimmedQuery)\"."
                        : model.specMatrixOnlyDifferences
                            ? "All inspected specifications match across these files."
                            : "No readable specifications were found for the selected files."
                )
                .font(.callout)
                .foregroundStyle(isAllMatch ? Color.primary : Color.secondary)
                Spacer(minLength: 0)
            }
            .padding(density.cardPadding)
            .studioGlassSurface(
                cornerRadius: density.cardCornerRadius,
                tint: isAllMatch ? .green : nil
            )
        } else {
            HStack(alignment: .top, spacing: 0) {
                stickyLabelColumn(rows: displayedRows)
                Divider()
                ScrollView(.horizontal, showsIndicators: true) {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            ForEach(Array(report.columns.enumerated()), id: \.element.id) { index, column in
                                if index > 0 { Divider() }
                                columnHeaderCell(column)
                            }
                        }
                        .frame(height: headerHeight)
                        .background(Color.secondary.opacity(0.08))

                        ForEach(displayedRows) { row in
                            Divider()
                            HStack(spacing: 0) {
                                ForEach(Array(report.columns.enumerated()), id: \.element.id) { index, _ in
                                    if index > 0 { Divider() }
                                    let value = index < row.values.count ? row.values[index] : "—"
                                    valueCell(value, highlighted: row.hasDifference)
                                }
                            }
                            .frame(height: rowHeight)
                            .background(row.hasDifference ? Color.orange.opacity(0.11) : Color.clear)
                        }
                    }
                }
            }
            .background(.background, in: .rect(cornerRadius: 12))
            .clipShape(.rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.secondary.opacity(0.22), lineWidth: 1)
            }
        }
    }

    private func stickyLabelColumn(rows: [MediaSpecRow]) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("Specification")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(width: labelColumnWidth, height: headerHeight, alignment: .leading)
            .background(Color.secondary.opacity(0.08))

            ForEach(rows) { row in
                Divider()
                HStack(spacing: 6) {
                    if row.hasDifference {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Color.orange)
                            .frame(width: 3, height: 18)
                    }
                    Text(row.label)
                        .font(.callout.weight(row.hasDifference ? .semibold : .medium))
                        .foregroundStyle(row.hasDifference ? .primary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .frame(width: labelColumnWidth, height: rowHeight, alignment: .leading)
                .background(row.hasDifference ? Color.orange.opacity(0.11) : Color.clear)
            }
        }
        .frame(width: labelColumnWidth)
    }

    private func columnHeaderCell(_ column: MediaSpecColumn) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: iconName(for: column.kind))
                    .font(.caption)
                    .foregroundStyle(model.action.color)
                    .accessibilityHidden(true)
                Text(column.fileName)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Text(columnSubtitle(for: column))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .frame(width: valueColumnWidth, height: headerHeight, alignment: .leading)
    }

    private func valueCell(_ value: String, highlighted: Bool) -> some View {
        let style: HierarchicalShapeStyle = value == "—" ? .tertiary : (highlighted ? .primary : .secondary)
        return Text(value)
            .font(.callout.monospacedDigit())
            .foregroundStyle(style)
            .lineLimit(2)
            .minimumScaleFactor(0.85)
            .textSelection(.enabled)
            .padding(.horizontal, 12)
            .frame(width: valueColumnWidth, height: rowHeight, alignment: .leading)
    }

    // MARK: - Helpers

    @ViewBuilder private var dropHighlight: some View {
        if isDropTargeted && !model.inputURLs.isEmpty {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(model.action.color, lineWidth: 3)
                .padding(8)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func columnSubtitle(for column: MediaSpecColumn) -> String {
        if column.byteSize > 0 {
            return ByteCountFormatter.string(fromByteCount: column.byteSize, countStyle: .file)
        }
        return column.kind.rawValue.capitalized
    }

    private func iconName(for kind: MetadataFileKind) -> String {
        switch kind {
        case .image: "photo"
        case .video: "film"
        case .audio: "waveform"
        case .pdf: "doc.richtext"
        case .other: "doc"
        }
    }
}
