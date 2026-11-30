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

private enum Action: String, CaseIterable, Identifiable {
    case protect = "Lock", unlock = "Unlock", merge = "Merge", extract = "Extract Pages", rotate = "Rotate Pages"
    var id: String { rawValue }
}

enum PDFCopyPolicy {
    static func canStart(
        inputCount: Int, isMerge: Bool, isWorking: Bool, acknowledged: Bool, hasResult: Bool
    ) -> Bool {
        inputCount >= (isMerge ? 2 : 1) && !isWorking && acknowledged && !hasResult
    }
}

public struct PDFToolView: View {
    @State private var action: Action = .protect
    @State private var files: [URL] = []
    @State private var isImporting = false
    @State private var password = ""
    @State private var confirmation = ""
    @State private var firstPage = 1
    @State private var lastPage = 1
    @State private var rotation = 90
    @State private var isWorking = false
    @State private var processingID: UUID?
    @State private var coordinator: PDFWorkCoordinator
    @State private var result: URL?
    @State private var error: String?
    @State private var acknowledged = false

    public init(coordinator: PDFWorkCoordinator? = nil) {
        self._coordinator = State(initialValue: coordinator ?? PDFWorkCoordinator())
    }

    public var body: some View {
        Form {
            Section("Operation") {
                Picker("Action", selection: $action) {
                    ForEach(Action.allCases) { Text($0.rawValue).tag($0) }
                }
                Button(action == .merge ? "Choose PDFs" : "Choose PDF") { isImporting = true }
                ForEach(Array(files.enumerated()), id: \.offset) { index, url in
                    HStack {
                        Text(url.lastPathComponent).lineLimit(1)
                        Spacer()
                        if action == .merge {
                            Button("Move up", systemImage: "arrow.up") { files.swapAt(index, index - 1) }
                                .labelStyle(.iconOnly).disabled(index == 0)
                            Button("Move down", systemImage: "arrow.down") { files.swapAt(index, index + 1) }
                                .labelStyle(.iconOnly).disabled(index == files.count - 1)
                        }
                    }
                }
                if action == .protect || action == .unlock {
                    SecureField(action == .protect ? "New password" : "Owner password", text: $password)
                    if action == .protect {
                        SecureField("Confirm password", text: $confirmation)
                        Text("Use 1–32 printable ASCII characters.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if action == .extract || action == .rotate {
                    Stepper("First page: \(firstPage)", value: $firstPage, in: 1...100_000)
                    Stepper("Last page: \(lastPage)", value: $lastPage, in: 1...100_000)
                }
                if action == .merge {
                    Text("Choose at least two PDFs. The merged copy uses document details from the first file.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if action == .rotate {
                    Picker("Rotate", selection: $rotation) {
                        Text("90° clockwise").tag(90)
                        Text("90° counterclockwise").tag(-90)
                        Text("180°").tag(180)
                    }
                }
            }
            .disabled(isWorking)
            Section {
                Toggle("I understand the copy may change document features", isOn: $acknowledged)
                    .disabled(isWorking)
                Text(
                    "The PDF creation date may be reset. Rewriting may also affect signatures, forms, links or "
                        + "other metadata. Originals are kept."
                )
                .font(.caption).foregroundStyle(.secondary)
                Button("Create Copy") { start() }
                    .disabled(
                        !PDFCopyPolicy.canStart(
                            inputCount: files.count, isMerge: action == .merge, isWorking: isWorking,
                            acknowledged: acknowledged, hasResult: result != nil))
                if isWorking {
                    ProgressView("Creating copy…")
                    Button("Cancel") { cancelWork() }
                }
                if let result {
                    ShareLink(item: result) { Label("Save or Share Copy", systemImage: "square.and.arrow.up") }
                    Text("Save or share this temporary copy before leaving; discard it to make another.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Discard Copy", role: .destructive) { clearResult() }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
        }
        .formStyle(.grouped)
        #if !os(macOS)
            .navigationTitle("PDF")
        #endif
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.pdf], allowsMultipleSelection: action == .merge)
        {
            switch $0 {
            case .success(let urls): files = urls; error = nil
            case .failure(let failure): error = failure.localizedDescription
            }
        }
        .onChange(of: action) {
            files = []; error = nil; password = ""; confirmation = ""
        }
        .onDisappear { cancelWork() }
    }

    private func cancelWork() {
        if let processingID { coordinator.cancel(processingID) }
    }

    private func clearResult() {
        guard let old = result else { return }
        result = nil
        Task { await PDFOutputSession.shared.discard(old) }
    }

    private func start() {
        let operation: PDFOperation
        switch action {
        case .protect:
            guard password == confirmation else { error = "Passwords must match."; return }
            guard PDFPasswordPolicy.isValid(password) else {
                error = PDFError.passwordRequirements.localizedDescription
                return
            }
            operation = .protect(password)
        case .unlock: operation = .unlock(password)
        case .merge: operation = .merge
        case .extract, .rotate:
            guard firstPage <= lastPage else { error = "Check the page range."; return }
            operation = action == .extract ? .extract(firstPage...lastPage) : .rotate(firstPage...lastPage, rotation)
        }
        let inputs = files
        guard result == nil else { return }
        isWorking = true
        error = nil
        guard
            let id = coordinator.start({
                var output: URL?
                do {
                    let destination = try await PDFOutputSession.shared.makeOutput()
                    output = destination
                    try Task.checkCancellation()
                    let worker = Task.detached(priority: .userInitiated) {
                        let space = DiskSpaceCheck()
                        let owner = UUID()
                        defer { space.release(owner: owner) }
                        let staged = try PDFInputStager.stage(inputs, beside: destination, space: space, owner: owner)
                        defer { for input in staged { try? FileManager.default.removeItem(at: input) } }
                        try PDFProcessor.run(inputs: staged, output: destination, operation: operation)
                    }
                    try await withTaskCancellationHandler {
                        try await worker.value
                    } onCancel: {
                        worker.cancel()
                    }
                    try Task.checkCancellation()
                    result = destination
                } catch {
                    if let output { await PDFOutputSession.shared.discard(output) }
                    self.error = error is CancellationError ? "Cancelled." : error.localizedDescription
                }
                password = ""
                confirmation = ""
                isWorking = false
                processingID = nil
            })
        else {
            isWorking = false
            error = "The app is closing."
            return
        }
        processingID = id
    }
}

#if os(iOS)
    @MainActor
    public final class PDFIOSScene: IOSToolScene {
        public init() {}
        public var tool: any Tool { DocumentTool() }
        public func destination(page: String?) -> some View { PDFToolView() }
        public func summary() -> some View { EmptyView() }
        public func search(query: String) -> some View { EmptyView() }
    }
#endif
