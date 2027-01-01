import AppCore
import Assistant
import Foundation
import Observation

/// Holds temporary scrubbed copies until the user exports, shares, or discards them.
final class MetadataTemporaryStore: Sendable {
    let root: URL

    init(root: URL = URL.temporaryDirectory.appending(path: "metadata-tool", directoryHint: .isDirectory)) {
        self.root = root
    }

    func sweep() {
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func makeOutputDirectory(prefix: String = "clean") throws -> URL {
        let dir = root.appending(path: "\(prefix)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func removeItem(at url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
}

/// Shared workspace owning all four actions inside the Privacy & Files tool.
@MainActor
@Observable
public final class MetadataWorkspace {
    @ObservationIgnored private let store: MetadataTemporaryStore
    @ObservationIgnored private let startupSweepTask: Task<Void, Never>
    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let assistantClient: (any LanguageModelClient)?
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var models: [MetadataAction: MetadataToolModel] = [:]

    public init(
        relaunchGate: RelaunchGate? = nil,
        assistantClient: (any LanguageModelClient)? = nil,
        recentOutputs: RecentOutputsStore? = nil
    ) {
        let tempStore = MetadataTemporaryStore()
        self.store = tempStore
        self.startupSweepTask = Task.detached(priority: .utility) {
            tempStore.sweep()
        }
        self.relaunchGate = relaunchGate
        self.assistantClient = assistantClient
        self.recentOutputs = recentOutputs
        build()
    }

    init(
        store: MetadataTemporaryStore,
        relaunchGate: RelaunchGate? = nil,
        assistantClient: (any LanguageModelClient)? = nil,
        recentOutputs: RecentOutputsStore? = nil
    ) {
        self.store = store
        self.startupSweepTask = Task.detached(priority: .utility) {
            store.sweep()
        }
        self.relaunchGate = relaunchGate
        self.assistantClient = assistantClient
        self.recentOutputs = recentOutputs
        build()
    }

    private func build() {
        for action in MetadataAction.allCases {
            models[action] = MetadataToolModel(
                action: action,
                store: store,
                startupSweepTask: startupSweepTask,
                relaunchGate: relaunchGate,
                assistantClient: assistantClient,
                recentOutputs: recentOutputs)
        }
    }

    public var hasWork: Bool {
        models.values.contains(where: \.isWorking)
    }

    func model(for action: MetadataAction) -> MetadataToolModel {
        guard let model = models[action] else { preconditionFailure("Missing model for \(action)") }
        return model
    }

    public func receive(urls: [URL], action: MetadataAction = .scrub) {
        let supported = urls.filter(Self.isSupported)
        guard !supported.isEmpty else { return }
        model(for: action).addFiles(supported)
    }

    public func sendToScrub(_ url: URL) {
        guard Self.isSupported(url) else { return }
        model(for: .scrub).replaceFiles([url])
    }

    /// Resets transient UI state for a specific metadata action page when navigating back on iOS.
    public func reset(page: String?) {
        guard let page, let action = MetadataAction(rawValue: page) else { return }
        models[action]?.resetForReentry()
    }

    public func cancelAllAndWait() async {
        for model in models.values {
            await model.cancelAndWait()
        }
        await startupSweepTask.value
        let tempStore = store
        await Task.detached(priority: .utility) {
            tempStore.sweep()
        }.value
    }

    static func isSupported(_ url: URL) -> Bool {
        MetadataTool.supportedExtensions.contains(url.pathExtension.lowercased())
    }
}

/// Export formats supported by the metadata inspector clipboard actions.
enum MetadataExportFormat: String, Sendable {
    case json
    case csv
}

/// Export formats supported by the multi-file media spec matrix clipboard actions.
enum SpecMatrixExportFormat: String, Sendable {
    case markdown
    case csv
}

/// Observable per-action view model for Clean Metadata, Inspect & Compare, Spec Matrix, Fix Capture Dates, and Batch
/// Rename.
@MainActor
@Observable
final class MetadataToolModel {
    let action: MetadataAction
    @ObservationIgnored private let store: MetadataTemporaryStore
    @ObservationIgnored private let startupSweepTask: Task<Void, Never>?
    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let assistantClient: (any LanguageModelClient)?
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var currentTask: Task<Void, Never>?
    @ObservationIgnored private var scrubAuditTask: Task<Void, Never>?
    @ObservationIgnored private var exportCopyTask: Task<Void, Never>?

    private(set) var inputURLs: [URL] = []
    private(set) var isWorking = false
    var error: String?

    // Scrub options & outputs
    var scrubOptions = MetadataScrubOptions.shareSafe
    private(set) var scrubResults: [MetadataScrubResult] = []
    private(set) var scrubAuditReport: PrivacyAuditReport?
    private(set) var isAuditingScrubInputs = false

    // Inspect & Compare state
    private(set) var inspectedInventory: MetadataInventory?
    private(set) var inspectedAuditReport: PrivacyAuditReport?
    private(set) var copiedExportFormat: MetadataExportFormat?
    private(set) var compareSecondURL: URL?
    private(set) var comparison: MetadataComparisonResult?

    // Multi-file Spec Matrix state
    private(set) var specMatrixReport: MediaSpecMatrixReport?
    var specMatrixOnlyDifferences = false
    private(set) var copiedMatrixExportFormat: SpecMatrixExportFormat?

    // Capture Date Fixer state
    var useShiftHours = false { didSet { refreshDatePreview() } }
    var shiftHours: Double = 0 { didSet { refreshDatePreview() } }
    private(set) var datePreviews: [CaptureDatePreview] = []
    private(set) var lastDateUndoReceipt: CaptureDateUndoReceipt?
    private(set) var dateStatusMessage: String?

    // Batch Renamer state
    var renamePreset: RenamePreset = .dateAndName {
        didSet {
            if renamePreset != .custom {
                customTemplate = renamePreset.template
            }
            refreshRenamePlan()
        }
    }
    var customTemplate: String = RenamePreset.dateAndName.template { didSet { refreshRenamePlan() } }
    var startingCounter: Int = 1 { didSet { refreshRenamePlan() } }
    var caseStyle: RenameCaseStyle = .keep { didSet { refreshRenamePlan() } }
    private(set) var renamePlan: [RenamePlanItem] = []
    private(set) var smartStemOverrides: [String: String] = [:]
    private(set) var lastRenameUndoReceipt: RenameUndoReceipt?
    private(set) var renameStatusMessage: String?

    var activePrivacyProfile: MetadataPrivacyProfile? {
        MetadataPrivacyProfile.matching(scrubOptions)
    }

    var remainingSpecMatrixSlots: Int {
        max(0, MediaSpecMatrixAnalyzer.maxFiles - inputURLs.count)
    }

    var canSuggestSmartNames: Bool {
        action == .rename && !inputURLs.isEmpty && !isWorking && assistantClient?.isAvailable == true
    }

    init(
        action: MetadataAction,
        store: MetadataTemporaryStore,
        startupSweepTask: Task<Void, Never>? = nil,
        relaunchGate: RelaunchGate? = nil,
        assistantClient: (any LanguageModelClient)? = nil,
        recentOutputs: RecentOutputsStore? = nil
    ) {
        self.action = action
        self.store = store
        self.startupSweepTask = startupSweepTask
        self.relaunchGate = relaunchGate
        self.assistantClient = assistantClient
        self.recentOutputs = recentOutputs
    }

    // MARK: - Inputs

    func addFiles(_ urls: [URL]) {
        let filtered = urls.filter(MetadataWorkspace.isSupported)
        guard !filtered.isEmpty else {
            error = "Selected files are not supported media or PDFs."
            return
        }
        error = nil
        var seen = Set(inputURLs.map { $0.standardizedFileURL.path })
        var hitMatrixLimit = false
        for url in filtered {
            let path = url.standardizedFileURL.path
            guard seen.insert(path).inserted else { continue }
            if action == .specMatrix, inputURLs.count >= MediaSpecMatrixAnalyzer.maxFiles {
                hitMatrixLimit = true
                continue
            }
            inputURLs.append(url)
        }
        if hitMatrixLimit {
            error = "You can compare up to \(MediaSpecMatrixAnalyzer.maxFiles) files at once."
        }
        onInputsChanged()
    }

    func replaceFiles(_ urls: [URL]) {
        guard !isWorking else {
            addFiles(urls)
            return
        }
        clearAll()
        addFiles(urls)
    }

    func setSecondComparisonFile(_ url: URL) {
        guard MetadataWorkspace.isSupported(url) else { return }
        compareSecondURL = url
        refreshComparison()
    }

    func removeFile(at offsets: IndexSet) {
        guard !isWorking || action == .specMatrix else { return }
        for index in offsets.sorted(by: >) where inputURLs.indices.contains(index) {
            inputURLs.remove(at: index)
        }
        onInputsChanged()
    }

    func removeFile(url: URL) {
        guard !isWorking || action == .specMatrix else { return }
        let targetPath = url.standardizedFileURL.path
        inputURLs.removeAll { $0.standardizedFileURL.path == targetPath }
        error = nil
        onInputsChanged()
    }

    func cancelWork() {
        currentTask?.cancel()
        currentTask = nil
        scrubAuditTask?.cancel()
        scrubAuditTask = nil
        isWorking = false
        isAuditingScrubInputs = false
    }

    func clearAll() {
        currentTask?.cancel()
        currentTask = nil
        scrubAuditTask?.cancel()
        scrubAuditTask = nil
        exportCopyTask?.cancel()
        exportCopyTask = nil
        let dirsToRemove = scrubResults.map { $0.outputURL.deletingLastPathComponent() }
        if !dirsToRemove.isEmpty {
            let tempStore = store
            Task.detached(priority: .utility) {
                for dir in dirsToRemove {
                    tempStore.removeItem(at: dir)
                }
            }
        }
        scrubResults = []
        scrubAuditReport = nil
        isAuditingScrubInputs = false
        inputURLs = []
        inspectedInventory = nil
        inspectedAuditReport = nil
        copiedExportFormat = nil
        compareSecondURL = nil
        comparison = nil
        specMatrixReport = nil
        specMatrixOnlyDifferences = false
        copiedMatrixExportFormat = nil
        datePreviews = []
        renamePlan = []
        error = nil
        dateStatusMessage = nil
        renameStatusMessage = nil
        isWorking = false
    }

    /// Resets transient UI state when navigating back on iOS, preserving scrubbed output files recorded in the vault.
    func resetForReentry() {
        currentTask?.cancel()
        currentTask = nil
        scrubAuditTask?.cancel()
        scrubAuditTask = nil
        exportCopyTask?.cancel()
        exportCopyTask = nil
        let dirsToRemove = scrubResults
            .map { $0.outputURL.deletingLastPathComponent() }
            .filter { recentOutputs?.containsAnyFile(in: $0) != true }
        if !dirsToRemove.isEmpty {
            let tempStore = store
            Task.detached(priority: .utility) {
                for dir in dirsToRemove {
                    tempStore.removeItem(at: dir)
                }
            }
        }
        scrubResults = []
        scrubAuditReport = nil
        isAuditingScrubInputs = false
        inputURLs = []
        inspectedInventory = nil
        inspectedAuditReport = nil
        copiedExportFormat = nil
        compareSecondURL = nil
        comparison = nil
        specMatrixReport = nil
        specMatrixOnlyDifferences = false
        copiedMatrixExportFormat = nil
        datePreviews = []
        lastDateUndoReceipt = nil
        renamePlan = []
        smartStemOverrides = [:]
        lastRenameUndoReceipt = nil
        error = nil
        dateStatusMessage = nil
        renameStatusMessage = nil
        isWorking = false
    }

    func cancelAndWait() async {
        currentTask?.cancel()
        scrubAuditTask?.cancel()
        exportCopyTask?.cancel()
        await currentTask?.value
        await scrubAuditTask?.value
        await exportCopyTask?.value
        currentTask = nil
        scrubAuditTask = nil
        exportCopyTask = nil
    }

    func waitForCurrentWork() async {
        await currentTask?.value
    }

    private func onInputsChanged() {
        switch action {
        case .scrub:
            scrubResults = []
            refreshScrubAudit()
        case .inspect:
            refreshInspection()
        case .specMatrix:
            refreshSpecMatrix()
        case .fixDates:
            refreshDatePreview()
        case .rename:
            refreshRenamePlan()
        }
    }

    // MARK: - Scrubbing

    func applyPrivacyProfile(_ profile: MetadataPrivacyProfile) {
        scrubOptions = profile.scrubOptions
    }

    private func refreshScrubAudit() {
        scrubAuditTask?.cancel()
        guard !inputURLs.isEmpty else {
            scrubAuditReport = nil
            isAuditingScrubInputs = false
            return
        }
        let urls = inputURLs
        isAuditingScrubInputs = true

        scrubAuditTask = Task { [weak self] in
            let report = await Task.detached(priority: .userInitiated) { () -> PrivacyAuditReport? in
                var reports: [PrivacyAuditReport] = []
                for url in urls {
                    if Task.isCancelled { return nil }
                    if let inventory = try? await MetadataInspectorService.inventory(of: url) {
                        reports.append(MetadataPrivacyAuditor.audit(inventory))
                    }
                }
                guard !Task.isCancelled, !reports.isEmpty else { return nil }
                return PrivacyAuditReport.aggregate(reports)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.scrubAuditReport = report
            self.isAuditingScrubInputs = false
        }
    }

    func runScrub() {
        guard !isWorking, !inputURLs.isEmpty else { return }
        error = nil
        scrubResults = []
        isWorking = true
        let urls = inputURLs
        let options = scrubOptions
        let store = self.store
        let sweepTask = self.startupSweepTask
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        currentTask = Task { [weak self] in
            defer {
                if let token {
                    Task { @MainActor in gate?.endIndependentWork(token) }
                }
            }
            var built: [MetadataScrubResult] = []
            var firstError: String?
            do {
                if let sweepTask {
                    await sweepTask.value
                }
                try Task.checkCancellation()
                let worker = Task.detached(priority: .userInitiated) {
                    () async throws -> ([MetadataScrubResult], String?) in
                    try Task.checkCancellation()
                    let outputDir = try store.makeOutputDirectory(prefix: "scrubbed")
                    var results: [MetadataScrubResult] = []
                    do {
                        for url in urls {
                            try Task.checkCancellation()
                            let result = try await MetadataScrubber.scrub(
                                sourceURL: url, destinationDirectory: outputDir, options: options)
                            results.append(result)
                        }
                        return (results, nil)
                    } catch is CancellationError {
                        store.removeItem(at: outputDir)
                        throw CancellationError()
                    } catch {
                        if results.isEmpty {
                            store.removeItem(at: outputDir)
                        }
                        return (results, error.localizedDescription)
                    }
                }
                let outcome = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                built = outcome.0
                firstError = outcome.1
            } catch is CancellationError {
                firstError = nil
            } catch {
                firstError = error.localizedDescription
            }

            await MainActor.run {
                guard let self else { return }
                self.scrubResults = built
                if !built.isEmpty {
                    self.recentOutputs?.record(
                        toolID: MetadataTool().id,
                        actionTitle: self.action.title,
                        outputs: built.map(\.outputURL),
                        inputCount: built.count
                    )
                }
                if let firstError { self.error = firstError }
                self.isWorking = false
            }
        }
    }

    // MARK: - Inspection & Comparison

    private func refreshInspection() {
        currentTask?.cancel()
        exportCopyTask?.cancel()
        comparison = nil
        copiedExportFormat = nil
        guard let first = inputURLs.first else {
            inspectedInventory = nil
            inspectedAuditReport = nil
            return
        }
        isWorking = true
        let second = compareSecondURL ?? (inputURLs.count >= 2 ? inputURLs[1] : nil)

        currentTask = Task { [weak self] in
            do {
                let (inventory, auditReport, diffResult) = try await Task.detached(priority: .userInitiated) {
                    let inventory = try await MetadataInspectorService.inventory(of: first)
                    let report = MetadataPrivacyAuditor.audit(inventory)
                    let diffResult: MetadataComparisonResult? =
                        if let second {
                            try await MetadataInspectorService.compare(first: first, second: second)
                        } else {
                            nil
                        }
                    return (inventory, report, diffResult)
                }.value
                try Task.checkCancellation()
                guard let self else { return }
                self.inspectedInventory = inventory
                self.inspectedAuditReport = auditReport
                self.comparison = diffResult
                self.isWorking = false
            } catch is CancellationError {
                self?.isWorking = false
            } catch {
                self?.error = error.localizedDescription
                self?.isWorking = false
            }
        }
    }

    func copyInspectedMetadata(as format: MetadataExportFormat, pasteboard: (any Pasteboarding)? = nil) {
        guard let inventory = inspectedInventory else { return }
        exportCopyTask?.cancel()
        let targetPasteboard = pasteboard ?? SystemPasteboard()

        exportCopyTask = Task { [weak self] in
            let exported: String
            do {
                exported = try await Task.detached(priority: .userInitiated) {
                    switch format {
                    case .json: try MetadataPrivacyAuditor.exportJSON(inventory)
                    case .csv: MetadataPrivacyAuditor.exportCSV(inventory)
                    }
                }.value
            } catch is CancellationError {
                return
            } catch {
                self?.error = "Could not export metadata: \(error.localizedDescription)"
                return
            }
            guard !Task.isCancelled, let self else { return }
            targetPasteboard.copy(text: exported)
            self.copiedExportFormat = format
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled, self.copiedExportFormat == format {
                self.copiedExportFormat = nil
            }
        }
    }

    private func refreshComparison() {
        refreshInspection()
    }

    // MARK: - Spec Matrix

    private func refreshSpecMatrix() {
        currentTask?.cancel()
        exportCopyTask?.cancel()
        copiedMatrixExportFormat = nil
        guard !inputURLs.isEmpty else {
            specMatrixReport = nil
            isWorking = false
            return
        }
        let urls = Array(inputURLs.prefix(MediaSpecMatrixAnalyzer.maxFiles))
        isWorking = true

        currentTask = Task { [weak self] in
            let report = await MediaSpecMatrixAnalyzer.analyze(urls: urls)
            guard let self, !Task.isCancelled else { return }
            self.specMatrixReport = report
            self.isWorking = false
        }
    }

    func copySpecMatrix(as format: SpecMatrixExportFormat, pasteboard: (any Pasteboarding)? = nil) {
        guard let report = specMatrixReport, !report.columns.isEmpty else { return }
        exportCopyTask?.cancel()
        let onlyDifferences = specMatrixOnlyDifferences
        let targetPasteboard = pasteboard ?? SystemPasteboard()
        let exported: String =
            switch format {
            case .markdown: MediaSpecMatrixExporter.markdown(report, onlyDifferences: onlyDifferences)
            case .csv: MediaSpecMatrixExporter.csv(report, onlyDifferences: onlyDifferences)
            }
        targetPasteboard.copy(text: exported)
        copiedMatrixExportFormat = format
        exportCopyTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled, self.copiedMatrixExportFormat == format else { return }
            self.copiedMatrixExportFormat = nil
        }
    }

    // MARK: - Capture Date Fixer

    private func refreshDatePreview() {
        currentTask?.cancel()
        guard !inputURLs.isEmpty else {
            datePreviews = []
            isWorking = false
            return
        }
        let urls = inputURLs
        let mode: DateFixMode = useShiftHours ? .shift(seconds: shiftHours * 3600) : .syncFileDatesToCapture
        isWorking = true

        currentTask = Task { [weak self] in
            let previews = await CaptureDateFixer.preview(urls: urls, mode: mode)
            await MainActor.run {
                guard let self else { return }
                if !Task.isCancelled {
                    self.datePreviews = previews
                }
                self.isWorking = false
            }
        }
    }

    func applyDateFixes() {
        guard !isWorking, !datePreviews.isEmpty else { return }
        error = nil
        isWorking = true
        let previews = datePreviews
        currentTask = Task { [weak self] in
            do {
                let receipt = try await Task.detached(priority: .userInitiated) {
                    try CaptureDateFixer.apply(previews: previews)
                }.value
                await MainActor.run {
                    guard let self else { return }
                    self.lastDateUndoReceipt = receipt
                    self.dateStatusMessage = receipt.appliedDateDescription
                    self.isWorking = false
                    self.refreshDatePreview()
                }
            } catch is CancellationError {
                await MainActor.run { self?.isWorking = false }
            } catch {
                await MainActor.run {
                    self?.error = error.localizedDescription
                    self?.isWorking = false
                }
            }
        }
    }

    func undoLastDateFix() {
        guard !isWorking, let receipt = lastDateUndoReceipt else { return }
        error = nil
        isWorking = true
        currentTask = Task { [weak self] in
            do {
                try await Task.detached(priority: .userInitiated) {
                    try CaptureDateFixer.undo(receipt)
                }.value
                await MainActor.run {
                    guard let self else { return }
                    self.lastDateUndoReceipt = nil
                    self.dateStatusMessage = "Restored previous file dates."
                    self.isWorking = false
                    self.refreshDatePreview()
                }
            } catch is CancellationError {
                await MainActor.run { self?.isWorking = false }
            } catch {
                await MainActor.run {
                    self?.error = error.localizedDescription
                    self?.isWorking = false
                }
            }
        }
    }

    // MARK: - Batch Rename

    private func refreshRenamePlan() {
        currentTask?.cancel()
        guard !inputURLs.isEmpty else {
            renamePlan = []
            isWorking = false
            return
        }
        let urls = inputURLs
        let template = customTemplate
        let start = max(1, startingCounter)
        let style = caseStyle
        let overrides = smartStemOverrides
        isWorking = true

        currentTask = Task { [weak self] in
            let plan = await BatchRenamer.plan(
                urls: urls, template: template, startingCounter: start, caseStyle: style,
                smartStemOverrides: overrides)
            await MainActor.run {
                guard let self else { return }
                if !Task.isCancelled {
                    self.renamePlan = plan
                }
                self.isWorking = false
            }
        }
    }

    func suggestSmartNames() {
        guard canSuggestSmartNames, let client = assistantClient else { return }
        let urls = inputURLs
        error = nil
        isWorking = true
        currentTask = Task { [weak self] in
            let suggested = await SmartNameSuggester.suggestStems(for: urls, using: client)
            await MainActor.run {
                guard let self else { return }
                self.isWorking = false
                guard !Task.isCancelled else { return }
                self.smartStemOverrides = suggested
                let countText = suggested.count == 1 ? "file" : "files"
                self.renameStatusMessage =
                    suggested.isEmpty
                    ? "No document text found to suggest names."
                    : "Suggested smart names for \(suggested.count) \(countText)."
                self.refreshRenamePlan()
            }
        }
    }

    func clearSmartNames() {
        smartStemOverrides = [:]
        refreshRenamePlan()
    }

    func applyBatchRename() {
        guard !isWorking, !renamePlan.isEmpty else { return }
        error = nil
        isWorking = true
        let plan = renamePlan
        currentTask = Task { [weak self] in
            do {
                let receipt = try await Task.detached(priority: .userInitiated) {
                    try BatchRenamer.execute(plan: plan)
                }.value
                await MainActor.run {
                    guard let self else { return }
                    self.isWorking = false
                    guard !receipt.moves.isEmpty else {
                        self.renameStatusMessage = "All filenames already match the pattern."
                        return
                    }
                    self.lastRenameUndoReceipt = receipt
                    let mapped = Dictionary(
                        uniqueKeysWithValues: receipt.moves.map { ($0.fromURL.standardizedFileURL.path, $0.toURL) })
                    self.inputURLs = self.inputURLs.map { mapped[$0.standardizedFileURL.path] ?? $0 }
                    self.renameStatusMessage =
                        receipt.moves.count == 1 ? "Renamed 1 file." : "Renamed \(receipt.moves.count) files."
                    self.refreshRenamePlan()
                }
            } catch is CancellationError {
                await MainActor.run { self?.isWorking = false }
            } catch {
                await MainActor.run {
                    self?.error = error.localizedDescription
                    self?.isWorking = false
                }
            }
        }
    }

    func undoLastRename() {
        guard !isWorking, let receipt = lastRenameUndoReceipt else { return }
        error = nil
        isWorking = true
        currentTask = Task { [weak self] in
            do {
                try await Task.detached(priority: .userInitiated) {
                    try BatchRenamer.undo(receipt)
                }.value
                await MainActor.run {
                    guard let self else { return }
                    let reverseMap = Dictionary(
                        uniqueKeysWithValues: receipt.moves.map { ($0.toURL.standardizedFileURL.path, $0.fromURL) })
                    self.inputURLs = self.inputURLs.map { reverseMap[$0.standardizedFileURL.path] ?? $0 }
                    self.lastRenameUndoReceipt = nil
                    self.renameStatusMessage = "Restored original filenames."
                    self.isWorking = false
                    self.refreshRenamePlan()
                }
            } catch is CancellationError {
                await MainActor.run { self?.isWorking = false }
            } catch {
                await MainActor.run {
                    self?.error = error.localizedDescription
                    self?.isWorking = false
                }
            }
        }
    }
}
