import Carbon.HIToolbox

/// Turns key presses in the window's shortcut recorder into a new
/// shortcut. A modifier pressed and released on its own records that key
/// (`fn`, or a right-hand modifier); a key pressed with modifiers records
/// the combination. Escape on its own cancels.
struct ShortcutRecorder {
    enum Outcome: Equatable {
        case captured(Shortcut)
        /// A plain key, or a combination without ⌘ or ⌃.
        case rejected
        case cancelled
    }

    /// A modifier that went down with nothing else, which becomes the
    /// shortcut if it comes back up the same way.
    private var lone: ModifierKey?

    mutating func flagsChanged(keyCode: UInt16, flags: UInt) -> Outcome? {
        if let key = ModifierKey(keyCode: keyCode) {
            if key.isDown(flags: flags) {
                // A second modifier joining makes this a combination.
                lone = (lone == nil && !Self.otherModifierDown(besides: key, flags: flags)) ? key : nil
                return nil
            }
            if lone == key {
                lone = nil
                return .captured(Shortcut(key))
            }
            return nil
        }
        // A left-hand modifier: the start of a combination.
        lone = nil
        return nil
    }

    mutating func keyDown(keyCode: UInt16, flags: UInt, characters: String?) -> Outcome? {
        lone = nil
        let modifiers = Self.carbonModifiers(flags: flags)
        if Int(keyCode) == kVK_Escape, modifiers == 0 {
            return .cancelled
        }
        let shortcut = Shortcut(
            keyCode: keyCode,
            modifiers: modifiers,
            displayName: Self.displayName(keyCode: keyCode, modifiers: modifiers, characters: characters)
        )
        return shortcut.isAllowed ? .captured(shortcut) : .rejected
    }

    // MARK: - Helpers

    /// `NSEvent.ModifierFlags` raw values, spelled out so the rules can be
    /// tested without AppKit.
    private enum Flag {
        static let shift: UInt = 1 << 17
        static let control: UInt = 1 << 18
        static let option: UInt = 1 << 19
        static let command: UInt = 1 << 20
    }

    /// Carbon's modifier mask for an event's modifier flags. `fn` isn't
    /// part of it: Carbon can't register a shortcut with `fn`.
    static func carbonModifiers(flags: UInt) -> UInt32 {
        var mask: UInt32 = 0
        if flags & Flag.command != 0 { mask |= UInt32(cmdKey) }
        if flags & Flag.option != 0 { mask |= UInt32(optionKey) }
        if flags & Flag.control != 0 { mask |= UInt32(controlKey) }
        if flags & Flag.shift != 0 { mask |= UInt32(shiftKey) }
        return mask
    }

    private static func otherModifierDown(besides key: ModifierKey, flags: UInt) -> Bool {
        let all = Flag.shift | Flag.control | Flag.option | Flag.command
        let own: UInt
        switch key {
        case .fn: own = 0
        case .rightCommand: own = Flag.command
        case .rightOption: own = Flag.option
        case .rightControl: own = Flag.control
        case .rightShift: own = Flag.shift
        }
        return flags & (all & ~own) != 0
    }

    /// For example "⌃⌥Space" or "⌘⇧D", in the order macOS menus use.
    static func displayName(keyCode: UInt16, modifiers: UInt32, characters: String?) -> String {
        var name = ""
        if modifiers & UInt32(controlKey) != 0 { name += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { name += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { name += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { name += "⌘" }
        return name + keyName(keyCode: keyCode, characters: characters)
    }

    private static func keyName(keyCode: UInt16, characters: String?) -> String {
        let named: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫",
            kVK_ForwardDelete: "⌦", kVK_Escape: "⎋",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
            kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        ]
        if let name = named[Int(keyCode)] { return name }
        if let characters, let first = characters.first, !first.isWhitespace {
            return String(first).uppercased()
        }
        return "Key \(keyCode)"
    }
}
