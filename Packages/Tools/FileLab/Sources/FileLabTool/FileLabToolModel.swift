import AppCore
import Foundation
import Observation

@MainActor
@Observable
public final class FileLabWorkspace {
    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private var models: [FileLabAction: FileLabToolModel] = [:]

    public init(relaunchGate: RelaunchGate? = nil) {
        self.relaunchGate = relaunchGate
        build()
    }

    private func build() {
        for action in FileLabAction.allCases {
            models[action] = FileLabToolModel(action: action, relaunchGate: relaunchGate)
        }
    }

    public var hasWork: Bool {
        models.values.contains(where: \.isWorking)
    }

    public func receive(urls: [URL], action: FileLabAction = .archive) {
        model(for: action).addFiles(urls)
    }

    func model(for action: FileLabAction) -> FileLabToolModel {
        guard let model = models[action] else { preconditionFailure("Missing model for \(action)") }
        return model
    }

    public func cancelAllAndWait() async {
        for model in models.values {
            await model.cancelAndWait()
        }
    }
}

@MainActor
@Observable
final class FileLabToolModel {
    let action: FileLabAction
    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private var currentTask: Task<Void, Never>?

    private(set) var inputURLs: [URL] = []
    private(set) var isWorking = false
    var error: String?

    // Archive state
    var archiveMode: FileArchiveMode = .cleanZip
    var archivePassword = ""
    private(set) var archiveOutputURL: URL?

    // QR Studio state
    var qrText = ""
    private(set) var generatedQRData: Data?
    private(set) var decodedBarcodes: [DecodedBarcode] = []

    // Checksum state
    var expectedHash = ""
    private(set) var checksumReport: FileChecksumReport?

    init(action: FileLabAction, relaunchGate: RelaunchGate? = nil) {
        self.action = action
        self.relaunchGate = relaunchGate
    }

    func addFiles(_ urls: [URL]) {
        guard !isWorking else { return }
        error = nil
        if action == .checksum || action == .qrStudio {
            inputURLs = urls.prefix(1).map { $0 }
            if action == .checksum, let first = inputURLs.first {
                computeChecksum(for: first)
            } else if action == .qrStudio, let first = inputURLs.first {
                decodeBarcodes(from: first)
            }
            return
        }
        var seen = Set(inputURLs.map { $0.standardizedFileURL.path })
        for url in urls {
            let path = url.standardizedFileURL.path
            if seen.insert(path).inserted {
                inputURLs.append(url)
            }
        }
    }

    func removeFiles(at offsets: IndexSet) {
        guard !isWorking else { return }
        inputURLs.remove(atOffsets: offsets)
    }

    func clearAll() {
        currentTask?.cancel()
        currentTask = nil
        if let old = archiveOutputURL {
            try? FileManager.default.removeItem(at: old)
        }
        archiveOutputURL = nil
        inputURLs = []
        archivePassword = ""
        qrText = ""
        generatedQRData = nil
        decodedBarcodes = []
        expectedHash = ""
        checksumReport = nil
        error = nil
    }

    func cancelAndWait() async {
        currentTask?.cancel()
        await currentTask?.value
        currentTask = nil
    }

    func generateQR() {
        error = nil
        do {
            generatedQRData = try QRBarcodeService.generateQRCodePNG(text: qrText)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func decodeBarcodes(from url: URL) {
        error = nil
        isWorking = true
        currentTask = Task { [weak self] in
            do {
                let items = try await QRBarcodeService.decodeBarcodes(in: url)
                await MainActor.run {
                    guard let self else { return }
                    self.decodedBarcodes = items
                    if items.isEmpty { self.error = "No QR code or barcode detected in this image." }
                    self.isWorking = false
                }
            } catch {
                await MainActor.run {
                    self?.error = error.localizedDescription
                    self?.isWorking = false
                }
            }
        }
    }

    func computeChecksum(for url: URL) {
        error = nil
        checksumReport = nil
        isWorking = true
        currentTask = Task { [weak self] in
            do {
                let report = try await FileChecksumService.compute(for: url)
                await MainActor.run {
                    self?.checksumReport = report
                    self?.isWorking = false
                }
            } catch {
                await MainActor.run {
                    self?.error = error.localizedDescription
                    self?.isWorking = false
                }
            }
        }
    }

    func createArchive() {
        guard !isWorking, !inputURLs.isEmpty else { return }
        error = nil
        if let old = archiveOutputURL {
            try? FileManager.default.removeItem(at: old)
            archiveOutputURL = nil
        }
        let inputs = inputURLs
        let mode = archiveMode
        let passphrase = archivePassword
        let stem = inputs.first?.deletingPathExtension().lastPathComponent ?? "Archive"
        let ext = mode == .cleanZip ? "zip" : "aar"
        let workDir = URL.temporaryDirectory.appending(
            path: "filelab-\(UUID().uuidString)", directoryHint: .isDirectory)
        let dest = workDir.appending(path: "\(stem).\(ext)")

        isWorking = true
        let token = relaunchGate?.beginIndependentWork()
        currentTask = Task { [weak self] in
            defer {
                if let self, let token {
                    Task { @MainActor in self.relaunchGate?.endIndependentWork(token) }
                }
            }
            do {
                try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
                switch mode {
                case .cleanZip:
                    try await ArchiveService.createCleanZip(inputs: inputs, output: dest)
                case .encryptedVault:
                    try await ArchiveService.createEncryptedVault(inputs: inputs, passphrase: passphrase, output: dest)
                }
                await MainActor.run {
                    self?.archiveOutputURL = dest
                    self?.archivePassword = ""
                    self?.isWorking = false
                }
            } catch {
                try? FileManager.default.removeItem(at: workDir)
                await MainActor.run {
                    self?.error = error.localizedDescription
                    self?.isWorking = false
                }
            }
        }
    }
}
