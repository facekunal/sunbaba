import Foundation

/// What the on-screen pill says. Kept free of AppKit so the rules can be
/// tested on their own.
enum PillState: Equatable {
    /// The microphone is open. The bars follow the voice level.
    case listening
    /// At least one dictation is still being turned into text.
    case transcribing
    /// The last dictation reached the cursor (Command-V was sent).
    case done
    /// The last dictation didn't reach the cursor, or couldn't start.
    case problem(PillProblem)

    /// Which state shows for a mix of things going on at once. With
    /// several dictations in flight, listening wins over transcribing,
    /// which wins over the result of an earlier dictation. Nil hides the
    /// pill.
    static func current(
        isListening: Bool,
        pendingTranscriptions: Int,
        result: PillResult?
    ) -> PillState? {
        if isListening { return .listening }
        if pendingTranscriptions > 0 { return .transcribing }
        switch result {
        case .done: return .done
        case .problem(let problem): return .problem(problem)
        case nil: return nil
        }
    }

    /// The words shown, or nil for listening, which shows only bars.
    var text: String? {
        switch self {
        case .listening: return nil
        case .transcribing: return "Transcribing"
        case .done: return "Pasted"
        case .problem(let problem): return problem.text
        }
    }
}

/// How a dictation ended, shown briefly once nothing else is going on.
enum PillResult: Equatable {
    case done
    case problem(PillProblem)

    /// How long the result stays up. "Done" is a glance; a problem asks
    /// the user to do something, so it stays long enough to read.
    var duration: Duration {
        switch self {
        case .done: return .milliseconds(800)
        case .problem: return .seconds(3)
        }
    }
}

enum PillProblem: Equatable {
    /// Accessibility is off, so the text was only copied.
    case copiedOnly
    /// Microphone access is off, so nothing was recorded.
    case microphoneOff
    /// The microphone couldn't be started for another reason.
    case microphoneFailed
    /// The speech model is still downloading.
    case modelDownloading
    /// The speech model failed to download or load.
    case modelNotReady
    /// Transcription itself failed.
    case transcriptionFailed

    var text: String {
        switch self {
        case .copiedOnly: return "Copied. Press ⌘V"
        case .microphoneOff: return "Microphone is off"
        case .microphoneFailed: return "Microphone didn't start"
        case .modelDownloading: return "Speech model is downloading"
        case .modelNotReady: return "Speech model isn't ready"
        case .transcriptionFailed: return "Couldn't transcribe"
        }
    }
}

/// Turns the microphone's loudness into bar heights. The level is only
/// ever held in memory for drawing; it's never logged or stored.
enum VoiceLevel {
    /// Maps root-mean-square amplitude to 0...1 on a decibel scale, so
    /// quiet speech still moves the bars. -50 dB and below is silence.
    static func normalized(rms: Float) -> Double {
        guard rms > 0, rms.isFinite else { return 0 }
        let decibels = 20 * log10(Double(rms))
        return min(max((decibels + 50) / 50, 0), 1)
    }

    /// Root-mean-square of a block of samples.
    static func rms(_ samples: UnsafeBufferPointer<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for sample in samples {
            sum += sample * sample
        }
        return (sum / Float(samples.count)).squareRoot()
    }

    /// Relative heights of the bars, tallest in the middle.
    static let barShape: [Double] = [0.45, 0.65, 0.85, 1, 0.85, 0.65, 0.45]
    /// Shortest a bar gets, so silence still shows a row of dots.
    static let minimumBarHeight = 0.12

    /// Height of each bar, from 0 to 1, for a level from 0 to 1.
    static func barHeights(level: Double) -> [Double] {
        let level = min(max(level, 0), 1)
        return barShape.map { max(minimumBarHeight, $0 * level) }
    }
}
