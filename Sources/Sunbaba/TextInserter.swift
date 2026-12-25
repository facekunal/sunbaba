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
        let source = CGEventSource(stateID: .combinedSessionState)
        let vKey = CGKeyCode(kVK_ANSI_V)
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true)
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
        // Set Command alone, so modifiers still held from the dictation
        // shortcut don't turn this into a different shortcut.
        keyDown?.flags = .maskCommand
        keyUp?.flags = .maskCommand
        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)
    }
}
