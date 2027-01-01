import AppCore
import Foundation
import Observation
import PhotosLibrary

/// Shared workspace owning the Clean & Dedupe actions.
@MainActor
@Observable
public final class CleanerWorkspace {
    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let trasher: any FileTrasher
    @ObservationIgnored private let photoStore: any PhotoStore
    @ObservationIgnored private var models: [CleanerAction: CleanerToolModel] = [:]
    public let folderDiffModel: FolderDiffViewModel
    public let organizerModel: SmartFolderOrganizerViewModel
    public let photosDeepHygieneModel: PhotosDeepHygieneViewModel

    public init(
        relaunchGate: RelaunchGate? = nil,
        trasher: any FileTrasher = SystemFileTrasher(),
        photoStore: any PhotoStore = PhotoKitStore()
    ) {
        self.relaunchGate = relaunchGate
        self.trasher = trasher
        self.photoStore = photoStore
        self.folderDiffModel = FolderDiffViewModel(relaunchGate: relaunchGate, trasher: trasher)
        self.organizerModel = SmartFolderOrganizerViewModel(relaunchGate: relaunchGate)
        self.photosDeepHygieneModel = PhotosDeepHygieneViewModel(photoStore: photoStore, relaunchGate: relaunchGate)
        build()
    }

    private func build() {
        for action in CleanerAction.allCases {
            models[action] = CleanerToolModel(
                action: action, relaunchGate: relaunchGate, trasher: trasher, photoStore: photoStore)
        }
    }

    public var hasWork: Bool {
        folderDiffModel.isWorking
            || organizerModel.isWorking
            || photosDeepHygieneModel.isWorking
            || models.values.contains(where: \.isWorking)
    }

    public func receive(urls: [URL], action: CleanerAction = .duplicates) {
        if action == .folderDiff {
            folderDiffModel.receiveFolders(urls)
            return
        }
        if action == .organizeFolder {
            organizerModel.receiveFolders(urls)
            return
        }
        if action == .photosDeepHygiene {
            return
        }
        model(for: action).addLocations(urls)
    }

    func model(for action: CleanerAction) -> CleanerToolModel {
        guard let model = models[action] else { preconditionFailure("Missing model for \(action)") }
        return model
    }

    /// Resets transient UI state for a specific Clean & Dedupe page when navigating back on iOS.
    public func reset(page: String?) {
        guard let page, let action = CleanerAction.from(page: page) else { return }
        switch action {
        case .folderDiff:
            folderDiffModel.clearAll()
        case .organizeFolder:
            organizerModel.clearAll()
        case .photosDeepHygiene:
            photosDeepHygieneModel.clear()
        case .duplicates, .clutter, .photosAudit:
            models[action]?.clearAll()
        }
    }

    public func cancelAllAndWait() async {
        await folderDiffModel.cancelAndWait()
        await organizerModel.cancelAndWait()
        await photosDeepHygieneModel.cancelAndWait()
        for model in models.values {
            await model.cancelAndWait()
        }
    }
}

/// Observable state for scanning duplicates/bursts or folder clutter and confirming Trash moves.
@MainActor
@Observable
final class CleanerToolModel {
    let action: CleanerAction
    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let trasher: any FileTrasher
    @ObservationIgnored private let photoStore: any PhotoStore
    @ObservationIgnored private var currentTask: Task<Void, Never>?

    private(set) var targetURLs: [URL] = []
    private(set) var isWorking = false
    private(set) var workingLabel = "Scanning…"
    private(set) var hasCompletedScan = false
    var error: String?

    // Duplicates state
    var sensitivity: SimilaritySensitivity = .balanced
    private(set) var clusters: [DuplicateCluster] = []
    private(set) var markedForTrashIDs: Set<String> = []

    // Clutter & Storage Audit state
    var minLargeFileThreshold: ClutterSizeThreshold = .mb25
    var includeScreenshots = true
    var includeScreenRecordings = true
    private(set) var clutterItems: [ClutterItem] = []
    private(set) var storageBreakdown: StorageBreakdownReport?
    var selectedBreakdownCategory: StorageCategory?

    // Photos Audit state
    private(set) var photosReport: PhotosHygieneReport?
    private(set) var markedPhotoIDs: Set<String> = []
    private(set) var photosAuthorizationNeeded = false

    // Trash completion state
    private(set) var lastTrashSummary: TrashBatchSummary?

    init(
        action: CleanerAction,
        relaunchGate: RelaunchGate? = nil,
        trasher: any FileTrasher = SystemFileTrasher(),
        photoStore: any PhotoStore = PhotoKitStore()
    ) {
        self.action = action
        self.relaunchGate = relaunchGate
        self.trasher = trasher
        self.photoStore = photoStore
    }

    // MARK: - Folder / File Selection

    func addLocations(_ urls: [URL]) {
        guard !isWorking else { return }
        error = nil
        hasCompletedScan = false
        var seen = Set(targetURLs.map { $0.standardizedFileURL.path })
        for url in urls {
            let path = url.standardizedFileURL.path
            if seen.insert(path).inserted {
                targetURLs.append(url)
            }
        }
    }

    func removeLocation(at offsets: IndexSet) {
        guard !isWorking else { return }
        targetURLs.remove(atOffsets: offsets)
        hasCompletedScan = false
        if targetURLs.isEmpty {
            storageBreakdown = nil
            selectedBreakdownCategory = nil
        }
    }

    func cancelWork() {
        currentTask?.cancel()
        currentTask = nil
        isWorking = false
    }

    func clearAll() {
        currentTask?.cancel()
        currentTask = nil
        targetURLs = []
        clusters = []
        clutterItems = []
        storageBreakdown = nil
        selectedBreakdownCategory = nil
        photosReport = nil
        markedPhotoIDs = []
        photosAuthorizationNeeded = false
        markedForTrashIDs = []
        lastTrashSummary = nil
        hasCompletedScan = false
        isWorking = false
        error = nil
    }

    func cancelAndWait() async {
        currentTask?.cancel()
        await currentTask?.value
        currentTask = nil
    }

    // MARK: - Scanning

    func startScan() {
        if action == .photosAudit {
            startPhotosAudit()
            return
        }
        guard action != .folderDiff && action != .organizeFolder && action != .photosDeepHygiene else { return }
        guard !isWorking, !targetURLs.isEmpty else { return }
        error = nil
        lastTrashSummary = nil
        hasCompletedScan = false
        workingLabel = "Scanning…"
        isWorking = true
        let roots = targetURLs
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        if action == .duplicates {
            let currentSensitivity = sensitivity
            currentTask = Task { [weak self] in
                defer {
                    if let token {
                        Task { @MainActor in gate?.endIndependentWork(token) }
                    }
                }
                do {
                    let found = try await DuplicateFinder.scan(urls: roots, sensitivity: currentSensitivity)
                    try Task.checkCancellation()
                    let autoMarked = Set(
                        found.flatMap { cluster in
                            cluster.items.filter { $0.id != cluster.recommendedKeepID }.map(\.id)
                        })
                    await MainActor.run {
                        guard let self else { return }
                        self.clusters = found
                        self.markedForTrashIDs = autoMarked
                        self.hasCompletedScan = true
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
        } else {
            let threshold = minLargeFileThreshold.rawValue
            let screenshots = includeScreenshots
            let recordings = includeScreenRecordings
            currentTask = Task { [weak self] in
                defer {
                    if let token {
                        Task { @MainActor in gate?.endIndependentWork(token) }
                    }
                }
                do {
                    async let clutterTask = FolderClutterScanner.scan(
                        urls: roots,
                        minLargeFileBytes: threshold,
                        includeScreenshots: screenshots,
                        includeScreenRecordings: recordings)
                    async let breakdownTask = StorageBreakdownAnalyzer.analyze(urls: roots)
                    let (found, report) = try await (clutterTask, breakdownTask)
                    try Task.checkCancellation()
                    await MainActor.run {
                        guard let self else { return }
                        self.clutterItems = found
                        self.storageBreakdown = report
                        self.selectedBreakdownCategory = nil
                        self.markedForTrashIDs = []
                        self.hasCompletedScan = true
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
    }

    private func startPhotosAudit() {
        guard !isWorking else { return }
        error = nil
        lastTrashSummary = nil
        photosAuthorizationNeeded = false
        workingLabel = "Auditing Photos library…"
        isWorking = true
        let store = photoStore
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        currentTask = Task { [weak self] in
            defer {
                if let token {
                    Task { @MainActor in gate?.endIndependentWork(token) }
                }
            }
            var auth = await store.authorization()
            if auth == .notDetermined {
                auth = await store.requestAuthorization()
            }
            guard auth.allowsReading else {
                await MainActor.run {
                    self?.photosAuthorizationNeeded = true
                    self?.isWorking = false
                }
                return
            }
            do {
                let report = try await PhotosHygieneAuditor.audit(store: store)
                try Task.checkCancellation()
                await MainActor.run {
                    guard let self else { return }
                    self.photosReport = report
                    self.markedPhotoIDs = []
                    self.hasCompletedScan = true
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

    func togglePhotoMark(id: String) {
        if markedPhotoIDs.contains(id) {
            markedPhotoIDs.remove(id)
        } else {
            markedPhotoIDs.insert(id)
        }
    }

    var markedPhotoTotalBytes: Int64 {
        guard let report = photosReport else { return 0 }
        return report.findings.filter { markedPhotoIDs.contains($0.id) }.reduce(0) { $0 + $1.totalBytes }
    }

    func moveMarkedPhotosToRecentlyDeleted() {
        let ids = Array(markedPhotoIDs)
        guard !isWorking, !ids.isEmpty else { return }
        error = nil
        workingLabel = "Moving to Recently Deleted…"
        isWorking = true
        let store = photoStore
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        currentTask = Task { [weak self] in
            defer {
                if let token {
                    Task { @MainActor in gate?.endIndependentWork(token) }
                }
            }
            do {
                try await PhotosHygieneAuditor.deleteSelected(ids: ids, store: store)
                let updatedReport = try await PhotosHygieneAuditor.audit(store: store)
                await MainActor.run {
                    guard let self else { return }
                    self.photosReport = updatedReport
                    self.markedPhotoIDs = []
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

    // MARK: - Safe Guarded Selection

    /// Toggles trash mark on an item, refusing to mark the final remaining copy in a duplicate cluster.
    func toggleTrashMark(itemID: String) {
        if markedForTrashIDs.contains(itemID) {
            markedForTrashIDs.remove(itemID)
            return
        }
        if action == .duplicates,
            let cluster = clusters.first(where: { $0.items.contains(where: { $0.id == itemID }) })
        {
            let remainingKept = cluster.items.filter { $0.id != itemID && !markedForTrashIDs.contains($0.id) }
            guard !remainingKept.isEmpty else {
                error = "Keep at least one copy from each duplicate group."
                return
            }
        }
        error = nil
        markedForTrashIDs.insert(itemID)
    }

    private var markedClutterAndBreakdownEntries: [(id: String, url: URL, byteSize: Int64)] {
        var seen = Set<String>()
        var result: [(id: String, url: URL, byteSize: Int64)] = []
        if let breakdown = storageBreakdown {
            for entry in breakdown.largestFiles where markedForTrashIDs.contains(entry.id) {
                if seen.insert(entry.id).inserted {
                    result.append((entry.id, entry.url, entry.byteSize))
                }
            }
            for category in StorageCategory.allCases {
                let entries = breakdown.categoryLargestEntries[category] ?? []
                for entry in entries where markedForTrashIDs.contains(entry.id) {
                    if seen.insert(entry.id).inserted {
                        result.append((entry.id, entry.url, entry.byteSize))
                    }
                }
            }
        }
        for item in clutterItems where markedForTrashIDs.contains(item.id) {
            if seen.insert(item.id).inserted {
                result.append((item.id, item.url, item.fileSize))
            }
        }
        return result
    }

    var markedURLs: [URL] {
        switch action {
        case .duplicates:
            clusters.flatMap(\.items).filter { markedForTrashIDs.contains($0.id) }.map(\.url)
        case .clutter:
            markedClutterAndBreakdownEntries.map(\.url)
        case .photosAudit, .photosDeepHygiene, .folderDiff, .organizeFolder:
            []
        }
    }

    var markedTotalBytes: Int64 {
        switch action {
        case .duplicates:
            clusters.flatMap(\.items).filter { markedForTrashIDs.contains($0.id) }.reduce(0) { $0 + $1.fileSize }
        case .clutter:
            markedClutterAndBreakdownEntries.reduce(0) { $0 + $1.byteSize }
        case .photosAudit, .photosDeepHygiene, .folderDiff, .organizeFolder:
            0
        }
    }

    // MARK: - Trash Execution (Requires Explicit User Confirmation)

    func moveMarkedToTrash() {
        let urls = markedURLs
        guard !isWorking, !urls.isEmpty else { return }
        let removedAuditEntries = action == .clutter ? markedClutterAndBreakdownEntries : []
        error = nil
        workingLabel = "Moving to Trash…"
        isWorking = true
        let trasher = self.trasher
        let gate = relaunchGate
        let token = gate?.beginIndependentWork()

        currentTask = Task { [weak self] in
            defer {
                if let token {
                    Task { @MainActor in gate?.endIndependentWork(token) }
                }
            }
            do {
                let summary = try await CleanerTrashService.moveToTrash(urls: urls, trasher: trasher)
                let removedPaths = Set(urls.map { $0.standardizedFileURL.path })
                await MainActor.run {
                    guard let self else { return }
                    self.lastTrashSummary = summary
                    self.markedForTrashIDs.subtract(removedPaths)
                    self.clusters = self.clusters.compactMap { cluster in
                        let kept = cluster.items.filter { !removedPaths.contains($0.id) }
                        guard kept.count >= 2 else { return nil }
                        let keeperID =
                            kept.contains(where: { $0.id == cluster.recommendedKeepID })
                            ? cluster.recommendedKeepID : DuplicateFinder.chooseKeeper(from: kept).id
                        return DuplicateCluster(
                            id: cluster.id, kind: cluster.kind, items: kept, recommendedKeepID: keeperID)
                    }
                    self.clutterItems.removeAll { removedPaths.contains($0.id) }
                    if !removedAuditEntries.isEmpty {
                        self.storageBreakdown = self.storageBreakdown?.removing(entries: removedAuditEntries)
                    }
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
}
