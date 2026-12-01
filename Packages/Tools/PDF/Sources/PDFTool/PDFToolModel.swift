import AppCore
import Foundation
import Observation

/// One chosen file: shown at once, filled in when it has been read.
struct PDFDocumentItem: Identifiable, Equatable {
    let id: UUID
    let url: URL
    var info: PDFDocumentInfo?
    var name: String { url.lastPathComponent }
}

/// A finished, verified copy waiting to be saved or shared.
struct PDFResult: Equatable {
    let url: URL
    let pageCount: Int?
    let byteSize: Int64
    var replacementEvidence: PDFReplacementEvidence? = nil
}

struct PDFReplacementEvidence: Equatable, Sendable {
    let sourceIdentities: [PDFSourceIdentity?]
    let sourceDigests: [PDFReplacement.Digest]
    let outputDigest: PDFReplacement.Digest
}

/// A plain statement above the content: why the chosen file can't be used, or what went wrong.
struct PDFNotice: Equatable {
    enum Kind { case warning, failure }
    let kind: Kind
    let text: String
    var symbol: String { kind == .warning ? "exclamationmark.triangle.fill" : "xmark.octagon.fill" }
}

enum PDFPasswordCheck: Equatable {
    case idle, checking, accepted, rejected
}

/// All five actions, owned by the app shell for its lifetime: switching screens never cancels work or loses a
/// result. One model per action keeps each action's files and options while the others are used.
@MainActor
@Observable
public final class PDFWorkspace {
    public let consent: PDFConsent
    let thumbnails = PDFThumbnailCache()
    @ObservationIgnored private let coordinator: PDFWorkCoordinator
    @ObservationIgnored private var models: [PDFAction: PDFToolModel] = [:]

    public init(relaunchGate: RelaunchGate? = nil, defaults: UserDefaults = .standard) {
        self.consent = PDFConsent(defaults: defaults)
        self.coordinator = PDFWorkCoordinator(relaunchGate: relaunchGate)
        self.session = PDFOutputSession.shared
        build()
    }

    init(coordinator: PDFWorkCoordinator, session: PDFOutputSession, consent: PDFConsent) {
        self.consent = consent
        self.coordinator = coordinator
        self.session = session
        build()
    }

    @ObservationIgnored private let session: PDFOutputSession

    private func build() {
        for action in PDFAction.allCases {
            models[action] = PDFToolModel(
                action: action, coordinator: coordinator, session: session, consent: consent, thumbnails: thumbnails)
        }
    }

    public var hasWork: Bool { coordinator.hasWork }

    /// Starts a Finder Services request: the PDFs go to the action's screen. A screen that is busy or showing a
    /// finished copy keeps what it has and says so, so files are never dropped silently.
    public func receive(_ request: PDFServiceRequest) {
        let model = model(for: request.action)
        guard model.canTakeFiles else {
            model.error = "Start over or wait for this PDF to finish, then choose the files again."
            return
        }
        model.add(request.urls)
    }

    func model(for action: PDFAction) -> PDFToolModel {
        guard let model = models[action] else { preconditionFailure("No model for \(action)") }
        return model
    }

    /// Quit and relaunch: stop accepting work, wait for running work to clean up, and remove finished copies.
    public func cancelAllAndWait() async {
        for model in models.values { model.stopReading() }
        await coordinator.cancelAllAndWait()
        for model in models.values { await model.removeResult() }
    }
}

/// The state and work of one PDF action.
@MainActor
@Observable
final class PDFToolModel {
    let action: PDFAction
    private(set) var documents: [PDFDocumentItem] = []
    var password = "" { didSet { passwordChanged() } }
    var confirmation = ""
    private(set) var selection = PDFPageSelection()
    /// Page index to the extra turn in degrees (90, 180 or 270); a page that is back to its start has no entry.
    private(set) var turns: [Int: Int] = [:]
    private(set) var progress: PDFProgress?
    private(set) var result: PDFResult?
    private(set) var replacedOriginal: String?
    private(set) var isReplacing = false
    private(set) var passwordCheck = PDFPasswordCheck.idle
    var error: String?
    var isShowingConsent = false
    private(set) var startsAfterConsent = false

    let consent: PDFConsent
    let thumbnails: PDFThumbnailCache
    @ObservationIgnored private let coordinator: PDFWorkCoordinator
    @ObservationIgnored private let session: PDFOutputSession
    @ObservationIgnored private var processingID: UUID?
    @ObservationIgnored private var readTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var checkTask: Task<Void, Never>?

    init(
        action: PDFAction, coordinator: PDFWorkCoordinator, session: PDFOutputSession, consent: PDFConsent,
        thumbnails: PDFThumbnailCache
    ) {
        self.action = action
        self.coordinator = coordinator
        self.session = session
        self.consent = consent
        self.thumbnails = thumbnails
    }

    var isWorking: Bool { processingID != nil }

    // MARK: Derived state

    var document: PDFDocumentItem? { documents.first }
    var pageCount: Int { document?.info?.pageCount ?? 0 }
    var isReading: Bool { documents.contains { $0.info == nil } }

    /// The reason the chosen files can't be used, if any, in the words the banner shows.
    var blocker: PDFNotice? {
        for item in documents {
            guard let info = item.info else { continue }
            let name = documents.count > 1 ? "“\(item.name)”" : "This PDF"
            if info.isLocked && action != .unlock {
                return PDFNotice(kind: .warning, text: "\(name) is locked. Unlock it first, then come back.")
            }
            if !info.isEncrypted && action == .unlock {
                return PDFNotice(kind: .warning, text: "\(name) has no password to remove.")
            }
            if !info.unsupported.isEmpty {
                let features = PDFFeature.sentence(info.unsupported)
                return PDFNotice(
                    kind: .warning, text: "\(name) has \(features) that a copy could lose, so no copy is made.")
            }
        }
        return nil
    }

    /// What the banner shows: a failure of the last run, else the reason the files can't be used.
    var notice: PDFNotice? { error.map { PDFNotice(kind: .failure, text: $0) } ?? blocker }

    /// The count the prominent button names.
    var unitCount: Int { action == .rotate ? turns.count : selection.count }

    var primaryTitle: String { action.primaryTitle(documents: documents.count, pages: unitCount) }

    var passwordsMatch: Bool { !confirmation.isEmpty && password == confirmation }
    var passwordIsAllowed: Bool { PDFPasswordPolicy.isValid(password) }

    var canStart: Bool {
        guard
            PDFCopyPolicy.canStart(
                inputCount: documents.count, isMerge: action == .merge, isWorking: isWorking, hasResult: result != nil,
                inputsReady: !isReading && blocker == nil)
        else { return false }
        switch action {
        case .lock: return passwordIsAllowed && password == confirmation
        case .unlock: return !password.isEmpty
        case .merge: return true
        case .extract: return !selection.isEmpty
        case .rotate: return !turns.isEmpty
        }
    }

    // MARK: Choosing

    var canTakeFiles: Bool { result == nil && !isWorking }

    /// Merge adds to the list; every other action takes the first file.
    func add(_ urls: [URL]) {
        let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
        guard !pdfs.isEmpty, result == nil, !isWorking else { return }
        error = nil
        if !action.takesSeveralFiles { removeAll() }
        for url in (action.takesSeveralFiles ? pdfs : [pdfs[0]]) {
            let item = PDFDocumentItem(id: UUID(), url: url)
            documents.append(item)
            read(item)
        }
    }

    func remove(at offsets: IndexSet) {
        guard !isWorking, result == nil else { return }
        for index in offsets.sorted(by: >) where documents.indices.contains(index) { forget(documents[index]) }
        documents.remove(atOffsets: offsets)
    }

    func remove(_ item: PDFDocumentItem) {
        guard let index = documents.firstIndex(of: item) else { return }
        remove(at: IndexSet(integer: index))
    }

    func move(from source: IndexSet, to destination: Int) {
        guard !isWorking, result == nil else { return }
        documents.move(fromOffsets: source, toOffset: destination)
    }

    private func read(_ item: PDFDocumentItem) {
        readTasks[item.id] = Task { [weak self] in
            let url = item.url
            let outcome = await Task.detached(priority: .userInitiated) {
                Result { try PDFDocumentInspector.inspect(url) }
            }.value
            guard !Task.isCancelled, let self else { return }
            readTasks[item.id] = nil
            guard let index = documents.firstIndex(where: { $0.id == item.id }) else { return }
            switch outcome {
            case .success(let info):
                documents[index].info = info
                if action.usesPages { selection.clear() }
            case .failure(let failure):
                documents.remove(at: index)
                error = failure.localizedDescription
                await thumbnails.drop(url)
            }
        }
    }

    private func forget(_ item: PDFDocumentItem) {
        readTasks[item.id]?.cancel()
        readTasks[item.id] = nil
        let thumbnails = thumbnails
        let url = item.url
        let stillUsed = documents.contains { $0.id != item.id && $0.url == url }
        if !stillUsed { Task { await thumbnails.drop(url) } }
    }

    private func removeAll() {
        for item in documents { forget(item) }
        documents = []
        selection.clear()
        turns = [:]
        clearSecrets()
        passwordCheck = .idle
    }

    // MARK: Pages

    func click(_ index: Int, command: Bool, shift: Bool) {
        guard !isWorking, (0..<pageCount).contains(index) else { return }
        selection.click(index, command: command, shift: shift)
    }

    func toggle(_ index: Int) {
        guard !isWorking, (0..<pageCount).contains(index) else { return }
        selection.toggle(index)
    }

    func selectAll() { if !isWorking { selection.selectAll(count: pageCount) } }
    func selectNone() { if !isWorking { selection.clear() } }

    func turn(_ degrees: Int) {
        guard action == .rotate, !isWorking else { return }
        for index in selection.selected {
            let net = ((turns[index, default: 0] + degrees) % 360 + 360) % 360
            turns[index] = net == 0 ? nil : net
        }
    }

    func turn(of index: Int) -> Int { turns[index, default: 0] }

    /// "Page 3, selected, rotated 90° clockwise", for VoiceOver.
    func pageDescription(_ index: Int) -> String {
        var parts = ["Page \(index + 1)"]
        if selection.contains(index) { parts.append("selected") }
        switch turn(of: index) {
        case 90: parts.append("rotated 90° clockwise")
        case 180: parts.append("rotated 180°")
        case 270: parts.append("rotated 90° counterclockwise")
        default: break
        }
        return parts.joined(separator: ", ")
    }

    // MARK: Password

    private func passwordChanged() {
        if error != nil, !isWorking { error = nil }
        guard action == .unlock else { return }
        checkTask?.cancel()
        guard !password.isEmpty, let item = document, item.info?.isEncrypted == true else {
            passwordCheck = .idle
            return
        }
        passwordCheck = .checking
        let url = item.url
        let typed = password
        checkTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let accepted = await Task.detached(priority: .userInitiated) {
                (try? PDFDocumentInspector.accepts(password: typed, for: url)) ?? false
            }.value
            guard !Task.isCancelled, let self else { return }
            passwordCheck = accepted ? .accepted : .rejected
        }
    }

    private func clearSecrets() {
        checkTask?.cancel()
        checkTask = nil
        password = ""
        confirmation = ""
    }

    // MARK: Running

    func cancel() {
        if let processingID { coordinator.cancel(processingID) }
    }

    func stopReading() {
        for task in readTasks.values { task.cancel() }
        readTasks = [:]
        checkTask?.cancel()
    }

    /// Removes the finished copy from disk and from the screen.
    func removeResult() async {
        guard let old = result else { return }
        result = nil
        await session.discard(old.url)
    }

    /// Back to an empty screen: the copy is removed, and the chosen files and options are forgotten. The originals are
    /// never touched.
    func startOver() {
        guard !isWorking else { return }
        let old = result
        result = nil
        if let old {
            let session = session
            Task { await session.discard(old.url) }
        }
        removeAll()
        replacedOriginal = nil
        error = nil
        progress = nil
    }

    func showAbout() {
        startsAfterConsent = false
        isShowingConsent = true
    }

    func consentContinue() {
        consent.acknowledge()
        isShowingConsent = false
        if startsAfterConsent {
            startsAfterConsent = false
            start()
        }
    }

    func consentCancel() {
        isShowingConsent = false
        startsAfterConsent = false
    }

    func start() {
        guard canStart else { return }
        guard consent.isAcknowledged else {
            startsAfterConsent = true
            isShowingConsent = true
            return
        }
        let operation: PDFOperation
        switch action {
        case .lock: operation = .protect(password)
        case .unlock: operation = .unlock(password)
        case .merge: operation = .merge
        case .extract: operation = .extract(pages: selection.ordered)
        case .rotate: operation = .rotate(turns)
        }
        let inputs = documents.map(\.url)
        let sourcePages = document?.info?.pageCount
        let name = PDFOutputName.make(inputs: inputs, operation: operation)
        let session = session
        error = nil
        progress = PDFProgress(completed: 0, total: 1)
        let report: @Sendable (PDFProgress) -> Void = { [weak self] value in
            Task { @MainActor in self?.advance(to: value) }
        }
        guard
            let id = coordinator.start({ [weak self] in
                var output: URL?
                var failure: String?
                var finished: PDFResult?
                do {
                    let destination = try await session.makeOutput(named: name)
                    output = destination
                    try Task.checkCancellation()
                    let worker = Task.detached(priority: .userInitiated) { () -> PDFResult in
                        let space = DiskSpaceCheck()
                        let owner = UUID()
                        defer { space.release(owner: owner) }
                        var sourceIdentities = [PDFSourceIdentity?](repeating: nil, count: inputs.count)
                        let staged = try PDFInputStager.stage(
                            inputs, beside: destination, space: space, owner: owner
                        ) { index, identity in sourceIdentities[index] = identity }
                        defer { for input in staged { try? FileManager.default.removeItem(at: input) } }
                        let sourceDigests = try staged.map { try PDFReplacement.digest($0) }
                        try PDFProcessor.run(
                            inputs: staged, output: destination, operation: operation, progress: report)
                        let info = try? PDFDocumentInspector.info(at: destination)
                        let size = Int64((try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                        let pages = (info?.isLocked ?? true) ? sourcePages : info?.pageCount
                        let evidence = PDFReplacementEvidence(
                            sourceIdentities: sourceIdentities, sourceDigests: sourceDigests,
                            outputDigest: try PDFReplacement.digest(destination))
                        return PDFResult(
                            url: destination, pageCount: pages, byteSize: size, replacementEvidence: evidence)
                    }
                    finished = try await withTaskCancellationHandler {
                        try await worker.value
                    } onCancel: {
                        worker.cancel()
                    }
                    try Task.checkCancellation()
                } catch {
                    finished = nil
                    failure = error is CancellationError ? "Cancelled." : Self.message(for: error)
                }
                if finished == nil, let output { await session.discard(output) }
                guard let self else {
                    if let finished { await session.discard(finished.url) }
                    return
                }
                result = finished
                error = failure
                clearSecrets()
                progress = nil
                processingID = nil
                if finished != nil { passwordCheck = .idle }
            })
        else {
            progress = nil
            error = "The app is closing."
            return
        }
        processingID = id
    }

    private func advance(to value: PDFProgress) {
        guard isWorking else { return }
        if value.completed >= (progress?.completed ?? 0) || value.total != progress?.total { progress = value }
    }

    var replaceableDocuments: [PDFDocumentItem] {
        guard replacedOriginal == nil, let evidence = result?.replacementEvidence else { return [] }
        return documents.enumerated().compactMap { index, item in
            evidence.sourceIdentities.indices.contains(index) && evidence.sourceIdentities[index] != nil ? item : nil
        }
    }

    func replaceOriginal(_ item: PDFDocumentItem) {
        guard !isWorking, replacedOriginal == nil, let result, let evidence = result.replacementEvidence,
            let index = documents.firstIndex(where: { $0.id == item.id }),
            evidence.sourceDigests.indices.contains(index),
            evidence.sourceIdentities.indices.contains(index), let sourceIdentity = evidence.sourceIdentities[index]
        else { return }
        let sourceDigest = evidence.sourceDigests[index]
        error = nil
        progress = nil
        isReplacing = true
        guard
            let id = coordinator.start({ [weak self] in
                let worker = Task.detached(priority: .userInitiated) {
                    try PDFReplacement.replace(
                        original: item.url, verifiedOutput: result.url, sourceIdentity: sourceIdentity,
                        sourceDigest: sourceDigest,
                        outputDigest: evidence.outputDigest)
                }
                do {
                    try await withTaskCancellationHandler {
                        try await worker.value
                    } onCancel: {
                        worker.cancel()
                    }
                    self?.replacedOriginal = item.name
                } catch {
                    self?.error = error is CancellationError ? "Cancelled." : error.localizedDescription
                }
                self?.isReplacing = false
                self?.processingID = nil
            })
        else {
            isReplacing = false
            error = "The app is closing."
            return
        }
        processingID = id
    }

    nonisolated static func message(for error: any Error) -> String {
        if case PDFError.password = error { return "That password didn’t unlock this PDF." }
        return error.localizedDescription
    }

    /// "Page 3 of 12", or a plain word for work without pages.
    var progressText: String {
        if isReplacing { return "Replacing…" }
        guard let progress else { return "Working…" }
        switch action {
        case .lock: return "Locking…"
        default: return "Page \(min(progress.completed + 1, progress.total)) of \(progress.total)"
        }
    }
}
