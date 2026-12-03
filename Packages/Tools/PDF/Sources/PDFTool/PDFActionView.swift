import AppCore
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// One action's screen: an empty prompt, then the chosen file with the action's own controls, a bottom bar with the
/// one prominent button, and a result card when a copy is ready.
public struct PDFActionView: View {
    private let workspace: PDFWorkspace
    private let action: PDFAction

    public init(workspace: PDFWorkspace, action: PDFAction) {
        self.workspace = workspace
        self.action = action
    }

    public var body: some View {
        PDFActionContent(model: workspace.model(for: action))
    }
}

struct PDFActionContent: View {
    @Bindable var model: PDFToolModel
    @State private var isImporting = false
    @State private var isExporting = false
    @State private var isExportingFolder = false
    @State private var isTargeted = false
    @State private var previewURL: URL?

    private var isEmpty: Bool {
        let noInputs = model.action == .imagesToPDF ? model.imageInputs.isEmpty : model.documents.isEmpty
        return noInputs && model.result == nil
    }

    var body: some View {
        Group {
            if isEmpty {
                emptyState
            } else {
                content
                    .disabled(model.isWorking || model.result != nil)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(model.action.color)
        .safeAreaBar(edge: .bottom) {
            if !isEmpty { bottomBar.padding(.horizontal).padding(.vertical, 12) }
        }
        .overlay { dropHighlight }
        .dropDestination(for: URL.self) { urls, _ in
            model.add(urls)
            return !urls.isEmpty
        } isTargeted: {
            isTargeted = $0
        }
        .navigationTitle(model.action.title)
        #if os(macOS)
            .navigationSubtitle(model.documents.first?.name ?? "")
        #endif
        .toolbar { toolbar }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: model.action == .imagesToPDF ? [.image] : [.pdf],
            allowsMultipleSelection: model.action.takesSeveralFiles
        ) {
            switch $0 {
            case .success(let urls): model.add(urls)
            case .failure(let failure): model.error = failure.localizedDescription
            }
        }
        .fileImporter(
            isPresented: $isExportingFolder,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let folders) = result, let folder = folders.first,
                let files = model.result?.allURLs
            {
                copyBatchFiles(files, to: folder)
            }
        }
        .fileExporter(
            isPresented: $isExporting, document: PDFCopyDocument(url: model.result?.url), contentType: .pdf,
            defaultFilename: model.result?.url.deletingPathExtension().lastPathComponent
        ) {
            if case .failure(let failure) = $0, (failure as? CocoaError)?.code != .userCancelled {
                model.error = "The copy could not be saved: \(failure.localizedDescription)"
            }
        }
        .quickLookPreview($previewURL)
        .sheet(isPresented: $model.isShowingConsent) {
            PDFConsentSheet(
                startsCopy: model.startsAfterConsent, onContinue: { model.consentContinue() },
                onCancel: { model.consentCancel() })
        }
    }

    // MARK: Empty

    private var emptyState: some View {
        ContentUnavailableView {
            Label {
                Text(model.action.emptyTitle)
            } icon: {
                Image(systemName: model.action.systemImage)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(model.action.color)
            }
        } description: {
            VStack(spacing: 8) {
                Text(model.action.emptyDetail)
                #if os(macOS)
                    Text("You can also drop PDFs here.").font(.footnote)
                #endif
            }
        } actions: {
            Button("Choose…") { isImporting = true }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut("o")
            if let error = model.error { PDFNoticeBanner(notice: PDFNotice(kind: .failure, text: error)) }
            PDFAboutNote(model: model)
        }
    }

    @ViewBuilder private var dropHighlight: some View {
        if isTargeted {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(model.action.color, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                .background(model.action.color.opacity(0.08), in: .rect(cornerRadius: 14))
                .padding(8)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        switch model.action {
        case .lock, .unlock: passwordForm
        case .merge: mergeList
        case .extract, .rotate: pageScroll
        case .compress: compressForm
        case .ocr: ocrForm
        case .organize: organizeScroll
        case .split: splitForm
        case .imagesToPDF: imagesToPDFList
        case .pdfToImages: pdfToImagesForm
        case .watermark: watermarkForm
        case .redact: redactForm
        }
    }

    @ViewBuilder private var noticeRow: some View {
        if let notice = model.notice { PDFNoticeBanner(notice: notice) }
    }

    @ViewBuilder private var header: some View {
        if let item = model.document { PDFDocumentHeader(model: model, item: item) { isImporting = true } }
    }

    private var passwordForm: some View {
        Form {
            Section { header }
            if model.notice != nil {
                Section { noticeRow }.listRowBackground(Color.clear).listRowInsets(.init())
            }
            Section {
                if model.action == .lock {
                    SecureField("New Password", text: $model.password)
                    HStack {
                        SecureField("Confirm", text: $model.confirmation)
                        if !model.confirmation.isEmpty {
                            Image(
                                systemName: model.passwordsMatch
                                    ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                            )
                            .foregroundStyle(model.passwordsMatch ? .green : .orange)
                            .accessibilityLabel(model.passwordsMatch ? "Passwords match" : "Passwords don’t match")
                        }
                    }
                } else {
                    HStack {
                        SecureField("Password", text: $model.password)
                        passwordStatus
                    }
                }
            } footer: {
                if model.action == .lock {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Use 1–32 printable ASCII characters (letters, numbers and common symbols).")
                        if !model.password.isEmpty, !model.passwordIsAllowed {
                            Label(
                                "This password has characters a PDF can’t store.",
                                systemImage: "exclamationmark.triangle.fill"
                            )
                            .foregroundStyle(.orange)
                        }
                    }
                } else {
                    Text("Enter the password that opens this PDF. It is used once and never saved.")
                }
            }
            Section { PDFAboutNote(model: model) }.listRowBackground(Color.clear)
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private var passwordStatus: some View {
        switch model.passwordCheck {
        case .idle: EmptyView()
        case .checking: ProgressView().controlSize(.small)
        case .accepted:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Password accepted")
        case .rejected:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                .accessibilityLabel("This password doesn’t unlock the PDF")
        }
    }

    private var mergeList: some View {
        List {
            if model.notice != nil {
                noticeRow.listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            Section {
                ForEach(model.documents) { item in
                    PDFMergeRow(model: model, item: item)
                        .contextMenu { Button("Remove", role: .destructive) { model.remove(item) } }
                        .swipeActions { Button("Remove", role: .destructive) { model.remove(item) } }
                }
                .onMove { model.move(from: $0, to: $1) }
                .onDelete { model.remove(at: $0) }
            } header: {
                Text("\(model.documents.count) \(model.documents.count == 1 ? "PDF" : "PDFs"), in this order")
            } footer: {
                Text("The merged copy uses the document details of the first PDF.")
            }
            Section {
                Button("Add…", systemImage: "plus") { isImporting = true }
                    .keyboardShortcut("o")
                PDFAboutNote(model: model)
            }
        }
        #if os(iOS)
            .environment(\.editMode, .constant(.active))
        #endif
    }

    private var compressForm: some View {
        Form {
            Section { header }
            if model.notice != nil {
                Section { noticeRow }.listRowBackground(Color.clear).listRowInsets(.init())
            }
            Section {
                Picker("Quality", selection: $model.compressionPreset) {
                    ForEach(PDFCompressionPreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .pickerStyle(.segmented)
                Text(model.compressionPreset.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Toggle("Keep Existing Searchable Text", isOn: $model.keepSearchableText)
            } header: {
                Text("Compression")
            } footer: {
                Text("Downsamples embedded images and pages offline. If a PDF is already smaller, no copy is written.")
            }
            Section { PDFAboutNote(model: model) }.listRowBackground(Color.clear)
        }
        .formStyle(.grouped)
    }

    private var ocrForm: some View {
        Form {
            Section { header }
            if model.notice != nil {
                Section { noticeRow }.listRowBackground(Color.clear).listRowInsets(.init())
            }
            Section {
                Picker("Recognition", selection: $model.ocrAccuracy) {
                    ForEach(PDFOCRAccuracy.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                Text(model.ocrAccuracy.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Text Recognition")
            } footer: {
                Text(
                    "Recognizes text on your device with Apple Vision and adds a selectable, searchable text layer without altering page visuals."
                )
            }
            Section { PDFAboutNote(model: model) }.listRowBackground(Color.clear)
        }
        .formStyle(.grouped)
    }

    private var organizeScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                noticeRow
                #if !os(macOS)
                    if model.document?.info?.isUsable == true {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack { PDFOrganizeButtons(model: model) }
                                .buttonStyle(.bordered)
                        }
                    }
                #endif
                if let item = model.document, item.info?.isUsable == true {
                    PDFOrganizeGrid(model: model, item: item)
                } else if model.isReading {
                    ProgressView("Reading the PDF…").frame(maxWidth: .infinity).padding(.top, 40)
                }
                PDFAboutNote(model: model)
            }
            .padding()
        }
    }

    private var pageScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                noticeRow
                #if !os(macOS)
                    if model.action == .rotate, model.document?.info?.isUsable == true {
                        HStack { PDFRotateButtons(model: model) }
                            .buttonStyle(.bordered)
                    }
                #endif
                if let item = model.document, item.info?.isUsable == true {
                    PDFPageGrid(model: model, item: item)
                } else if model.isReading {
                    ProgressView("Reading the PDF…").frame(maxWidth: .infinity).padding(.top, 40)
                }
                PDFAboutNote(model: model)
            }
            .padding()
        }
    }

    // MARK: Bottom bar

    @ViewBuilder private var bottomBar: some View {
        if model.isWorking {
            PDFProgressBar(model: model)
        } else if let result = model.result {
            PDFResultCard(
                model: model, result: result,
                save: {
                    if model.action == .split || model.action == .pdfToImages {
                        isExportingFolder = true
                    } else {
                        isExporting = true
                    }
                },
                preview: { previewURL = result.url })
        } else {
            primaryBar
        }
    }

    private var selectionText: String? {
        if model.action == .organize, model.pageCount > 0 {
            var parts = ["\(model.keptOrganizedCount) of \(model.pageCount) pages kept"]
            if model.turnedOrganizedCount > 0 {
                parts.append("\(model.turnedOrganizedCount) turned")
            }
            if !model.organizedSelection.isEmpty {
                parts.append("\(model.organizedSelection.count) selected")
            }
            return parts.joined(separator: " · ")
        }
        guard model.action.usesPages, model.pageCount > 0 else { return nil }
        let base = "\(model.selection.count) of \(model.pageCount) pages selected"
        if model.action == .rotate, !model.turns.isEmpty { return base + " · \(model.turns.count) turned" }
        return base
    }

    private var primaryBar: some View {
        #if os(macOS)
            HStack {
                if let selectionText { Text(selectionText).foregroundStyle(.secondary).monospacedDigit() }
                Spacer()
                primaryButton
            }
        #else
            VStack(spacing: 8) {
                if let selectionText { Text(selectionText).font(.footnote).foregroundStyle(.secondary) }
                primaryButton
            }
        #endif
    }

    private var primaryButton: some View {
        Button {
            model.start()
        } label: {
            #if os(macOS)
                Text(model.primaryTitle)
            #else
                Text(model.primaryTitle).frame(maxWidth: .infinity)
            #endif
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .keyboardShortcut(.return, modifiers: .command)
        .disabled(!model.canStart)
        .accessibilityIdentifier("pdf.primary")
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        #if os(macOS)
            if model.action.usesPages, model.pageCount > 0, model.result == nil {
                ToolbarItem {
                    Button("Select All", systemImage: "checkmark.circle") { model.selectAll() }
                        .keyboardShortcut("a")
                        .disabled(model.isWorking)
                }
                ToolbarItem {
                    Button("Invert Selection", systemImage: "circle.lefthalf.filled") { model.invertSelection() }
                        .disabled(model.isWorking)
                }
                ToolbarItem {
                    Menu("Select Pages", systemImage: "checklist") {
                        Button("Select Odd Pages") { model.selectAlternating(odd: true) }
                        Button("Select Even Pages") { model.selectAlternating(odd: false) }
                        Button("Select None") { model.selectNone() }
                    }
                    .disabled(model.isWorking)
                }
                if model.action == .rotate {
                    ToolbarItemGroup { PDFRotateButtons(model: model) }
                }
            } else if model.action == .organize, model.pageCount > 0, model.result == nil {
                ToolbarItem {
                    Button("Select All", systemImage: "checkmark.circle") { model.selectAllOrganized() }
                        .keyboardShortcut("a")
                        .disabled(model.isWorking)
                }
                ToolbarItemGroup { PDFOrganizeButtons(model: model) }
            }
        #else
            if model.action.usesPages, model.pageCount > 0, model.result == nil {
                ToolbarItem(placement: .primaryAction) {
                    Menu("Select", systemImage: "checkmark.circle") {
                        Button("Select All") { model.selectAll() }
                        Button("Select None") { model.selectNone() }
                        Button("Invert Selection") { model.invertSelection() }
                        Button("Select Odd Pages") { model.selectAlternating(odd: true) }
                        Button("Select Even Pages") { model.selectAlternating(odd: false) }
                    }
                    .disabled(model.isWorking)
                }
            } else if model.action == .organize, model.pageCount > 0, model.result == nil {
                ToolbarItem(placement: .primaryAction) {
                    Menu("Pages", systemImage: "ellipsis.circle") {
                        Button("Select All") { model.selectAllOrganized() }
                        Button("Select None") { model.selectNoOrganized() }
                        Divider()
                        Button("Reverse Order") { model.reverseOrganizedOrder() }
                        Button("Restore All") { model.restoreAllOrganized() }
                            .disabled(!model.hasOrganizeChanges)
                    }
                    .disabled(model.isWorking)
                }
            }
        #endif
    }

    // MARK: Workbench Forms

    private var splitForm: some View {
        Form {
            Section { header }
            if model.notice != nil {
                Section { noticeRow }.listRowBackground(Color.clear).listRowInsets(.init())
            }
            Section("Split Method") {
                Picker("Mode", selection: $model.splitEveryPagesMode) {
                    Text("Every N Pages").tag(true)
                    Text("Custom Ranges").tag(false)
                }
                .pickerStyle(.segmented)
                if model.splitEveryPagesMode {
                    Stepper("Pages per file: \(model.splitEveryNPages)", value: $model.splitEveryNPages, in: 1...500)
                } else {
                    TextField("Ranges (e.g. 1-3, 4-5, 6)", text: $model.splitRangesText)
                }
            }
            Section { PDFAboutNote(model: model) }.listRowBackground(Color.clear)
        }
        .formStyle(.grouped)
    }

    private var imagesToPDFList: some View {
        List {
            if model.notice != nil {
                noticeRow.listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            Section {
                ForEach(model.imageInputs, id: \.standardizedFileURL.path) { url in
                    HStack(spacing: 10) {
                        Image(systemName: "photo")
                            .foregroundStyle(.secondary)
                        Text(url.lastPathComponent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .onMove { model.moveImages(from: $0, to: $1) }
                .onDelete { model.removeImage(at: $0) }
            } header: {
                Text("\(model.imageInputs.count) \(model.imageInputs.count == 1 ? "Image" : "Images"), in this order")
            }
            Section("Page Size") {
                Picker("Page Sizing", selection: $model.imagePageSize) {
                    ForEach(PDFImagePageSize.allCases) { size in
                        Text(size.title).tag(size)
                    }
                }
                .pickerStyle(.segmented)
            }
            Section {
                Button("Add Images…", systemImage: "plus") { isImporting = true }
                    .keyboardShortcut("o")
                PDFAboutNote(model: model)
            }
        }
        #if os(iOS)
            .environment(\.editMode, .constant(.active))
        #endif
    }

    private var pdfToImagesForm: some View {
        Form {
            Section { header }
            if model.notice != nil {
                Section { noticeRow }.listRowBackground(Color.clear).listRowInsets(.init())
            }
            Section("Export Settings") {
                Picker("Format", selection: $model.pdfToImageFormat) {
                    ForEach(PDFImageExportFormat.allCases) { fmt in
                        Text(fmt.title).tag(fmt)
                    }
                }
                .pickerStyle(.segmented)
                Picker("Resolution", selection: $model.pdfToImageDPI) {
                    Text("100 DPI (Compact)").tag(100.0)
                    Text("150 DPI (Standard)").tag(150.0)
                    Text("300 DPI (High Detail)").tag(300.0)
                }
            }
            Section { PDFAboutNote(model: model) }.listRowBackground(Color.clear)
        }
        .formStyle(.grouped)
    }

    private var watermarkForm: some View {
        Form {
            Section { header }
            if model.notice != nil {
                Section { noticeRow }.listRowBackground(Color.clear).listRowInsets(.init())
            }
            Section("Watermark") {
                TextField("Watermark Text", text: $model.watermarkText)
                Picker("Ink Color", selection: $model.watermarkColor) {
                    ForEach(PDFWatermarkColor.allCases) { color in
                        Text(color.title).tag(color)
                    }
                }
                HStack {
                    Text("Opacity")
                    Slider(value: $model.watermarkOpacity, in: 0.1...0.8, step: 0.05)
                    Text("\(Int((model.watermarkOpacity * 100).rounded()))%")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            Section { PDFAboutNote(model: model) }.listRowBackground(Color.clear)
        }
        .formStyle(.grouped)
    }

    private var redactForm: some View {
        Form {
            Section { header }
            if model.notice != nil {
                Section { noticeRow }.listRowBackground(Color.clear).listRowInsets(.init())
            }
            Section("Words or Phrases to Redact") {
                TextField(
                    "Comma or line separated (e.g. Account ID, Jane Doe)", text: $model.redactTermsText, axis: .vertical
                )
                .lineLimit(2...5)
                Toggle("Match Case", isOn: $model.redactCaseSensitive)
            }
            Section("Pattern Detectors") {
                Toggle("Redact Email Addresses", isOn: $model.redactEmails)
                Toggle("Redact Phone Numbers", isOn: $model.redactPhones)
            }
            Section {
                Text(
                    "Pages with matches are rendered flat with opaque black boxes and verified to guarantee hidden text cannot be selected or copied."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Section { PDFAboutNote(model: model) }.listRowBackground(Color.clear)
        }
        .formStyle(.grouped)
    }

    private func copyBatchFiles(_ files: [URL], to folder: URL) {
        let accessed = folder.startAccessingSecurityScopedResource()
        defer { if accessed { folder.stopAccessingSecurityScopedResource() } }
        for file in files {
            var dest = folder.appending(path: file.lastPathComponent)
            var counter = 2
            while FileManager.default.fileExists(atPath: dest.path) {
                let stem = file.deletingPathExtension().lastPathComponent
                let ext = file.pathExtension
                dest = folder.appending(path: "\(stem)-\(counter).\(ext)")
                counter += 1
            }
            try? FileManager.default.copyItem(at: file, to: dest)
        }
    }
}
