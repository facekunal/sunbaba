import AppKit
import Carbon.HIToolbox

/// The hold-to-talk shortcut: a modifier key held on its own (`fn`, or one
/// on the right-hand side), or a key together with modifiers.
struct Shortcut: Equatable {
    let keyCode: UInt16
    /// Carbon modifier mask. Zero for a modifier key on its own.
    let modifiers: UInt32
    let displayName: String

    static let fn = Shortcut(ModifierKey.fn)

    /// Also the fallback while the chosen shortcut can't be watched.
    static let controlOptionSpace = Shortcut(
        keyCode: UInt16(kVK_Space),
        modifiers: UInt32(controlKey | optionKey),
        displayName: "⌃⌥Space"
    )

    /// Saves the last dictation as a note, unless changed.
    static let controlOptionS = Shortcut(
        keyCode: UInt16(kVK_ANSI_S),
        modifiers: UInt32(controlKey | optionKey),
        displayName: "⌃⌥S"
    )

    /// Pastes the last dictation, unless changed.
    static let controlOptionV = Shortcut(
        keyCode: UInt16(kVK_ANSI_V),
        modifiers: UInt32(controlKey | optionKey),
        displayName: "⌃⌥V"
    )

    /// Edits the selected text by voice, unless changed.
    static let controlOptionE = Shortcut(
        keyCode: UInt16(kVK_ANSI_E),
        modifiers: UInt32(controlKey | optionKey),
        displayName: "⌃⌥E"
    )

    /// Redoes the last dictation with the More accurate model, unless changed.
    static let controlOptionR = Shortcut(
        keyCode: UInt16(kVK_ANSI_R),
        modifiers: UInt32(controlKey | optionKey),
        displayName: "⌃⌥R"
    )

    /// The same keys, whatever they're called.
    func hasSameKeys(as other: Shortcut) -> Bool {
        keyCode == other.keyCode && modifiers == other.modifiers
    }

    /// The save-as-note shortcut is a key with ⌘ or ⌃: never a modifier on
    /// its own, and never one that dictation uses or can fall back to.
    func canSaveNotes(besides dictation: Shortcut) -> Bool {
        isAllowed && modifierKey == nil
            && !hasSameKeys(as: dictation) && !hasSameKeys(as: .controlOptionSpace)
    }

    /// Like `canSaveNotes`, and saving notes keeps its keys too.
    func canPasteLast(besides dictation: Shortcut, savingNotes: Shortcut) -> Bool {
        canSaveNotes(besides: dictation) && !hasSameKeys(as: savingNotes)
    }

    /// Like `canPasteLast`, and pasting keeps its keys too.
    func canRedo(besides dictation: Shortcut, savingNotes: Shortcut, pasting: Shortcut) -> Bool {
        canPasteLast(besides: dictation, savingNotes: savingNotes) && !hasSameKeys(as: pasting)
    }

    /// Like `canRedo`, and redoing keeps its keys too.
    func canEditSelection(besides dictation: Shortcut, savingNotes: Shortcut, pasting: Shortcut, redoing: Shortcut) -> Bool {
        canPasteLast(besides: dictation, savingNotes: savingNotes)
            && !hasSameKeys(as: pasting) && !hasSameKeys(as: redoing)
    }

    init(keyCode: UInt16, modifiers: UInt32, displayName: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.displayName = displayName
    }

    init(_ key: ModifierKey) {
        self.init(keyCode: key.keyCode, modifiers: 0, displayName: key.displayName)
    }

    /// Set when the shortcut is one modifier key on its own, which has to
    /// be watched with `ModifierKeyMonitor` rather than registered.
    var modifierKey: ModifierKey? {
        modifiers == 0 ? ModifierKey(keyCode: keyCode) : nil
    }

    /// A plain key, or one with only ⌥ or ⇧, would get in the way of typing.
    var isAllowed: Bool {
        if modifiers == 0 { return modifierKey != nil }
        return modifiers & UInt32(cmdKey | controlKey) != 0
            && !Self.modifierKeyCodes.contains(Int(keyCode))
    }

    private static let modifierKeyCodes: Set<Int> = [
        kVK_Command, kVK_RightCommand, kVK_Option, kVK_RightOption,
        kVK_Control, kVK_RightControl, kVK_Shift, kVK_RightShift,
        kVK_CapsLock, kVK_Function,
    ]
}

/// The modifier keys that can be the shortcut on their own.
enum ModifierKey: CaseIterable {
    case fn, rightCommand, rightOption, rightControl, rightShift

    init?(keyCode: UInt16) {
        guard let key = Self.allCases.first(where: { $0.keyCode == keyCode }) else { return nil }
        self = key
    }

    var keyCode: UInt16 {
        switch self {
        case .fn: return UInt16(kVK_Function)
        case .rightCommand: return UInt16(kVK_RightCommand)
        case .rightOption: return UInt16(kVK_RightOption)
        case .rightControl: return UInt16(kVK_RightControl)
        case .rightShift: return UInt16(kVK_RightShift)
        }
    }

    var displayName: String {
        switch self {
        case .fn: return "fn"
        case .rightCommand: return "Right ⌘"
        case .rightOption: return "Right ⌥"
        case .rightControl: return "Right ⌃"
        case .rightShift: return "Right ⇧"
        }
    }

    /// Whether the key is down, from an event's raw modifier flags. The
    /// right-hand keys use their own device bits (IOKit's `NX_DEVICER…KEYMASK`),
    /// because the ordinary flags stay set while the left-hand key is down.
    func isDown(flags: UInt) -> Bool {
        let mask: UInt
        switch self {
        case .fn: mask = NSEvent.ModifierFlags.function.rawValue
        case .rightCommand: mask = 0x10
        case .rightOption: mask = 0x40
        case .rightControl: mask = 0x2000
        case .rightShift: mask = 0x04
        }
        return flags & mask != 0
    }
}

/// The keys each shortcut has, to keep two from sharing them.
struct ShortcutAssignments {
    enum Role: CaseIterable {
        case dictation, saveNote, pasteLast, redo, edit
    }

    var dictation: Shortcut
    var saveNote: Shortcut
    var pasteLast: Shortcut
    var redo: Shortcut
    var edit: Shortcut

    subscript(role: Role) -> Shortcut {
        switch role {
        case .dictation: return dictation
        case .saveNote: return saveNote
        case .pasteLast: return pasteLast
        case .redo: return redo
        case .edit: return edit
        }
    }

    /// Whether `role` can't have `shortcut` because another one has those
    /// keys, on or off. Only dictation may use ⌃⌥Space, which it falls back
    /// to.
    func isTaken(_ shortcut: Shortcut, changing role: Role) -> Bool {
        if role != .dictation, shortcut.hasSameKeys(as: .controlOptionSpace) { return true }
        return Role.allCases.contains { $0 != role && shortcut.hasSameKeys(as: self[$0]) }
    }
}

/// Saves the chosen shortcut in the preferences. It's stored as plain
/// fields so that it can be set with `defaults write`.
struct ShortcutStore {
    static let key = "shortcut.holdToTalk"

    var defaults: UserDefaults = .standard
    var key = ShortcutStore.key
    var fallback = Shortcut.fn

    /// The store for the shortcut that saves the last dictation as a note.
    static func saveNote(defaults: UserDefaults = .standard) -> ShortcutStore {
        ShortcutStore(defaults: defaults, key: "shortcut.saveNote", fallback: .controlOptionS)
    }

    /// The store for the shortcut that pastes the last dictation.
    static func pasteLast(defaults: UserDefaults = .standard) -> ShortcutStore {
        ShortcutStore(defaults: defaults, key: "shortcut.pasteLast", fallback: .controlOptionV)
    }

    /// The store for the shortcut that edits the selected text.
    static func editSelection(defaults: UserDefaults = .standard) -> ShortcutStore {
        ShortcutStore(defaults: defaults, key: "shortcut.editSelection", fallback: .controlOptionE)
    }

    /// The store for the shortcut that redoes the last dictation.
    static func redoLast(defaults: UserDefaults = .standard) -> ShortcutStore {
        ShortcutStore(defaults: defaults, key: "shortcut.redoLast", fallback: .controlOptionR)
    }

    /// `fallback` if nothing usable is saved.
    func load() -> Shortcut {
        guard let saved = defaults.dictionary(forKey: key),
              let keyCode = (saved["keyCode"] as? Int).flatMap(UInt16.init(exactly:)),
              let modifiers = (saved["modifiers"] as? Int).flatMap(UInt32.init(exactly:))
        else {
            return fallback
        }
        let name = saved["name"] as? String ?? "your shortcut"
        let shortcut = Shortcut(keyCode: keyCode, modifiers: modifiers, displayName: name)
        guard shortcut.isAllowed else { return fallback }
        return shortcut.modifierKey.map { Shortcut($0) } ?? shortcut
    }

    func save(_ shortcut: Shortcut) {
        defaults.set(
            [
                "keyCode": Int(shortcut.keyCode),
                "modifiers": Int(shortcut.modifiers),
                "name": shortcut.displayName,
            ] as [String: Any],
            forKey: key
        )
    }
}

/// Which shortcut to listen for right now.
struct ShortcutPlan: Equatable {
    let configured: Shortcut
    let active: Shortcut

    /// A modifier key on its own can only be watched with Accessibility,
    /// so ⌃⌥Space stands in until it's allowed.
    init(configured: Shortcut, accessibilityTrusted: Bool) {
        self.configured = configured
        let needsFallback = configured.modifierKey != nil && !accessibilityTrusted
        active = needsFallback ? .controlOptionSpace : configured
    }

    /// How to start dictation, for the menu.
    var hint: String {
        let hint = "Hold \(active.displayName) to talk"
        return active == configured ? hint : "\(hint) (\(configured.displayName) needs Accessibility)"
    }
}
