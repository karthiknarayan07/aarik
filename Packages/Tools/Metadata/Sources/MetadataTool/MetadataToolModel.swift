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
    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let assistantClient: (any LanguageModelClient)?
    @ObservationIgnored private var models: [MetadataAction: MetadataToolModel] = [:]

    public init(
        relaunchGate: RelaunchGate? = nil,
        assistantClient: (any LanguageModelClient)? = nil
    ) {
        self.store = MetadataTemporaryStore()
        self.relaunchGate = relaunchGate
        self.assistantClient = assistantClient
        self.store.sweep()
        build()
    }

    init(
        store: MetadataTemporaryStore,
        relaunchGate: RelaunchGate? = nil,
        assistantClient: (any LanguageModelClient)? = nil
    ) {
        self.store = store
        self.relaunchGate = relaunchGate
        self.assistantClient = assistantClient
        self.store.sweep()
        build()
    }

    private func build() {
        for action in MetadataAction.allCases {
            models[action] = MetadataToolModel(
                action: action, store: store, relaunchGate: relaunchGate, assistantClient: assistantClient)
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

    public func cancelAllAndWait() async {
        for model in models.values {
            await model.cancelAndWait()
        }
        store.sweep()
    }

    static func isSupported(_ url: URL) -> Bool {
        MetadataTool.supportedExtensions.contains(url.pathExtension.lowercased())
    }
}

/// Observable per-action view model for Clean Metadata, Inspect & Compare, Fix Capture Dates, and Batch Rename.
@MainActor
@Observable
final class MetadataToolModel {
    let action: MetadataAction
    @ObservationIgnored private let store: MetadataTemporaryStore
    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let assistantClient: (any LanguageModelClient)?
    @ObservationIgnored private var currentTask: Task<Void, Never>?

    private(set) var inputURLs: [URL] = []
    private(set) var isWorking = false
    var error: String?

    // Scrub options & outputs
    var scrubOptions = MetadataScrubOptions.shareSafe
    private(set) var scrubResults: [MetadataScrubResult] = []

    // Inspect & Compare state
    private(set) var inspectedInventory: MetadataInventory?
    private(set) var compareSecondURL: URL?
    private(set) var comparison: MetadataComparisonResult?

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

    var canSuggestSmartNames: Bool {
        action == .rename && !inputURLs.isEmpty && !isWorking && assistantClient?.isAvailable == true
    }

    init(
        action: MetadataAction,
        store: MetadataTemporaryStore,
        relaunchGate: RelaunchGate? = nil,
        assistantClient: (any LanguageModelClient)? = nil
    ) {
        self.action = action
        self.store = store
        self.relaunchGate = relaunchGate
        self.assistantClient = assistantClient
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
        for url in filtered {
            let path = url.standardizedFileURL.path
            if seen.insert(path).inserted {
                inputURLs.append(url)
            }
        }
        onInputsChanged()
    }

    func setSecondComparisonFile(_ url: URL) {
        guard MetadataWorkspace.isSupported(url) else { return }
        compareSecondURL = url
        refreshComparison()
    }

    func removeFile(at offsets: IndexSet) {
        for index in offsets.sorted(by: >) where inputURLs.indices.contains(index) {
            inputURLs.remove(at: index)
        }
        onInputsChanged()
    }

    func clearAll() {
        currentTask?.cancel()
        currentTask = nil
        for result in scrubResults {
            store.removeItem(at: result.outputURL.deletingLastPathComponent())
        }
        scrubResults = []
        inputURLs = []
        inspectedInventory = nil
        compareSecondURL = nil
        comparison = nil
        datePreviews = []
        renamePlan = []
        error = nil
        dateStatusMessage = nil
        renameStatusMessage = nil
    }

    func cancelAndWait() async {
        currentTask?.cancel()
        await currentTask?.value
        currentTask = nil
    }

    private func onInputsChanged() {
        switch action {
        case .scrub:
            scrubResults = []
        case .inspect:
            refreshInspection()
        case .fixDates:
            refreshDatePreview()
        case .rename:
            refreshRenamePlan()
        }
    }

    // MARK: - Scrubbing

    func runScrub() {
        guard !isWorking, !inputURLs.isEmpty else { return }
        error = nil
        scrubResults = []
        isWorking = true
        let urls = inputURLs
        let options = scrubOptions
        let store = self.store
        let token = relaunchGate?.beginIndependentWork()

        currentTask = Task { [weak self] in
            defer {
                if let self, let token {
                    Task { @MainActor in self.relaunchGate?.endIndependentWork(token) }
                }
            }
            var built: [MetadataScrubResult] = []
            var firstError: String?
            do {
                let outputDir = try store.makeOutputDirectory(prefix: "scrubbed")
                for url in urls {
                    try Task.checkCancellation()
                    let result = try await MetadataScrubber.scrub(
                        sourceURL: url, destinationDirectory: outputDir, options: options)
                    built.append(result)
                }
            } catch is CancellationError {
                firstError = nil
            } catch {
                firstError = error.localizedDescription
            }

            await MainActor.run {
                guard let self else { return }
                self.scrubResults = built
                if let firstError { self.error = firstError }
                self.isWorking = false
            }
        }
    }

    // MARK: - Inspection & Comparison

    private func refreshInspection() {
        currentTask?.cancel()
        comparison = nil
        guard let first = inputURLs.first else {
            inspectedInventory = nil
            return
        }
        isWorking = true
        let second = compareSecondURL ?? (inputURLs.count >= 2 ? inputURLs[1] : nil)

        currentTask = Task { [weak self] in
            do {
                let inventory = try await MetadataInspectorService.inventory(of: first)
                let diffResult: MetadataComparisonResult? =
                    if let second {
                        try await MetadataInspectorService.compare(first: first, second: second)
                    } else {
                        nil
                    }
                try Task.checkCancellation()
                await MainActor.run {
                    guard let self else { return }
                    self.inspectedInventory = inventory
                    self.comparison = diffResult
                    self.isWorking = false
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

    private func refreshComparison() {
        refreshInspection()
    }

    // MARK: - Capture Date Fixer

    private func refreshDatePreview() {
        currentTask?.cancel()
        guard !inputURLs.isEmpty else {
            datePreviews = []
            return
        }
        let urls = inputURLs
        let mode: DateFixMode = useShiftHours ? .shift(seconds: shiftHours * 3600) : .syncFileDatesToCapture
        isWorking = true

        currentTask = Task { [weak self] in
            let previews = await CaptureDateFixer.preview(urls: urls, mode: mode)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self else { return }
                self.datePreviews = previews
                self.isWorking = false
            }
        }
    }

    func applyDateFixes() {
        guard !datePreviews.isEmpty else { return }
        error = nil
        do {
            let receipt = try CaptureDateFixer.apply(previews: datePreviews)
            lastDateUndoReceipt = receipt
            dateStatusMessage = receipt.appliedDateDescription
            refreshDatePreview()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func undoLastDateFix() {
        guard let receipt = lastDateUndoReceipt else { return }
        do {
            try CaptureDateFixer.undo(receipt)
            lastDateUndoReceipt = nil
            dateStatusMessage = "Restored previous file dates."
            refreshDatePreview()
        } catch {
            self.error = error.localizedDescription
        }
    }

    // MARK: - Batch Rename

    private func refreshRenamePlan() {
        currentTask?.cancel()
        guard !inputURLs.isEmpty else {
            renamePlan = []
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
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self else { return }
                self.renamePlan = plan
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
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self else { return }
                self.smartStemOverrides = suggested
                self.renameStatusMessage =
                    suggested.isEmpty
                    ? "No document text found to suggest names."
                    : "Suggested smart names for \(suggested.count) \(suggested.count == 1 ? "file" : "files")."
                self.isWorking = false
                self.refreshRenamePlan()
            }
        }
    }

    func clearSmartNames() {
        smartStemOverrides = [:]
        refreshRenamePlan()
    }

    func applyBatchRename() {
        guard !renamePlan.isEmpty else { return }
        error = nil
        do {
            let receipt = try BatchRenamer.execute(plan: renamePlan)
            guard !receipt.moves.isEmpty else {
                renameStatusMessage = "All filenames already match the pattern."
                return
            }
            lastRenameUndoReceipt = receipt
            // Update tracked file URLs to their newly renamed locations so repeated edits/undo stay accurate.
            let mapped = Dictionary(
                uniqueKeysWithValues: receipt.moves.map { ($0.fromURL.standardizedFileURL.path, $0.toURL) })
            inputURLs = inputURLs.map { mapped[$0.standardizedFileURL.path] ?? $0 }
            renameStatusMessage =
                receipt.moves.count == 1 ? "Renamed 1 file." : "Renamed \(receipt.moves.count) files."
            refreshRenamePlan()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func undoLastRename() {
        guard let receipt = lastRenameUndoReceipt else { return }
        error = nil
        do {
            try BatchRenamer.undo(receipt)
            let reverseMap = Dictionary(
                uniqueKeysWithValues: receipt.moves.map { ($0.toURL.standardizedFileURL.path, $0.fromURL) })
            inputURLs = inputURLs.map { reverseMap[$0.standardizedFileURL.path] ?? $0 }
            lastRenameUndoReceipt = nil
            renameStatusMessage = "Restored original filenames."
            refreshRenamePlan()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
