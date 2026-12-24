import AppKit
import Carbon.HIToolbox

/// macOS 가상 키코드를 코어의 `FSKEY_*` 키코드와 ASCII 문자로 변환한다.
///
/// 문자가 아닌 물리 키 위치를 기준으로 하므로 한글 등 다른 입력 소스에서도 동작한다.
enum KeyMap {
    static func townsKey(for keyCode: UInt16) -> Int? {
        return table[Int(keyCode)]
    }

    /// 현재 입력 소스와 관계없이 영문 자판 기준으로 입력된 ASCII 문자를 구한다.
    ///
    /// - Parameter event: `keyDown` 이벤트.
    /// - Returns: 출력 가능한 ASCII 문자. 없으면 `nil`.
    static func asciiCharacter(for event: NSEvent) -> UInt16? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let layoutData = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var carbonModifiers = 0
        if event.modifierFlags.contains(.shift) {
            carbonModifiers |= shiftKey
        }
        if event.modifierFlags.contains(.capsLock) {
            carbonModifiers |= alphaLock
        }
        var deadKeyState: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = layoutData.withUnsafeBytes { buffer in
            UCKeyTranslate(buffer.bindMemory(to: UCKeyboardLayout.self).baseAddress,
                           event.keyCode,
                           UInt16(kUCKeyActionDown),
                           UInt32(carbonModifiers >> 8) & 0xff,
                           UInt32(LMGetKbdType()),
                           OptionBits(kUCKeyTranslateNoDeadKeysMask),
                           &deadKeyState,
                           characters.count,
                           &length,
                           &characters)
        }
        guard status == noErr, length == 1, (0x20..<0x7f).contains(characters[0]) else {
            return nil
        }
        return characters[0]
    }

    private static let table: [Int: Int] = [
        kVK_ANSI_A: FSKEY_A, kVK_ANSI_B: FSKEY_B, kVK_ANSI_C: FSKEY_C, kVK_ANSI_D: FSKEY_D,
        kVK_ANSI_E: FSKEY_E, kVK_ANSI_F: FSKEY_F, kVK_ANSI_G: FSKEY_G, kVK_ANSI_H: FSKEY_H,
        kVK_ANSI_I: FSKEY_I, kVK_ANSI_J: FSKEY_J, kVK_ANSI_K: FSKEY_K, kVK_ANSI_L: FSKEY_L,
        kVK_ANSI_M: FSKEY_M, kVK_ANSI_N: FSKEY_N, kVK_ANSI_O: FSKEY_O, kVK_ANSI_P: FSKEY_P,
        kVK_ANSI_Q: FSKEY_Q, kVK_ANSI_R: FSKEY_R, kVK_ANSI_S: FSKEY_S, kVK_ANSI_T: FSKEY_T,
        kVK_ANSI_U: FSKEY_U, kVK_ANSI_V: FSKEY_V, kVK_ANSI_W: FSKEY_W, kVK_ANSI_X: FSKEY_X,
        kVK_ANSI_Y: FSKEY_Y, kVK_ANSI_Z: FSKEY_Z,
        kVK_ANSI_0: FSKEY_0, kVK_ANSI_1: FSKEY_1, kVK_ANSI_2: FSKEY_2, kVK_ANSI_3: FSKEY_3,
        kVK_ANSI_4: FSKEY_4, kVK_ANSI_5: FSKEY_5, kVK_ANSI_6: FSKEY_6, kVK_ANSI_7: FSKEY_7,
        kVK_ANSI_8: FSKEY_8, kVK_ANSI_9: FSKEY_9,
        kVK_ANSI_Grave: FSKEY_TILDA, kVK_ISO_Section: FSKEY_TILDA,
        kVK_ANSI_Minus: FSKEY_MINUS, kVK_ANSI_Equal: FSKEY_PLUS,
        kVK_ANSI_LeftBracket: FSKEY_LBRACKET, kVK_ANSI_RightBracket: FSKEY_RBRACKET,
        kVK_ANSI_Backslash: FSKEY_BACKSLASH, kVK_ANSI_Semicolon: FSKEY_SEMICOLON,
        kVK_ANSI_Quote: FSKEY_SINGLEQUOTE, kVK_ANSI_Comma: FSKEY_COMMA,
        kVK_ANSI_Period: FSKEY_DOT, kVK_ANSI_Slash: FSKEY_SLASH,
        kVK_Space: FSKEY_SPACE, kVK_Return: FSKEY_ENTER, kVK_Tab: FSKEY_TAB,
        kVK_Delete: FSKEY_BS, kVK_Escape: FSKEY_ESC,
        kVK_ForwardDelete: FSKEY_DEL, kVK_Help: FSKEY_INS, kVK_Home: FSKEY_HOME, kVK_End: FSKEY_END,
        kVK_PageUp: FSKEY_PAGEUP, kVK_PageDown: FSKEY_PAGEDOWN,
        kVK_UpArrow: FSKEY_UP, kVK_DownArrow: FSKEY_DOWN,
        kVK_LeftArrow: FSKEY_LEFT, kVK_RightArrow: FSKEY_RIGHT,
        kVK_F1: FSKEY_F1, kVK_F2: FSKEY_F2, kVK_F3: FSKEY_F3, kVK_F4: FSKEY_F4,
        kVK_F5: FSKEY_F5, kVK_F6: FSKEY_F6, kVK_F7: FSKEY_F7, kVK_F8: FSKEY_F8,
        kVK_F9: FSKEY_F9, kVK_F10: FSKEY_F10, kVK_F11: FSKEY_F11, kVK_F12: FSKEY_F12,
        // Apple 확장 키보드에서 PC 키보드의 PrintScreen, ScrollLock, Pause 위치에 있는 키.
        kVK_F13: FSKEY_PRINTSCRN, kVK_F14: FSKEY_SCROLLLOCK, kVK_F15: FSKEY_PAUSEBREAK,
        kVK_ANSI_Keypad0: FSKEY_TEN0, kVK_ANSI_Keypad1: FSKEY_TEN1, kVK_ANSI_Keypad2: FSKEY_TEN2,
        kVK_ANSI_Keypad3: FSKEY_TEN3, kVK_ANSI_Keypad4: FSKEY_TEN4, kVK_ANSI_Keypad5: FSKEY_TEN5,
        kVK_ANSI_Keypad6: FSKEY_TEN6, kVK_ANSI_Keypad7: FSKEY_TEN7, kVK_ANSI_Keypad8: FSKEY_TEN8,
        kVK_ANSI_Keypad9: FSKEY_TEN9, kVK_ANSI_KeypadDecimal: FSKEY_TENDOT,
        kVK_ANSI_KeypadDivide: FSKEY_TENSLASH, kVK_ANSI_KeypadMultiply: FSKEY_TENSTAR,
        kVK_ANSI_KeypadMinus: FSKEY_TENMINUS, kVK_ANSI_KeypadPlus: FSKEY_TENPLUS,
        kVK_ANSI_KeypadEnter: FSKEY_TENENTER, kVK_ANSI_KeypadClear: FSKEY_NUMLOCK,
        kVK_JIS_Yen: FSKEY_BACKSLASH, kVK_JIS_Underscore: FSKEY_RO,
        kVK_JIS_Eisu: FSKEY_NONCONVERT, kVK_JIS_Kana: FSKEY_KANA
    ]
}
