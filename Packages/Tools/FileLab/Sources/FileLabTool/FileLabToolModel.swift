import AppCore
import CoreGraphics
import Foundation
import ImageIO
import Observation

@MainActor
@Observable
public final class FileLabWorkspace {
    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var models: [FileLabAction: FileLabToolModel] = [:]
    public let devUtils = DevUtilsModel()
    public let imageStudio: ImageStudioModel
    public let batchResize: BatchImageResizerModel
    public let videoStoryboard: VideoStoryboardModel
    public let videoCrop: VideoCropWatermarkModel
    public let colorPalette: ColorPaletteAndSlicerModel
    public let photoCollage: PhotoCollageModel
    public let watermarkFrame: BatchImageWatermarkFrameModel
    public let archiveInspector: ArchiveInspectorModel
    public let dataTable: DataTableStudioModel
    public let checksumManifest: BatchChecksumManifestModel
    public let videoGIF: VideoGIFStudioModel
    public let videoTrim: VideoTrimStudioModel

    public init(relaunchGate: RelaunchGate? = nil, recentOutputs: RecentOutputsStore? = nil) {
        self.relaunchGate = relaunchGate
        self.recentOutputs = recentOutputs
        self.imageStudio = ImageStudioModel(relaunchGate: relaunchGate, recentOutputs: recentOutputs)
        self.batchResize = BatchImageResizerModel(relaunchGate: relaunchGate, recentOutputs: recentOutputs)
        self.videoStoryboard = VideoStoryboardModel(relaunchGate: relaunchGate, recentOutputs: recentOutputs)
        self.videoCrop = VideoCropWatermarkModel(relaunchGate: relaunchGate, recentOutputs: recentOutputs)
        self.colorPalette = ColorPaletteAndSlicerModel(relaunchGate: relaunchGate, recentOutputs: recentOutputs)
        self.photoCollage = PhotoCollageModel(relaunchGate: relaunchGate, recentOutputs: recentOutputs)
        self.watermarkFrame = BatchImageWatermarkFrameModel(relaunchGate: relaunchGate, recentOutputs: recentOutputs)
        self.archiveInspector = ArchiveInspectorModel(relaunchGate: relaunchGate, recentOutputs: recentOutputs)
        self.dataTable = DataTableStudioModel(relaunchGate: relaunchGate, recentOutputs: recentOutputs)
        self.checksumManifest = BatchChecksumManifestModel(relaunchGate: relaunchGate, recentOutputs: recentOutputs)
        self.videoGIF = VideoGIFStudioModel(relaunchGate: relaunchGate, recentOutputs: recentOutputs)
        self.videoTrim = VideoTrimStudioModel(relaunchGate: relaunchGate, recentOutputs: recentOutputs)
        let launchCutoff = Date()
        Task.detached(priority: .utility) {
            await FileLabTempCleanup.sweepStaleWorkDirs(createdBefore: launchCutoff)
        }
        build()
    }

    private func build() {
        for action in FileLabAction.allCases {
            models[action] = FileLabToolModel(
                action: action,
                relaunchGate: relaunchGate,
                recentOutputs: recentOutputs
            )
        }
    }

    public var hasWork: Bool {
        devUtils.isWorking
            || imageStudio.isWorking
            || batchResize.isWorking
            || videoStoryboard.isWorking
            || videoCrop.isWorking
            || colorPalette.isWorking
            || photoCollage.isWorking
            || watermarkFrame.isWorking
            || archiveInspector.isWorking
            || dataTable.isWorking
            || checksumManifest.isWorking
            || videoGIF.isWorking
            || videoTrim.isExporting
            || models.values.contains(where: \.isWorking)
    }

    public func receive(urls: [URL], action: FileLabAction = .archive) {
        if action == .imageStudio {
            if let first = urls.first {
                imageStudio.loadImage(from: first)
            }
            return
        }
        if action == .batchResize {
            batchResize.addFiles(urls)
            return
        }
        if action == .videoStoryboard {
            if let first = urls.first {
                videoStoryboard.loadVideo(from: first)
            }
            return
        }
        if action == .videoCrop {
            if let first = urls.first {
                videoCrop.loadVideo(from: first)
            }
            return
        }
        if action == .colorPalette {
            if let first = urls.first {
                colorPalette.loadImage(from: first)
            }
            return
        }
        if action == .photoCollage {
            photoCollage.addFiles(urls)
            return
        }
        if action == .watermarkFrame {
            watermarkFrame.addFiles(urls)
            return
        }
        if action == .archivePeek {
            if let first = urls.first {
                archiveInspector.loadArchive(from: first)
            }
            return
        }
        if action == .dataTable {
            if let first = urls.first {
                dataTable.loadFile(from: first)
            }
            return
        }
        if action == .checksumManifest {
            if let first = urls.first {
                checksumManifest.selectFolder(first)
            }
            return
        }
        if action == .videoGIF {
            if let first = urls.first {
                videoGIF.loadVideo(from: first)
            }
            return
        }
        if action == .videoTrim {
            if let first = urls.first {
                videoTrim.loadVideo(from: first)
            }
            return
        }
        model(for: action).addFiles(urls)
    }

    func model(for action: FileLabAction) -> FileLabToolModel {
        guard let model = models[action] else { preconditionFailure("Missing model for \(action)") }
        return model
    }

    /// Resets transient UI state for a specific File & Dev Lab action page when navigating back on iOS.
    public func reset(page: String?) {
        guard let page, let action = FileLabAction(rawValue: page) else { return }
        switch action {
        case .devUtils: devUtils.clear()
        case .imageStudio: imageStudio.clear()
        case .batchResize: batchResize.clear()
        case .videoStoryboard: videoStoryboard.clear()
        case .videoCrop: videoCrop.clear()
        case .colorPalette: colorPalette.clear()
        case .photoCollage: photoCollage.clear()
        case .watermarkFrame: watermarkFrame.clear()
        case .archivePeek: archiveInspector.clear()
        case .dataTable: dataTable.clear()
        case .checksumManifest: checksumManifest.clear()
        case .videoGIF: videoGIF.clear()
        case .videoTrim: videoTrim.clear()
        case .archive, .qrStudio, .checksum:
            models[action]?.resetForReentry()
        }
    }

    public func cancelAllAndWait() async {
        await devUtils.cancelAndWait()
        await imageStudio.cancelAndWait()
        await batchResize.cancelAndWait()
        await videoStoryboard.cancelAndWait()
        await videoCrop.cancelAndWait()
        await colorPalette.cancelAndWait()
        await photoCollage.cancelAndWait()
        await watermarkFrame.cancelAndWait()
        await archiveInspector.cancelAndWait()
        await dataTable.cancelAndWait()
        await checksumManifest.cancelAndWait()
        await videoGIF.cancelAndWait()
        await videoTrim.cancelAndWait()
        for model in models.values {
            await model.cancelAndWait()
        }
    }
}

/// Off-main temporary work directory cleanup and stale-folder sweeping for FileLab tools.
enum FileLabTempCleanup: Sendable {
    static func removeInBackground(_ url: URL) {
        Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    @concurrent
    static func removeOffMain(_ url: URL) async {
        try? FileManager.default.removeItem(at: url)
    }

    @concurrent
    static func sweepStaleWorkDirs(
        in root: URL = URL.temporaryDirectory,
        createdBefore cutoff: Date
    ) async {
        guard
            let items = try? FileManager.default.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.creationDateKey],
                options: .skipsHiddenFiles
            )
        else { return }
        for item in items {
            if Task.isCancelled { return }
            let name = item.lastPathComponent
            guard name.hasPrefix("filelab-"), !name.hasPrefix("filelab-tests-") else { continue }
            guard
                let created = (try? item.resourceValues(forKeys: [.creationDateKey]).creationDate),
                created < cutoff
            else { continue }
            try? FileManager.default.removeItem(at: item)
        }
    }
}

@MainActor
@Observable
final class FileLabToolModel {
    let action: FileLabAction
    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var currentTask: Task<Void, Never>?
    @ObservationIgnored private var archiveWorkDir: URL?

    private(set) var inputURLs: [URL] = []
    private(set) var isWorking = false
    private(set) var statusText: String?
    var error: String?

    // Archive & Vault state
    var archiveMode: FileArchiveMode = .cleanZip
    var archivePassword = ""
    private(set) var archiveOutputURL: URL?
    private(set) var archiveOutputSize: Int64?
    var decryptVaultURL: URL?
    var decryptPassword = ""
    private(set) var decryptedOutputDirectory: URL?

    // QR Studio state
    var qrText = ""
    private(set) var generatedQRData: Data?
    private(set) var generatedQRImage: CGImage?
    private(set) var decodedBarcodes: [DecodedBarcode] = []

    // Checksum state
    var expectedHash = ""
    private(set) var checksumReport: FileChecksumReport?

    init(
        action: FileLabAction,
        relaunchGate: RelaunchGate? = nil,
        recentOutputs: RecentOutputsStore? = nil
    ) {
        self.action = action
        self.relaunchGate = relaunchGate
        self.recentOutputs = recentOutputs
    }

    func addFiles(_ urls: [URL]) {
        guard
            !isWorking,
            action != .devUtils, action != .imageStudio, action != .batchResize,
            action != .videoStoryboard, action != .videoCrop, action != .colorPalette,
            action != .photoCollage, action != .watermarkFrame, action != .archivePeek,
            action != .dataTable, action != .checksumManifest, action != .videoGIF,
            action != .videoTrim
        else { return }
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
        if action == .archive, urls.count == 1, urls[0].pathExtension.lowercased() == "aar" {
            decryptVaultURL = urls[0]
            decryptedOutputDirectory = nil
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

    func cancelWork() {
        currentTask?.cancel()
        currentTask = nil
        isWorking = false
        statusText = nil
    }

    func clearAll() {
        currentTask?.cancel()
        currentTask = nil
        cleanupArchiveWorkDir()
        archiveOutputURL = nil
        archiveOutputSize = nil
        decryptVaultURL = nil
        decryptPassword = ""
        decryptedOutputDirectory = nil
        inputURLs = []
        archivePassword = ""
        qrText = ""
        generatedQRData = nil
        generatedQRImage = nil
        decodedBarcodes = []
        expectedHash = ""
        checksumReport = nil
        statusText = nil
        error = nil
        isWorking = false
    }

    func resetForReentry() {
        currentTask?.cancel()
        currentTask = nil
        if let dir = takeArchiveWorkDir(), recentOutputs?.containsAnyFile(in: dir) != true {
            FileLabTempCleanup.removeInBackground(dir)
        }
        archiveOutputURL = nil
        archiveOutputSize = nil
        decryptVaultURL = nil
        decryptPassword = ""
        decryptedOutputDirectory = nil
        inputURLs = []
        archivePassword = ""
        qrText = ""
        generatedQRData = nil
        generatedQRImage = nil
        decodedBarcodes = []
        expectedHash = ""
        checksumReport = nil
        statusText = nil
        error = nil
        isWorking = false
    }

    func cancelAndWait() async {
        currentTask?.cancel()
        await currentTask?.value
        currentTask = nil
        let dirToRemove = takeArchiveWorkDir()
        if let dirToRemove {
            await FileLabTempCleanup.removeOffMain(dirToRemove)
        }
    }

    func generateQR() {
        guard !isWorking else { return }
        let text = qrText
        error = nil
        isWorking = true
        statusText = "Generating QR code…"
        currentTask = Task { [weak self] in
            do {
                let (png, image) = try await Task.detached(priority: .userInitiated) {
                    let data = try QRBarcodeService.generateQRCodePNG(text: text)
                    let cg: CGImage? =
                        CGImageSourceCreateWithData(data as CFData, nil)
                        .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
                    return (data, cg)
                }.value
                guard !Task.isCancelled else { return }
                self?.generatedQRData = png
                self?.generatedQRImage = image
                self?.isWorking = false
                self?.statusText = nil
            } catch is CancellationError {
                self?.isWorking = false
                self?.statusText = nil
            } catch {
                self?.error = error.localizedDescription
                self?.isWorking = false
                self?.statusText = nil
            }
        }
    }

    func decodeBarcodes(from url: URL) {
        error = nil
        isWorking = true
        statusText = "Scanning image for codes…"
        currentTask = Task { [weak self] in
            do {
                let items = try await QRBarcodeService.decodeBarcodes(in: url)
                guard !Task.isCancelled else { return }
                self?.decodedBarcodes = items
                if items.isEmpty { self?.error = "No QR code or barcode detected in this image." }
                self?.isWorking = false
                self?.statusText = nil
            } catch is CancellationError {
                self?.isWorking = false
                self?.statusText = nil
            } catch {
                self?.error = error.localizedDescription
                self?.isWorking = false
                self?.statusText = nil
            }
        }
    }

    func computeChecksum(for url: URL) {
        error = nil
        checksumReport = nil
        isWorking = true
        statusText = "Computing SHA-256 and SHA-512…"
        currentTask = Task { [weak self] in
            do {
                let report = try await FileChecksumService.compute(for: url)
                guard !Task.isCancelled else { return }
                self?.checksumReport = report
                self?.isWorking = false
                self?.statusText = nil
            } catch is CancellationError {
                self?.isWorking = false
                self?.statusText = nil
            } catch {
                self?.error = error.localizedDescription
                self?.isWorking = false
                self?.statusText = nil
            }
        }
    }

    func createArchive() {
        guard !isWorking, !inputURLs.isEmpty else { return }
        error = nil
        cleanupArchiveWorkDir()
        archiveOutputURL = nil
        archiveOutputSize = nil

        let inputs = inputURLs
        let mode = archiveMode
        let passphrase = archivePassword
        let stem = inputs.first?.deletingPathExtension().lastPathComponent ?? "Archive"
        let ext = mode == .cleanZip ? "zip" : "aar"
        let workDir = URL.temporaryDirectory.appending(
            path: "filelab-\(UUID().uuidString)", directoryHint: .isDirectory)
        let dest = workDir.appending(path: "\(stem).\(ext)")
        archiveWorkDir = workDir

        isWorking = true
        statusText = mode == .cleanZip ? "Creating clean ZIP…" : "Encrypting vault…"
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()
        currentTask = Task { [weak self] in
            defer {
                if let token {
                    Task { @MainActor in gate?.endIndependentWork(token) }
                }
            }
            do {
                let worker = Task.detached(priority: .userInitiated) { () async throws -> Int64? in
                    try Task.checkCancellation()
                    try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
                    switch mode {
                    case .cleanZip:
                        try await ArchiveService.createCleanZip(inputs: inputs, output: dest)
                    case .encryptedVault:
                        try await ArchiveService.createEncryptedVault(
                            inputs: inputs, passphrase: passphrase, output: dest)
                    }
                    try Task.checkCancellation()
                    return (try? dest.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
                }
                let size = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard !Task.isCancelled else {
                    await FileLabTempCleanup.removeOffMain(workDir)
                    return
                }
                self?.archiveOutputURL = dest
                self?.archiveOutputSize = size
                self?.archivePassword = ""
                self?.isWorking = false
                self?.statusText = nil
                self?.recentOutputs?.record(
                    toolID: FileLabTool().id,
                    actionTitle: mode == .cleanZip ? "Clean ZIP" : "Encrypted Vault",
                    outputs: [dest],
                    inputCount: inputs.count
                )
            } catch is CancellationError {
                await FileLabTempCleanup.removeOffMain(workDir)
                self?.isWorking = false
                self?.statusText = nil
            } catch {
                await FileLabTempCleanup.removeOffMain(workDir)
                self?.error = error.localizedDescription
                self?.isWorking = false
                self?.statusText = nil
            }
        }
    }

    func decryptVault(to outputDirectory: URL) {
        guard !isWorking, let vaultURL = decryptVaultURL else { return }
        let passphrase = decryptPassword
        guard !passphrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        error = nil
        decryptedOutputDirectory = nil
        isWorking = true
        statusText = "Unlocking encrypted vault…"
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()
        currentTask = Task { [weak self] in
            defer {
                if let token {
                    Task { @MainActor in gate?.endIndependentWork(token) }
                }
            }
            do {
                let worker = Task.detached(priority: .userInitiated) { () async throws -> URL in
                    try Task.checkCancellation()
                    let scopedVault = vaultURL.startAccessingSecurityScopedResource()
                    let scopedOut = outputDirectory.startAccessingSecurityScopedResource()
                    defer {
                        if scopedVault { vaultURL.stopAccessingSecurityScopedResource() }
                        if scopedOut { outputDirectory.stopAccessingSecurityScopedResource() }
                    }
                    let stem = vaultURL.deletingPathExtension().lastPathComponent
                    var targetDir = outputDirectory.appending(
                        path: "\(stem) (Unlocked)", directoryHint: .isDirectory)
                    var counter = 2
                    while FileManager.default.fileExists(atPath: targetDir.path) {
                        try Task.checkCancellation()
                        targetDir = outputDirectory.appending(
                            path: "\(stem) (Unlocked \(counter))", directoryHint: .isDirectory)
                        counter += 1
                    }
                    try await ArchiveService.extractEncryptedVault(
                        archiveURL: vaultURL, passphrase: passphrase, outputDirectory: targetDir)
                    return targetDir
                }
                let targetDir = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard !Task.isCancelled else { return }
                self?.decryptedOutputDirectory = targetDir
                self?.decryptPassword = ""
                self?.isWorking = false
                self?.statusText = nil
                self?.recentOutputs?.record(
                    toolID: FileLabTool().id,
                    actionTitle: "Unlocked Vault",
                    outputs: [targetDir],
                    inputCount: 1
                )
            } catch is CancellationError {
                self?.isWorking = false
                self?.statusText = nil
            } catch {
                self?.error = error.localizedDescription
                self?.isWorking = false
                self?.statusText = nil
            }
        }
    }

    func waitForCurrentTask() async {
        await currentTask?.value
    }

    private func takeArchiveWorkDir() -> URL? {
        if let dir = archiveWorkDir {
            archiveWorkDir = nil
            return dir
        }
        return archiveOutputURL?.deletingLastPathComponent()
    }

    private func cleanupArchiveWorkDir() {
        if let dir = takeArchiveWorkDir() {
            FileLabTempCleanup.removeInBackground(dir)
        }
    }
}
