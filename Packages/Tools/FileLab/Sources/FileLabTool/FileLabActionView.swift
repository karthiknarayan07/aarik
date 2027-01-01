import AppCore
#if os(macOS)
    import AppKit
#elseif canImport(UIKit)
    import UIKit
#endif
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
        switch action {
        case .devUtils:
            DevUtilsActionView(model: workspace.devUtils)
        case .imageStudio:
            ImageStudioActionView(model: workspace.imageStudio)
        case .batchResize:
            BatchImageResizerActionView(model: workspace.batchResize)
        case .videoStoryboard:
            VideoStoryboardView(model: workspace.videoStoryboard)
        case .videoCrop:
            VideoCropWatermarkView(model: workspace.videoCrop)
        case .colorPalette:
            ColorPaletteAndSlicerView(model: workspace.colorPalette)
        case .photoCollage:
            PhotoCollageView(model: workspace.photoCollage, accentColor: FileLabAction.photoCollage.color)
        case .watermarkFrame:
            BatchImageWatermarkFrameView(model: workspace.watermarkFrame)
        case .archivePeek:
            ArchiveInspectorView(model: workspace.archiveInspector)
        case .dataTable:
            DataTableStudioView(model: workspace.dataTable)
        case .checksumManifest:
            BatchChecksumManifestView(model: workspace.checksumManifest)
        case .videoGIF:
            VideoGIFStudioView(model: workspace.videoGIF)
        case .videoTrim:
            VideoTrimStudioView(model: workspace.videoTrim)
        case .archive, .qrStudio, .checksum:
            FileLabActionContent(model: workspace.model(for: action))
        }
    }
}

private struct FileLabActionContent: View {
    @Bindable var model: FileLabToolModel
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @State private var isImporting = false
    @State private var isPickingVault = false
    @State private var isPickingDecryptFolder = false
    @State private var isExporting = false
    @State private var isExportingQR = false
    @State private var exportURL: URL?
    @State private var isTargeted = false
    @State private var copiedKey: String?
    @State private var pendingQRGeneration = false

    var body: some View {
        Form {
            switch model.action {
            case .archive:
                archiveSection
            case .qrStudio:
                qrSection
            case .checksum:
                checksumSection
            case .devUtils, .imageStudio, .batchResize, .videoStoryboard, .videoCrop, .videoGIF, .videoTrim,
                .colorPalette, .photoCollage, .watermarkFrame, .archivePeek, .dataTable, .checksumManifest:
                EmptyView()
            }
            if let error = model.error {
                Section {
                    Label(error, systemImage: "xmark.octagon.fill")
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .tint(model.action.color)
        .safeAreaBar(edge: .bottom) {
            if model.isWorking {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text(model.statusText ?? "Working…")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Button("Cancel", role: .cancel) { model.cancelWork() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .keyboardShortcut(.cancelAction)
                        .help("Cancel current operation")
                        .accessibilityLabel("Cancel work")
                }
                .padding(.horizontal, density.cardPadding)
                .padding(.vertical, density.rowVerticalPadding + 4)
                .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: model.action.color)
                .padding(.horizontal, density.cardPadding)
                .padding(.vertical, 8)
            } else if model.action == .archive,
                model.archiveOutputURL != nil || model.decryptedOutputDirectory != nil
            {
                VStack(spacing: density.rowVerticalPadding + 2) {
                    if let out = model.archiveOutputURL {
                        archiveResultBar(out)
                    }
                    if let extracted = model.decryptedOutputDirectory {
                        decryptedResultBar(extracted)
                    }
                }
                .padding(.horizontal, density.cardPadding)
                .padding(.vertical, density.rowVerticalPadding + 2)
            }
        }
        .overlay {
            if isTargeted {
                let shape = RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)
                shape
                    .strokeBorder(model.action.color, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                    .background(model.action.color.opacity(0.08), in: shape)
                    .padding(8)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        #if os(iOS)
            .navigationTitle(model.action.title)
        #endif
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty else { return false }
            model.addFiles(urls)
            return true
        } isTargeted: { targeted in
            isTargeted = targeted
        }
        .studioFileImporter(
            isPresented: $isImporting,
            allowedContentTypes: model.action == .qrStudio ? [.image] : [.item, .folder],
            allowsMultipleSelection: model.action == .archive
        ) { result in
            if case .success(let urls) = result {
                model.addFiles(urls)
            }
        }
        .studioFileImporter(
            isPresented: $isPickingVault,
            allowedContentTypes: [.data, .item]
        ) { result in
            if case .success(let url) = result {
                model.decryptVaultURL = url
            }
        }
        .studioFileImporter(
            isPresented: $isPickingDecryptFolder,
            allowedContentTypes: [.folder]
        ) { result in
            if case .success(let folder) = result {
                model.decryptVault(to: folder)
            }
        }
        .fileExporter(
            isPresented: $isExporting,
            document: FileLabExportDocument(url: exportURL),
            contentType: .data,
            defaultFilename: exportURL?.lastPathComponent
        ) { result in
            switch result {
            case .success(let url):
                StudioHaptics.success()
                studioToast?.show(
                    "Saved \(url.lastPathComponent)",
                    systemImage: "checkmark.circle.fill",
                    tint: .green
                )
            case .failure(let failure):
                if (failure as? CocoaError)?.code != .userCancelled {
                    model.error = "Could not save archive: \(failure.localizedDescription)"
                }
            }
        }
        .fileExporter(
            isPresented: $isExportingQR,
            document: FileLabDataDocument(data: model.generatedQRData),
            contentType: .png,
            defaultFilename: "QR-Code"
        ) { result in
            switch result {
            case .success(let url):
                StudioHaptics.success()
                studioToast?.show(
                    "Saved \(url.lastPathComponent)",
                    systemImage: "checkmark.circle.fill",
                    tint: .green
                )
            case .failure(let failure):
                if (failure as? CocoaError)?.code != .userCancelled {
                    model.error = "Could not save QR code: \(failure.localizedDescription)"
                }
            }
        }
        .onChange(of: model.isWorking) { wasWorking, isWorking in
            guard wasWorking && !isWorking else { return }
            if pendingQRGeneration {
                pendingQRGeneration = false
                if model.error == nil && model.generatedQRImage != nil {
                    StudioHaptics.success()
                    studioToast?.show("QR code generated", systemImage: "qrcode", tint: .green)
                }
            }
        }
        .onChange(of: model.decodedBarcodes) { _, newCodes in
            guard !newCodes.isEmpty else { return }
            StudioHaptics.success()
            let label = newCodes.count == 1 ? "code" : "codes"
            studioToast?.show("Found \(newCodes.count) \(label)", systemImage: "qrcode.viewfinder", tint: .green)
        }
        .onChange(of: model.checksumReport) { _, newReport in
            guard newReport != nil else { return }
            StudioHaptics.success()
            studioToast?.show(
                "SHA-256 & SHA-512 computed",
                systemImage: "checkmark.shield.fill",
                tint: .green
            )
        }
        .onChange(of: model.archiveOutputURL) { _, newURL in
            guard let newURL else { return }
            StudioHaptics.success()
            studioToast?.show("Created \(newURL.lastPathComponent)")
        }
        .onChange(of: model.decryptedOutputDirectory) { _, newDir in
            guard let newDir else { return }
            StudioHaptics.success()
            studioToast?.show("Unlocked into \(newDir.lastPathComponent)")
        }
    }

    private func archiveResultBar(_ out: URL) -> some View {
        let subtitle =
            model.archiveOutputSize.map { $0.formatted(.byteCount(style: .file)) } ?? "Archive ready"
        return StudioResultBar(
            title: out.lastPathComponent,
            subtitle: subtitle,
            tint: .green,
            outputURLs: [out]
        ) {
            Button("Save…", systemImage: "square.and.arrow.down") {
                StudioHaptics.selection()
                exportURL = out
                isExporting = true
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .help("Save archive to a chosen location")
            .accessibilityLabel("Save \(out.lastPathComponent)")

            ShareLink(item: out) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Share archive")
            .accessibilityLabel("Share \(out.lastPathComponent)")

            #if os(macOS)
                Button("Reveal in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([out])
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Reveal archive in Finder")
                .accessibilityLabel("Reveal \(out.lastPathComponent) in Finder")
            #endif
        }
    }

    private func decryptedResultBar(_ extracted: URL) -> some View {
        StudioResultBar(
            title: "Unlocked into \(extracted.lastPathComponent)",
            subtitle: "Decrypted vault folder ready",
            tint: .green,
            outputURLs: [extracted]
        ) {
            ShareLink(item: extracted) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Share unlocked folder")
            .accessibilityLabel("Share \(extracted.lastPathComponent)")

            #if os(macOS)
                Button("Reveal in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([extracted])
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("Reveal unlocked folder in Finder")
                .accessibilityLabel("Reveal \(extracted.lastPathComponent) in Finder")
            #endif
        }
    }

    @ViewBuilder private var archiveSection: some View {
        Section("Files & Folders (\(model.inputURLs.count))") {
            if model.inputURLs.isEmpty {
                Text("Add or drop files and folders to create a clean macOS-junk-free ZIP or encrypted vault.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.inputURLs, id: \.standardizedFileURL.path) { url in
                    Label(url.lastPathComponent, systemImage: "doc")
                }
                .onDelete { model.removeFiles(at: $0) }
            }
            HStack {
                Button("Add Files or Folders…") { isImporting = true }
                    .disabled(model.isWorking)
                    .help("Choose files or folders to include in the archive")
                    .accessibilityLabel("Add files or folders")
                Spacer()
                if !model.inputURLs.isEmpty {
                    Button("Clear", role: .destructive) { model.clearAll() }
                        .disabled(model.isWorking)
                        .help("Remove all selected files and folders")
                        .accessibilityLabel("Clear selected files")
                }
            }
        }
        Section("Create Archive") {
            Picker("Format", selection: $model.archiveMode) {
                ForEach(FileArchiveMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            if model.archiveMode == .encryptedVault {
                SecureField("Passphrase", text: $model.archivePassword)
            }
            let passwordBlank = model.archivePassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            Button("Create Archive") {
                StudioHaptics.lightImpact()
                model.createArchive()
            }
            .buttonStyle(.borderedProminent)
            .disabled(
                model.isWorking || model.inputURLs.isEmpty
                    || (model.archiveMode == .encryptedVault && passwordBlank))
            .help("Build archive from the selected files")
            .accessibilityLabel("Create archive")
        }
        Section("Unlock Encrypted Vault (.aar)") {
            if let vault = model.decryptVaultURL {
                LabeledContent("Vault", value: vault.lastPathComponent)
            }
            HStack {
                Button("Choose Vault…") { isPickingVault = true }
                    .disabled(model.isWorking)
                    .help("Choose an encrypted .aar vault file to unlock")
                    .accessibilityLabel("Choose encrypted vault")
                if model.decryptVaultURL != nil {
                    Spacer()
                    Button("Clear") { model.decryptVaultURL = nil }
                        .buttonStyle(.borderless)
                        .help("Clear selected vault file")
                        .accessibilityLabel("Clear selected vault")
                }
            }
            if model.decryptVaultURL != nil {
                SecureField("Passphrase", text: $model.decryptPassword)
                let blank = model.decryptPassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button("Unlock & Extract To…") {
                    StudioHaptics.lightImpact()
                    isPickingDecryptFolder = true
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isWorking || blank)
                .help("Choose a destination folder and decrypt the vault")
                .accessibilityLabel("Unlock and extract vault")
            }
        }
    }

    @ViewBuilder private var qrSection: some View {
        Section("Generate QR Code") {
            TextField("URL, Wi-Fi config, or text", text: $model.qrText, axis: .vertical)
                .lineLimit(2...4)
            Button("Generate QR") {
                StudioHaptics.lightImpact()
                pendingQRGeneration = true
                model.generateQR()
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isWorking || model.qrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .help("Generate an offline QR code image")
            .accessibilityLabel("Generate QR code")
            if let cgImage = model.generatedQRImage {
                VStack(alignment: .leading, spacing: 10) {
                    Image(decorative: cgImage, scale: 1)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 180, height: 180)
                    HStack {
                        Button("Save PNG…", systemImage: "square.and.arrow.down") {
                            StudioHaptics.selection()
                            isExportingQR = true
                        }
                        .buttonStyle(.borderedProminent)
                        .help("Save generated QR code as a PNG file")
                        .accessibilityLabel("Save QR code PNG")
                        if let png = model.generatedQRData {
                            Button(
                                copiedKey == "qr" ? "Copied" : "Copy Image",
                                systemImage: copiedKey == "qr" ? "checkmark" : "doc.on.clipboard"
                            ) {
                                copyImage(png)
                                markCopied("qr")
                            }
                            .buttonStyle(.bordered)
                            .help("Copy QR code image to clipboard")
                            .accessibilityLabel("Copy QR code image")
                        }
                    }
                }
            }
        }
        Section("Decode QR / Barcode from Image") {
            Button("Choose Image…") { isImporting = true }
                .disabled(model.isWorking)
                .help("Choose an image to scan for QR codes or barcodes")
                .accessibilityLabel("Choose image to decode")
            ForEach(model.decodedBarcodes) { code in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(code.payload).textSelection(.enabled)
                        Text(code.symbology).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(
                        copiedKey == code.id.uuidString ? "Copied" : "Copy",
                        systemImage: copiedKey == code.id.uuidString ? "checkmark" : "doc.on.clipboard"
                    ) {
                        copyText(code.payload)
                        markCopied(code.id.uuidString)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Copy decoded payload to clipboard")
                    .accessibilityLabel("Copy \(code.symbology) payload")
                }
            }
        }
    }

    @ViewBuilder private var checksumSection: some View {
        Section("File") {
            if let first = model.inputURLs.first {
                LabeledContent("Selected", value: first.lastPathComponent)
            }
            if let report = model.checksumReport {
                LabeledContent("Size", value: report.byteSize.formatted(.byteCount(style: .file)))
            }
            Button("Choose File…") { isImporting = true }
                .disabled(model.isWorking)
                .help("Choose a file to compute SHA-256 and SHA-512 checksums")
                .accessibilityLabel("Choose file for checksum")
        }
        if let report = model.checksumReport {
            Section("Hashes") {
                hashRow(label: "SHA-256", value: report.sha256, key: "sha256")
                hashRow(label: "SHA-512", value: report.sha512, key: "sha512")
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

    private func hashRow(label: String, value: String, key: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Text(value).font(.caption.monospaced()).textSelection(.enabled)
            }
            Spacer()
            Button(
                copiedKey == key ? "Copied" : "Copy",
                systemImage: copiedKey == key ? "checkmark" : "doc.on.clipboard"
            ) {
                copyText(value)
                markCopied(key)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Copy \(label) hash to clipboard")
            .accessibilityLabel("Copy \(label) hash")
        }
    }

    private func markCopied(_ key: String) {
        copiedKey = key
        StudioHaptics.selection()
        studioToast?.show("Copied to clipboard")
        Task {
            try? await Task.sleep(for: .seconds(2))
            if copiedKey == key { copiedKey = nil }
        }
    }

    private func copyText(_ text: String) {
        #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        #elseif canImport(UIKit)
            UIPasteboard.general.string = text
        #endif
    }

    private func copyImage(_ pngData: Data) {
        #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setData(pngData, forType: .png)
        #elseif canImport(UIKit)
            if let image = UIImage(data: pngData) {
                UIPasteboard.general.image = image
            }
        #endif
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
        return try FileWrapper(url: url, options: [])
    }
}

private struct FileLabDataDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.png] }
    let data: Data?

    init(data: Data?) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        self.data = nil
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        guard let data else { throw CocoaError(.fileReadNoSuchFile) }
        return FileWrapper(regularFileWithContents: data)
    }
}
