import AppKit

/// Owns the menu bar icon and its menu.
///
/// Later V0 pieces (hotkey, listening/processing indicator, permissions,
/// model download) hook in here: they add menu items or change the icon.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    /// What the menu bar icon shows.
    enum Indicator: Equatable {
        case idle
        case listening
        case processing
        /// First run, while the speech model downloads.
        case downloading

        fileprivate var symbolName: String {
            switch self {
            case .idle: return "waveform"
            case .listening: return "mic.fill"
            case .processing: return "ellipsis.circle"
            case .downloading: return "arrow.down.circle"
            }
        }

        fileprivate var label: String {
            switch self {
            case .idle: return "Sunbaba"
            case .listening: return "Sunbaba: listening"
            case .processing: return "Sunbaba: transcribing"
            case .downloading: return "Sunbaba: downloading the speech model"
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
    private let tryAgainItem = NSMenuItem(title: "Try Again", action: nil, keyEquivalent: "")
    private let permissionsSeparator = NSMenuItem.separator()
    private var permissionItems: [NSMenuItem] = []

    /// Called just before the menu opens, so its contents can be refreshed.
    var onMenuWillOpen: (() -> Void)?
    /// Called when a "Allow …" permission item is chosen.
    var onPermissionChosen: ((Permission) -> Void)?
    /// Called when Try Again is chosen, after the speech model failed.
    var onTryAgain: (() -> Void)?

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        setIndicator(.idle)

        let titleItem = NSMenuItem(title: "Sunbaba", action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)

        for item in [hotKeyHintItem, statusLineItem] {
            item.isEnabled = false
            item.isHidden = true
            menu.addItem(item)
        }

        tryAgainItem.action = #selector(tryAgainChosen(_:))
        tryAgainItem.target = self
        tryAgainItem.isHidden = true
        menu.addItem(tryAgainItem)

        permissionsSeparator.isHidden = true
        menu.addItem(permissionsSeparator)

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

    /// Shows what the app is doing (for example, loading the speech model).
    /// Pass nil to hide it.
    func setStatus(_ text: String?) {
        statusLineItem.title = text ?? ""
        statusLineItem.isHidden = (text == nil)
    }

    /// Shows or hides the Try Again item, offered after the speech model
    /// fails to download or load.
    func setTryAgainVisible(_ visible: Bool) {
        tryAgainItem.isHidden = !visible
    }

    @objc private func tryAgainChosen(_ sender: NSMenuItem) {
        onTryAgain?()
    }

    /// Switches the menu bar icon between idle, listening, processing and
    /// downloading.
    func setIndicator(_ indicator: Indicator) {
        guard let button = statusItem.button else { return }
        let image = NSImage(systemSymbolName: indicator.symbolName, accessibilityDescription: indicator.label)
        image?.isTemplate = true
        button.image = image
        button.contentTintColor = indicator.tint
        button.toolTip = indicator.label
        button.setAccessibilityLabel(indicator.label)
    }

    /// Lists the permissions that still need granting, each as an item that
    /// fixes it. An empty list hides the section.
    func setMissingPermissions(_ missing: [Permission]) {
        for item in permissionItems {
            menu.removeItem(item)
        }
        permissionItems = missing.map { permission in
            let item = NSMenuItem(
                title: "Allow \(permission.name) \(permission.reason)…",
                action: #selector(permissionItemChosen(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = permission
            item.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
            return item
        }
        var index = menu.index(of: permissionsSeparator) + 1
        for item in permissionItems {
            menu.insertItem(item, at: index)
            index += 1
        }
        permissionsSeparator.isHidden = missing.isEmpty
    }

    @objc private func permissionItemChosen(_ sender: NSMenuItem) {
        guard let permission = sender.representedObject as? Permission else { return }
        onPermissionChosen?(permission)
    }
}
