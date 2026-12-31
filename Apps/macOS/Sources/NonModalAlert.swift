import AppKit

/// Presents an `NSAlert` without entering `NSAlert.runModal()`, keeping menu bar timers, watchdogs, and HUDs live.
@MainActor
final class NonModalAlert: NSObject, NSWindowDelegate {
    private let alert: NSAlert
    private var completion: (@MainActor (NSApplication.ModalResponse) -> Void)?
    private var retainedSelf: NonModalAlert?

    /// Whether the alert window is currently presented and awaiting a response.
    private(set) var isOpen = false

    /// Underlying window owned by the wrapped `NSAlert`.
    var window: NSWindow { alert.window }

    /// Wraps a configured `NSAlert` for non-modal presentation.
    init(alert: NSAlert) {
        self.alert = alert
        super.init()
    }

    /// Creates, presents, and returns a self-retaining `NonModalAlert` handle.
    @discardableResult
    static func present(
        _ alert: NSAlert,
        activateApp: Bool = true,
        completion: (@MainActor (NSApplication.ModalResponse) -> Void)? = nil
    ) -> NonModalAlert {
        let presenter = NonModalAlert(alert: alert)
        presenter.show(activateApp: activateApp, completion: completion)
        return presenter
    }

    /// Presents the alert at `.modalPanel` level across all spaces without blocking the main run loop.
    func show(
        activateApp: Bool = true,
        completion: (@MainActor (NSApplication.ModalResponse) -> Void)? = nil
    ) {
        guard !isOpen else { return }
        if alert.buttons.isEmpty {
            _ = alert.addButton(withTitle: "OK")
        }
        alert.layout()

        let baseTag = NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        for (index, button) in alert.buttons.enumerated() {
            button.tag = baseTag + index
            button.target = self
            button.action = #selector(handleButtonClick(_:))
        }

        let alertWindow = alert.window
        alertWindow.level = .modalPanel
        alertWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        alertWindow.isReleasedWhenClosed = false
        alertWindow.delegate = self

        self.completion = completion
        retainedSelf = self
        isOpen = true

        alertWindow.center()
        alertWindow.makeKeyAndOrderFront(nil)
        if activateApp {
            NSApp.activate()
        }
    }

    /// Programmatically closes the alert and invokes the completion handler with `response`.
    func dismiss(with response: NSApplication.ModalResponse = .cancel) {
        guard isOpen else { return }
        finish(with: response, closeWindow: true)
    }

    func windowWillClose(_ notification: Notification) {
        guard isOpen else { return }
        finish(with: .cancel, closeWindow: false)
    }

    @objc private func handleButtonClick(_ sender: NSButton) {
        let response = NSApplication.ModalResponse(rawValue: sender.tag)
        dismiss(with: response)
    }

    private func finish(with response: NSApplication.ModalResponse, closeWindow: Bool) {
        isOpen = false
        let handler = completion
        completion = nil

        for button in alert.buttons where button.target === self {
            button.target = nil
            button.action = nil
        }

        let alertWindow = alert.window
        if alertWindow.delegate === self {
            alertWindow.delegate = nil
        }
        if closeWindow {
            alertWindow.orderOut(nil)
        }

        handler?(response)
        retainedSelf = nil
    }
}
