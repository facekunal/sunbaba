import AppKit
import ApplicationServices

/// Listens for the chosen hold-to-talk shortcut: through Carbon for a key
/// combination, through `ModifierKeyMonitor` for a modifier on its own.
@MainActor
final class ShortcutController {
    enum ChangeResult: Equatable {
        case applied
        /// A plain key, or a combination without ⌘ or ⌃.
        case rejected
        /// Another app has it. The previous shortcut stays.
        case taken
        /// It couldn't be registered for another reason. The previous
        /// shortcut stays.
        case failed
    }

    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    /// The hold turned out not to be dictation: drop the recording.
    var onDiscard: (() -> Void)?
    /// What's listened for changed, or setting it up failed.
    var onChange: (() -> Void)?

    private let store = ShortcutStore()
    private let hotKey = HoldToTalkHotKey()
    private let monitor = ModifierKeyMonitor()
    private(set) var plan: ShortcutPlan?
    /// Why the shortcut couldn't be set up, if it couldn't.
    private(set) var failure: String?
    /// While the window records a new shortcut, nothing is listened for.
    private(set) var isSuspended = false
    private var accessibilityTimer: Timer?

    /// The saved shortcut, `fn` by default.
    var configured: Shortcut { store.load() }

    /// How to start dictation, or why the shortcut isn't available.
    var hint: String {
        failure ?? plan?.hint ?? "Hold \(configured.displayName) to talk"
    }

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
        guard !isSuspended else { return }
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

    /// Stops listening, for example while a new shortcut is recorded.
    /// `unregister()` doesn't report a release, so a dictation in progress
    /// is discarded rather than left recording.
    func suspend() {
        guard !isSuspended else { return }
        let wasHeld = hotKey.isHeld || monitor.isHeld
        isSuspended = true
        stop()
        if wasHeld {
            onDiscard?()
        }
    }

    /// Listens again, for whichever shortcut is saved now.
    func resume() {
        guard isSuspended else { return }
        isSuspended = false
        refresh()
    }

    /// Saves a new shortcut if it's allowed and free. A combination is
    /// tried with Carbon first, so a taken one leaves the old one saved.
    /// The new shortcut is listened for once `resume()` is called (at once,
    /// if this wasn't suspended).
    func change(to shortcut: Shortcut) -> ChangeResult {
        guard shortcut.isAllowed else { return .rejected }
        let wasSuspended = isSuspended
        suspend()
        defer {
            if !wasSuspended { resume() }
        }
        if shortcut.modifierKey == nil {
            do {
                try hotKey.register(shortcut)
                hotKey.unregister()
            } catch HoldToTalkHotKey.RegistrationError.shortcutInUse {
                Log.hotKey.error("Shortcut \(shortcut.displayName, privacy: .public) is already in use")
                return .taken
            } catch {
                Log.hotKey.error("Failed to register shortcut: \(String(describing: error), privacy: .public)")
                return .failed
            }
        }
        store.save(shortcut)
        Log.hotKey.info("Shortcut changed to \(shortcut.displayName, privacy: .public)")
        return .applied
    }

    private func activate(_ plan: ShortcutPlan) {
        hotKey.unregister()
        monitor.stop()
        defer { onChange?() }

        let shortcut = plan.active
        if let key = shortcut.modifierKey {
            monitor.start(key)
            failure = nil
            Log.hotKey.info("Watching for \(shortcut.displayName, privacy: .public)")
            return
        }
        do {
            try hotKey.register(shortcut)
            failure = nil
            Log.hotKey.info("Registered hold-to-talk shortcut \(shortcut.displayName, privacy: .public)")
        } catch HoldToTalkHotKey.RegistrationError.shortcutInUse {
            failure = "\(shortcut.displayName) is used by another app"
            Log.hotKey.error("Shortcut \(shortcut.displayName, privacy: .public) is already in use")
        } catch {
            failure = "Couldn't set up \(shortcut.displayName)"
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
