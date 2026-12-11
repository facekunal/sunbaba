import AppKit

/// Owns the menu bar icon and its menu.
///
/// Later V0 pieces (hotkey, listening/processing indicator, permissions,
/// model download) hook in here: they add menu items or change the icon.
@MainActor
final class MenuBarController {
    private let statusItem: NSStatusItem
    private let menu = NSMenu()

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
}
