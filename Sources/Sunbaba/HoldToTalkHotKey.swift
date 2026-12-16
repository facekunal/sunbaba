import AppKit
import Carbon.HIToolbox

/// A system-wide hold-to-talk key combination.
///
/// Uses Carbon's `RegisterEventHotKey`, which reports both key-down and
/// key-up for the shortcut while any app has focus, and needs no
/// Accessibility or Input Monitoring permission. A second instance
/// listens for Esc while hands-free dictation is on.
@MainActor
final class HoldToTalkHotKey {
    enum RegistrationError: Error {
        /// Another app already owns this shortcut.
        case shortcutInUse
        case failed(OSStatus)
    }

    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?

    private(set) var isHeld = false
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private let hotKeyID: EventHotKeyID

    private static let signature: OSType = "SNBB".utf8.reduce(0) { ($0 << 8) | OSType($1) }

    /// Each instance registered at the same time needs its own `id`.
    init(id: UInt32 = 1) {
        hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
    }

    func register(_ shortcut: Shortcut) throws {
        unregister()

        var eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]

        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                let hotKey = Unmanaged<HoldToTalkHotKey>.fromOpaque(userData).takeUnretainedValue()
                // Carbon delivers hot key events on the main thread.
                return MainActor.assumeIsolated { hotKey.handle(event) }
            },
            eventTypes.count,
            &eventTypes,
            Unmanaged.passUnretained(self).toOpaque(),
            &handlerRef
        )
        guard installStatus == noErr else {
            throw RegistrationError.failed(installStatus)
        }

        let registerStatus = RegisterEventHotKey(
            UInt32(shortcut.keyCode),
            shortcut.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        guard registerStatus == noErr else {
            unregister()
            if registerStatus == OSStatus(eventHotKeyExistsErr) {
                throw RegistrationError.shortcutInUse
            }
            throw RegistrationError.failed(registerStatus)
        }
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
        isHeld = false
    }

    private func handle(_ event: EventRef) -> OSStatus {
        var receivedID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &receivedID
        )
        guard status == noErr,
              receivedID.signature == hotKeyID.signature,
              receivedID.id == hotKeyID.id
        else {
            return OSStatus(eventNotHandledErr)
        }

        switch Int(GetEventKind(event)) {
        case kEventHotKeyPressed:
            // Ignore repeats while the key is held.
            guard !isHeld else { return noErr }
            isHeld = true
            onPress?()
        case kEventHotKeyReleased:
            guard isHeld else { return noErr }
            isHeld = false
            onRelease?()
        default:
            return OSStatus(eventNotHandledErr)
        }
        return noErr
    }
}
