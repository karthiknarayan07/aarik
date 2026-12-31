import AppKit

/// Reusable non-activating floating overlay panel for HUDs and palettes that stays invisible to tiling window managers.
@MainActor
class OverlayPanel: NSPanel {
    /// Invoked when the user presses Escape or triggers AppKit's `cancelOperation(_:)`.
    var onCancel: (@MainActor () -> Void)?

    /// Opt-in: dismisses the panel via `onCancel` when the active Space or display configuration changes while visible.
    var dismissOnSpaceOrScreenChange = false

    /// Opt-in: dismisses the panel via `onCancel` when clicking outside `frame` while visible.
    var dismissOnClickOutside = false

    /// Optional predicate consulted before dismissing on an outside click; returning `false` suppresses dismissal.
    var shouldDismissOnOutsideClick: (@MainActor () -> Bool)?

    private var activeSpaceObserver: (any NSObjectProtocol)?
    private var screenChangeObserver: (any NSObjectProtocol)?
    private var outsideClickMonitor: EventMonitor?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    isolated deinit {
        if let activeSpaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activeSpaceObserver)
        }
        if let screenChangeObserver {
            NotificationCenter.default.removeObserver(screenChangeObserver)
        }
        outsideClickMonitor?.stop()
    }

    /// Reports `.unknown` so tiling window managers (AeroSpace, yabai, Amethyst, Rectangle) leave the overlay floating.
    override func accessibilitySubrole() -> NSAccessibility.Subrole? {
        .unknown
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    override func orderFrontRegardless() {
        syncAppearance()
        super.orderFrontRegardless()
        installDismissListenersIfNeeded()
    }

    override func makeKeyAndOrderFront(_ sender: Any?) {
        syncAppearance()
        super.makeKeyAndOrderFront(sender)
        installDismissListenersIfNeeded()
    }

    override func orderOut(_ sender: Any?) {
        tearDownDismissListeners()
        super.orderOut(sender)
    }

    /// Creates a transparent, borderless floating HUD panel configured to join all spaces and full-screen apps.
    static func makeHUDPanel(size: NSSize, resizable: Bool = false) -> OverlayPanel {
        var styleMask: NSWindow.StyleMask = [.borderless, .nonactivatingPanel, .fullSizeContentView]
        if resizable {
            styleMask.insert(.resizable)
        }
        let panel = OverlayPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        return panel
    }

    private func syncAppearance() {
        if let effectiveAppearance = NSApp?.effectiveAppearance {
            appearance = effectiveAppearance
        }
    }

    private func installDismissListenersIfNeeded() {
        if dismissOnSpaceOrScreenChange {
            if activeSpaceObserver == nil {
                activeSpaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
                    forName: NSWorkspace.activeSpaceDidChangeNotification,
                    object: nil,
                    queue: nil
                ) { [weak self] _ in
                    Task { @MainActor in
                        self?.handleSpaceOrScreenChange()
                    }
                }
            }
            if screenChangeObserver == nil {
                screenChangeObserver = NotificationCenter.default.addObserver(
                    forName: NSApplication.didChangeScreenParametersNotification,
                    object: nil,
                    queue: nil
                ) { [weak self] _ in
                    Task { @MainActor in
                        self?.handleSpaceOrScreenChange()
                    }
                }
            }
        }

        if dismissOnClickOutside, outsideClickMonitor == nil {
            let monitor = EventMonitor(scope: .global, mask: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                self?.handleOutsideClick()
                return nil
            }
            monitor.start()
            outsideClickMonitor = monitor
        }
    }

    private func tearDownDismissListeners() {
        if let activeSpaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activeSpaceObserver)
            self.activeSpaceObserver = nil
        }
        if let screenChangeObserver {
            NotificationCenter.default.removeObserver(screenChangeObserver)
            self.screenChangeObserver = nil
        }
        outsideClickMonitor?.stop()
        outsideClickMonitor = nil
    }

    private func handleSpaceOrScreenChange() {
        guard isVisible, attachedSheet == nil else { return }
        onCancel?()
    }

    private func handleOutsideClick() {
        guard isVisible, attachedSheet == nil else { return }
        guard shouldDismissOnOutsideClick?() ?? true else { return }
        let clickLocation = NSEvent.mouseLocation
        guard !frame.contains(clickLocation) else { return }
        onCancel?()
    }
}
