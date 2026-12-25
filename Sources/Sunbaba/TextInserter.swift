import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Puts text at the cursor in whichever app is active.
///
/// It places the text on the clipboard, sends Command-V, then puts back
/// what was on the clipboard before. Sending keystrokes to other apps needs
/// the Accessibility permission. Without it the text is left on the
/// clipboard so it can be pasted by hand.
@MainActor
final class TextInserter {
    enum Outcome {
        /// Pasted at the cursor; the previous clipboard was put back if
        /// possible. `sentAt` is when Command-V went out, before the wait
        /// to restore the clipboard.
        case pasted(sentAt: ContinuousClock.Instant)
        /// Accessibility isn't allowed, so the text was only copied.
        case copiedOnly
        /// Nothing was pasted and the clipboard wasn't touched.
        case held(PasteHold)
    }

    /// How long the target app gets to read the clipboard before it is
    /// restored. Some apps (Electron-based ones especially) read it late.
    static let restoreDelay: Duration = .milliseconds(600)

    /// Tells clipboard managers not to record our temporary entry.
    /// See nspasteboard.org.
    private static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    /// What the selection methods touch outside this class, so tests can
    /// stand in for the clipboard, the keyboard and the app in front.
    @MainActor
    struct Environment {
        var pasteboard = NSPasteboard.general
        var isTrusted: () -> Bool = { AXIsProcessTrusted() }
        var front: () -> PasteTarget? = { PasteTarget(NSWorkspace.shared.frontmostApplication) }
        var field: () -> FocusedField = { FocusedFieldReader.read(of: NSWorkspace.shared.frontmostApplication) }
        /// The app that keystrokes go to.
        var focusedProcess: () -> pid_t? = { FocusedFieldReader.focusedProcess() }
        /// What the focused element is, given the text to be replaced.
        var targetKind: (String) -> AccessibilitySelection.Target = {
            AccessibilitySelection.target(of: NSWorkspace.shared.frontmostApplication, expected: $0)
        }
        var areModifiersDown: () -> Bool = {
            !NSEvent.modifierFlags.isDisjoint(with: [.control, .option, .shift, .command, .function])
        }
        var sendCopy: () -> Void = { TextInserter.sendCommand(kVK_ANSI_C) }
        var sendPaste: () -> Void = { TextInserter.sendCommand(kVK_ANSI_V) }
        /// How long to wait for the shortcut's keys to come up.
        var modifierTimeout: Duration = .seconds(2)
        /// How long the app gets to answer ⌘C.
        var copyTimeout: Duration = .seconds(1)
        var restoreDelay: Duration = TextInserter.restoreDelay
    }

    enum CopyResult: Equatable {
        case text(String)
        /// Nothing, or nothing with text in it, was copied.
        case nothing
        /// The keys stayed down, so ⌘C wasn't sent.
        case keysHeld
    }

    enum ReplaceOutcome: Equatable {
        case pasted
        case held(PasteHold)
        case notTrusted
    }

    private let environment: Environment
    private var hasAskedForAccessibility = false
    /// An insert still holds the clipboard.
    private(set) var isBusy = false

    /// Pastes `text` at the cursor. `onSent` is called as soon as
    /// Command-V goes out, before the wait to restore the clipboard, so the
    /// pill can say "Pasted" without that delay.
    ///
    /// Inserts take turns, so one can't save another's temporary text as the
    /// clipboard to put back. `target` is the app the text is meant for; nil
    /// pastes into whatever is in front. `beforePaste` runs after every
    /// other check, right before the clipboard is touched; false holds the
    /// text back.
    func insert(_ text: String, into target: PasteTarget? = nil, beforePaste: (() -> Bool)? = nil, onSent: (() -> Void)? = nil) async -> Outcome {
        while isBusy {
            try? await Task.sleep(for: .milliseconds(50))
        }
        isBusy = true
        defer { isBusy = false }

        let pasteboard = NSPasteboard.general

        guard AXIsProcessTrusted() else {
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            askForAccessibilityOnce()
            return .copiedOnly
        }

        // Checked last, right before the clipboard is touched.
        let front = NSWorkspace.shared.frontmostApplication
        if let reason = PasteHold.reason(target: target, front: PasteTarget(front), field: {
            FocusedFieldReader.read(of: front)
        }) {
            return .held(reason)
        }
        if let beforePaste, !beforePaste() {
            return .held(.redone)
        }

        let saved = Self.snapshot(of: pasteboard)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        pasteboard.setData(Data(), forType: Self.transientType)
        let ourChangeCount = pasteboard.changeCount

        Self.sendCommand(kVK_ANSI_V)
        let sentAt = ContinuousClock.now
        onSent?()

        try? await Task.sleep(for: Self.restoreDelay)

        // Only restore if nobody copied something else in the meantime.
        if pasteboard.changeCount == ourChangeCount {
            Self.restore(saved, to: pasteboard)
        }
        return .pasted(sentAt: sentAt)
    }

    init(environment: Environment? = nil) {
        self.environment = environment ?? Environment()
    }

    // MARK: - Selection

    /// Copies the selected text with ⌘C and puts the clipboard back.
    func copySelection() async -> CopyResult {
        await takeTurn()
        defer { isBusy = false }
        return await copyInTurn()
    }

    /// Pastes `text` over the selection, if `target` is still in front and
    /// `isStillSelected` agrees. It is asked within this method's turn,
    /// right before the clipboard is written, with a way to copy again.
    ///
    /// Terminals get nothing, and line breaks or other control characters
    /// are pasted only into a field confirmed to hold `original`.
    func replaceSelection(
        of original: String,
        with text: String,
        into target: PasteTarget?,
        isStillSelected: (_ copy: () async -> CopyResult) async -> Bool
    ) async -> ReplaceOutcome {
        await takeTurn()
        defer { isBusy = false }

        guard environment.isTrusted() else { return .notTrusted }
        func isFocusElsewhere() -> Bool {
            // A launcher or drop-down terminal can take the keyboard
            // without coming to the front, so ⌘V would go to it.
            guard let focused = environment.focusedProcess() else { return true }
            return focused != (target ?? environment.front())?.processID
        }
        func holdReason() -> PasteHold? {
            PasteHold.reason(target: target, front: environment.front(), field: environment.field)
                ?? (isFocusElsewhere() ? .focusElsewhere : nil)
        }
        if let reason = holdReason() { return .held(reason) }
        guard await waitForModifiers() else { return .held(.keysHeld) }
        guard await isStillSelected({ await self.copyInTurn() }) else { return .held(.selectionChanged) }
        // Both can have changed while the selection was checked.
        if let reason = holdReason() { return .held(reason) }
        switch environment.targetKind(original) {
        case .editable: break
        case .terminal: return .held(.terminal)
        case .unconfirmed:
            if AccessibilitySelection.hasControlCharacters(text) { return .held(.unconfirmedField) }
        }
        guard !environment.areModifiersDown() else { return .held(.keysHeld) }

        let pasteboard = environment.pasteboard
        let saved = Self.snapshot(of: pasteboard)
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        pasteboard.setData(Data(), forType: Self.transientType)
        let ourChangeCount = pasteboard.changeCount
        // Asked again with nothing left to do but send ⌘V.
        guard !isFocusElsewhere() else {
            Self.restore(saved, to: pasteboard)
            return .held(.focusElsewhere)
        }
        environment.sendPaste()
        try? await Task.sleep(for: environment.restoreDelay)
        if pasteboard.changeCount == ourChangeCount {
            Self.restore(saved, to: pasteboard)
        }
        return .pasted
    }

    private func takeTurn() async {
        while isBusy {
            try? await Task.sleep(for: .milliseconds(50))
        }
        isBusy = true
    }

    /// False if the keys are still down after the time allowed. A ⌘C or ⌘V
    /// sent then could reach the app as another shortcut.
    private func waitForModifiers() async -> Bool {
        let deadline = ContinuousClock.now + environment.modifierTimeout
        while environment.areModifiersDown() {
            guard ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    private func copyInTurn() async -> CopyResult {
        guard await waitForModifiers() else { return .keysHeld }
        let pasteboard = environment.pasteboard
        let saved = Self.snapshot(of: pasteboard)
        let before = pasteboard.changeCount
        var seen = before
        // Put back on every way out, unless someone else has copied since.
        defer {
            if seen != before, pasteboard.changeCount == seen {
                Self.restore(saved, to: pasteboard)
            }
        }
        environment.sendCopy()
        // Apps can empty the clipboard first and write a moment later.
        let deadline = ContinuousClock.now + environment.copyTimeout
        repeat {
            seen = pasteboard.changeCount
            if seen != before, let text = pasteboard.string(forType: .string), !text.isEmpty {
                return Self.isWholeLineCopy(pasteboard) ? .nothing : .text(text)
            }
            try? await Task.sleep(for: .milliseconds(20))
        } while ContinuousClock.now < deadline
        seen = pasteboard.changeCount
        return .nothing
    }

    /// VS Code and editors like it copy the whole line when nothing is
    /// selected, and say so in their own clipboard data.
    private static func isWholeLineCopy(_ pasteboard: NSPasteboard) -> Bool {
        let type = NSPasteboard.PasteboardType("org.chromium.web-custom-data")
        guard let data = pasteboard.data(forType: type),
              let marker = "\"isFromEmptySelection\":true".data(using: .utf16LittleEndian)
        else { return false }
        return data.range(of: marker) != nil
    }

    /// Shows macOS's own prompt to allow Accessibility, once per launch.
    /// A fuller permission setup comes with its own issue.
    private func askForAccessibilityOnce() {
        guard !hasAskedForAccessibility else { return }
        hasAskedForAccessibility = true
        // The value of kAXTrustedCheckOptionPrompt, spelled out because its
        // Swift type differs between SDKs.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    // MARK: - Clipboard snapshot

    private typealias Snapshot = [[NSPasteboard.PasteboardType: Data]]

    private static func snapshot(of pasteboard: NSPasteboard) -> Snapshot {
        (pasteboard.pasteboardItems ?? []).map { item in
            var entry: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    entry[type] = data
                }
            }
            return entry
        }
    }

    private static func restore(_ snapshot: Snapshot, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard !snapshot.isEmpty else { return }
        let items = snapshot.map { entry -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in entry {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.writeObjects(items)
    }

    // MARK: - Keystroke

    private static func sendCommand(_ key: Int) {
        let source = CGEventSource(stateID: .combinedSessionState)
        let code = CGKeyCode(key)
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true)
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)
        // Set Command alone, so modifiers still held from the dictation
        // shortcut don't turn this into a different shortcut.
        keyDown?.flags = .maskCommand
        keyUp?.flags = .maskCommand
        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)
    }
}
