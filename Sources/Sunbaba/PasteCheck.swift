import AppKit
import ApplicationServices

/// Whether the focused element of the front app takes typed text.
enum FocusedField: Equatable {
    case editable
    case notEditable
    /// Can't tell. Many apps hide their fields, so this pastes as usual.
    case unknown

    private static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
    /// Controls that never take pasted text, though some have a settable value.
    private static let controlRoles: Set<String> = [
        "AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXSlider",
    ]

    static func classify(role: String?, isValueSettable: Bool, bundleID: String?) -> FocusedField {
        guard let role else { return .unknown }
        if controlRoles.contains(role) { return .notEditable }
        if textRoles.contains(role) || isValueSettable { return .editable }
        // The desktop and file views; renaming and searching use text fields.
        return bundleID == "com.apple.finder" ? .notEditable : .unknown
    }
}

/// The app a dictation was meant for.
struct PasteTarget: Equatable {
    let processID: pid_t
    let name: String

    init(processID: pid_t, name: String) {
        self.processID = processID
        self.name = name
    }

    init?(_ app: NSRunningApplication?) {
        guard let app else { return nil }
        self.init(processID: app.processIdentifier, name: app.localizedName ?? "another app")
    }
}

/// Why a dictation isn't pasted.
enum PasteHold: Equatable {
    case appChanged(from: String, to: String)
    case noTextField
    /// The text to rewrite is no longer selected.
    case selectionChanged
    /// Keys stayed down, so ⌘V would have been another shortcut.
    case keysHeld
    /// An edit is never pasted into a terminal.
    case terminal
    /// The rewrite has line breaks, and the field may not be a text field.
    case unconfirmedField
    /// Another app has the keyboard, or it can't be told which does.
    case focusElsewhere
    /// A redone dictation that can't safely replace what was pasted.
    case redone

    /// Nil pastes. A missing target or front app pastes too.
    static func reason(target: PasteTarget?, front: PasteTarget?, field: () -> FocusedField) -> PasteHold? {
        if let target, let front, target.processID != front.processID {
            return .appChanged(from: target.name, to: front.name)
        }
        return field() == .notEditable ? .noTextField : nil
    }

    var title: String {
        switch self {
        case .noTextField: return "No text field to paste into"
        case .selectionChanged: return "Not pasted: the selection changed"
        case .keysHeld: return "Not pasted: keys were held down"
        case .terminal: return "Not pasted: this looks like a terminal"
        case .unconfirmedField: return "Not pasted: couldn't confirm the text field"
        case .focusElsewhere: return "Not pasted: couldn't confirm where typing goes"
        case .appChanged(let from, let to): return "Not pasted: you switched from \(from) to \(to)"
        case .redone: return "Redone with the More accurate model"
        }
    }
}

/// Reads the focused element through Accessibility. Only its role and whether
/// it can be set are read here, never its contents. (A redo does read them,
/// in `PasteAnchor`.)
enum FocusedFieldReader {
    private static let timeout: Float = 0.25

    /// The app with keyboard focus, which a panel can have without being
    /// the front app. Nil if it can't be read.
    static func focusedProcess() -> pid_t? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, timeout)
        guard let app = element(system, kAXFocusedApplicationAttribute) else { return nil }
        var pid: pid_t = 0
        return AXUIElementGetPid(app, &pid) == .success ? pid : nil
    }

    static func read(of app: NSRunningApplication?) -> FocusedField {
        guard let app else { return .unknown }
        // A panel such as Spotlight takes keystrokes without becoming the
        // front app, so the front app's focus says nothing then.
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, timeout)
        if let focusedApp = element(system, kAXFocusedApplicationAttribute) {
            var pid: pid_t = 0
            if AXUIElementGetPid(focusedApp, &pid) == .success, pid != app.processIdentifier {
                return .unknown
            }
        }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, timeout)
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(application, kAXFocusedUIElementAttribute as CFString, &value)
        // Finder says it has no focused element when nothing there is
        // selected. Other apps can say so while a field of theirs is in use,
        // and a timeout or another error says nothing.
        if error == .noValue, app.bundleIdentifier == "com.apple.finder" { return .notEditable }
        guard error == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return .unknown }
        let focused = value as! AXUIElement
        AXUIElementSetMessagingTimeout(focused, timeout)

        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(focused, kAXRoleAttribute as CFString, &role)
        var settable: DarwinBoolean = false
        AXUIElementIsAttributeSettable(focused, kAXValueAttribute as CFString, &settable)
        return FocusedField.classify(
            role: role as? String,
            isValueSettable: settable.boolValue,
            bundleID: app.bundleIdentifier
        )
    }

    private static func element(_ parent: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(parent, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        return (value as! AXUIElement)
    }
}
