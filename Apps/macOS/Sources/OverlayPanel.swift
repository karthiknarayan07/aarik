import AppKit

/// Reusable non-activating floating overlay panel for HUDs and palettes that stays invisible to tiling window managers.
@MainActor
class OverlayPanel: NSPanel {
    /// Invoked when the user presses Escape or triggers AppKit's `cancelOperation(_:)`.
    var onCancel: (@MainActor () -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Reports `.unknown` so tiling window managers (AeroSpace, yabai, Amethyst, Rectangle) leave the overlay floating.
    override func accessibilitySubrole() -> NSAccessibility.Subrole? {
        .unknown
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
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
}
