import AppKit
import Carbon.HIToolbox
import SwiftUI

/// User-recorded global keyboard shortcut backed by Carbon virtual key codes and modifier masks.
struct CustomGlobalShortcut: Codable, Equatable, Hashable, Sendable {
    private static let requiredModifierMask = UInt32(cmdKey | optionKey | controlKey)
    private static let modifierKeyCodes: Set<Int> = [
        kVK_Command,
        kVK_Shift,
        kVK_CapsLock,
        kVK_Option,
        kVK_Control,
        kVK_RightCommand,
        kVK_RightShift,
        kVK_RightOption,
        kVK_RightControl,
        kVK_Function,
    ]

    let keyCode: UInt32
    let carbonModifiers: UInt32

    /// Whether the shortcut includes at least one primary modifier (`⌘`, `⌥`, or `⌃`) and a non-modifier key.
    var isValid: Bool {
        (carbonModifiers & Self.requiredModifierMask) != 0 && !Self.modifierKeyCodes.contains(Int(keyCode))
    }

    /// Human-readable macOS shortcut label ordered as `⌃⌥⇧⌘` followed by the key name.
    var displayString: String {
        var result = ""
        if carbonModifiers & UInt32(controlKey) != 0 { result.append("⌃") }
        if carbonModifiers & UInt32(optionKey) != 0 { result.append("⌥") }
        if carbonModifiers & UInt32(shiftKey) != 0 { result.append("⇧") }
        if carbonModifiers & UInt32(cmdKey) != 0 { result.append("⌘") }
        result.append(Self.keyLabel(for: keyCode))
        return result
    }

    /// Extracts a valid `CustomGlobalShortcut` from a key-down `NSEvent`, returning `nil` if invalid.
    static func from(event: NSEvent) -> CustomGlobalShortcut? {
        let modifiers = carbonModifiers(from: event.modifierFlags)
        let candidate = CustomGlobalShortcut(keyCode: UInt32(event.keyCode), carbonModifiers: modifiers)
        return candidate.isValid ? candidate : nil
    }

    /// Converts AppKit `NSEvent.ModifierFlags` into Carbon HIToolbox modifier bitmask flags.
    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        let relevant = flags.intersection(.deviceIndependentFlagsMask)
        var mask: UInt32 = 0
        if relevant.contains(.control) { mask |= UInt32(controlKey) }
        if relevant.contains(.option) { mask |= UInt32(optionKey) }
        if relevant.contains(.shift) { mask |= UInt32(shiftKey) }
        if relevant.contains(.command) { mask |= UInt32(cmdKey) }
        return mask
    }

    /// Maps a Carbon HIToolbox virtual key code to a concise, layout-aware display label.
    static func keyLabel(for keyCode: UInt32) -> String {
        if let special = specialKeyLabel(for: keyCode) {
            return special
        }
        if let layoutLabel = SystemSymbolicHotkeys.printableKeyLabel(for: keyCode) {
            return layoutLabel
        }
        return fallbackANSIKeyLabel(for: keyCode)
    }

    private static func specialKeyLabel(for keyCode: UInt32) -> String? {
        switch Int(keyCode) {
        case kVK_Space: "Space"
        case kVK_Return: "↩"
        case kVK_Tab: "⇥"
        case kVK_Delete: "⌫"
        case kVK_ForwardDelete: "⌦"
        case kVK_Escape: "⎋"
        case kVK_LeftArrow: "←"
        case kVK_RightArrow: "→"
        case kVK_UpArrow: "↑"
        case kVK_DownArrow: "↓"
        case kVK_Home: "↖"
        case kVK_End: "↘"
        case kVK_PageUp: "⇞"
        case kVK_PageDown: "⇟"
        case kVK_F1: "F1"
        case kVK_F2: "F2"
        case kVK_F3: "F3"
        case kVK_F4: "F4"
        case kVK_F5: "F5"
        case kVK_F6: "F6"
        case kVK_F7: "F7"
        case kVK_F8: "F8"
        case kVK_F9: "F9"
        case kVK_F10: "F10"
        case kVK_F11: "F11"
        case kVK_F12: "F12"
        case kVK_F13: "F13"
        case kVK_F14: "F14"
        case kVK_F15: "F15"
        case kVK_F16: "F16"
        case kVK_F17: "F17"
        case kVK_F18: "F18"
        case kVK_F19: "F19"
        case kVK_F20: "F20"
        case kVK_ANSI_Keypad0: "Num 0"
        case kVK_ANSI_Keypad1: "Num 1"
        case kVK_ANSI_Keypad2: "Num 2"
        case kVK_ANSI_Keypad3: "Num 3"
        case kVK_ANSI_Keypad4: "Num 4"
        case kVK_ANSI_Keypad5: "Num 5"
        case kVK_ANSI_Keypad6: "Num 6"
        case kVK_ANSI_Keypad7: "Num 7"
        case kVK_ANSI_Keypad8: "Num 8"
        case kVK_ANSI_Keypad9: "Num 9"
        case kVK_ANSI_KeypadDecimal: "Num ."
        case kVK_ANSI_KeypadMultiply: "Num *"
        case kVK_ANSI_KeypadPlus: "Num +"
        case kVK_ANSI_KeypadClear: "⌧"
        case kVK_ANSI_KeypadDivide: "Num /"
        case kVK_ANSI_KeypadEnter: "⌤"
        case kVK_ANSI_KeypadMinus: "Num -"
        case kVK_ANSI_KeypadEquals: "Num ="
        default: nil
        }
    }

    private static func fallbackANSIKeyLabel(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: "A"
        case kVK_ANSI_B: "B"
        case kVK_ANSI_C: "C"
        case kVK_ANSI_D: "D"
        case kVK_ANSI_E: "E"
        case kVK_ANSI_F: "F"
        case kVK_ANSI_G: "G"
        case kVK_ANSI_H: "H"
        case kVK_ANSI_I: "I"
        case kVK_ANSI_J: "J"
        case kVK_ANSI_K: "K"
        case kVK_ANSI_L: "L"
        case kVK_ANSI_M: "M"
        case kVK_ANSI_N: "N"
        case kVK_ANSI_O: "O"
        case kVK_ANSI_P: "P"
        case kVK_ANSI_Q: "Q"
        case kVK_ANSI_R: "R"
        case kVK_ANSI_S: "S"
        case kVK_ANSI_T: "T"
        case kVK_ANSI_U: "U"
        case kVK_ANSI_V: "V"
        case kVK_ANSI_W: "W"
        case kVK_ANSI_X: "X"
        case kVK_ANSI_Y: "Y"
        case kVK_ANSI_Z: "Z"
        case kVK_ANSI_0: "0"
        case kVK_ANSI_1: "1"
        case kVK_ANSI_2: "2"
        case kVK_ANSI_3: "3"
        case kVK_ANSI_4: "4"
        case kVK_ANSI_5: "5"
        case kVK_ANSI_6: "6"
        case kVK_ANSI_7: "7"
        case kVK_ANSI_8: "8"
        case kVK_ANSI_9: "9"
        case kVK_ANSI_Minus: "-"
        case kVK_ANSI_Equal: "="
        case kVK_ANSI_LeftBracket: "["
        case kVK_ANSI_RightBracket: "]"
        case kVK_ANSI_Backslash: "\\"
        case kVK_ANSI_Semicolon: ";"
        case kVK_ANSI_Quote: "'"
        case kVK_ANSI_Comma: ","
        case kVK_ANSI_Period: "."
        case kVK_ANSI_Slash: "/"
        case kVK_ANSI_Grave: "`"
        default: "Key \(keyCode)"
        }
    }
}

/// Interactive SwiftUI button that records a custom global shortcut with conflict validation and one-click clear.
struct ShortcutRecorderButton: View {
    @Binding var shortcut: CustomGlobalShortcut?
    let placeholder: String
    let onConflictCheck: ((CustomGlobalShortcut) -> String?)?
    var onRecordingChanged: ((Bool) -> Void)?

    @State private var eventMonitor: EventMonitor?
    @State private var isRecording = false
    @State private var conflictMessage: String?

    init(
        shortcut: Binding<CustomGlobalShortcut?>,
        placeholder: String = "Record Shortcut",
        onConflictCheck: ((CustomGlobalShortcut) -> String?)? = nil,
        onRecordingChanged: ((Bool) -> Void)? = nil
    ) {
        _shortcut = shortcut
        self.placeholder = placeholder
        self.onConflictCheck = onConflictCheck
        self.onRecordingChanged = onRecordingChanged
    }

    private var displayedConflict: String? {
        conflictMessage ?? shortcut.flatMap { onConflictCheck?($0) }
    }

    private var buttonLabel: String {
        if isRecording {
            "Press shortcut…"
        } else if let shortcut {
            shortcut.displayString
        } else {
            placeholder
        }
    }

    private var buttonForegroundColor: Color {
        if isRecording {
            .accentColor
        } else if shortcut == nil {
            .secondary
        } else {
            .primary
        }
    }

    private var accessibilityHintText: String {
        if isRecording {
            "Press a shortcut with Command, Option, or Control, Escape to cancel, or Delete to clear."
        } else {
            "Click to record a keyboard shortcut."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Button {
                    toggleRecording()
                } label: {
                    Text(buttonLabel)
                        .font(
                            isRecording || shortcut == nil
                                ? .callout
                                : .callout.monospaced().weight(.medium)
                        )
                        .foregroundStyle(buttonForegroundColor)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .frame(minWidth: 132)
                        .background(
                            isRecording
                                ? Color.accentColor.opacity(0.12)
                                : Color.secondary.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(
                                    isRecording
                                        ? Color.accentColor
                                        : Color.primary.opacity(0.15),
                                    lineWidth: isRecording ? 1.5 : 1
                                )
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(placeholder)
                .accessibilityValue(buttonLabel)
                .accessibilityHint(accessibilityHintText)

                if shortcut != nil, !isRecording {
                    Button {
                        clearShortcut()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear Shortcut")
                    .accessibilityLabel("Clear shortcut")
                }
            }

            if let warning = displayedConflict {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        stopRecording()
        conflictMessage = nil
        let monitor = EventMonitor(scope: .local, mask: .keyDown) { event in
            let keyCode = UInt32(event.keyCode)
            let modifiers = CustomGlobalShortcut.carbonModifiers(from: event.modifierFlags)
            let captured = CustomGlobalShortcut.from(event: event)
            let consumed = handleCapturedKey(keyCode: keyCode, modifiers: modifiers, captured: captured)
            return consumed ? nil : event
        }
        monitor.start()
        guard monitor.isRunning else { return }
        eventMonitor = monitor
        isRecording = true
        onRecordingChanged?(true)
    }

    private func stopRecording() {
        let wasRecording = isRecording
        eventMonitor?.stop()
        eventMonitor = nil
        isRecording = false
        if wasRecording {
            onRecordingChanged?(false)
        }
    }

    private func clearShortcut() {
        stopRecording()
        shortcut = nil
        conflictMessage = nil
    }

    private func handleCapturedKey(
        keyCode: UInt32,
        modifiers: UInt32,
        captured: CustomGlobalShortcut?
    ) -> Bool {
        if modifiers == 0 && keyCode == UInt32(kVK_Escape) {
            stopRecording()
            conflictMessage = nil
            return true
        }
        if modifiers == 0 && (keyCode == UInt32(kVK_Delete) || keyCode == UInt32(kVK_ForwardDelete)) {
            clearShortcut()
            return true
        }
        guard let captured else {
            NSSound.beep()
            return true
        }
        stopRecording()
        if let conflict = onConflictCheck?(captured) {
            conflictMessage = conflict
            return true
        }
        conflictMessage = nil
        shortcut = captured
        return true
    }
}
