import AppKit

/// Watches, after a paste, for the first sign that the user has moved on: a
/// key press or a mouse click in any app. Then the pasted text may no longer
/// be right before the cursor, so it can't be polished.
///
/// Uses `NSEvent` monitors, as `ModifierKeyMonitor` does, which hear other
/// apps' key presses once Accessibility is allowed. Only that something
/// happened is noted: which key or where is never kept or logged. Modifier
/// changes aren't watched, so holding the shortcut's ⌃⌥ is fine. Keys
/// Sunbaba sends itself carry `SunbabaEvent.tag` and are skipped.
@MainActor
final class PasteWatcher {
    /// Called once, at the first key press or click after `start`.
    var onMovedOn: (() -> Void)?
    /// A key press that is a Sunbaba shortcut (the polish one), so it
    /// doesn't count. Read only to compare.
    var isShortcut: (_ keyCode: UInt16, _ flags: UInt) -> Bool = { _, _ in false }

    private var monitors: [Any] = []

    var isWatching: Bool { !monitors.isEmpty }

    /// Starts watching, or starts over.
    func start() {
        stop()
        let mask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        // The global monitor hears events going to other apps, the local
        // one events going to Sunbaba. Both call back on the main thread.
        let global = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            self?.receive(event)
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.receive(event)
            return event
        }
        monitors = [global, local].compactMap { $0 }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    private nonisolated func receive(_ event: NSEvent) {
        guard !SunbabaEvent.isOurs(event.cgEvent) else { return }
        let isKey = event.type == .keyDown
        let keyCode = isKey ? event.keyCode : 0
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue
        MainActor.assumeIsolated {
            handle(isKey: isKey, keyCode: keyCode, flags: flags)
        }
    }

    private func handle(isKey: Bool, keyCode: UInt16, flags: UInt) {
        guard isWatching else { return }
        if isKey, isShortcut(keyCode, flags) { return }
        // Nothing more to learn once moved on.
        stop()
        onMovedOn?()
    }
}
