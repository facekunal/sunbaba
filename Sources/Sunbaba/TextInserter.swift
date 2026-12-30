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

        Self.sendCommandV()
        let sentAt = ContinuousClock.now
        onSent?()

        try? await Task.sleep(for: Self.restoreDelay)

        // Only restore if nobody copied something else in the meantime.
        if pasteboard.changeCount == ourChangeCount {
            Self.restore(saved, to: pasteboard)
        }
        return .pasted(sentAt: sentAt)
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

    private static func sendCommandV() {
        sendKey(CGKeyCode(kVK_ANSI_V), flags: .maskCommand)
    }

    /// Presses and releases one key. The flags are set alone, so modifiers
    /// still held from a shortcut don't turn it into a different one. The
    /// events carry `SunbabaEvent.tag`, so Sunbaba's own watchers skip them.
    private static func sendKey(_ key: CGKeyCode, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .combinedSessionState)
        for isDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: isDown) else { continue }
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: SunbabaEvent.tag)
            event.post(tap: .cghidEventTap)
        }
    }

    // MARK: - Replacing pasted text

    enum ReplaceOutcome: Equatable {
        case replaced
        /// Accessibility isn't allowed, so no keys can be sent.
        case needsAccessibility
        /// `beforeStart` said no: the text may have moved.
        case movedOn
        /// What was selected and copied wasn't exactly `expected`. The
        /// selection was collapsed and the clipboard put back.
        case notFound
    }

    /// How long the app gets to copy the selection.
    static let copyTimeout: Duration = .milliseconds(500)

    /// Replaces `expected`, which must be right before the cursor, with
    /// `replacement`: selects back one character at a time, copies the
    /// selection to check it, and pastes over it only on an exact match.
    /// The clipboard is put back afterwards, as `insert` does.
    ///
    /// The selected text is compared and thrown away; it's never kept or
    /// logged. `beforeStart` runs right before the first key is sent; false
    /// stops with nothing touched.
    func replace(_ expected: String, with replacement: String, beforeStart: () -> Bool) async -> ReplaceOutcome {
        while isBusy {
            try? await Task.sleep(for: .milliseconds(50))
        }
        isBusy = true
        defer { isBusy = false }

        guard AXIsProcessTrusted() else { return .needsAccessibility }
        guard beforeStart() else { return .movedOn }

        let pasteboard = NSPasteboard.general
        let saved = Self.snapshot(of: pasteboard)

        let leftArrow = CGKeyCode(kVK_LeftArrow)
        for step in 0..<expected.count {
            Self.sendKey(leftArrow, flags: .maskShift)
            // A breath now and then, so a slow app doesn't drop keys.
            if step % 50 == 49 {
                try? await Task.sleep(for: .milliseconds(5))
            }
        }

        let beforeCopy = pasteboard.changeCount
        Self.sendKey(CGKeyCode(kVK_ANSI_C), flags: .maskCommand)
        let deadline = ContinuousClock.now + Self.copyTimeout
        while pasteboard.changeCount == beforeCopy, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        let copied = pasteboard.changeCount == beforeCopy ? nil : pasteboard.string(forType: .string)

        guard copied == expected else {
            // Collapse the selection, so typing doesn't replace it.
            Self.sendKey(CGKeyCode(kVK_RightArrow), flags: [])
            if pasteboard.changeCount != beforeCopy {
                Self.restore(saved, to: pasteboard)
            }
            return .notFound
        }

        pasteboard.clearContents()
        pasteboard.setString(replacement, forType: .string)
        pasteboard.setData(Data(), forType: Self.transientType)
        let ourChangeCount = pasteboard.changeCount
        Self.sendCommandV()

        try? await Task.sleep(for: Self.restoreDelay)
        if pasteboard.changeCount == ourChangeCount {
            Self.restore(saved, to: pasteboard)
        }
        return .replaced
    }
}

/// Marks the keys Sunbaba sends, so its own watchers can tell them from the
/// user's.
enum SunbabaEvent {
    /// Put in `eventSourceUserData`. Any value other apps are unlikely to use.
    static let tag: Int64 = 0x5355_4E42 // "SUNB"

    static func isOurs(_ event: CGEvent?) -> Bool {
        event?.getIntegerValueField(.eventSourceUserData) == tag
    }
}
