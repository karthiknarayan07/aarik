import AppCore
import AppKit
import Observation
import QuickRunService
import SwiftUI

/// The menu bar item: a template SF Symbol that shows the queue's progress, a popover with the current job, and a
/// drop target for movies. It is added and removed live by the "Show in Menu Bar" setting.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let shell: MacShell
    private var item: NSStatusItem?
    private let popover = NSPopover()
    private var defaultsToken: DefaultsChangeToken?
    private let recoveryMonitor: StatusItemRecoveryMonitor
    private var appliedIcon: StatusIconState?
    private var isTrackingModel = false

    init(shell: MacShell) {
        self.shell = shell
        self.recoveryMonitor = StatusItemRecoveryMonitor(defaults: shell.services.defaults)
        super.init()
        popover.behavior = .transient
        popover.delegate = self
        let hosting = NSHostingController(
            rootView: MenuBarPanel(shell: shell, close: { [weak self] in self?.popover.performClose(nil) }))
        // The popover follows the panel's height as the run's status comes and goes.
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting
        shell.openMenuBarPopover = { [weak self] in self?.showPopover() }
    }

    func start() {
        defaultsToken = DefaultsChangeObserver.observe(defaults: shell.services.defaults) { [weak self] in
            self?.reconcile()
        }
        recoveryMonitor.start { [weak self] in
            self?.recoverStatusItem()
        }
        reconcile()
    }

    func popoverWillShow(_ notification: Notification) { shell.menuBarPopoverWillOpen() }
    func popoverDidClose(_ notification: Notification) { shell.isStatusPopoverVisible = false }

    /// Re-attaches the status item after display changes or wake if macOS left it orphaned or hidden.
    private func recoverStatusItem() {
        guard MenuBarPreference.isShown(shell.services.defaults) else { return }
        if item?.button == nil {
            if let existing = item {
                popover.close()
                NSStatusBar.system.removeStatusItem(existing)
                item = nil
            }
            install()
        } else {
            applyIcon()
        }
    }

    /// Adds or removes the item to match the setting.
    private func reconcile() {
        let wanted = MenuBarPreference.isShown(shell.services.defaults)
        if wanted, item == nil {
            install()
        } else if !wanted, let existing = item {
            // No animation: the item (the popover's anchor) goes away right after.
            popover.close()
            NSStatusBar.system.removeStatusItem(existing)
            item = nil
            appliedIcon = nil
        }
    }

    private func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        // A stable identity keeps the item's place in the menu bar and its "Allow in the Menu Bar" choice.
        item.autosaveName = recoveryMonitor.autosaveName(base: "status")
        guard let button = item.button else {
            NSStatusBar.system.removeStatusItem(item)
            return
        }
        self.item = item
        button.target = self
        button.action = #selector(handleStatusClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.toolTip = AppInfo.displayName
        button.addSubview(StatusItemDropView(button: button) { [shell] urls in shell.handleMenuBarDrop(urls) })
        applyIcon()
        if !isTrackingModel { trackModel() }
    }

    func showPopover() {
        guard let button = item?.button, !popover.isShown else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate()
    }

    /// Re-reads the queue state whenever it changes. The observation fires once per change, so it is set up again
    /// each time.
    private func trackModel() {
        // Nothing to draw while the item is off; `install()` starts it again.
        guard item != nil else {
            isTrackingModel = false
            return
        }
        isTrackingModel = true
        let state = withObservationTracking {
            StatusIconState(shell.services.activity, isPaused: shell.services.queuePause.isPaused)
        } onChange: { [weak self] in
            Task { @MainActor in self?.trackModel() }
        }
        apply(state)
    }

    private func applyIcon() {
        appliedIcon = nil
        apply(StatusIconState(shell.services.activity, isPaused: shell.services.queuePause.isPaused))
    }

    /// Progress is shown in whole percents, so a fast job doesn't redraw the icon for every tick.
    private func apply(_ state: StatusIconState) {
        guard let button = item?.button else { return }
        let shown: StatusIconState =
            if case .running(let progress) = state { .running(progress: (progress * 100).rounded() / 100) } else {
                state
            }
        guard shown != appliedIcon else { return }
        appliedIcon = shown
        let image =
            if let value = shown.variableValue {
                NSImage(systemSymbolName: shown.symbolName, variableValue: value, accessibilityDescription: nil)
            } else {
                NSImage(systemSymbolName: shown.symbolName, accessibilityDescription: nil)
            }
        image?.isTemplate = true
        button.image = image
        button.imagePosition = .imageOnly
        button.setAccessibilityLabel(AppInfo.displayName)
        button.setAccessibilityValue(shown.accessibilityStatus)
    }

    @objc private func handleStatusClick(_ sender: Any?) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp
            || (event?.type == .leftMouseUp && event?.modifierFlags.contains(.control) == true)
        {
            popover.performClose(sender)
            showContextMenu()
            return
        }
        togglePopover(sender)
    }

    private func showContextMenu() {
        guard let button = item?.button else { return }
        let menu = NSMenu()
        menu.addItem(menuItem("Open Main Window", action: #selector(menuOpenWindow)))
        let launcherHint = shell.globalHotkey.isEnabled ? " (\(shell.globalHotkey.activeShortcutTitle))" : ""
        menu.addItem(menuItem("Quick Launcher…\(launcherHint)", action: #selector(menuCommandPalette), key: "k"))
        menu.addItem(menuItem("Instant Action HUD…", action: #selector(menuInstantHUD)))
        let shelfItem = menuItem("Floating Drop Shelf", action: #selector(menuToggleShelf))
        shelfItem.state = shell.isDropShelfVisible ? .on : .off
        menu.addItem(shelfItem)
        menu.addItem(.separator())

        let autoClip = menuItem("Auto-Optimize Clipboard", action: #selector(menuToggleAutoClipboard))
        autoClip.state = shell.clipboardGuard.isAutoOptimizeEnabled ? .on : .off
        menu.addItem(autoClip)

        let pauseTitle = shell.services.queuePause.isPaused ? "Resume Queue" : "Pause Queue"
        let pauseItem = menuItem(pauseTitle, action: #selector(menuTogglePause))
        pauseItem.isEnabled = !shell.services.activity.isIdle || shell.services.queuePause.isPaused
        menu.addItem(pauseItem)

        menu.addItem(.separator())
        menu.addItem(menuItem("Settings…", action: #selector(menuOpenSettings), key: ","))
        menu.addItem(menuItem("Quit \(AppInfo.displayName)", action: #selector(menuQuit), key: "q"))

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    private func menuItem(_ title: String, action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func menuOpenWindow() { shell.showMainWindow() }
    @objc private func menuCommandPalette() { shell.openCommandPalette() }
    @objc private func menuInstantHUD() { shell.toggleInstantHUD() }
    @objc private func menuToggleShelf() { shell.toggleDropShelf() }
    @objc private func menuToggleAutoClipboard() { shell.clipboardGuard.isAutoOptimizeEnabled.toggle() }
    @objc private func menuTogglePause() { shell.services.toggleQueuePaused() }
    @objc private func menuOpenSettings() { shell.openSettings() }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    private func togglePopover(_ sender: Any?) {
        guard let button = item?.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            // A click leaves the app in the background, as Apple's menu bar extras do; opened from the keyboard or
            // with VoiceOver on, the popover needs the app active to take keystrokes and the VoiceOver cursor.
            if PopoverActivation.shouldActivate(
                openedBy: NSApp.currentEvent?.type, voiceOverEnabled: NSWorkspace.shared.isVoiceOverEnabled)
            {
                NSApp.activate()
            }
        }
    }
}
