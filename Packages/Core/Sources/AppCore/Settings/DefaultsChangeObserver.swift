import Foundation
import Synchronization

/// Owns a `NotificationCenter` observation registered by `DefaultsChangeObserver`.
///
/// Removing the observer happens at most once, either explicitly via `cancel()` or automatically on `deinit`.
public final class DefaultsChangeToken: @unchecked Sendable {
    private struct Registration: @unchecked Sendable {
        let center: NotificationCenter
        let observer: any NSObjectProtocol
    }

    final class Gate: Sendable {
        private let active = Mutex(true)

        var isActive: Bool { active.withLock { $0 } }

        func deactivate() {
            active.withLock { $0 = false }
        }
    }

    private let state: Mutex<Registration?>
    private let gate: Gate

    init(center: NotificationCenter, observer: any NSObjectProtocol, gate: Gate) {
        self.state = Mutex(Registration(center: center, observer: observer))
        self.gate = gate
    }

    /// Stops delivering notifications and removes the underlying `NotificationCenter` observer.
    public func cancel() {
        gate.deactivate()
        let registration = state.withLock { current -> Registration? in
            let existing = current
            current = nil
            return existing
        }
        if let registration {
            registration.center.removeObserver(registration.observer)
        }
    }

    deinit {
        cancel()
    }
}

/// Observes `UserDefaults.didChangeNotification` without synchronously blocking background writers on the main queue.
public enum DefaultsChangeObserver: Sendable {
    /// Registers an observer that delivers changes asynchronously on the main actor.
    ///
    /// Passing `queue: nil` to `NotificationCenter` ensures threads writing to `UserDefaults` never wait on
    /// `OperationQueue.main` before returning.
    public static func observe(
        defaults: UserDefaults? = nil,
        center: NotificationCenter = .default,
        handler: @escaping @MainActor @Sendable () -> Void
    ) -> DefaultsChangeToken {
        let gate = DefaultsChangeToken.Gate()
        let observer = center.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: nil
        ) { _ in
            guard gate.isActive else { return }
            Task { @MainActor in
                guard gate.isActive else { return }
                handler()
            }
        }
        return DefaultsChangeToken(center: center, observer: observer, gate: gate)
    }
}
