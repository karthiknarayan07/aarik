import AppKit
import SwiftUI

/// Spotlight-style floating HUD panel hosting the Command Palette from any space or full-screen app.
@MainActor
final class QuickLauncherController: NSObject, NSWindowDelegate {
    private static let panelSize = NSSize(width: 560, height: 440)

    private let shell: MacShell
    private var panel: KeyableHUDPanel?

    init(shell: MacShell) {
        self.shell = shell
        super.init()
    }

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        let hudPanel = makeOrReusePanel()
        hudPanel.contentView = makeHostingView()
        positionPanel(hudPanel)
        hudPanel.invalidateShadow()
        hudPanel.orderFrontRegardless()
        hudPanel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
        panel.contentView = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        guard panel?.attachedSheet == nil else { return }
        hide()
    }

    func windowWillClose(_ notification: Notification) {
        panel?.contentView = nil
    }

    private func makeOrReusePanel() -> KeyableHUDPanel {
        if let panel {
            return panel
        }
        let newPanel = KeyableHUDPanel(
            contentRect: NSRect(origin: .zero, size: Self.panelSize),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newPanel.isFloatingPanel = true
        newPanel.level = .floating
        newPanel.isMovableByWindowBackground = true
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.hasShadow = true
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        newPanel.delegate = self
        newPanel.onCancel = { [weak self] in self?.hide() }
        panel = newPanel
        return newPanel
    }

    private func makeHostingView() -> NSHostingView<QuickLauncherHostView> {
        let hostingView = NSHostingView(
            rootView: QuickLauncherHostView(shell: shell) { [weak self] in
                self?.hide()
            }
        )
        hostingView.frame = NSRect(origin: .zero, size: Self.panelSize)
        return hostingView
    }

    private func screenContainingCursor() -> NSScreen? {
        let cursor = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(cursor, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private func positionPanel(_ panel: NSPanel) {
        guard let screen = screenContainingCursor() else { return }
        let visible = screen.visibleFrame
        let size = panel.frame.size
        let x = visible.midX - (size.width / 2)
        // Classic Spotlight placement: horizontally centered, slightly above vertical center.
        let idealY = visible.minY + (visible.height * 0.62) - (size.height / 2)
        let minY = visible.minY + 16
        let maxY = max(minY, visible.maxY - size.height - 16)
        let clampedY = min(max(idealY, minY), maxY)
        panel.setFrameOrigin(NSPoint(x: x.rounded(), y: clampedY.rounded()))
    }
}

private final class KeyableHUDPanel: NSPanel {
    var onCancel: (@MainActor () -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

private struct QuickLauncherHostView: View {
    let shell: MacShell
    let onDismiss: @MainActor () -> Void

    var body: some View {
        let isPresented = Binding<Bool>(
            get: { true },
            set: { newValue in
                if !newValue {
                    onDismiss()
                }
            }
        )
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        CommandPaletteView(shell: shell, isPresented: isPresented)
            .background(.regularMaterial, in: shape)
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(.primary.opacity(0.14), lineWidth: 1)
            )
            .onExitCommand { onDismiss() }
    }
}
