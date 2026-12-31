import Foundation
import Synchronization

/// Owns a `NotificationCenter` observation registered by `AppMemoryPressureBus`.
///
/// Removing the observer happens at most once, either explicitly via `cancel()` or automatically on `deinit`.
public final class MemoryPressureToken: @unchecked Sendable {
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

/// Cross-platform, UIKit/AppKit-free notification bus for signaling low-memory conditions.
public enum AppMemoryPressureBus: Sendable {
    /// Posted when the host reports memory pressure and caches should shed non-essential memory.
    public static let didReceiveMemoryWarningNotification = Notification.Name("AppCore.didReceiveMemoryWarning")

    /// Broadcasts a low-memory warning on `center`.
    public static func postLowMemory(center: NotificationCenter = .default) {
        center.post(name: didReceiveMemoryWarningNotification, object: nil)
    }

    /// Registers an observer invoked synchronously on the posting thread (`queue: nil`) until cancelled or deallocated.
    public static func observeLowMemory(
        center: NotificationCenter = .default,
        handler: @escaping @Sendable () -> Void
    ) -> MemoryPressureToken {
        let gate = MemoryPressureToken.Gate()
        let observer = center.addObserver(
            forName: didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { _ in
            guard gate.isActive else { return }
            handler()
        }
        return MemoryPressureToken(center: center, observer: observer, gate: gate)
    }
}
