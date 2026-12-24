import Foundation

/// Turns presses and releases of the shortcut into what they mean for
/// dictation: hold to talk, or double-tap for hands-free and tap once to
/// stop.
///
/// The microphone opens on the first press, so holding stays as quick as
/// before. A short tap keeps recording for a moment in case a second tap
/// follows: if it does, the same recording carries on hands-free; if not,
/// it's thrown away, so a single tap does nothing.
///
/// Free of AppKit and of any clock (times are passed in), so it can be
/// tested on its own.
struct DictationGesture {
    enum Action: Equatable {
        /// Open the microphone.
        case start
        /// Close the microphone, then transcribe and paste what was heard.
        case stop
        /// Close the microphone and throw the audio away.
        case discard
    }

    enum State: Equatable {
        case idle
        /// The shortcut is held and recording.
        case held(since: ContinuousClock.Instant)
        /// A tap just ended. Still recording, until a second tap starts
        /// hands-free or the double-tap window ends.
        case tapped(releasedAt: ContinuousClock.Instant)
        /// Recording with the shortcut let go. `keyDown` is true while the
        /// press that started it is still down; its release is ignored.
        case handsFree(keyDown: Bool)
        /// The dictation ended with the shortcut still down. Its release
        /// is ignored.
        case waitingForRelease
    }

    /// A press and release shorter than this is a tap.
    static let tapLimit: Duration = .milliseconds(300)
    /// A second press this soon after a tap ends makes a double-tap.
    static let doubleTapWindow: Duration = .milliseconds(400)

    /// Off, every release stops and pastes, as before hands-free existed.
    var isHandsFreeEnabled: Bool
    private(set) var state = State.idle

    init(isHandsFreeEnabled: Bool = true) {
        self.isHandsFreeEnabled = isHandsFreeEnabled
    }

    var isHandsFree: Bool {
        if case .handsFree = state { return true }
        return false
    }

    /// True while a dictation is going on or its key is still down, when
    /// the shortcut shouldn't be switched.
    var isBusy: Bool { state != .idle }

    /// When the double-tap window after the last tap ends, if one is open.
    var doubleTapDeadline: ContinuousClock.Instant? {
        if case .tapped(let releasedAt) = state {
            return releasedAt + Self.doubleTapWindow
        }
        return nil
    }

    mutating func press(at time: ContinuousClock.Instant) -> [Action] {
        switch state {
        case .idle:
            state = .held(since: time)
            return [.start]
        case .tapped(let releasedAt):
            if time - releasedAt <= Self.doubleTapWindow {
                state = .handsFree(keyDown: true)
                return []
            }
            // The window ended before its timer came round: the tap was
            // on its own, and this press is a new dictation.
            state = .held(since: time)
            return [.discard, .start]
        case .handsFree(keyDown: false):
            state = .waitingForRelease
            return [.stop]
        case .held, .handsFree(keyDown: true), .waitingForRelease:
            // A repeat while the key is down.
            return []
        }
    }

    mutating func release(at time: ContinuousClock.Instant) -> [Action] {
        switch state {
        case .held(let since):
            if isHandsFreeEnabled, time - since < Self.tapLimit {
                state = .tapped(releasedAt: time)
                return []
            }
            state = .idle
            return [.stop]
        case .handsFree(keyDown: true):
            state = .handsFree(keyDown: false)
            return []
        case .waitingForRelease:
            state = .idle
            return []
        case .idle, .tapped, .handsFree(keyDown: false):
            return []
        }
    }

    /// Another key was pressed with the shortcut down, so the hold wasn't
    /// meant as dictation. The shortcut's release won't be reported.
    mutating func otherKeyPressed() -> [Action] {
        switch state {
        case .held:
            state = .idle
            return [.discard]
        case .handsFree(keyDown: true):
            // Hands-free carries on; only its starting press is over.
            state = .handsFree(keyDown: false)
            return []
        case .waitingForRelease:
            state = .idle
            return []
        case .idle, .tapped, .handsFree(keyDown: false):
            return []
        }
    }

    /// The command shortcut was pressed: a hold, or a tap waiting for a
    /// second one, gives up the microphone. Hands-free carries on.
    mutating func interrupt() -> [Action] {
        switch state {
        case .held, .tapped:
            state = .idle
            return [.discard]
        case .idle, .handsFree, .waitingForRelease:
            return []
        }
    }

    /// The double-tap window after a tap ended with no second tap.
    mutating func doubleTapWindowEnded() -> [Action] {
        guard case .tapped = state else { return [] }
        state = .idle
        return [.discard]
    }

    /// Esc, or the microphone failing: ends a hands-free dictation, or one
    /// waiting for a second tap, with nothing pasted. A hold isn't touched;
    /// its release still ends it.
    mutating func cancel() -> [Action] {
        switch state {
        case .handsFree(keyDown: true):
            state = .waitingForRelease
            return [.discard]
        case .handsFree(keyDown: false), .tapped:
            state = .idle
            return [.discard]
        case .idle, .held, .waitingForRelease:
            return []
        }
    }

    /// The recording reached its length limit: a hands-free dictation stops
    /// and pastes what was said. A hold goes on until it's let go, as before.
    mutating func reachedLimit() -> [Action] {
        switch state {
        case .handsFree(keyDown: true):
            state = .waitingForRelease
            return [.stop]
        case .handsFree(keyDown: false):
            state = .idle
            return [.stop]
        case .idle, .held, .tapped, .waitingForRelease:
            return []
        }
    }

    /// Stops listening part way, for example while a new shortcut is
    /// recorded: whatever was recording is thrown away.
    mutating func reset() -> [Action] {
        defer { state = .idle }
        switch state {
        case .held, .tapped, .handsFree:
            return [.discard]
        case .idle, .waitingForRelease:
            return []
        }
    }
}

/// Keeps the command shortcut and dictation off the one microphone at the
/// same time, so command speech is never pasted.
struct CommandHold {
    private(set) var isHeld = false

    /// What dictation has to do before the command records, or nil if the
    /// press is ignored because hands-free is on.
    mutating func press(interrupting gesture: inout DictationGesture) -> [DictationGesture.Action]? {
        guard !isHeld, !gesture.isHandsFree else { return nil }
        isHeld = true
        return gesture.interrupt()
    }

    /// Whether a command was being recorded.
    mutating func end() -> Bool {
        defer { isHeld = false }
        return isHeld
    }
}
