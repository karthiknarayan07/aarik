import AppKit

/// Bridges non-`Sendable` `NSEvent` values across `MainActor.assumeIsolated` inside AppKit main-thread monitors.
private struct MainThreadEventBox<Value>: @unchecked Sendable {
    let value: Value
}

/// RAII wrapper around AppKit local and global `NSEvent` monitors that cleans up automatically on deallocation.
@MainActor
final class EventMonitor {
    enum Scope: Equatable, Hashable, Sendable {
        case local
        case global
        case universal
    }

    private let scope: Scope
    private let mask: NSEvent.EventTypeMask
    private let handler: @MainActor (NSEvent) -> NSEvent?
    private var localMonitor: Any?
    private var globalMonitor: Any?

    var isRunning: Bool {
        localMonitor != nil || globalMonitor != nil
    }

    init(
        scope: Scope,
        mask: NSEvent.EventTypeMask,
        handler: @escaping @MainActor (NSEvent) -> NSEvent?
    ) {
        self.scope = scope
        self.mask = mask
        self.handler = handler
    }

    isolated deinit {
        stop()
    }

    func start() {
        guard !isRunning else { return }
        let handler = self.handler
        switch scope {
        case .local:
            installLocalMonitor(handler: handler)
        case .global:
            installGlobalMonitor(handler: handler)
        case .universal:
            installLocalMonitor(handler: handler)
            installGlobalMonitor(handler: handler)
        }
    }

    func stop() {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
    }

    private func installLocalMonitor(handler: @escaping @MainActor (NSEvent) -> NSEvent?) {
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { event in
            let incoming = MainThreadEventBox(value: event)
            let outgoing = MainActor.assumeIsolated {
                MainThreadEventBox(value: handler(incoming.value))
            }
            return outgoing.value
        }
    }

    private func installGlobalMonitor(handler: @escaping @MainActor (NSEvent) -> NSEvent?) {
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { event in
            let incoming = MainThreadEventBox(value: event)
            MainActor.assumeIsolated {
                _ = handler(incoming.value)
            }
        }
    }
}
