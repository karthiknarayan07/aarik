import AppCore
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

public struct FileLabActionView: View {
    private let workspace: FileLabWorkspace
    private let action: FileLabAction

    public init(workspace: FileLabWorkspace, action: FileLabAction) {
        self.workspace = workspace
        self.action = action
    }

    public var body: some View {
        FileLabActionContent(model: workspace.model(for: action))
    }
}

private struct FileLabActionContent: View {
    @Bindable var model: FileLabToolModel
    @State private var isImporting = false
    @State private var isExporting = false
    @State private var exportURL: URL?

    var body: some View {
        Form {
            switch model.action {
            case .archive:
                archiveSection
            case .qrStudio:
                qrSection
            case .checksum:
                checksumSection
            }
            if let error = model.error {
                Section {
                    Text(error).foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .tint(model.action.color)
        #if os(iOS)
            .navigationTitle(model.action.title)
        #endif
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty else { return false }
            model.addFiles(urls)
            return true
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: model.action == .qrStudio ? [.image] : [.item, .folder],
            allowsMultipleSelection: model.action == .archive
        ) { result in
            if case .success(let urls) = result {
                model.addFiles(urls)
            }
        }
        .fileExporter(
            isPresented: $isExporting,
            document: FileLabExportDocument(url: exportURL),
            contentType: .data,
            defaultFilename: exportURL?.lastPathComponent
        ) { _ in }
    }

    @ViewBuilder private var archiveSection: some View {
        Section("Files & Folders (\(model.inputURLs.count))") {
            ForEach(model.inputURLs, id: \.standardizedFileURL.path) { url in
                Label(url.lastPathComponent, systemImage: "doc")
            }
            .onDelete { model.removeFiles(at: $0) }
            HStack {
                Button("Add Files or Folders…") { isImporting = true }
                Spacer()
                if !model.inputURLs.isEmpty {
                    Button("Clear", role: .destructive) { model.clearAll() }
                }
            }
        }
        Section("Archive Format") {
            Picker("Format", selection: $model.archiveMode) {
                ForEach(FileArchiveMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            if model.archiveMode == .encryptedVault {
                SecureField("Passphrase", text: $model.archivePassword)
            }
            Button("Create Archive") { model.createArchive() }
                .buttonStyle(.borderedProminent)
                .disabled(
                    model.isWorking || model.inputURLs.isEmpty
                        || (model.archiveMode == .encryptedVault && model.archivePassword.isEmpty))
        }
        if let out = model.archiveOutputURL {
            Section("Ready") {
                LabeledContent("Output", value: out.lastPathComponent)
                HStack {
                    Button("Save…") {
                        exportURL = out
                        isExporting = true
                    }
                    .buttonStyle(.borderedProminent)
                    ShareLink(item: out)
                }
            }
        }
    }

    @ViewBuilder private var qrSection: some View {
        Section("Generate QR Code") {
            TextField("URL, Wi-Fi config, or text", text: $model.qrText, axis: .vertical)
                .lineLimit(2...4)
            Button("Generate QR") { model.generateQR() }
                .buttonStyle(.borderedProminent)
                .disabled(model.qrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if let png = model.generatedQRData, let cgImage = cgImage(from: png) {
                Image(decorative: cgImage, scale: 1)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 180, height: 180)
            }
        }
        Section("Decode QR / Barcode from Image") {
            Button("Choose Image…") { isImporting = true }
            ForEach(model.decodedBarcodes) { code in
                VStack(alignment: .leading, spacing: 4) {
                    Text(code.payload).textSelection(.enabled)
                    Text(code.symbology).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var checksumSection: some View {
        Section("File") {
            if let first = model.inputURLs.first {
                LabeledContent("Selected", value: first.lastPathComponent)
            }
            Button("Choose File…") { isImporting = true }
        }
        if let report = model.checksumReport {
            Section("Hashes") {
                VStack(alignment: .leading, spacing: 4) {
                    Text("SHA-256").font(.caption).foregroundStyle(.secondary)
                    Text(report.sha256).font(.caption.monospaced()).textSelection(.enabled)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("SHA-512").font(.caption).foregroundStyle(.secondary)
                    Text(report.sha512).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
            Section("Verify Against Expected Hash") {
                TextField("Paste SHA-256 or SHA-512", text: $model.expectedHash)
                    .font(.caption.monospaced())
                if let matched = report.matches(expected: model.expectedHash) {
                    Label(
                        matched ? "Checksum matches." : "Checksum does NOT match.",
                        systemImage: matched ? "checkmark.circle.fill" : "xmark.octagon.fill"
                    )
                    .foregroundStyle(matched ? .green : .red)
                }
            }
        }
    }

    private func cgImage(from pngData: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(pngData as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }
}

private struct FileLabExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    let url: URL?

    init(url: URL?) { self.url = url }

    init(configuration: ReadConfiguration) throws {
        self.url = nil
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        guard let url else { throw CocoaError(.fileReadNoSuchFile) }
        return try FileWrapper(url: url, options: .immediate)
    }
}
