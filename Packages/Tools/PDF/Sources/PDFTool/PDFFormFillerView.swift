import AppCore
import Foundation
import Observation
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

#if canImport(AppKit)
    import AppKit
#endif

/// Verified output metadata for a completed offline PDF form fill export.
struct PDFFormFillerSavedOutput: Equatable, Sendable {
    let result: PDFFormFillResult
    let byteSize: Int64
    let temporaryDirectory: URL?
}

/// Fields belonging to one 0-based page, grouped for section display.
struct PDFFormPageGroup: Identifiable, Equatable, Sendable {
    let pageIndex: Int
    let fields: [PDFFormField]

    var id: Int { pageIndex }
    var title: String { "Page \(pageIndex + 1)" }
}

/// State and off-main work coordinator for offline interactive PDF form filling.
@MainActor
@Observable
final class PDFFormFillerViewModel {
    private(set) var sourceURL: URL?
    private(set) var sourceByteSize: Int64 = 0
    private(set) var pageCount = 0
    private(set) var fields: [PDFFormField] = []
    private(set) var values: [String: PDFFormFieldValue] = [:]
    var searchQuery = ""
    var flattenOutput = false
    private(set) var isLoading = false
    private(set) var isSaving = false
    private(set) var saveResult: PDFFormFillerSavedOutput?
    var errorMessage: String?

    @ObservationIgnored private let coordinator: PDFWorkCoordinator
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var saveTaskID: UUID?

    init(coordinator: PDFWorkCoordinator, recentOutputs: RecentOutputsStore? = nil) {
        self.coordinator = coordinator
        self.recentOutputs = recentOutputs
    }

    var showsSearchBar: Bool { fields.count > 8 }

    var filteredPageGroups: [PDFFormPageGroup] {
        let query = showsSearchBar ? searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let matching =
            query.isEmpty
            ? fields
            : fields.filter { field in
                field.displayLabel.localizedCaseInsensitiveContains(query)
                    || field.fieldName.localizedCaseInsensitiveContains(query)
            }

        var grouped: [Int: [PDFFormField]] = [:]
        for field in matching {
            grouped[field.pageIndex, default: []].append(field)
        }
        return grouped.keys.sorted().compactMap { index in
            guard let pageFields = grouped[index], !pageFields.isEmpty else { return nil }
            return PDFFormPageGroup(pageIndex: index, fields: pageFields)
        }
    }

    var hasChanges: Bool {
        fields.contains { field in
            guard !field.isReadOnly else { return false }
            return values[field.id] != field.initialValue
        }
    }

    var canSave: Bool {
        sourceURL != nil && !fields.isEmpty && !isLoading && !isSaving
    }

    func loadPDF(_ url: URL) {
        guard !isSaving else {
            errorMessage = "Wait for the current save to finish or cancel it before switching PDFs."
            return
        }
        loadTask?.cancel()
        loadTask = nil
        clearTemporaryOutput()
        saveResult = nil
        errorMessage = nil
        sourceURL = url
        sourceByteSize = 0
        pageCount = 0
        fields = []
        values = [:]
        searchQuery = ""
        isLoading = true

        loadTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) { () -> (Int, [PDFFormField], Int64) in
                let inspected = try PDFFormFiller.inspectDocument(at: url)
                let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                return (inspected.pageCount, inspected.fields, size)
            }
            let outcome: Result<(Int, [PDFFormField], Int64), any Error>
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
                self.pageCount = loaded.0
                self.fields = loaded.1
                self.sourceByteSize = loaded.2
                var initial: [String: PDFFormFieldValue] = [:]
                initial.reserveCapacity(loaded.1.count)
                for field in loaded.1 {
                    initial[field.id] = field.initialValue
                }
                self.values = initial
            case .failure(let error):
                if !(error is CancellationError) {
                    self.sourceURL = nil
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func textValue(for field: PDFFormField) -> String {
        switch values[field.id] ?? field.initialValue {
        case .text(let value): value
        case .choice(let value): value
        case .checked(let flag): flag ? "Yes" : "No"
        }
    }

    func boolValue(for field: PDFFormField) -> Bool {
        switch values[field.id] ?? field.initialValue {
        case .checked(let flag): flag
        case .text(let value): value.lowercased() == "yes" || value.lowercased() == "true"
        case .choice(let value): value.lowercased() == "yes" || value.lowercased() == "true"
        }
    }

    func choiceValue(for field: PDFFormField) -> String {
        switch values[field.id] ?? field.initialValue {
        case .choice(let value): value
        case .text(let value): value
        case .checked(let flag): flag ? "Yes" : "No"
        }
    }

    func setValue(_ value: PDFFormFieldValue, for field: PDFFormField) {
        guard !field.isReadOnly, !isSaving else { return }
        values[field.id] = value
        if saveResult != nil {
            clearTemporaryOutput()
            saveResult = nil
        }
    }

    func resetValues() {
        guard !isSaving else { return }
        var initial: [String: PDFFormFieldValue] = [:]
        initial.reserveCapacity(fields.count)
        for field in fields {
            initial[field.id] = field.initialValue
        }
        values = initial
        errorMessage = nil
        if saveResult != nil {
            clearTemporaryOutput()
            saveResult = nil
        }
    }

    func saveFilledPDF(to outputDirectory: URL? = nil) {
        guard let source = sourceURL, !fields.isEmpty, !isLoading, !isSaving else { return }
        clearTemporaryOutput()
        saveResult = nil
        errorMessage = nil
        isSaving = true

        let explicitDirectory = outputDirectory
        let currentValues = values
        let shouldFlatten = flattenOutput

        guard
            let id = coordinator.start({ [weak self] in
                var finished: PDFFormFillerSavedOutput?
                var failure: String?
                do {
                    let worker = Task.detached(priority: .userInitiated) { () -> PDFFormFillerSavedOutput in
                        try Task.checkCancellation()
                        let target = Self.resolveOutputDirectory(explicit: explicitDirectory, source: source)
                        do {
                            let fillResult = try PDFFormFiller.fillToUniqueOutput(
                                input: source,
                                outputDirectory: target.directory,
                                values: currentValues,
                                flatten: shouldFlatten
                            )
                            let bytes = Int64(
                                (try? fillResult.outputURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                            return PDFFormFillerSavedOutput(
                                result: fillResult,
                                byteSize: bytes,
                                temporaryDirectory: target.temporaryDirectory
                            )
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
                self.saveResult = finished
                self.errorMessage = failure
                self.isSaving = false
                if let finished {
                    self.recentOutputs?.record(
                        toolID: DocumentTool().id,
                        actionTitle: PDFAction.fillForm.serviceTitle,
                        outputs: [finished.result.outputURL],
                        inputCount: 1
                    )
                }
                self.saveTaskID = nil
            })
        else {
            isSaving = false
            errorMessage = "The app is closing."
            return
        }
        saveTaskID = id
    }

    func cancelSave() {
        if let saveTaskID {
            coordinator.cancel(saveTaskID)
        }
    }

    func dismissResult() {
        guard !isSaving else { return }
        clearTemporaryOutput()
        saveResult = nil
    }

    func cancelAndCleanUp() {
        loadTask?.cancel()
        loadTask = nil
        cancelSave()
        clearTemporaryOutput()
        saveResult = nil
    }

    func resetForReentry() {
        loadTask?.cancel()
        loadTask = nil
        cancelSave()
        if let dir = saveResult?.temporaryDirectory, recentOutputs?.containsAnyFile(in: dir) != true {
            Task.detached(priority: .utility) {
                try? FileManager.default.removeItem(at: dir)
            }
        }
        saveResult = nil
        sourceURL = nil
        sourceByteSize = 0
        pageCount = 0
        fields = []
        values = [:]
        searchQuery = ""
        flattenOutput = false
        isLoading = false
        isSaving = false
        errorMessage = nil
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
            path: "PDFFormFiller-\(UUID().uuidString)", directoryHint: .isDirectory)
        return (tempDir, tempDir)
    }

    private func clearTemporaryOutput() {
        if let tempDir = saveResult?.temporaryDirectory {
            Task.detached(priority: .utility) {
                try? FileManager.default.removeItem(at: tempDir)
            }
        }
    }
}

/// Cross-platform offline PDF AcroForm filler screen with grouped page sections, search, flattening, and atomic export.
public struct PDFFormFillerView: View {
    private let model: PDFFormFillerViewModel
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @State private var isImporting = false
    @State private var isExportingCopy = false
    @State private var isDropTargeted = false
    @State private var previewURL: URL?

    public init(workspace: PDFWorkspace) {
        self.model = workspace.formFillerModel
    }

    public var body: some View {
        Group {
            if model.sourceURL == nil {
                emptyState
            } else {
                formBody
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(PDFAction.fillForm.color)
        .safeAreaBar(edge: .bottom) {
            if model.sourceURL != nil && !model.fields.isEmpty {
                bottomBar
                    .padding(.horizontal)
                    .padding(.vertical, 12)
            }
        }
        .overlay { dropHighlight }
        .dropDestination(for: URL.self) { urls, _ in
            guard let pdf = urls.first(where: { $0.pathExtension.lowercased() == "pdf" }) else { return false }
            model.loadPDF(pdf)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .navigationTitle(PDFAction.fillForm.title)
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
            document: PDFCopyDocument(url: model.saveResult?.result.outputURL),
            contentType: .pdf,
            defaultFilename: model.saveResult?.result.outputURL.deletingPathExtension().lastPathComponent
        ) { result in
            switch result {
            case .success:
                StudioHaptics.success()
                studioToast?.show(
                    "Saved filled PDF",
                    systemImage: "checkmark.circle.fill",
                    tint: .green
                )
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    model.errorMessage = "The copy could not be saved: \(error.localizedDescription)"
                }
            }
        }
        .quickLookPreview($previewURL)
        .onChange(of: model.saveResult) { _, newValue in
            guard newValue != nil else { return }
            StudioHaptics.success()
            studioToast?.show(
                "Saved filled PDF",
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
                    title: PDFAction.fillForm.emptyTitle,
                    subtitle: PDFAction.fillForm.emptyDetail,
                    systemImage: PDFAction.fillForm.systemImage,
                    tint: PDFAction.fillForm.color,
                    badges: ["AcroForm", "Text", "Checkbox", "Flatten"],
                    primaryButtonTitle: "Choose PDF…",
                    isTargeted: isDropTargeted,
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

    @ViewBuilder private var dropHighlight: some View {
        if isDropTargeted && model.sourceURL != nil {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(PDFAction.fillForm.color, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                .background(PDFAction.fillForm.color.opacity(0.08), in: .rect(cornerRadius: 14))
                .padding(8)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    // MARK: Form Body

    @ViewBuilder private var formBody: some View {
        if model.isLoading {
            VStack(spacing: 12) {
                ProgressView("Inspecting form fields…")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.fields.isEmpty {
            noFieldsEmptyState
        } else {
            fieldsForm
        }
    }

    private var noFieldsEmptyState: some View {
        VStack(spacing: 16) {
            fileHeader
                .padding(.horizontal)
                .padding(.top)
            if let errorMessage = model.errorMessage {
                PDFNoticeBanner(notice: PDFNotice(kind: .failure, text: errorMessage))
                    .padding(.horizontal)
            }
            Spacer()
            ContentUnavailableView {
                Label("No Interactive Form Fields", systemImage: "doc.text.magnifyingglass")
            } description: {
                Text(
                    "This PDF has no interactive AcroForm fields — try Sign & Stamp to place text or signatures "
                        + "instead."
                )
            } actions: {
                Button("Choose Another…") { isImporting = true }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut("o")
            }
            Spacer()
        }
        .accessibilityIdentifier("pdf.formFiller.noFields")
    }

    private var fieldsForm: some View {
        @Bindable var bindableModel = model
        return Form {
            Section {
                fileHeader
            }

            if let errorMessage = model.errorMessage {
                Section {
                    PDFNoticeBanner(notice: PDFNotice(kind: .failure, text: errorMessage))
                }
                .listRowBackground(Color.clear)
                .listRowInsets(.init())
            }

            if model.showsSearchBar {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("Filter fields…", text: $bindableModel.searchQuery)
                            .textFieldStyle(.plain)
                            .accessibilityIdentifier("pdf.formFiller.search")
                        if !model.searchQuery.isEmpty {
                            Button {
                                model.searchQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Clear filter")
                        }
                    }
                }
            }

            let groups = model.filteredPageGroups
            if groups.isEmpty {
                Section {
                    VStack(spacing: 8) {
                        Text("No form fields match “\(model.searchQuery)”.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button("Clear Filter") { model.searchQuery = "" }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
            } else {
                ForEach(groups) { group in
                    Section(group.title) {
                        ForEach(group.fields) { field in
                            fieldRow(for: field)
                        }
                    }
                }
            }

            Section {
                Toggle("Flatten into non-editable copy", isOn: $bindableModel.flattenOutput)
                    .disabled(model.isSaving)
                    .accessibilityIdentifier("pdf.formFiller.flatten")
            } header: {
                Text("Output")
            } footer: {
                Text(
                    "Flattening permanently bakes your entries into static pages with no editable fields left behind. "
                        + "Your original PDF is never modified."
                )
            }
        }
        .formStyle(.grouped)
        .disabled(model.isSaving)
    }

    private var fileHeader: some View {
        HStack(spacing: 12) {
            Image(systemName: PDFAction.fillForm.systemImage)
                .font(.title2)
                .foregroundStyle(PDFAction.fillForm.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.sourceURL?.lastPathComponent ?? "")
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                let fieldWord = model.fields.count == 1 ? "field" : "fields"
                let detail = pdfDetail(
                    pageCount: model.pageCount > 0 ? model.pageCount : nil,
                    byteSize: model.sourceByteSize
                )
                Text("\(model.fields.count) \(fieldWord) · \(detail)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 8)
            Button("Choose Another…") { isImporting = true }
                .keyboardShortcut("o")
                .disabled(model.isSaving)
        }
    }

    // MARK: Field Rows

    @ViewBuilder
    private func fieldRow(for field: PDFFormField) -> some View {
        switch field.kind {
        case .text(let isMultiline):
            if isMultiline {
                VStack(alignment: .leading, spacing: 6) {
                    fieldHeaderLabel(for: field)
                    TextEditor(text: textBinding(for: field))
                        .frame(minHeight: 72)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .background(.quaternary.opacity(0.25), in: .rect(cornerRadius: 8))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(.quaternary, lineWidth: 1)
                        }
                        .disabled(field.isReadOnly || model.isSaving)
                }
                .padding(.vertical, 2)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    fieldHeaderLabel(for: field)
                    TextField(field.displayLabel, text: textBinding(for: field), prompt: Text("Enter value"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .disabled(field.isReadOnly || model.isSaving)
                }
                .padding(.vertical, 2)
            }

        case .checkbox:
            HStack {
                Toggle(field.displayLabel, isOn: boolBinding(for: field))
                    .disabled(field.isReadOnly || model.isSaving)
                if field.isReadOnly {
                    readOnlyBadge
                }
            }

        case .choice(let options):
            if options.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    fieldHeaderLabel(for: field)
                    TextField(field.displayLabel, text: choiceBinding(for: field), prompt: Text("Enter choice"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .disabled(field.isReadOnly || model.isSaving)
                }
                .padding(.vertical, 2)
            } else {
                let current = model.choiceValue(for: field)
                let pickerItems = deduplicatedChoices(options: options, current: current)
                HStack(spacing: 8) {
                    Picker(field.displayLabel, selection: choiceBinding(for: field)) {
                        if !pickerItems.contains("") {
                            Text("Not Selected").tag("")
                        }
                        ForEach(pickerItems, id: \.self) { option in
                            Text(option).tag(option)
                        }
                    }
                    .disabled(field.isReadOnly || model.isSaving)
                    if field.isReadOnly {
                        readOnlyBadge
                    }
                }
            }
        }
    }

    private func fieldHeaderLabel(for field: PDFFormField) -> some View {
        HStack(spacing: 6) {
            Text(field.displayLabel)
                .font(.subheadline)
                .foregroundStyle(field.isReadOnly ? .secondary : .primary)
            if field.isReadOnly {
                readOnlyBadge
            }
        }
    }

    private var readOnlyBadge: some View {
        Text("Read-only")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.quaternary.opacity(0.6), in: .capsule)
    }

    private func deduplicatedChoices(options: [String], current: String) -> [String] {
        var seen: Set<String> = []
        var ordered: [String] = []
        for option in options where seen.insert(option).inserted {
            ordered.append(option)
        }
        if !current.isEmpty, seen.insert(current).inserted {
            ordered.append(current)
        }
        return ordered
    }

    private func textBinding(for field: PDFFormField) -> Binding<String> {
        Binding(
            get: { model.textValue(for: field) },
            set: { model.setValue(.text($0), for: field) }
        )
    }

    private func boolBinding(for field: PDFFormField) -> Binding<Bool> {
        Binding(
            get: { model.boolValue(for: field) },
            set: { model.setValue(.checked($0), for: field) }
        )
    }

    private func choiceBinding(for field: PDFFormField) -> Binding<String> {
        Binding(
            get: { model.choiceValue(for: field) },
            set: { model.setValue(.choice($0), for: field) }
        )
    }

    // MARK: Bottom Bar

    @ViewBuilder private var bottomBar: some View {
        if model.isSaving {
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                Text(model.flattenOutput ? "Flattening filled PDF…" : "Saving filled PDF…")
                    .font(.subheadline)
                Spacer()
                Button("Cancel") { model.cancelSave() }
                    .keyboardShortcut(.cancelAction)
            }
            .accessibilityIdentifier("pdf.formFiller.progress")
        } else if let saved = model.saveResult {
            savedResultBar(saved)
        } else {
            primaryActionBar
        }
    }

    private var primaryActionBar: some View {
        let fieldWord = model.fields.count == 1 ? "field" : "fields"
        let statusText =
            model.hasChanges
            ? "\(model.fields.count) \(fieldWord) · edited"
            : "\(model.fields.count) \(fieldWord) ready"

        return Group {
            #if os(macOS)
                HStack(spacing: 12) {
                    Text(statusText)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer()
                    Button("Reset Values", systemImage: "arrow.uturn.backward") {
                        model.resetValues()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(!model.hasChanges || model.isSaving)
                    .accessibilityIdentifier("pdf.formFiller.reset")

                    Button("Save Filled PDF…") {
                        model.saveFilledPDF()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!model.canSave)
                    .accessibilityIdentifier("pdf.formFiller.save")
                }
            #else
                VStack(spacing: 8) {
                    Text(statusText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    HStack(spacing: 10) {
                        Button {
                            model.resetValues()
                        } label: {
                            Text("Reset Values").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .disabled(!model.hasChanges || model.isSaving)
                        .accessibilityIdentifier("pdf.formFiller.reset")

                        Button {
                            model.saveFilledPDF()
                        } label: {
                            Text("Save Filled PDF…").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(!model.canSave)
                        .accessibilityIdentifier("pdf.formFiller.save")
                    }
                }
            #endif
        }
    }

    private func savedResultBar(_ saved: PDFFormFillerSavedOutput) -> some View {
        let infoText = pdfDetail(pageCount: saved.result.pageCount, byteSize: saved.byteSize)
        let summary =
            saved.result.flattened
            ? "Flattened copy saved. The original is unchanged."
            : "Filled PDF saved. The original is unchanged."

        return StudioResultBar(
            title: saved.result.outputURL.lastPathComponent,
            subtitle: "\(summary) · \(infoText)",
            tint: .green
        ) {
            #if os(macOS)
                Button("Reveal in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([saved.result.outputURL])
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                ShareLink(item: saved.result.outputURL) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Quick Look", systemImage: "eye") {
                    previewURL = saved.result.outputURL
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Dismiss") {
                    model.dismissResult()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            #else
                ShareLink(item: saved.result.outputURL) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("Save…", systemImage: "square.and.arrow.down") {
                    isExportingCopy = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Quick Look", systemImage: "eye") {
                    previewURL = saved.result.outputURL
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .labelStyle(.iconOnly)

                Button("Done") {
                    model.dismissResult()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            #endif
        }
        .accessibilityIdentifier("pdf.formFiller.result")
    }
}
