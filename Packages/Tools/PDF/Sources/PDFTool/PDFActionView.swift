import AppCore
import Foundation
import MediaEngine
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
        if action == .organize {
            PDFPageOrganizerView(workspace: workspace)
        } else if action == .compare {
            PDFCompareView(workspace: workspace)
        } else if action == .fillForm {
            PDFFormFillerView(workspace: workspace)
        } else if action == .batchOCR {
            BatchVisionOCRView(workspace: workspace)
        } else if action == .extractTables {
            PDFTableExtractorView(workspace: workspace)
        } else if action == .outlineEditor {
            PDFOutlineEditorView(workspace: workspace)
        } else if action == .pageLayout {
            PDFPageLayoutStudioView(workspace: workspace)
        } else {
            PDFActionContent(model: workspace.model(for: action))
        }
    }
}

struct PDFActionContent: View {
    @Bindable var model: PDFToolModel
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @State private var isImporting = false
    @State private var isExporting = false
    @State private var isExportingFolder = false
    @State private var isTargeted = false
    @State private var replacement: PDFDocumentItem?
    @State private var isConfirmingReplacement = false
    @State private var didCopyText = false

    private var isEmpty: Bool {
        let noInputs: Bool
        switch model.action {
        case .imagesToPDF: noInputs = model.imageInputs.isEmpty
        case .docToPDF: noInputs = model.docInputURL == nil
        default: noInputs = model.documents.isEmpty
        }
        return noInputs && model.result == nil
    }

    var body: some View {
        Group {
            if isEmpty {
                emptyState
            } else {
                content
                    .disabled(model.isWorking)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(model.action.color)
        .safeAreaBar(edge: .bottom) {
            if !isEmpty { bottomBar.padding(.horizontal, density.cardPadding).padding(.vertical, 12) }
        }
        .overlay { dropHighlight }
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty, !model.isWorking else { return false }
            if model.result != nil {
                model.prepareForNextRun()
            }
            model.add(urls)
            return true
        } isTargeted: {
            isTargeted = $0
        }
        .navigationTitle(model.action.title)
        #if os(macOS)
            .navigationSubtitle(actionSubtitle)
        #endif
        .toolbar { toolbar }
        .studioFileImporter(
            isPresented: $isImporting,
            allowedContentTypes: allowedImportTypes,
            allowsMultipleSelection: model.action.takesSeveralFiles
        ) {
            switch $0 {
            case .success(let urls):
                if model.result != nil {
                    model.prepareForNextRun()
                }
                model.add(urls)
            case .failure(let failure): model.error = failure.localizedDescription
            }
        }
        .studioFileImporter(
            isPresented: $isExportingFolder,
            allowedContentTypes: [.folder]
        ) { result in
            if case .success(let folder) = result, let files = model.result?.allURLs {
                copyBatchFiles(files, to: folder)
            }
        }
        .fileExporter(
            isPresented: $isExporting, document: PDFCopyDocument(url: model.result?.url), contentType: .pdf,
            defaultFilename: model.result?.url.deletingPathExtension().lastPathComponent
        ) {
            switch $0 {
            case .success:
                StudioHaptics.success()
                studioToast?.show("Saved PDF copy", systemImage: "checkmark.circle.fill", tint: .green)
            case .failure(let failure):
                if (failure as? CocoaError)?.code != .userCancelled {
                    model.error = "The copy could not be saved: \(failure.localizedDescription)"
                }
            }
        }
        .sheet(isPresented: $model.isShowingConsent) {
            PDFConsentSheet(
                startsCopy: model.startsAfterConsent, onContinue: { model.consentContinue() },
                onCancel: { model.consentCancel() })
        }
        .confirmationDialog("Replace Original?", isPresented: $isConfirmingReplacement, titleVisibility: .visible) {
            Button("Replace Original", role: .destructive) {
                if let replacement { model.replaceOriginal(replacement) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let replacement {
                Text("Move \(replacement.name) to Trash or Recently Deleted and put the verified copy in its place?")
            }
        }
        .onChange(of: model.result) { _, newValue in
            didCopyText = false
            guard newValue != nil else { return }
            StudioHaptics.success()
            studioToast?.show(model.action.resultSentence, systemImage: "checkmark.circle.fill", tint: .green)
        }
        .onChange(of: model.replacedOriginal) { _, newValue in
            guard let name = newValue else { return }
            StudioHaptics.success()
            studioToast?.show("Replaced \(name)", systemImage: "checkmark.circle.fill", tint: .green)
        }
    }

    private var actionSubtitle: String {
        switch model.action {
        case .imagesToPDF:
            let count = model.imageInputs.count
            return count == 0 ? "" : (count == 1 ? "1 image" : "\(count) images")
        case .docToPDF:
            return model.docInputURL?.lastPathComponent ?? ""
        default:
            return model.documents.first?.name ?? ""
        }
    }

    private var emptyFormatBadges: [String] {
        switch model.action {
        case .imagesToPDF: ["PNG", "JPEG", "HEIC"]
        case .docToPDF: ["MD", "HTML", "RTF", "TXT"]
        default: ["PDF"]
        }
    }

    // MARK: Empty

    private var emptyState: some View {
        VStack {
            Spacer(minLength: 16)
            VStack(spacing: density.sectionSpacing) {
                StudioHeroDropCanvas(
                    title: model.action.emptyTitle,
                    subtitle: model.action.emptyDetail,
                    systemImage: model.action.systemImage,
                    tint: model.action.color,
                    badges: emptyFormatBadges,
                    primaryButtonTitle: model.action.emptyTitle + "…",
                    isTargeted: isTargeted,
                    onPrimaryAction: { isImporting = true }
                )
                .frame(maxWidth: 620)
                .keyboardShortcut("o")

                if let error = model.error {
                    PDFNoticeBanner(notice: PDFNotice(kind: .failure, text: error))
                        .frame(maxWidth: 620)
                }

                PDFAboutNote(model: model)
            }
            .padding(density.cardPadding)
            Spacer(minLength: 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var dropHighlight: some View {
        if isTargeted && !isEmpty {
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
        case .docToPDF: docToPDFForm
        case .watermark: watermarkForm
        case .pageNumbers: pageNumbersForm
        case .sign: signForm
        case .redact: redactForm
        case .compare, .fillForm, .batchOCR, .extractTables, .outlineEditor, .pageLayout: EmptyView()
        }
    }

    private var allowedImportTypes: [UTType] {
        switch model.action {
        case .imagesToPDF:
            return [.image]
        case .docToPDF:
            var types: [UTType] = [.plainText, .rtf, .html]
            if let md = UTType(filenameExtension: "md") { types.append(md) }
            return types
        default:
            return [.pdf]
        }
    }

    @ViewBuilder private var noticeRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let notice = model.notice {
                PDFNoticeBanner(notice: notice)
            }
            if model.hasUnsupportedFeatures, !model.documents.contains(where: { $0.info?.isLocked == true }) {
                if model.flattenUnsupportedCopy {
                    HStack {
                        Label(
                            "Interactive forms, links or bookmarks will be flattened into static pages.",
                            systemImage: "square.stack.3d.up.fill"
                        )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        Spacer()
                        Button("Revert") { model.flattenUnsupportedCopy = false }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    .padding(10)
                    .background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 10))
                } else if model.action != .unlock {
                    Button("Flatten Copy to Proceed") {
                        model.flattenUnsupportedCopy = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    @ViewBuilder private var header: some View {
        if let item = model.document { PDFDocumentHeader(model: model, item: item) { isImporting = true } }
    }

    private var passwordForm: some View {
        Form {
            Section { header }
            if model.notice != nil || model.hasUnsupportedFeatures {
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
            if model.notice != nil || model.hasUnsupportedFeatures {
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
            if model.notice != nil || model.hasUnsupportedFeatures {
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
                Picker("Target Size Limit", selection: $model.compressionTargetMB) {
                    Text("No Limit").tag(Double?.none)
                    Text("Under 2 MB").tag(Double?.some(2.0))
                    Text("Under 5 MB").tag(Double?.some(5.0))
                    Text("Under 10 MB").tag(Double?.some(10.0))
                }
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
            if model.notice != nil || model.hasUnsupportedFeatures {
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
                    "Recognizes text on your device with Apple Vision and adds a selectable, searchable text layer "
                        + "without altering page visuals."
                )
            }
            Section { PDFAboutNote(model: model) }.listRowBackground(Color.clear)
        }
        .formStyle(.grouped)
    }

    private var organizeScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: density.sectionSpacing) {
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
            .padding(density.cardPadding)
        }
    }

    private var pageScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: density.sectionSpacing) {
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
            .padding(density.cardPadding)
        }
    }

    // MARK: Bottom bar

    @ViewBuilder private var bottomBar: some View {
        if model.isWorking {
            PDFProgressBar(model: model)
        } else if let result = model.result {
            resultSection(for: result)
        } else {
            primaryBar
        }
    }

    private func resultSection(for result: PDFResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            StudioResultBar(
                title: resultTitle(for: result),
                subtitle: resultSubtitle(for: result),
                tint: .green,
                outputURLs: result.allURLs
            ) {
                resultActions(for: result)
            }

            if let error = model.error {
                Text(error)
                    .foregroundStyle(.red)
                    .font(.footnote)
                    .padding(.horizontal, 4)
            }

            if model.replacedOriginal == nil,
                model.action != .split, model.action != .pdfToImages,
                model.replaceableDocuments.count < model.documents.count
            {
                Text(
                    "Some originals cannot be safely identified for replacement. "
                        + "You can save or share the copy."
                )
                .foregroundStyle(.secondary)
                .font(.footnote)
                .padding(.horizontal, 4)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pdf.result")
    }

    private func resultTitle(for result: PDFResult) -> String {
        if result.extraURLs.count > 1 {
            return "\(result.extraURLs.count) Files Ready"
        }
        return result.url.lastPathComponent
    }

    private func resultSubtitle(for result: PDFResult) -> String {
        var parts: [String] = []
        if let replaced = model.replacedOriginal {
            parts.append("Replaced \(replaced). The original is in Trash or Recently Deleted.")
        } else if model.error == nil {
            parts.append(model.action.resultSentence)
        } else {
            parts.append("Copy ready.")
        }

        if result.extraURLs.count > 1 {
            parts.append(result.byteSize.formatted(.byteCount(style: .file)))
        } else {
            parts.append(pdfDetail(pageCount: result.pageCount, byteSize: result.byteSize))
        }

        if let original = result.originalByteSize, original > 0, result.byteSize < original {
            let percent = Int(((Double(original - result.byteSize) / Double(original)) * 100).rounded())
            let beforeText = original.formatted(.byteCount(style: .file))
            let afterText = result.byteSize.formatted(.byteCount(style: .file))
            parts.append("\(beforeText) → \(afterText) · \(percent)% smaller")
        }

        if let text = result.extractedText {
            let words = text.split(whereSeparator: \.isWhitespace).count
            parts.append(
                words == 0
                    ? "No text recognized in this PDF."
                    : "\(words) \(words == 1 ? "word" : "words") recognized offline"
            )
        }

        return parts.joined(separator: " · ")
    }

    @ViewBuilder private func resultActions(for result: PDFResult) -> some View {
        Button("Save…", systemImage: "square.and.arrow.down") {
            if model.action == .split || model.action == .pdfToImages {
                isExportingFolder = true
            } else {
                isExporting = true
            }
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .keyboardShortcut(.return, modifiers: .command)

        if let text = result.extractedText, !text.isEmpty {
            Button(
                didCopyText ? "Copied" : "Copy Text",
                systemImage: didCopyText ? "checkmark" : "doc.on.clipboard"
            ) {
                SystemPasteboard().copy(text: text)
                didCopyText = true
                StudioHaptics.selection()
                studioToast?.show("Copied OCR text", systemImage: "doc.on.doc.fill", tint: .green)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }

        ShareLink(items: result.allURLs) {
            Label("Share", systemImage: "square.and.arrow.up")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)

        if result.extraURLs.count <= 1, !model.replaceableDocuments.isEmpty {
            if model.replaceableDocuments.count == 1, let original = model.replaceableDocuments.first {
                Button("Replace Original…", systemImage: "arrow.triangle.2.circlepath") {
                    replacement = original
                    isConfirmingReplacement = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Menu("Replace Original…", systemImage: "arrow.triangle.2.circlepath") {
                    ForEach(model.replaceableDocuments) { original in
                        Button(original.name) {
                            replacement = original
                            isConfirmingReplacement = true
                        }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }

        Button("Run Again", systemImage: "arrow.clockwise") {
            StudioHaptics.selection()
            didCopyText = false
            model.prepareForNextRun()
        }
        .buttonStyle(.bordered)
        .controlSize(.small)

        Button("Start Over", systemImage: "arrow.counterclockwise") {
            StudioHaptics.selection()
            didCopyText = false
            model.startOver()
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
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
            } else if model.result != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button("Start Over", systemImage: "arrow.counterclockwise") {
                        StudioHaptics.selection()
                        didCopyText = false
                        model.prepareForNextRun()
                        model.startOver()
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
            if model.notice != nil || model.hasUnsupportedFeatures {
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
            if model.notice != nil || model.hasUnsupportedFeatures {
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
            if model.notice != nil || model.hasUnsupportedFeatures {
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
            if model.notice != nil || model.hasUnsupportedFeatures {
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
            if model.notice != nil || model.hasUnsupportedFeatures {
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
                    "Pages with matches are rendered flat with opaque black boxes and verified to guarantee hidden "
                        + "text cannot be selected or copied."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Section { PDFAboutNote(model: model) }.listRowBackground(Color.clear)
        }
        .formStyle(.grouped)
    }

    private var docToPDFForm: some View {
        Form {
            if let docURL = model.docInputURL {
                Section("Selected Document") {
                    HStack {
                        Label(docURL.lastPathComponent, systemImage: "doc.text.fill")
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("Choose Another…") { isImporting = true }
                    }
                }
            }
            Section("Page Sizing") {
                Picker("Paper Size", selection: $model.docPageSize) {
                    Text("US Letter").tag(PDFImagePageSize.letter)
                    Text("A4").tag(PDFImagePageSize.a4)
                }
                .pickerStyle(.segmented)
            }
            Section { PDFAboutNote(model: model) }.listRowBackground(Color.clear)
        }
        .formStyle(.grouped)
    }

    private var pageNumbersForm: some View {
        Form {
            Section { header }
            if model.notice != nil || model.hasUnsupportedFeatures {
                Section { noticeRow }.listRowBackground(Color.clear).listRowInsets(.init())
            }
            Section("Numbering Format") {
                Picker("Style", selection: $model.pageNumberStyle) {
                    ForEach(PDFPageNumberStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                if model.pageNumberStyle == .bates {
                    TextField("Bates Prefix", text: $model.pageNumberBatesPrefix)
                }
                Stepper("Start at: \(model.pageNumberStart)", value: $model.pageNumberStart, in: 0...99_999)
            }
            Section("Placement & Style") {
                Picker("Position", selection: $model.pageNumberPosition) {
                    ForEach(PDFPageNumberPosition.allCases) { pos in
                        Text(pos.title).tag(pos)
                    }
                }
                Picker("Ink Color", selection: $model.pageNumberColor) {
                    ForEach(PDFWatermarkColor.allCases) { color in
                        Text(color.title).tag(color)
                    }
                }
            }
            Section { PDFAboutNote(model: model) }.listRowBackground(Color.clear)
        }
        .formStyle(.grouped)
    }

    private var signForm: some View {
        Form {
            Section { header }
            if model.notice != nil || model.hasUnsupportedFeatures {
                Section { noticeRow }.listRowBackground(Color.clear).listRowInsets(.init())
            }
            Section("Draw Signature") {
                PDFSignaturePad(strokes: $model.signStrokes)
                    .frame(height: 130)
                HStack {
                    Button("Clear Drawing") { model.clearSignatureCanvas() }
                        .disabled(model.signStrokes.isEmpty)
                    Spacer()
                    Button("Save Locally") {
                        model.saveLocalSignature()
                        StudioHaptics.success()
                        studioToast?.show(
                            "Saved signature locally",
                            systemImage: "signature",
                            tint: model.action.color
                        )
                    }
                }
            }
            Section("Or Type Signature & Details") {
                TextField("Typed Name (used when drawing is empty)", text: $model.signTypedText)
                TextField("Optional Initials / Label", text: $model.signStampLabel)
                Toggle("Include Today’s Date", isOn: $model.signIncludeDate)
            }
            Section("Placement") {
                Picker("Pages", selection: $model.signPageScope) {
                    ForEach(PDFStampPageScope.allCases) { scope in
                        Text(scope.title).tag(scope)
                    }
                }
                .pickerStyle(.segmented)
                Picker("Corner", selection: $model.signPlacement) {
                    ForEach(PDFStampPlacement.allCases) { place in
                        Text(place.title).tag(place)
                    }
                }
                HStack {
                    Text("Size")
                    Slider(value: $model.signScale, in: 0.6...1.6, step: 0.1)
                }
            }
            Section {
                Text("Signatures are flattened into static PDF graphics and saved only on this device.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section { PDFAboutNote(model: model) }.listRowBackground(Color.clear)
        }
        .formStyle(.grouped)
    }

    private func copyBatchFiles(_ files: [URL], to folder: URL) {
        Task {
            do {
                let saved = try await PDFBatchFileExporter.copyFiles(files, to: folder)
                let fileWord = saved.count == 1 ? "file" : "files"
                StudioHaptics.success()
                studioToast?.show(
                    "Saved \(saved.count) \(fileWord) to \(folder.lastPathComponent)",
                    systemImage: "checkmark.circle.fill",
                    tint: .green
                )
            } catch is CancellationError {
                return
            } catch {
                model.error = "Could not save all files: \(error.localizedDescription)"
            }
        }
    }
}

/// Copies finished PDF batch outputs into a user-selected folder off `@MainActor` using hidden sibling partials and
/// `AtomicOutput.moveWithoutReplacing`, so existing files are never overwritten and partial copies are never exposed.
enum PDFBatchFileExporter: Sendable {
    private static let maxCollisionAttempts = 10_000

    @concurrent
    static func copyFiles(_ files: [URL], to folder: URL) async throws -> [URL] {
        try Task.checkCancellation()
        let folderAccessed = folder.startAccessingSecurityScopedResource()
        defer { if folderAccessed { folder.stopAccessingSecurityScopedResource() } }

        var written: [URL] = []
        written.reserveCapacity(files.count)
        for file in files {
            try Task.checkCancellation()
            let saved = try copyOneFileAtomically(file, to: folder)
            written.append(saved)
        }
        return written
    }

    private static func copyOneFileAtomically(_ file: URL, to folder: URL) throws -> URL {
        let fileAccessed = file.startAccessingSecurityScopedResource()
        defer { if fileAccessed { file.stopAccessingSecurityScopedResource() } }

        let fileName = file.lastPathComponent
        let stem = file.deletingPathExtension().lastPathComponent
        let ext = file.pathExtension
        let partialURL = folder.appending(path: ".\(fileName).partial-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: partialURL) }

        try FileManager.default.copyItem(at: file, to: partialURL)

        for suffix in 1...maxCollisionAttempts {
            try Task.checkCancellation()
            let candidateName: String
            if suffix == 1 {
                candidateName = fileName
            } else if ext.isEmpty {
                candidateName = "\(stem)-\(suffix)"
            } else {
                candidateName = "\(stem)-\(suffix).\(ext)"
            }
            let candidateURL = folder.appending(path: candidateName)
            do {
                try AtomicOutput.moveWithoutReplacing(partialURL, to: candidateURL)
                return candidateURL
            } catch let error as POSIXError where error.code == .EEXIST {
                continue
            }
        }
        throw POSIXError(.EEXIST)
    }
}
