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

    private static weak var activeManager: GlobalHotkeyManager?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var onTrigger: (@MainActor () -> Void)?
    @ObservationIgnored private var hotKeyRef: EventHotKeyRef?
    @ObservationIgnored private var eventHandlerRef: EventHandlerRef?
    @ObservationIgnored private var isStarted = false

    var preset: QuickLauncherHotkeyPreset {
        didSet {
            guard preset != oldValue else { return }
            defaults.set(preset.rawValue, forKey: Self.presetDefaultsKey)
            if isStarted {
                reregisterHotKey()
            }
        }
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
    }

    isolated deinit {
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

    static func dispatchTrigger() {
        activeManager?.onTrigger?()
    }

    private func installHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }
        eventHandlerRef = installQuickLauncherEventHandler()
    }

    private func reregisterHotKey() {
        unregisterHotKey()
        guard preset != .off else { return }
        installHandlerIfNeeded()
        guard eventHandlerRef != nil else { return }
        let hotKeyID = EventHotKeyID(
            signature: quickLauncherHotKeySignature,
            id: quickLauncherHotKeyID
        )
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            preset.keyCode,
            preset.carbonModifiers,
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
