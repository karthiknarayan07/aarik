import AppCore
import Foundation

/// Owns foreground PDF tasks so an update or quit cannot interrupt a write without cleanup.
@MainActor
public final class PDFWorkCoordinator {
    private let relaunchGate: RelaunchGate?
    private let activityStarter: any ActivityStarter
    private var activity: (any ActivityToken)?
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var isStopping = false

    public init(relaunchGate: RelaunchGate? = nil, activityStarter: any ActivityStarter = SystemActivityStarter()) {
        self.relaunchGate = relaunchGate
        self.activityStarter = activityStarter
    }

    public var hasWork: Bool { !tasks.isEmpty }

    @discardableResult
    public func start(_ work: @escaping @MainActor () async -> Void) -> UUID? {
        guard !isStopping else { return nil }
        let id = UUID()
        let gateID = relaunchGate?.beginIndependentWork()
        if tasks.isEmpty { activity = activityStarter.begin(reason: "Processing a PDF") }
        tasks[id] = Task {
            await work()
            tasks[id] = nil
            if tasks.isEmpty {
                activity?.end()
                activity = nil
            }
            if let gateID { relaunchGate?.endIndependentWork(gateID) }
        }
        return id
    }

    public func cancel(_ id: UUID) { tasks[id]?.cancel() }

    /// Stops accepting work, requests cancellation, and waits for every task to finish its cleanup.
    public func cancelAllAndWait() async {
        isStopping = true
        let running = Array(tasks.values)
        for task in running { task.cancel() }
        for task in running { await task.value }
    }
}
