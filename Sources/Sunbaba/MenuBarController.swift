import AppKit

/// Owns the menu bar icon and its menu.
///
/// Later V0 pieces (hotkey, listening/processing indicator, permissions,
/// model download) hook in here: they add menu items or change the icon.
@MainActor
final class MenuBarController {
    /// What the menu bar icon shows.
    enum Indicator: Equatable {
        case idle
        case listening
        case processing

        fileprivate var symbolName: String {
            switch self {
            case .idle: return "waveform"
            case .listening: return "mic.fill"
            case .processing: return "ellipsis.circle"
            }
        }

        fileprivate var label: String {
            switch self {
            case .idle: return "Sunbaba"
            case .listening: return "Sunbaba: listening"
            case .processing: return "Sunbaba: transcribing"
            }
        }

        /// Listening is tinted red so it reads at a glance, like the
        /// system's own recording indicators. The others follow the menu
        /// bar's light or dark appearance.
        fileprivate var tint: NSColor? {
            self == .listening ? .systemRed : nil
        }
    }

    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private let hotKeyHintItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let statusLineItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        setIndicator(.idle)

        let titleItem = NSMenuItem(title: "Sunbaba", action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)

        for item in [hotKeyHintItem, statusLineItem] {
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

    /// Switches the menu bar icon between idle, listening and processing.
    func setIndicator(_ indicator: Indicator) {
        guard let button = statusItem.button else { return }
        let image = NSImage(systemSymbolName: indicator.symbolName, accessibilityDescription: indicator.label)
        image?.isTemplate = true
        button.image = image
        button.contentTintColor = indicator.tint
        button.toolTip = indicator.label
        button.setAccessibilityLabel(indicator.label)
    }
}
