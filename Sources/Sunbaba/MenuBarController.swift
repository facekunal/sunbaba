import AppKit

/// Owns the menu bar icon and its menu.
///
/// Later V0 pieces (hotkey, listening/processing indicator, permissions,
/// model download) hook in here: they add menu items or change the icon.
@MainActor
final class MenuBarController {
    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private let hotKeyHintItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let statusLineItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let lastTranscriptItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Sunbaba")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Sunbaba"
        }

        let titleItem = NSMenuItem(title: "Sunbaba", action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)

        for item in [hotKeyHintItem, statusLineItem, lastTranscriptItem] {
            item.isEnabled = false
            item.isHidden = true
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit Sunbaba",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quitItem.target = NSApp
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    /// Shows how to start dictation, or why the shortcut isn't available.
    func setHotKeyHint(_ text: String) {
        hotKeyHintItem.title = text
        hotKeyHintItem.isHidden = false
    }

    /// Shows what the app is doing (for example, loading the speech model).
    /// Pass nil to hide it.
    func setStatus(_ text: String?) {
        statusLineItem.title = text ?? ""
        statusLineItem.isHidden = (text == nil)
    }

    /// Shows the most recent transcript in the menu, shortened. It lives in
    /// memory only and is a stand-in until pasting at the cursor lands.
    func setLastTranscript(_ text: String) {
        let maxLength = 60
        let shortened = text.count > maxLength ? String(text.prefix(maxLength)) + "…" : text
        lastTranscriptItem.title = "Last: \u{201C}\(shortened)\u{201D}"
        lastTranscriptItem.toolTip = text
        lastTranscriptItem.isHidden = text.isEmpty
    }
}
