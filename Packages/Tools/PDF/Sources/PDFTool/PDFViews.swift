import AppCore
import SwiftUI
import UniformTypeIdentifiers

public struct DocumentTool: Tool {
    public init() {}
    public let id = "pdf"
    public let title = "PDF"
    public let systemImage = "doc.richtext"
    public func accepts(_ input: MediaInput) -> Bool {
        if case .file(let url) = input { return url.pathExtension.lowercased() == "pdf" }
        return false
    }
}

enum PDFCopyPolicy {
    static func canStart(
        inputCount: Int, isMerge: Bool, isWorking: Bool, acknowledged: Bool, hasResult: Bool, pagesReady: Bool = true
    ) -> Bool {
        inputCount >= (isMerge ? 2 : 1) && !isWorking && acknowledged && !hasResult && pagesReady
    }
}

/// A verified copy handed to the system's save panel or Files picker. The copy is read lazily from disk.
struct PDFCopyDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.pdf]
    let url: URL?

    init(url: URL?) { self.url = url }
    init(configuration: ReadConfiguration) throws { url = nil }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        guard let url else { throw CocoaError(.fileNoSuchFile) }
        return try FileWrapper(url: url, options: [])
    }
}

public struct PDFToolView: View {
    @Bindable private var model: PDFToolModel
    @State private var isImporting = false
    @State private var isExporting = false

    public init(model: PDFToolModel) { self.model = model }

    private var actionBinding: Binding<PDFAction> {
        Binding(get: { model.action }, set: { model.select($0) })
    }

    public var body: some View {
        Form {
            Section("Operation") {
                Picker("Action", selection: actionBinding) {
                    ForEach(PDFAction.allCases) { Text($0.rawValue).tag($0) }
                }
                Button(model.action == .merge ? "Choose PDFs" : "Choose PDF") { isImporting = true }
                ForEach(Array(model.files.enumerated()), id: \.offset) { index, url in
                    HStack {
                        Text(url.lastPathComponent).lineLimit(1)
                        Spacer()
                        if model.action == .merge {
                            Button("Move up", systemImage: "arrow.up") { model.moveFile(at: index, by: -1) }
                                .labelStyle(.iconOnly).disabled(index == 0)
                            Button("Move down", systemImage: "arrow.down") { model.moveFile(at: index, by: 1) }
                                .labelStyle(.iconOnly).disabled(index == model.files.count - 1)
                        }
                    }
                }
                if model.action == .protect || model.action == .unlock {
                    SecureField(model.action == .protect ? "New password" : "Owner password", text: $model.password)
                    if model.action == .protect {
                        SecureField("Confirm password", text: $model.confirmation)
                        Text("Use 1–32 printable ASCII characters.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if model.action.usesPageRange {
                    if model.isReadingPages { ProgressView("Reading the PDF…") }
                    if let count = model.pageCount {
                        Text("^[\(count) page](inflect: true)").foregroundStyle(.secondary)
                        Stepper(
                            "First page: \(model.firstPage)",
                            value: Binding(get: { model.firstPage }, set: { model.setFirstPage($0) }),
                            in: 1...max(count, 1))
                        Stepper(
                            "Last page: \(model.lastPage)",
                            value: Binding(get: { model.lastPage }, set: { model.setLastPage($0) }),
                            in: 1...max(count, 1))
                    }
                }
                if model.action == .merge {
                    Text("Choose at least two PDFs. The merged copy uses document details from the first file.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if model.action == .rotate {
                    Picker("Rotate", selection: $model.rotation) {
                        Text("90° clockwise").tag(90)
                        Text("90° counterclockwise").tag(-90)
                        Text("180°").tag(180)
                    }
                }
            }
            .disabled(model.isWorking)
            Section {
                Toggle("I understand the copy may change document features", isOn: $model.acknowledged)
                    .disabled(model.isWorking)
                Text(
                    "PDFs with forms, signatures, comments, links, bookmarks, attachments or scripts are refused, so "
                        + "nothing is lost silently. The creation date may be reset. Originals are kept."
                )
                .font(.caption).foregroundStyle(.secondary)
                Button("Create Copy") { model.start() }
                    .disabled(!model.canStart)
                if model.isWorking {
                    ProgressView("Creating copy…")
                    Button("Cancel") { model.cancel() }
                }
                if let result = model.result {
                    Button("Save…", systemImage: "square.and.arrow.down") { isExporting = true }
                    ShareLink(item: result) { Label("Share Copy", systemImage: "square.and.arrow.up") }
                    Text("Save or share this temporary copy, then discard it to make another. It is removed on quit.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Discard Copy", role: .destructive) { model.discardResult() }
                }
                if let error = model.error { Text(error).foregroundStyle(.red) }
            }
        }
        .formStyle(.grouped)
        #if !os(macOS)
            .navigationTitle("PDF")
        #endif
        .fileImporter(
            isPresented: $isImporting, allowedContentTypes: [.pdf], allowsMultipleSelection: model.action == .merge
        ) {
            switch $0 {
            case .success(let urls): model.choose(urls)
            case .failure(let failure): model.error = failure.localizedDescription
            }
        }
        .fileExporter(
            isPresented: $isExporting, document: PDFCopyDocument(url: model.result), contentType: .pdf,
            defaultFilename: model.result?.deletingPathExtension().lastPathComponent
        ) {
            if case .failure(let failure) = $0, (failure as? CocoaError)?.code != .userCancelled {
                model.error = "The copy could not be saved: \(failure.localizedDescription)"
            }
        }
    }
}

#if os(iOS)
    @MainActor
    public final class PDFIOSScene: IOSToolScene {
        private let model = PDFToolModel()
        public init() {}
        public var tool: any Tool { DocumentTool() }
        public func destination(page: String?) -> some View { PDFToolView(model: model) }
        public func summary() -> some View { EmptyView() }
        public func search(query: String) -> some View { EmptyView() }
    }
#endif
