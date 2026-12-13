import Foundation

/// How long each step of one dictation took, from releasing the shortcut
/// to the text arriving at the cursor. Logged as one line per dictation
/// under the "latency" category. Holds only times, never audio or text.
struct DictationTimings {
    typealias Instant = ContinuousClock.Instant

    private static var nextNumber = 1

    /// Counts dictations since launch, so log lines can be matched up.
    let number: Int
    /// When the shortcut was released.
    let released: Instant
    /// When the microphone was stopped and the audio collected.
    var micStopped: Instant?
    /// When transcription returned. Includes any wait behind an earlier
    /// dictation that was still transcribing.
    var transcribed: Instant?
    /// When fillers had been taken out of the text.
    var cleaned: Instant?
    /// When the text was placed: Command-V sent, or copied to the
    /// clipboard if pasting isn't allowed.
    var placed: Instant?

    @MainActor
    init(released: Instant) {
        number = Self.nextNumber
        Self.nextNumber += 1
        self.released = released
    }

    /// One line, for example
    /// "stop 4 ms, transcribe 812 ms, clean 1 ms, paste 9 ms, total 826 ms".
    /// Steps that didn't happen (no speech, or a failure) are left out.
    var summary: String {
        var parts: [String] = []
        var previous = released
        for (name, instant) in [("stop", micStopped), ("transcribe", transcribed), ("clean", cleaned), ("paste", placed)] {
            guard let instant else { break }
            parts.append("\(name) \(Self.milliseconds(instant - previous)) ms")
            previous = instant
        }
        parts.append("total \(Self.milliseconds(previous - released)) ms")
        return parts.joined(separator: ", ")
    }

    static func milliseconds(_ duration: Duration) -> Int {
        let (seconds, attoseconds) = duration.components
        return Int(seconds * 1000 + attoseconds / 1_000_000_000_000_000)
    }
}
