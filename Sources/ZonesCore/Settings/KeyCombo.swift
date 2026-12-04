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

    /// What `displayString` shows for the "no shortcut" value.
    private static let emptyDisplayString = "None"

    /// What `displayString` shows for a key the keyboard layout cannot name.
    private static let unknownKeyName = "?"

    /// How many UTF-16 units one key press is given room to produce.
    private static let translatedKeyCapacity = 4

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
        UInt16(kVK_Escape): String(UnicodeScalar(UInt8(kEscapeCharCode))),
        UInt16(kVK_LeftArrow): functionKeyCharacter(NSLeftArrowFunctionKey),
        UInt16(kVK_RightArrow): functionKeyCharacter(NSRightArrowFunctionKey),
        UInt16(kVK_DownArrow): functionKeyCharacter(NSDownArrowFunctionKey),
        UInt16(kVK_UpArrow): functionKeyCharacter(NSUpArrowFunctionKey),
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
            return "This shortcut is commonly used for tab switching in browsers, Terminal, and Finder."
        }

        // ⌃Tab or ⌃⇧Tab (tab cycling in apps)
        if combo.keyCode == UInt16(kVK_Tab) && (flags == [.control] || flags == [.control, .shift]) {
            return "This shortcut is commonly used for tab cycling in applications."
        }

        if flags == .command && commonEditingKeyCodes.contains(combo.keyCode) {
            return "This shortcut is a standard macOS system or application shortcut."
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

    /// Ask the current keyboard layout what character a key produces.
    ///
    /// - Parameter keyCode: The virtual key code to translate.
    /// - Returns: The key's character with no modifiers held, or nil when the
    ///   current input source has no Unicode layout (some input methods do
    ///   not) or the key produces nothing.
    private static func layoutCharacter(for keyCode: UInt16) -> String? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let layoutProperty = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }

        // The property is a CFData the input source owns: a Get, so it is
        // taken unretained, and it is only valid while `source` is alive.
        let layoutData = Unmanaged<CFData>.fromOpaque(layoutProperty).takeUnretainedValue()

        guard let layoutBytes = CFDataGetBytePtr(layoutData) else {
            return nil
        }

        let keyboardLayout = UnsafeRawPointer(layoutBytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var deadKeyState: UInt32 = 0
        var characters = [UniChar](repeating: 0, count: translatedKeyCapacity)
        var length = 0

        let status = UCKeyTranslate(
            keyboardLayout,
            keyCode,
            UInt16(kUCKeyActionDisplay),
            0,
            UInt32(LMGetKbdType()),
            OptionBits(kUCKeyTranslateNoDeadKeysBit),
            &deadKeyState,
            translatedKeyCapacity,
            &length,
            &characters
        )

        // `keyboardLayout` points into memory `source` owns, and the compiler
        // may otherwise release `source` straight after its last mention above,
        // before the translation has read through the pointer.
        withExtendedLifetime(source) {}

        guard status == noErr, length > 0 else {
            return nil
        }

        return String(utf16CodeUnits: characters, count: length)
    }
}
