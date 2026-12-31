import AppCore
import AppKit
import SwiftUI

/// Spotlight-style floating HUD panel hosting the Command Palette from any space or full-screen app.
@MainActor
final class QuickLauncherController: NSObject, NSWindowDelegate {
    private static let panelSize = NSSize(width: 560, height: 440)

    private let shell: MacShell
    private var panel: OverlayPanel?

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

    private func makeOrReusePanel() -> OverlayPanel {
        if let panel {
            return panel
        }
        let newPanel = OverlayPanel.makeHUDPanel(size: Self.panelSize)
        newPanel.delegate = self
        newPanel.dismissOnSpaceOrScreenChange = true
        newPanel.dismissOnClickOutside = true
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

private struct QuickLauncherHostView: View {
    let shell: MacShell
    let onDismiss: @MainActor () -> Void
    @AppStorage(LiquidGlassPreference.defaultsKey) private var liquidGlassEnabled = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var usesTranslucentBackdrop: Bool {
        liquidGlassEnabled && !reduceTransparency
    }

    var body: some View {
        let isPresented = Binding<Bool>(
            get: { true },
            set: { newValue in
                if !newValue {
                    onDismiss()
                }
            }
        )
        let shape = RoundedRectangle(cornerRadius: AppDesignTokens.panelCornerRadius, style: .continuous)
        CommandPaletteView(shell: shell, isPresented: isPresented)
            .background {
                if usesTranslucentBackdrop {
                    shape.fill(.regularMaterial)
                } else {
                    shape.fill(Color(nsColor: .windowBackgroundColor))
                }
            }
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(.primary.opacity(AppDesignTokens.hairlineOpacity), lineWidth: 1)
            )
            .preferredColorScheme(shell.appearance.preferredColorScheme)
            .onExitCommand { onDismiss() }
    }
}
