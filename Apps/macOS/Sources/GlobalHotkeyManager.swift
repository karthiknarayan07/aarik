import AppKit
import Carbon.HIToolbox
import Foundation
import Observation

/// Preset global keyboard shortcuts for opening the floating Quick Launcher HUD.
enum QuickLauncherHotkeyPreset: String, CaseIterable, Identifiable, Sendable {
    case off
    case optionSpace
    case controlOptionSpace
    case optionShiftSpace

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: "Off"
        case .optionSpace: "⌥Space"
        case .controlOptionSpace: "⌃⌥Space"
        case .optionShiftSpace: "⌥⇧Space"
        }
    }

    var keyCode: UInt32 {
        UInt32(kVK_Space)
    }

    var carbonModifiers: UInt32 {
        switch self {
        case .off: 0
        case .optionSpace: UInt32(optionKey)
        case .controlOptionSpace: UInt32(controlKey | optionKey)
        case .optionShiftSpace: UInt32(optionKey | shiftKey)
        }
    }
}

private let quickLauncherHotKeySignature: OSType = 0x514C_484B
private let quickLauncherHotKeyID: UInt32 = 1

private func handleQuickLauncherHotKeyEvent(_ event: EventRef?) -> OSStatus {
    guard let event else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr,
        hotKeyID.signature == quickLauncherHotKeySignature,
        hotKeyID.id == quickLauncherHotKeyID
    else {
        return OSStatus(eventNotHandledErr)
    }
    Task { @MainActor in
        GlobalHotkeyManager.dispatchTrigger()
    }
    return noErr
}

private func installQuickLauncherEventHandler() -> EventHandlerRef? {
    var eventSpec = EventTypeSpec(
        eventClass: OSType(kEventClassKeyboard),
        eventKind: UInt32(kEventHotKeyPressed)
    )
    var ref: EventHandlerRef?
    let status = InstallEventHandler(
        GetApplicationEventTarget(),
        { _, event, _ in handleQuickLauncherHotKeyEvent(event) },
        1,
        &eventSpec,
        nil,
        &ref
    )
    return status == noErr ? ref : nil
}

/// Registers a system-wide hotkey via Carbon HIToolbox without requiring Accessibility permissions.
@MainActor
@Observable
final class GlobalHotkeyManager {
    static let presetDefaultsKey = "quickLauncher.hotkeyPreset"
    static let customShortcutDefaultsKey = "quickLauncher.customShortcut"

    private static weak var activeManager: GlobalHotkeyManager?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var onTrigger: (@MainActor () -> Void)?
    @ObservationIgnored private var hotKeyRef: EventHotKeyRef?
    @ObservationIgnored private var eventHandlerRef: EventHandlerRef?
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var suspendCount = 0
    @ObservationIgnored private var menuBeginObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var menuEndObserver: (any NSObjectProtocol)?

    var preset: QuickLauncherHotkeyPreset {
        didSet {
            guard preset != oldValue else { return }
            defaults.set(preset.rawValue, forKey: Self.presetDefaultsKey)
            if isStarted {
                reregisterHotKey()
            }
        }
    }

    var customShortcut: CustomGlobalShortcut? {
        didSet {
            guard customShortcut != oldValue else { return }
            if let customShortcut, let data = try? JSONEncoder().encode(customShortcut) {
                defaults.set(data, forKey: Self.customShortcutDefaultsKey)
            } else {
                defaults.removeObject(forKey: Self.customShortcutDefaultsKey)
            }
            if isStarted {
                reregisterHotKey()
            }
        }
    }

    /// Display title of the currently active shortcut (custom shortcut overrides preset).
    var activeShortcutTitle: String {
        if let customShortcut {
            return customShortcut.displayString
        }
        return preset.title
    }

    /// Whether any shortcut (custom or preset) is currently enabled.
    var isEnabled: Bool {
        customShortcut != nil || preset != .off
    }

    private(set) var isRegistered = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let raw = defaults.string(forKey: Self.presetDefaultsKey),
            let stored = QuickLauncherHotkeyPreset(rawValue: raw)
        {
            self.preset = stored
        } else {
            self.preset = .optionSpace
        }
        if let data = defaults.data(forKey: Self.customShortcutDefaultsKey),
            let decoded = try? JSONDecoder().decode(CustomGlobalShortcut.self, from: data),
            decoded.isValid
        {
            self.customShortcut = decoded
        } else {
            self.customShortcut = nil
        }
        installMenuTrackingObservers()
    }

    /// Reloads preset and custom shortcut from `UserDefaults` after a backup import or reset.
    func reloadFromDefaults() {
        let restoredPreset: QuickLauncherHotkeyPreset
        if let raw = defaults.string(forKey: Self.presetDefaultsKey),
            let stored = QuickLauncherHotkeyPreset(rawValue: raw)
        {
            restoredPreset = stored
        } else {
            restoredPreset = .optionSpace
        }
        let restoredCustom: CustomGlobalShortcut?
        if let data = defaults.data(forKey: Self.customShortcutDefaultsKey),
            let decoded = try? JSONDecoder().decode(CustomGlobalShortcut.self, from: data),
            decoded.isValid
        {
            restoredCustom = decoded
        } else {
            restoredCustom = nil
        }
        preset = restoredPreset
        customShortcut = restoredCustom
        if isStarted {
            reregisterHotKey()
        }
    }

    /// Warns when a custom shortcut collides with reserved app window or active macOS system shortcuts.
    func conflictWarning(for shortcut: CustomGlobalShortcut) -> String? {
        let cmdOnly = UInt32(cmdKey)
        let cmdShift = UInt32(cmdKey | shiftKey)
        if shortcut.carbonModifiers == cmdOnly {
            switch Int(shortcut.keyCode) {
            case kVK_ANSI_Q: return "Conflicts with Quit (⌘Q)."
            case kVK_ANSI_W: return "Conflicts with Close Window (⌘W)."
            case kVK_ANSI_H: return "Conflicts with Hide App (⌘H)."
            case kVK_ANSI_Comma: return "Conflicts with Settings (⌘,)."
            default: break
            }
        }
        if shortcut.carbonModifiers == cmdShift {
            switch Int(shortcut.keyCode) {
            case kVK_ANSI_D: return "Conflicts with Floating Drop Shelf (⇧⌘D)."
            case kVK_ANSI_E: return "Conflicts with Instant Action HUD (⇧⌘E)."
            case kVK_ANSI_R: return "Conflicts with Workflow Recipes (⇧⌘R)."
            default: break
            }
        }
        let normalizedModifiers = shortcut.carbonModifiers & UInt32(cmdKey | optionKey | controlKey | shiftKey)
        let symbolicEntry = SymbolicHotkeyEntry(
            keyCode: shortcut.keyCode,
            carbonModifiers: normalizedModifiers
        )
        if SystemSymbolicHotkeys.enabledShortcuts().contains(symbolicEntry) {
            return "Conflicts with an active macOS system shortcut."
        }
        return nil
    }

    isolated deinit {
        if let menuBeginObserver {
            NotificationCenter.default.removeObserver(menuBeginObserver)
        }
        if let menuEndObserver {
            NotificationCenter.default.removeObserver(menuEndObserver)
        }
        if let hotKeyRef {
            _ = UnregisterEventHotKey(hotKeyRef)
        }
        if let eventHandlerRef {
            _ = RemoveEventHandler(eventHandlerRef)
        }
        if Self.activeManager === self {
            Self.activeManager = nil
        }
    }

    func start(onTrigger: @escaping @MainActor () -> Void) {
        self.onTrigger = onTrigger
        Self.activeManager = self
        isStarted = true
        installHandlerIfNeeded()
        reregisterHotKey()
    }

    func stop() {
        isStarted = false
        unregisterHotKey()
        removeHandler()
        onTrigger = nil
        if Self.activeManager === self {
            Self.activeManager = nil
        }
    }

    /// Temporarily unregisters the Carbon hotkey without mutating saved shortcut preferences.
    func suspend() {
        suspendCount += 1
        if suspendCount == 1 {
            unregisterHotKey()
        }
    }

    /// Balances a prior `suspend()` call, re-registering the Carbon hotkey when the count returns to zero.
    func resume() {
        guard suspendCount > 0 else { return }
        suspendCount -= 1
        if suspendCount == 0, isStarted {
            reregisterHotKey()
        }
    }

    static func dispatchTrigger() {
        activeManager?.onTrigger?()
    }

    private func installMenuTrackingObservers() {
        menuBeginObserver = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            Task { @MainActor in
                self?.suspend()
            }
        }
        menuEndObserver = NotificationCenter.default.addObserver(
            forName: NSMenu.didEndTrackingNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            Task { @MainActor in
                self?.resume()
            }
        }
    }

    private func installHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }
        eventHandlerRef = installQuickLauncherEventHandler()
    }

    private func reregisterHotKey() {
        unregisterHotKey()
        guard suspendCount == 0 else { return }
        let keyCode: UInt32
        let modifiers: UInt32
        if let customShortcut, customShortcut.isValid {
            keyCode = customShortcut.keyCode
            modifiers = customShortcut.carbonModifiers
        } else if preset != .off {
            keyCode = preset.keyCode
            modifiers = preset.carbonModifiers
        } else {
            return
        }
        installHandlerIfNeeded()
        guard eventHandlerRef != nil else { return }
        let hotKeyID = EventHotKeyID(
            signature: quickLauncherHotKeySignature,
            id: quickLauncherHotKeyID
        )
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr, let ref {
            hotKeyRef = ref
            isRegistered = true
        }
    }

    private func unregisterHotKey() {
        if let hotKeyRef {
            _ = UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        isRegistered = false
    }

    private func removeHandler() {
        if let eventHandlerRef {
            _ = RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }
}
