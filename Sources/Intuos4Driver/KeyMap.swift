import AppKit
import Carbon.HIToolbox
import CoreGraphics
import IntuosCore

/// Finds the key code for a key name on the current keyboard layout, so that
/// "key:cmd+z" also works on AZERTY and other layouts.
enum KeyMap {
    static let modifierKeys: [(Modifiers, CGKeyCode, CGEventFlags)] = [
        (.command, CGKeyCode(kVK_Command), .maskCommand),
        (.shift, CGKeyCode(kVK_Shift), .maskShift),
        (.option, CGKeyCode(kVK_Option), .maskAlternate),
        (.control, CGKeyCode(kVK_Control), .maskControl),
    ]

    private static let named: [String: Int] = [
        "space": kVK_Space, "tab": kVK_Tab, "return": kVK_Return, "enter": kVK_Return,
        "escape": kVK_Escape, "esc": kVK_Escape, "delete": kVK_Delete,
        "forwarddelete": kVK_ForwardDelete, "left": kVK_LeftArrow, "right": kVK_RightArrow,
        "up": kVK_UpArrow, "down": kVK_DownArrow, "home": kVK_Home, "end": kVK_End,
        "pageup": kVK_PageUp, "pagedown": kVK_PageDown,
        "f1": kVK_F1, "f2": kVK_F2, "f3": kVK_F3, "f4": kVK_F4, "f5": kVK_F5, "f6": kVK_F6,
        "f7": kVK_F7, "f8": kVK_F8, "f9": kVK_F9, "f10": kVK_F10, "f11": kVK_F11, "f12": kVK_F12,
    ]

    /// The config name for a recorded key press.
    static func name(for event: NSEvent) -> String? {
        if let special = named.first(where: { $0.value == Int(event.keyCode) && $0.key != "enter" && $0.key != "esc" }) {
            return special.key
        }
        guard let key = event.characters(byApplyingModifiers: [])?.lowercased(), key.count == 1,
              key.unicodeScalars.allSatisfy({ $0.value > 32 && $0.value != 127 }) else { return nil }
        return key
    }

    static func flags(for modifiers: Modifiers) -> CGEventFlags {
        modifierKeys.reduce(into: CGEventFlags()) { if modifiers.contains($1.0) { $0.insert($1.2) } }
    }

    static func find(_ name: String) -> (key: CGKeyCode, extra: Modifiers)? {
        if let code = named[name] { return (CGKeyCode(code), []) }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        let layout = UnsafeRawPointer(CFDataGetBytePtr(data)!).assumingMemoryBound(to: UCKeyboardLayout.self)
        // Prefer the plain key; some layouts need Shift or Option for "[" and "=".
        let states: [(Modifiers, Int)] = [
            ([], 0), (.shift, shiftKey), (.option, optionKey), ([.shift, .option], shiftKey | optionKey),
        ]
        for (extra, carbon) in states {
            for code in UInt16(0)..<128 {
                var dead: UInt32 = 0
                var length = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(
                    layout, code, UInt16(kUCKeyActionDown), UInt32(carbon >> 8) & 0xFF,
                    UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                    &dead, chars.count, &length, &chars)
                if status == noErr, length > 0,
                   String(utf16CodeUnits: chars, count: length) == name { return (code, extra) }
            }
        }
        return nil
    }
}
