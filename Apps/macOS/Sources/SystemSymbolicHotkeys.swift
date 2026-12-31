import Carbon.HIToolbox
import Foundation

/// A single active macOS symbolic hotkey entry normalized to Carbon modifier bits.
struct SymbolicHotkeyEntry: Equatable, Hashable, Sendable {
    let keyCode: UInt32
    let carbonModifiers: UInt32
}

/// Public Carbon HIToolbox helpers for querying system symbolic hotkeys and layout-aware keycap labels.
enum SystemSymbolicHotkeys: Sendable {
    private static let modifierMask = UInt32(cmdKey | optionKey | controlKey | shiftKey)

    /// Returns all currently enabled macOS system symbolic hotkeys with normalized Carbon modifiers.
    static func enabledShortcuts() -> Set<SymbolicHotkeyEntry> {
        var unmanaged: Unmanaged<CFArray>?
        let status = CopySymbolicHotKeys(&unmanaged)
        guard status == noErr, let entries = unmanaged?.takeRetainedValue() as? [NSDictionary] else {
            return []
        }

        var shortcuts: Set<SymbolicHotkeyEntry> = []
        shortcuts.reserveCapacity(entries.count)
        for entry in entries {
            guard let isEnabled = entry[kHISymbolicHotKeyEnabled] as? Bool, isEnabled else {
                continue
            }
            guard let rawCode = (entry[kHISymbolicHotKeyCode] as? NSNumber)?.intValue,
                rawCode >= 0,
                rawCode < 0xFFFF,
                let rawModifiers = (entry[kHISymbolicHotKeyModifiers] as? NSNumber)?.uint32Value
            else {
                continue
            }
            let normalizedModifiers = rawModifiers & modifierMask
            shortcuts.insert(
                SymbolicHotkeyEntry(
                    keyCode: UInt32(rawCode),
                    carbonModifiers: normalizedModifiers
                )
            )
        }
        return shortcuts
    }

    /// Translates a physical virtual key code into an uppercased single-character label for the active layout.
    static func printableKeyLabel(for keyCode: UInt32) -> String? {
        guard keyCode <= UInt32(UInt16.max) else { return nil }
        guard let inputSource = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() else {
            return nil
        }
        guard let rawLayoutPtr = TISGetInputSourceProperty(inputSource, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let layoutData = Unmanaged<CFData>.fromOpaque(rawLayoutPtr).takeUnretainedValue()
        guard let bytePtr = CFDataGetBytePtr(layoutData) else {
            return nil
        }

        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var actualLength: UniCharCount = 0
        let status = withExtendedLifetime(layoutData) {
            let keyboardLayout = UnsafeRawPointer(bytePtr).assumingMemoryBound(to: UCKeyboardLayout.self)
            return UCKeyTranslate(
                keyboardLayout,
                UInt16(keyCode),
                UInt16(kUCKeyActionDisplay),
                0,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask),
                &deadKeyState,
                UniCharCount(chars.count),
                &actualLength,
                &chars
            )
        }
        guard status == noErr, actualLength > 0 else {
            return nil
        }

        let count = min(Int(actualLength), chars.count)
        let translated = String(utf16CodeUnits: chars, count: count)
        guard translated.count == 1 else {
            return nil
        }
        let scalars = translated.unicodeScalars
        guard !scalars.isEmpty,
            scalars.allSatisfy({ scalar in
                !CharacterSet.controlCharacters.contains(scalar)
                    && !CharacterSet.whitespacesAndNewlines.contains(scalar)
                    && !isPrivateUseScalar(scalar)
            })
        else {
            return nil
        }
        return translated.uppercased()
    }

    private static func isPrivateUseScalar(_ scalar: Unicode.Scalar) -> Bool {
        (0xE000...0xF8FF).contains(scalar.value)
    }
}
