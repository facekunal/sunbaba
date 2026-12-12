import AppKit

/// Turns modifier changes and key presses into what holding one modifier
/// key means for dictation.
struct HoldTracker {
    enum Action: Equatable {
        case press
        case release
        /// Another key was pressed, so the hold wasn't meant as dictation.
        case discard
    }

    private enum State {
        case idle, held, discarded
    }

    let key: ModifierKey
    private var state = State.idle

    init(key: ModifierKey) {
        self.key = key
    }

    /// True while the key is physically held, including after a discard.
    var isHeld: Bool { state != .idle }

    mutating func flagsChanged(keyCode: UInt16, flags: UInt) -> Action? {
        // Arrows and F-keys carry the fn flag too, so only this key's own
        // events say whether it's down.
        guard keyCode == key.keyCode else { return nil }
        if key.isDown(flags: flags) {
            guard state == .idle else { return nil }
            state = .held
            return .press
        }
        let wasHeld = state == .held
        state = .idle
        return wasHeld ? .release : nil
    }

    mutating func keyDown() -> Action? {
        guard state == .held else { return nil }
        state = .discarded
        return .discard
    }
}

/// Watches for a modifier key held on its own, in any app. Carbon can't
/// register one, so this uses `NSEvent` monitors, which only hear other
/// apps' events once Accessibility is allowed.
///
/// Which other key was pressed is never read or logged.
@MainActor
final class ModifierKeyMonitor {
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    var onDiscard: (() -> Void)?

    private var tracker: HoldTracker?
    private var monitors: [Any] = []

    var isHeld: Bool { tracker?.isHeld ?? false }

    func start(_ key: ModifierKey) {
        stop()
        tracker = HoldTracker(key: key)

        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown]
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
        tracker = nil
    }

    private nonisolated func receive(_ event: NSEvent) {
        let isFlagsChange = event.type == .flagsChanged
        // Which other key was pressed is never read.
        let keyCode = isFlagsChange ? event.keyCode : 0
        let flags = event.modifierFlags.rawValue
        MainActor.assumeIsolated {
            handle(isFlagsChange: isFlagsChange, keyCode: keyCode, flags: flags)
        }
    }

    private func handle(isFlagsChange: Bool, keyCode: UInt16, flags: UInt) {
        let action = isFlagsChange
            ? tracker?.flagsChanged(keyCode: keyCode, flags: flags)
            : tracker?.keyDown()
        switch action {
        case .press: onPress?()
        case .release: onRelease?()
        case .discard: onDiscard?()
        case nil: break
        }
    }
}
