import AppKit
import Carbon.HIToolbox

/// A keyboard action whose shortcut the user can change.
///
/// Raw values are stable strings: they are the keys the shortcuts are stored
/// under, so renaming a case must not rename its raw value.
public enum ZoneShortcutAction: String, Codable, CaseIterable, Sendable {
    case openEditor
    case nextZone
    case previousZone
    case nextDisplay
    case previousDisplay

    /// What the Settings window calls the action.
    public var title: String {
        switch self {
        case .openEditor: return "Edit layout:"
        case .nextZone: return "Move to next zone:"
        case .previousZone: return "Move to previous zone:"
        case .nextDisplay: return "Move to next display:"
        case .previousDisplay: return "Move to previous display:"
        }
    }
}

/// The shortcut of every changeable keyboard action.
///
/// Stored as a dictionary keyed by action so a settings file from a version
/// with fewer actions still loads: an action it does not mention keeps its
/// default.
public struct ZoneShortcuts: Codable, Equatable, Sendable {
    /// The modifiers every default shortcut carries.
    static let defaultModifiers = NSEvent.ModifierFlags([.control, .option, .command]).rawValue

    /// The shortcuts a fresh install starts with: the ⌃⌥⌘ family the zone
    /// number keys also use.
    public static let defaults = ZoneShortcuts(byAction: [
        .openEditor: KeyCombo(keyCode: UInt16(kVK_ANSI_Grave), modifierFlags: defaultModifiers),
        .nextZone: KeyCombo(keyCode: UInt16(kVK_RightArrow), modifierFlags: defaultModifiers),
        .previousZone: KeyCombo(keyCode: UInt16(kVK_LeftArrow), modifierFlags: defaultModifiers),
        .nextDisplay: KeyCombo(keyCode: UInt16(kVK_UpArrow), modifierFlags: defaultModifiers),
        .previousDisplay: KeyCombo(keyCode: UInt16(kVK_DownArrow), modifierFlags: defaultModifiers),
    ])

    private var byAction: [ZoneShortcutAction: KeyCombo]

    /// Shortcuts from a table.
    ///
    /// Every action is stored, with `.empty` for one left out, so that
    /// saving and loading keeps it cleared rather than bringing its default
    /// back, and two tables that give the same shortcuts are equal.
    ///
    /// - Parameter byAction: Each action's shortcut. An action left out has
    ///   none.
    public init(byAction: [ZoneShortcutAction: KeyCombo]) {
        self.byAction = Dictionary(uniqueKeysWithValues: ZoneShortcutAction.allCases.map { ($0, byAction[$0] ?? .empty) })
    }

    /// One action's shortcut.
    ///
    /// - Parameter action: The action.
    /// - Returns: Its shortcut, or `.empty` when it has none.
    public subscript(action: ZoneShortcutAction) -> KeyCombo {
        get {
            byAction[action] ?? .empty
        }
        set {
            byAction[action] = newValue
        }
    }

    /// Gives an action a shortcut, taking it from any other action that has
    /// it: one chord can only do one thing.
    ///
    /// - Parameters:
    ///   - combo: The shortcut, or `.empty` to clear the action's.
    ///   - action: The action.
    /// - Returns: The actions the shortcut was taken from.
    @discardableResult
    public mutating func assign(_ combo: KeyCombo, to action: ZoneShortcutAction) -> [ZoneShortcutAction] {
        let previousOwners = combo.isEmpty ? [] : ZoneShortcutAction.allCases.filter { $0 != action && self[$0] == combo }

        for owner in previousOwners {
            self[owner] = .empty
        }

        self[action] = combo

        return previousOwners
    }

    /// Clears a chord from every action that has it, when something other
    /// than an action (a workspace) takes it.
    ///
    /// - Parameter combo: The chord; `.empty` clears nothing.
    public mutating func release(_ combo: KeyCombo) {
        guard !combo.isEmpty else {
            return
        }

        for action in ZoneShortcutAction.allCases where self[action] == combo {
            self[action] = .empty
        }
    }

    /// The action a key event is the shortcut of.
    ///
    /// - Parameter event: A key-down event.
    /// - Returns: The action, or nil when the event is none of them.
    public func action(for event: NSEvent) -> ZoneShortcutAction? {
        ZoneShortcutAction.allCases.first { self[$0].matches(event) }
    }

    /// Decodes the stored table, filling any action it lacks from the
    /// defaults, applying stored entries through `assign(_:to:)` so stored
    /// chords displace seeded defaults and duplicates, turning invalid stored
    /// chords into `.empty`, and skipping keys this version does not know.
    ///
    /// - Parameter decoder: The decoder holding the stored shortcuts.
    /// - Throws: `DecodingError` when the stored value is not a table of
    ///   shortcuts.
    public init(from decoder: Decoder) throws {
        let stored = try decoder.singleValueContainer().decode([String: KeyCombo].self)
        var shortcuts = Self.defaults

        for action in ZoneShortcutAction.allCases {
            guard let combo = stored[action.rawValue] else {
                continue
            }

            shortcuts.assign(combo.isValidShortcut ? combo : .empty, to: action)
        }

        self = shortcuts
    }

    /// Encodes the table keyed by each action's raw value.
    ///
    /// - Parameter encoder: The encoder to write to.
    /// - Throws: Whatever the encoder throws.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()

        try container.encode(Dictionary(uniqueKeysWithValues: byAction.map { ($0.key.rawValue, $0.value) }))
    }
}
