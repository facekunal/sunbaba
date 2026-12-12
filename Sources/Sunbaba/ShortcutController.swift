import AppKit
import ApplicationServices

/// Listens for the chosen hold-to-talk shortcut: through Carbon for a key
/// combination, through `ModifierKeyMonitor` for a modifier on its own.
@MainActor
final class ShortcutController {
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    /// The hold turned out not to be dictation: drop the recording.
    var onDiscard: (() -> Void)?
    /// How to start dictation, or why the shortcut isn't available.
    var onHint: ((String) -> Void)?

    private let store = ShortcutStore()
    private let hotKey = HoldToTalkHotKey()
    private let monitor = ModifierKeyMonitor()
    private var plan: ShortcutPlan?
    private var accessibilityTimer: Timer?

    init() {
        hotKey.onPress = { [weak self] in self?.onPress?() }
        hotKey.onRelease = { [weak self] in self?.onRelease?() }
        monitor.onPress = { [weak self] in self?.onPress?() }
        monitor.onRelease = { [weak self] in self?.onRelease?() }
        monitor.onDiscard = { [weak self] in self?.onDiscard?() }
    }

    /// Starts listening, or switches if the permission or the saved
    /// shortcut has changed. Safe to call often.
    func refresh() {
        let wanted = ShortcutPlan(configured: store.load(), accessibilityTrusted: AXIsProcessTrusted())

        // Switching mid-hold would lose the release and leave the
        // microphone open, so wait for the next call.
        if wanted != plan, !hotKey.isHeld, !monitor.isHeld {
            plan = wanted
            activate(wanted)
        }
        // Keep checking while the fallback stands in, or a switch is waiting.
        watchForAccessibility(wanted.active != wanted.configured || wanted != plan)
    }

    func stop() {
        watchForAccessibility(false)
        hotKey.unregister()
        monitor.stop()
        plan = nil
    }

    private func activate(_ plan: ShortcutPlan) {
        hotKey.unregister()
        monitor.stop()

        let shortcut = plan.active
        if let key = shortcut.modifierKey {
            monitor.start(key)
            onHint?(plan.hint)
            Log.hotKey.info("Watching for \(shortcut.displayName, privacy: .public)")
            return
        }
        do {
            try hotKey.register(shortcut)
            onHint?(plan.hint)
            Log.hotKey.info("Registered hold-to-talk shortcut \(shortcut.displayName, privacy: .public)")
        } catch HoldToTalkHotKey.RegistrationError.shortcutInUse {
            onHint?("\(shortcut.displayName) is used by another app")
            Log.hotKey.error("Shortcut \(shortcut.displayName, privacy: .public) is already in use")
        } catch {
            onHint?("Couldn't set up \(shortcut.displayName)")
            Log.hotKey.error("Failed to register shortcut: \(String(describing: error), privacy: .public)")
        }
    }

    /// macOS sends no notification when Accessibility is granted, so check
    /// while the fallback is standing in.
    private func watchForAccessibility(_ needed: Bool) {
        guard needed else {
            accessibilityTimer?.invalidate()
            accessibilityTimer = nil
            return
        }
        guard accessibilityTimer == nil else { return }
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        // Common modes, so it also fires while the menu is open.
        RunLoop.main.add(timer, forMode: .common)
        accessibilityTimer = timer
    }
}
