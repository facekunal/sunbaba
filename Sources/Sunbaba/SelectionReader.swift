import AppKit
import ApplicationServices

/// The selected text, and how it was read, so it can be checked again the
/// same way before anything is pasted over it.
struct EditSelection: Equatable {
    enum Origin: Equatable {
        case accessibility(AccessibilitySelection.Place)
        /// Copied with ⌘C, because the app didn't say through Accessibility.
        case clipboard
    }

    let text: String
    let origin: Origin
}

/// What came of looking for the selected text.
enum SelectionRead: Equatable {
    case selection(EditSelection)
    case nothingSelected
    /// The shortcut's keys stayed down, so ⌘C couldn't be sent safely.
    case keysHeld
    /// Password fields are never read.
    case secureField
    /// Pasting in a terminal types at the prompt instead of replacing.
    case terminal
    /// Another app came forward after the shortcut was pressed.
    case appChanged
}

/// Reads the selected text of the focused element through Accessibility.
enum AccessibilitySelection {
    /// Where a selection is.
    struct Place: Equatable {
        /// Nil in tests.
        var element: AXUIElement?
        var location: Int?
        var length: Int?

        static func == (first: Place, second: Place) -> Bool {
            guard first.location == second.location, first.length == second.length else { return false }
            guard let one = first.element, let other = second.element else {
                return first.element == nil && second.element == nil
            }
            return CFEqual(one, other)
        }
    }

    enum Reading: Equatable {
        case selected(String)
        case nothingSelected
        case secureField
        /// The app doesn't say, so only copying can tell.
        case unreadable
    }

    /// What the focused element is, for deciding whether to paste into it.
    enum Target: Equatable {
        /// A settable text field with the text to replace selected in it.
        case editable
        case terminal
        /// The app doesn't say enough to be sure.
        case unconfirmed
    }

    private static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
    private static let terminals: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "dev.warp.Warp-Preview",
        "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "org.alacritty", "io.alacritty",
        "com.github.wez.wezterm", "co.zeit.hyper", "org.tabby", "com.raphaelamorim.rio",
    ]
    private static let timeout: Float = 0.25

    static func isTerminal(_ bundleID: String?) -> Bool {
        bundleID.map(terminals.contains) ?? false
    }

    /// `hints` are the element's descriptions and web class names, which
    /// give away the terminal views inside editors and IDEs.
    static func target(
        bundleID: String?, role: String?, hints: [String],
        isSettable: Bool, selectedText: String?, expected: String
    ) -> Target {
        if isTerminal(bundleID) { return .terminal }
        if hints.contains(where: { hint in
            hint.localizedCaseInsensitiveContains("terminal") || hint.localizedCaseInsensitiveContains("xterm")
        }) { return .terminal }
        guard let role, textRoles.contains(role), isSettable, selectedText == expected else { return .unconfirmed }
        return .editable
    }

    /// Line breaks, tabs, escapes and the like. In a terminal these can run
    /// a command.
    static func hasControlCharacters(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: return true
            default: return false
            }
        }
    }

    /// `target(...)` for `app`'s focused element.
    static func target(of app: NSRunningApplication?, expected: String) -> Target {
        let element = app.flatMap(focusedElement)
        var hints: [String] = []
        var role: String?
        var selected: String?
        var isSettable = false
        if let element {
            role = value(of: element, kAXRoleAttribute) as? String
            hints = [kAXRoleDescriptionAttribute, kAXDescriptionAttribute, kAXTitleAttribute]
                .compactMap { value(of: element, $0) as? String }
            hints += value(of: element, "AXDOMClassList") as? [String] ?? []
            if value(of: element, kAXSubroleAttribute) as? String != "AXSecureTextField" {
                selected = value(of: element, kAXSelectedTextAttribute) as? String
            }
            isSettable = [kAXValueAttribute, kAXSelectedTextAttribute].contains { attribute in
                var settable: DarwinBoolean = false
                return AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success
                    && settable.boolValue
            }
        }
        return target(
            bundleID: app?.bundleIdentifier, role: role, hints: hints,
            isSettable: isSettable, selectedText: selected, expected: expected
        )
    }

    private static func focusedElement(of app: NSRunningApplication) -> AXUIElement? {
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, timeout)
        guard let focused = value(of: application, kAXFocusedUIElementAttribute),
              CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return nil }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, timeout)
        return element
    }

    static func classify(role: String?, subrole: String?, selectedText: String?, selectedLength: Int?) -> Reading {
        if subrole == "AXSecureTextField" { return .secureField }
        if let selectedText, !selectedText.isEmpty { return .selected(selectedText) }
        // Only a real text field is trusted to say nothing is selected, so
        // ⌘C isn't sent there: some editors copy the whole line then.
        if selectedLength == 0, let role, textRoles.contains(role) { return .nothingSelected }
        return .unreadable
    }

    /// The reading and where the selection is in `app`'s focused element.
    static func read(of app: NSRunningApplication?) -> (Reading, Place) {
        guard let element = app.flatMap(focusedElement) else { return (.unreadable, Place()) }

        var range: CFRange?
        if let selected = value(of: element, kAXSelectedTextRangeAttribute),
           CFGetTypeID(selected) == AXValueGetTypeID() {
            var found = CFRange()
            if AXValueGetValue(selected as! AXValue, .cfRange, &found) {
                range = found
            }
        }
        let subrole = value(of: element, kAXSubroleAttribute) as? String
        // A password field's text is never asked for.
        let text = subrole == "AXSecureTextField" ? nil : value(of: element, kAXSelectedTextAttribute) as? String
        let reading = classify(
            role: value(of: element, kAXRoleAttribute) as? String,
            subrole: subrole,
            selectedText: text,
            selectedLength: range?.length
        )
        return (reading, Place(element: element, location: range?.location, length: range?.length))
    }

    private static func value(of element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }
}

extension TextInserter {
    /// The text selected in `app`: through Accessibility, or else by
    /// copying it, with the clipboard put back.
    func readSelection(of app: NSRunningApplication?, target: PasteTarget?) async -> SelectionRead {
        if let target, PasteTarget(app)?.processID != target.processID { return .appChanged }
        // A terminal is refused before anything is read or copied.
        if AccessibilitySelection.target(of: app, expected: "") == .terminal { return .terminal }
        let (reading, place) = AccessibilitySelection.read(of: app)
        switch reading {
        case .selected(let text):
            return .selection(EditSelection(text: text, origin: .accessibility(place)))
        case .nothingSelected:
            return .nothingSelected
        case .secureField:
            return .secureField
        case .unreadable:
            // In a file list, ⌘C would copy files.
            guard FocusedFieldReader.read(of: app) != .notEditable else { return .nothingSelected }
            switch await copySelection() {
            case .text(let text): return .selection(EditSelection(text: text, origin: .clipboard))
            case .nothing: return .nothingSelected
            case .keysHeld: return .keysHeld
            }
        }
    }

    /// Pastes `text` over `selection`, but only if the same text is still
    /// selected in the same app.
    func replace(_ selection: EditSelection, with text: String, in target: PasteTarget?) async -> ReplaceOutcome {
        await replaceSelection(of: selection.text, with: text, into: target) { copy in
            switch selection.origin {
            case .accessibility(let place):
                let (reading, now) = AccessibilitySelection.read(of: NSWorkspace.shared.frontmostApplication)
                return reading == .selected(selection.text) && now == place
            case .clipboard:
                return await copy() == .text(selection.text)
            }
        }
    }
}
