import AppCore
import Foundation
import Observation

enum PDFAction: String, CaseIterable, Identifiable {
    case protect = "Lock", unlock = "Unlock", merge = "Merge", extract = "Extract Pages", rotate = "Rotate Pages"
    var id: String { rawValue }
    var usesPageRange: Bool { self == .extract || self == .rotate }
}

/// The PDF tool's state and work. Owned by the app shell, so leaving the page neither cancels a run nor loses its
/// result.
@MainActor
@Observable
public final class PDFToolModel {
    private(set) var action: PDFAction = .protect
    private(set) var files: [URL] = []
    var password = ""
    var confirmation = ""
    var acknowledged = false
    var rotation = 90
    private(set) var firstPage = 1
    private(set) var lastPage = 1
    private(set) var pageCount: Int?
    private(set) var isReadingPages = false
    private(set) var isWorking = false
    private(set) var result: URL?
    var error: String?

    @ObservationIgnored private let coordinator: PDFWorkCoordinator
    @ObservationIgnored private let session: PDFOutputSession
    @ObservationIgnored private var processingID: UUID?
    @ObservationIgnored private var pageTask: Task<Void, Never>?

    public init(relaunchGate: RelaunchGate? = nil) {
        self.coordinator = PDFWorkCoordinator(relaunchGate: relaunchGate)
        self.session = PDFOutputSession.shared
    }

    init(coordinator: PDFWorkCoordinator, session: PDFOutputSession) {
        self.coordinator = coordinator
        self.session = session
    }

    public var hasWork: Bool { coordinator.hasWork }

    var canStart: Bool {
        PDFCopyPolicy.canStart(
            inputCount: files.count, isMerge: action == .merge, isWorking: isWorking, acknowledged: acknowledged,
            hasResult: result != nil, pagesReady: !action.usesPageRange || (pageCount != nil && !isReadingPages))
    }

    func select(_ newAction: PDFAction) {
        guard newAction != action else { return }
        action = newAction
        resetInputs()
    }

    func choose(_ urls: [URL]) {
        resetInputs()
        files = urls
        guard action.usesPageRange, let url = urls.first else { return }
        isReadingPages = true
        pageTask = Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                Result { try PDFPageCounter.pageCount(of: url) }
            }.value
            guard !Task.isCancelled, let self else { return }
            isReadingPages = false
            switch outcome {
            case .success(let count):
                pageCount = count
                firstPage = 1
                lastPage = count
            case .failure(let failure):
                files = []
                error = failure.localizedDescription
            }
        }
    }

    func moveFile(at index: Int, by offset: Int) {
        let target = index + offset
        guard files.indices.contains(index), files.indices.contains(target) else { return }
        files.swapAt(index, target)
    }

    func setFirstPage(_ value: Int) { applyRange(first: value, last: lastPage, changedFirst: true) }
    func setLastPage(_ value: Int) { applyRange(first: firstPage, last: value, changedFirst: false) }

    private func applyRange(first: Int, last: Int, changedFirst: Bool) {
        guard let pageCount else { return }
        (firstPage, lastPage) = PDFPageCounter.clamp(
            first: first, last: last, count: pageCount, changedFirst: changedFirst)
    }

    private func resetInputs() {
        pageTask?.cancel()
        pageTask = nil
        isReadingPages = false
        files = []
        pageCount = nil
        firstPage = 1
        lastPage = 1
        error = nil
        password = ""
        confirmation = ""
    }

    func cancel() {
        if let processingID { coordinator.cancel(processingID) }
    }

    func discardResult() {
        guard let old = result else { return }
        result = nil
        let session = session
        Task { await session.discard(old) }
    }

    /// Quit and relaunch: stop accepting work, wait for running work to clean up, and remove the finished copy.
    public func cancelAllAndWait() async {
        pageTask?.cancel()
        await coordinator.cancelAllAndWait()
        if let old = result {
            result = nil
            await session.discard(old)
        }
    }

    func start() {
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
            guard let pageCount, firstPage <= lastPage, lastPage <= pageCount else {
                error = "Check the page range."
                return
            }
            operation = action == .extract ? .extract(firstPage...lastPage) : .rotate(firstPage...lastPage, rotation)
        }
        let inputs = files
        guard result == nil, !isWorking else { return }
        let name = PDFOutputName.make(inputs: inputs, operation: operation)
        let session = session
        isWorking = true
        error = nil
        guard
            let id = coordinator.start({ [weak self] in
                var output: URL?
                var failure: String?
                var finished: URL?
                do {
                    let destination = try await session.makeOutput(named: name)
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
                    finished = destination
                } catch {
                    failure = error is CancellationError ? "Cancelled." : error.localizedDescription
                }
                if finished == nil, let output { await session.discard(output) }
                guard let self else {
                    if let finished { await session.discard(finished) }
                    return
                }
                result = finished
                error = failure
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
