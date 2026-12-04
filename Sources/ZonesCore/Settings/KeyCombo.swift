import AppKit
import Carbon.HIToolbox

/// A recorded keyboard shortcut (key code + modifier flags).
public struct KeyCombo: Codable, Equatable, Sendable {
    /// The virtual key code of the chord's non-modifier key.
    public var keyCode: UInt16

    /// The chord's modifiers, as the raw value of `NSEvent.ModifierFlags`.
    public var modifierFlags: UInt

    /// Whether this is the "no shortcut" value rather than a real chord.
    public var isEmpty: Bool {
        keyCode == Self.empty.keyCode && modifierFlags == Self.empty.modifierFlags
    }

    /// The chord's modifiers in the form AppKit events carry them.
    public var nsModifierFlags: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: modifierFlags)
    }

    /// The "no shortcut" value.
    public static let empty = KeyCombo(keyCode: 0, modifierFlags: 0)

    /// The four modifiers a shortcut is made of. An event's flags also carry
    /// caps lock, the numeric pad and device bits, which must not stop a
    /// chord matching.
    static let chordModifiers: NSEvent.ModifierFlags = [.command, .shift, .option, .control]

    /// Modifiers that keep a non-function key distinct from ordinary typing
    /// (Shift alone produces capital letters, symbols, or text selection).
    private static let nonShiftChordModifiers: NSEvent.ModifierFlags = [.command, .option, .control]

    /// Virtual key codes for F1 through F20, which may stand alone or with
    /// only Shift held because ordinary typing does not use them for text.
    static let functionKeyCodes: Set<UInt16> = [
        UInt16(kVK_F1), UInt16(kVK_F2), UInt16(kVK_F3), UInt16(kVK_F4), UInt16(kVK_F5),
        UInt16(kVK_F6), UInt16(kVK_F7), UInt16(kVK_F8), UInt16(kVK_F9), UInt16(kVK_F10),
        UInt16(kVK_F11), UInt16(kVK_F12), UInt16(kVK_F13), UInt16(kVK_F14), UInt16(kVK_F15),
        UInt16(kVK_F16), UInt16(kVK_F17), UInt16(kVK_F18), UInt16(kVK_F19), UInt16(kVK_F20),
    ]

    /// Modifier key state passed to `UCKeyTranslate` to read an unmodified key.
    private static let noModifierKeyState: UInt32 = 0

    /// What `displayString` shows for the "no shortcut" value.
    private static let emptyDisplayString = "None"

    /// What `displayString` shows for a key the keyboard layout cannot name.
    private static let unknownKeyName = "?"

    /// How many UTF-16 units one key press is given room to produce.
    private static let translatedKeyCapacity = 4

    /// What taking a chord another app uses costs, said after naming the app.
    private static let appInFrontLosesIt = "While it is a Zones shortcut, the app in front won't receive it."

    /// The modifiers of the fixed zone keys, ⌃⌥⌘1 to ⌃⌥⌘9.
    private static let zoneKeyModifiers: NSEvent.ModifierFlags = [.control, .option, .command]

    /// ⌘1 through ⌘9 switch tabs in Safari, Chrome, Terminal and Finder.
    private static let tabSwitchingKeyCodes: Set<UInt16> = [
        UInt16(kVK_ANSI_1), UInt16(kVK_ANSI_2), UInt16(kVK_ANSI_3),
        UInt16(kVK_ANSI_4), UInt16(kVK_ANSI_5), UInt16(kVK_ANSI_6),
        UInt16(kVK_ANSI_7), UInt16(kVK_ANSI_8), UInt16(kVK_ANSI_9),
    ]

    /// Standard editing & window keys (⌘W, ⌘Q, ⌘T, ⌘N, ⌘Z, ⌘C, ⌘V, ⌘A).
    private static let commonEditingKeyCodes: Set<UInt16> = [
        UInt16(kVK_ANSI_W), UInt16(kVK_ANSI_Q), UInt16(kVK_ANSI_T),
        UInt16(kVK_ANSI_N), UInt16(kVK_ANSI_Z), UInt16(kVK_ANSI_C),
        UInt16(kVK_ANSI_V), UInt16(kVK_ANSI_A),
    ]

    /// Keys shown by a fixed name: ones with no printable character, and the
    /// digits, which should read the same whatever the keyboard layout.
    private static let fixedKeyNames: [UInt16: String] = [
        UInt16(kVK_Return): "↩",
        UInt16(kVK_Tab): "⇥",
        UInt16(kVK_Space): "Space",
        UInt16(kVK_Delete): "⌫",
        UInt16(kVK_Escape): "⎋",
        UInt16(kVK_LeftArrow): "←",
        UInt16(kVK_RightArrow): "→",
        UInt16(kVK_DownArrow): "↓",
        UInt16(kVK_UpArrow): "↑",
        UInt16(kVK_ANSI_0): "0",
        UInt16(kVK_ANSI_1): "1",
        UInt16(kVK_ANSI_2): "2",
        UInt16(kVK_ANSI_3): "3",
        UInt16(kVK_ANSI_4): "4",
        UInt16(kVK_ANSI_5): "5",
        UInt16(kVK_ANSI_6): "6",
        UInt16(kVK_ANSI_7): "7",
        UInt16(kVK_ANSI_8): "8",
        UInt16(kVK_ANSI_9): "9",
    ]

    /// The characters a menu item's key equivalent uses for keys that type
    /// nothing printable.
    private static let menuKeyCharacters: [UInt16: String] = [
        UInt16(kVK_Return): "\r",
        UInt16(kVK_Tab): "\t",
        UInt16(kVK_Space): " ",
        UInt16(kVK_Delete): String(UnicodeScalar(UInt8(NSBackspaceCharacter))),
        UInt16(kVK_ForwardDelete): functionKeyCharacter(NSDeleteFunctionKey),
        UInt16(kVK_Escape): String(UnicodeScalar(UInt8(kEscapeCharCode))),
        UInt16(kVK_Home): functionKeyCharacter(NSHomeFunctionKey),
        UInt16(kVK_End): functionKeyCharacter(NSEndFunctionKey),
        UInt16(kVK_PageUp): functionKeyCharacter(NSPageUpFunctionKey),
        UInt16(kVK_PageDown): functionKeyCharacter(NSPageDownFunctionKey),
        UInt16(kVK_LeftArrow): functionKeyCharacter(NSLeftArrowFunctionKey),
        UInt16(kVK_RightArrow): functionKeyCharacter(NSRightArrowFunctionKey),
        UInt16(kVK_DownArrow): functionKeyCharacter(NSDownArrowFunctionKey),
        UInt16(kVK_UpArrow): functionKeyCharacter(NSUpArrowFunctionKey),
        UInt16(kVK_F1): functionKeyCharacter(NSF1FunctionKey),
        UInt16(kVK_F2): functionKeyCharacter(NSF2FunctionKey),
        UInt16(kVK_F3): functionKeyCharacter(NSF3FunctionKey),
        UInt16(kVK_F4): functionKeyCharacter(NSF4FunctionKey),
        UInt16(kVK_F5): functionKeyCharacter(NSF5FunctionKey),
        UInt16(kVK_F6): functionKeyCharacter(NSF6FunctionKey),
        UInt16(kVK_F7): functionKeyCharacter(NSF7FunctionKey),
        UInt16(kVK_F8): functionKeyCharacter(NSF8FunctionKey),
        UInt16(kVK_F9): functionKeyCharacter(NSF9FunctionKey),
        UInt16(kVK_F10): functionKeyCharacter(NSF10FunctionKey),
        UInt16(kVK_F11): functionKeyCharacter(NSF11FunctionKey),
        UInt16(kVK_F12): functionKeyCharacter(NSF12FunctionKey),
        UInt16(kVK_F13): functionKeyCharacter(NSF13FunctionKey),
        UInt16(kVK_F14): functionKeyCharacter(NSF14FunctionKey),
        UInt16(kVK_F15): functionKeyCharacter(NSF15FunctionKey),
        UInt16(kVK_F16): functionKeyCharacter(NSF16FunctionKey),
        UInt16(kVK_F17): functionKeyCharacter(NSF17FunctionKey),
        UInt16(kVK_F18): functionKeyCharacter(NSF18FunctionKey),
        UInt16(kVK_F19): functionKeyCharacter(NSF19FunctionKey),
        UInt16(kVK_F20): functionKeyCharacter(NSF20FunctionKey),
    ]

    /// The symbol shown for each modifier, in the order macOS menus list them.
    private static let modifierSymbols: [(flag: NSEvent.ModifierFlags, symbol: String)] = [
        (.control, "⌃"),
        (.option, "⌥"),
        (.shift, "⇧"),
        (.command, "⌘"),
    ]

    /// A chord from its stored parts.
    ///
    /// - Parameters:
    ///   - keyCode: The virtual key code of the non-modifier key.
    ///   - modifierFlags: The raw value of the chord's `NSEvent.ModifierFlags`.
    public init(keyCode: UInt16, modifierFlags: UInt) {
        self.keyCode = keyCode
        self.modifierFlags = modifierFlags
    }

    /// Whether this chord is safe to register as a global shortcut without
    /// swallowing ordinary typing.
    ///
    /// Function keys F1 through F20 may stand alone or with only Shift held.
    /// Every other key requires at least one of Control, Option or Command.
    /// The empty value is not a valid shortcut.
    public var isValidShortcut: Bool {
        guard !isEmpty else {
            return false
        }

        if Self.functionKeyCodes.contains(keyCode) {
            return true
        }

        return !nsModifierFlags.intersection(Self.nonShiftChordModifiers).isEmpty
    }

    /// Check if an NSEvent matches this shortcut
    ///
    /// - Parameter event: The key event to compare.
    /// - Returns: Whether the event is this chord. The empty chord matches nothing.
    public func matches(_ event: NSEvent) -> Bool {
        guard !isEmpty else {
            return false
        }

        let eventModifiers = event.modifierFlags.intersection(Self.chordModifiers)

        return event.keyCode == keyCode && eventModifiers == nsModifierFlags.intersection(Self.chordModifiers)
    }

    /// Checks if a chord is commonly owned by frontmost applications (e.g. ⌘1..9, ⌘T, ⌃Tab).
    ///
    /// - Parameter combo: The chord the user is about to assign.
    /// - Returns: A sentence saying what the chord would shadow, or nil when
    ///   nothing common uses it.
    public static func shadowingWarning(for combo: KeyCombo) -> String? {
        guard !combo.isEmpty else {
            return nil
        }

        let flags = combo.nsModifierFlags.intersection(chordModifiers)

        if flags == .command && tabSwitchingKeyCodes.contains(combo.keyCode) {
            return "This shortcut is commonly used for tab switching in browsers, Terminal, and Finder. "
                + appInFrontLosesIt
        }

        // ⌃Tab or ⌃⇧Tab (tab cycling in apps)
        if combo.keyCode == UInt16(kVK_Tab) && (flags == [.control] || flags == [.control, .shift]) {
            return "This shortcut is commonly used for tab cycling in applications. " + appInFrontLosesIt
        }

        if flags == .command && commonEditingKeyCodes.contains(combo.keyCode) {
            return "This shortcut is a standard macOS system or application shortcut. " + appInFrontLosesIt
        }

        // The digit keys with ⌃⌥⌘ are Zones' own: they move the front window
        // to a zone, and a recorded shortcut answers first.
        if flags == zoneKeyModifiers && tabSwitchingKeyCodes.contains(combo.keyCode) {
            return "Zones uses this shortcut to move the front window to a zone. While it is assigned here, "
                + "that zone has no shortcut."
        }

        return nil
    }

    /// The chord as a menu item's key equivalent: the character its key
    /// types with no modifiers held.
    ///
    /// The modifiers go in `menuKeyEquivalentModifiers`; an uppercase letter
    /// here would add Shift, so letters are lowercase.
    public var menuKeyEquivalent: String? {
        guard !isEmpty else {
            return nil
        }

        return Self.menuKeyCharacters[keyCode] ?? Self.layoutCharacter(for: keyCode)?.lowercased()
    }

    /// The chord's modifiers as a menu item's key equivalent mask.
    public var menuKeyEquivalentModifiers: NSEvent.ModifierFlags {
        nsModifierFlags.intersection(Self.chordModifiers)
    }

    /// The character AppKit uses for a function key, such as an arrow.
    ///
    /// - Parameter functionKey: One of the `NS…FunctionKey` constants.
    /// - Returns: The key as a one-character string.
    private static func functionKeyCharacter(_ functionKey: Int) -> String {
        String(Character(UnicodeScalar(UInt16(functionKey))!))
    }

    /// Human-readable string (e.g. "⌃⌥⌘1")
    public var displayString: String {
        guard !isEmpty else {
            return Self.emptyDisplayString
        }

        let flags = nsModifierFlags
        let symbols = Self.modifierSymbols.filter { flags.contains($0.flag) }.map(\.symbol)

        return symbols.joined() + Self.keyName(for: keyCode)
    }

    /// Convert a virtual key code to a display string.
    ///
    /// - Parameter keyCode: The virtual key code to name.
    /// - Returns: The key's fixed name, else the character the current
    ///   keyboard layout gives it, else "?".
    private static func keyName(for keyCode: UInt16) -> String {
        if let fixedName = fixedKeyNames[keyCode] {
            return fixedName
        }

        return layoutCharacter(for: keyCode)?.uppercased() ?? unknownKeyName
    }

    /// Ask a keyboard layout what character a key produces, falling back to
    /// the ASCII-capable layout when the current input source has no Unicode
    /// layout data (for example Japanese or Chinese input methods).
    ///
    /// - Parameters:
    ///   - keyCode: The virtual key code to translate.
    ///   - primaryLayout: Reads the current input source's Unicode layout data.
    ///   - fallbackLayout: Reads the ASCII-capable input source's Unicode layout
    ///     data when `primaryLayout` returns nil.
    /// - Returns: The key's character with no modifiers held, or nil when
    ///   neither input source has a Unicode layout or the key produces nothing.
    static func layoutCharacter(
        for keyCode: UInt16,
        primaryLayout: () -> Data? = currentKeyboardLayoutData,
        fallbackLayout: () -> Data? = asciiCapableKeyboardLayoutData
    ) -> String? {
        guard let layoutData = primaryLayout() ?? fallbackLayout() else {
            return nil
        }

        return layoutData.withUnsafeBytes { rawBuffer in
            guard rawBuffer.count >= MemoryLayout<UCKeyboardLayout>.size,
                  let baseAddress = rawBuffer.baseAddress else {
                return nil
            }

            let keyboardLayout = baseAddress.assumingMemoryBound(to: UCKeyboardLayout.self)
            var deadKeyState: UInt32 = 0
            var characters = [UniChar](repeating: 0, count: translatedKeyCapacity)
            var length = 0

            let status = UCKeyTranslate(
                keyboardLayout,
                keyCode,
                UInt16(kUCKeyActionDisplay),
                noModifierKeyState,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState,
                translatedKeyCapacity,
                &length,
                &characters
            )

            guard status == noErr, length > 0 else {
                return nil
            }

            return String(utf16CodeUnits: characters, count: length)
        }
    }

    /// Reads the current input source's Unicode keyboard layout data, or nil
    /// when that input source carries none.
    ///
    /// - Returns: A copy of the layout's `uchr` bytes, or nil.
    static func currentKeyboardLayoutData() -> Data? {
        unicodeLayoutData(from: TISCopyCurrentKeyboardInputSource())
    }

    /// Reads the current ASCII-capable keyboard layout's Unicode data, or nil
    /// when unavailable.
    ///
    /// - Returns: A copy of the layout's `uchr` bytes, or nil.
    static func asciiCapableKeyboardLayoutData() -> Data? {
        unicodeLayoutData(from: TISCopyCurrentASCIICapableKeyboardLayoutInputSource())
    }

    /// Copies the Unicode keyboard layout data owned by a retained
    /// `TISInputSource` while keeping the source alive.
    ///
    /// - Parameter unmanagedSource: The retained input source returned by a
    ///   `TISCopy…` function, or nil.
    /// - Returns: The copied `uchr` bytes, or nil when absent.
    private static func unicodeLayoutData(from unmanagedSource: Unmanaged<TISInputSource>?) -> Data? {
        guard let source = unmanagedSource?.takeRetainedValue(),
              let layoutProperty = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }

        // The property is a CFData the input source owns: a Get, so it is
        // taken unretained, and it is only valid while `source` is alive.
        let layoutData = Unmanaged<CFData>.fromOpaque(layoutProperty).takeUnretainedValue()

        return withExtendedLifetime(source) {
            guard let bytes = CFDataGetBytePtr(layoutData) else {
                return nil
            }

            return Data(bytes: bytes, count: CFDataGetLength(layoutData))
        }
    }
}
