import AppKit

/// Owns the menu bar icon and its menu: title, shortcut hint,
/// "Open Sunbaba…", "Notes…" and Quit. Everything else is in the window.
///
/// The icon is always the Sunbaba myna (a bird with voice bars at its beak)
/// and follows the menu bar's light or dark appearance. A small red dot is
/// added while a model downloads or something needs attention.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private let hotKeyHintItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let openItem = NSMenuItem(title: "Open Sunbaba…", action: nil, keyEquivalent: ",")
    private let notesItem = NSMenuItem(title: "Notes…", action: nil, keyEquivalent: "")
    private let dot = NSView()
    private let originalItem = NSMenuItem(title: "Copy Text Before Last Edit", action: nil, keyEquivalent: "")

    /// Called when "Copy Text Before Last Edit" is chosen.
    var onCopyOriginal: (() -> Void)?
    /// Called just before the menu opens, so its contents can be refreshed.
    var onMenuWillOpen: (() -> Void)?
    /// Called when "Open Sunbaba…" is chosen.
    var onOpenWindow: (() -> Void)?
    /// Called when "Notes…" is chosen.
    var onOpenNotes: (() -> Void)?
    /// Called when "Setup Guide…" is chosen.
    var onOpenSetupGuide: (() -> Void)?

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        if let button = statusItem.button {
            button.image = Self.menuBarImage()
            addDot(to: button)
        }
        setHealth(AppHealth())

        let titleItem = NSMenuItem(title: "Sunbaba", action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)

        hotKeyHintItem.isEnabled = false
        hotKeyHintItem.isHidden = true
        menu.addItem(hotKeyHintItem)

        menu.addItem(.separator())

        openItem.action = #selector(openChosen(_:))
        openItem.target = self
        menu.addItem(openItem)

        notesItem.action = #selector(notesChosen(_:))
        notesItem.target = self
        menu.addItem(notesItem)

        let guideItem = NSMenuItem(title: "Setup Guide…", action: #selector(guideChosen(_:)), keyEquivalent: "")
        guideItem.target = self
        menu.addItem(guideItem)

        originalItem.action = #selector(originalChosen(_:))
        originalItem.target = self
        originalItem.isHidden = true
        menu.addItem(originalItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit Sunbaba",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quitItem.target = NSApp
        menu.addItem(quitItem)

        menu.delegate = self
        statusItem.menu = menu
    }

    // MARK: - NSMenuDelegate

    func menuWillOpen(_ menu: NSMenu) {
        onMenuWillOpen?()
    }

    /// Shows how to start dictation, or why the shortcut isn't available.
    func setHotKeyHint(_ text: String) {
        hotKeyHintItem.title = text
        hotKeyHintItem.isHidden = false
    }

    /// Offers the text an edit replaced, once there is one.
    func showCopyOriginal() {
        originalItem.isHidden = false
    }

    /// Shows or hides the red dot, and sets the icon on "Open Sunbaba…":
    /// a warning when something needs attention, a down arrow while a
    /// model downloads.
    func setHealth(_ health: AppHealth) {
        dot.isHidden = !health.showsDot

        let label: String
        switch health.openItemIcon {
        case .warning:
            openItem.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Needs attention")
            label = "Sunbaba: needs attention"
        case .download:
            openItem.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: "Downloading")
            label = "Sunbaba: downloading a speech model"
        case nil:
            openItem.image = nil
            label = "Sunbaba"
        }
        statusItem.button?.toolTip = label
        statusItem.button?.setAccessibilityLabel(label)
    }

    /// The myna glyph from the app bundle: an 18 × 18 pt vector template,
    /// so macOS draws it in the menu bar's colour. Its top-right corner is
    /// left empty for the red dot. Falls back to the waveform symbol when
    /// the file isn't there, for example when run with `swift run`.
    private static func menuBarImage() -> NSImage? {
        if let url = Bundle.main.url(forResource: "MenuBarIconTemplate", withExtension: "pdf"),
           let image = NSImage(contentsOf: url) {
            image.size = NSSize(width: 18, height: 18)
            image.isTemplate = true
            image.accessibilityDescription = "Sunbaba"
            return image
        }
        let fallback = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Sunbaba")
        fallback?.isTemplate = true
        return fallback
    }

    @objc private func originalChosen(_ sender: NSMenuItem) {
        onCopyOriginal?()
    }

    @objc private func openChosen(_ sender: NSMenuItem) {
        onOpenWindow?()
    }

    @objc private func notesChosen(_ sender: NSMenuItem) {
        onOpenNotes?()
    }

    @objc private func guideChosen(_ sender: NSMenuItem) {
        onOpenSetupGuide?()
    }

    /// A red dot at the icon's top right. It sits on top of the template
    /// image, so the myna still follows the menu bar's appearance.
    private func addDot(to button: NSStatusBarButton) {
        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.systemRed.cgColor
        dot.layer?.cornerRadius = 3
        dot.isHidden = true
        dot.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(dot)
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 6),
            dot.heightAnchor.constraint(equalToConstant: 6),
            dot.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -2),
            dot.topAnchor.constraint(equalTo: button.topAnchor, constant: 3),
        ])
    }
}
