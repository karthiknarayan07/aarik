import AppKit
import Foundation

/// Observes display reconfigurations and system wake events to recover orphaned or notch-hidden status bar items.
@MainActor
final class StatusItemRecoveryMonitor {
    static let placementGenerationDefaultsKey = "menuBar.placementGeneration"

    private let defaults: UserDefaults
    private let appCenter: NotificationCenter
    private let workspaceCenter: NotificationCenter
    private let debounce: Duration

    private var appObserver: (any NSObjectProtocol)?
    private var workspaceObserver: (any NSObjectProtocol)?
    private var onRecover: (@MainActor () -> Void)?
    private var pendingRecoveryTask: Task<Void, Never>?

    /// Monotonic placement generation stored in `UserDefaults` for resetting stuck menu bar positions.
    var statusItemPlacementGeneration: Int {
        defaults.integer(forKey: Self.placementGenerationDefaultsKey)
    }

    /// Whether display and wake observers are currently installed.
    var isMonitoring: Bool {
        appObserver != nil || workspaceObserver != nil
    }

    init(
        defaults: UserDefaults = .standard,
        appCenter: NotificationCenter = .default,
        workspaceCenter: NotificationCenter? = nil,
        debounce: Duration = .zero
    ) {
        self.defaults = defaults
        self.appCenter = appCenter
        self.workspaceCenter = workspaceCenter ?? NSWorkspace.shared.notificationCenter
        self.debounce = debounce
    }

    isolated deinit {
        pendingRecoveryTask?.cancel()
        if let appObserver {
            appCenter.removeObserver(appObserver)
        }
        if let workspaceObserver {
            workspaceCenter.removeObserver(workspaceObserver)
        }
    }

    /// Starts observing screen parameter changes and system wake notifications and invokes `onRecover` on `@MainActor`.
    func start(onRecover: @escaping @MainActor () -> Void) {
        stop()
        self.onRecover = onRecover

        appObserver = appCenter.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            Task { @MainActor in
                self?.scheduleRecovery()
            }
        }

        workspaceObserver = workspaceCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            Task { @MainActor in
                self?.scheduleRecovery()
            }
        }
    }

    /// Removes all notification observers and cancels any pending recovery callback.
    func stop() {
        pendingRecoveryTask?.cancel()
        pendingRecoveryTask = nil
        if let appObserver {
            appCenter.removeObserver(appObserver)
            self.appObserver = nil
        }
        if let workspaceObserver {
            workspaceCenter.removeObserver(workspaceObserver)
            self.workspaceObserver = nil
        }
        onRecover = nil
    }

    /// Increments and persists `statusItemPlacementGeneration`, returning the updated generation.
    @discardableResult
    func advancePlacementGeneration() -> Int {
        let next = statusItemPlacementGeneration + 1
        defaults.set(next, forKey: Self.placementGenerationDefaultsKey)
        return next
    }

    /// Builds a stable `NSStatusItem` autosave name incorporating the persisted placement generation when bumped.
    func autosaveName(base: String = "status") -> String {
        let generation = statusItemPlacementGeneration
        return generation > 0 ? "\(base)-\(generation)" : base
    }

    /// Immediately runs the recovery callback, optionally bumping `statusItemPlacementGeneration` first.
    func recoverNow(bumpGeneration: Bool = false) {
        pendingRecoveryTask?.cancel()
        pendingRecoveryTask = nil
        if bumpGeneration {
            advancePlacementGeneration()
        }
        onRecover?()
    }

    private func scheduleRecovery() {
        pendingRecoveryTask?.cancel()
        guard debounce > .zero else {
            onRecover?()
            return
        }
        let delay = debounce
        pendingRecoveryTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.pendingRecoveryTask = nil
            self.onRecover?()
        }
    }
}
