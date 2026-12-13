import Foundation

/// Turns up dictations that came in very quietly, such as whispering,
/// before they go to the speech model.
///
/// Whisper copes badly with quiet input: its features are on an absolute
/// loudness scale, so a whisper looks like faint noise and often comes
/// back empty or wrong. This raises the whole clip by one gain so its
/// speech sits at a normal dictation level. Clips that are already loud
/// enough are left exactly as they are.
///
/// Only clips with clear speech are boosted. A clip that is all room
/// noise, or silent, is left alone, because turning noise up makes
/// Whisper invent words ("Thank you.").
///
/// Works on the in-memory samples only; nothing is stored or logged
/// except the gain.
struct QuietSpeechBooster {
    /// What came out of `boost`.
    struct Boosted {
        /// The samples to transcribe: the input unchanged when `gain` is 1.
        let samples: [Float]
        /// The linear gain applied, 1 when the clip was left alone.
        let gain: Float

        var gainDecibels: Double { 20 * log10(Double(gain)) }
    }

    /// Samples per analysis frame: 20 ms at 16 kHz.
    var frameLength = 320
    /// Root-mean-square level speech is raised to, about -26 dBFS: a
    /// normal speaking voice near a Mac's microphone. Clips whose speech
    /// is already this loud are not touched.
    var targetLevel: Float = 0.05
    /// Most the clip is turned up, +30 dB, so a far-off voice or a very
    /// noisy room isn't raised without limit.
    var maxGain: Float = 31.6
    /// A frame counts as speech when it is at least this many times
    /// louder (in amplitude) than the quiet parts of the clip: 6 dB.
    var speechOverNoise: Float = 2
    /// Below this level, about -66 dBFS, a frame is silence however it
    /// compares with the rest, for example a muted microphone.
    var silenceLevel: Float = 0.0005
    /// Fewest speech frames (100 ms) before anything is boosted.
    var minimumSpeechFrames = 5
    /// The boosted clip's peaks are kept at or below this, so speech
    /// isn't clipped. Rare clicks above it are clipped at full scale.
    var peakCeiling: Float = 0.9

    func boost(_ samples: [Float]) -> Boosted {
        let untouched = Boosted(samples: samples, gain: 1)
        let frames = Self.frames(of: samples, length: frameLength)
        guard !frames.isEmpty else { return untouched }

        // The quiet parts: pauses between words, and before and after
        // speaking. The tenth percentile stays clear of the words even
        // when they fill most of the clip.
        let noiseLevel = Self.percentile(frames.map(\.rms), 0.1)
        let speechThreshold = max(noiseLevel * speechOverNoise, silenceLevel)
        let speech = frames.filter { $0.rms > speechThreshold }
        guard speech.count >= minimumSpeechFrames else { return untouched }

        // The median speech frame, so a cough or a bump of the desk
        // doesn't make the clip look louder than the voice is.
        let speechLevel = Self.percentile(speech.map(\.rms), 0.5)
        guard speechLevel < targetLevel else { return untouched }

        // Leave headroom for the loudest parts, ignoring the odd click.
        let peak = Self.percentile(frames.map(\.peak), 0.995)
        var gain = min(targetLevel / speechLevel, maxGain)
        if peak > 0 {
            gain = min(gain, peakCeiling / peak)
        }
        // Not worth changing the audio for less than about 1 dB.
        guard gain > 1.12 else { return untouched }

        let boosted = samples.map { min(max($0 * gain, -1), 1) }
        return Boosted(samples: boosted, gain: gain)
    }

    struct Frame {
        let rms: Float
        let peak: Float
    }

    /// Level of each `length`-sample frame. A short last frame counts
    /// only if it is at least half a frame long.
    static func frames(of samples: [Float], length: Int) -> [Frame] {
        guard length > 0 else { return [] }
        var frames: [Frame] = []
        frames.reserveCapacity(samples.count / length + 1)
        var start = 0
        while start < samples.count {
            let end = min(start + length, samples.count)
            guard end - start >= length / 2 || frames.isEmpty else { break }
            var sum: Float = 0
            var peak: Float = 0
            for index in start..<end {
                let sample = samples[index]
                sum += sample * sample
                peak = max(peak, abs(sample))
            }
            frames.append(Frame(rms: (sum / Float(end - start)).squareRoot(), peak: peak))
            start = end
        }
        return frames
    }

    /// The value `fraction` of the way up the sorted values (0 is the
    /// smallest, 1 the largest).
    static func percentile(_ values: [Float], _ fraction: Double) -> Float {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let position = Double(sorted.count - 1) * min(max(fraction, 0), 1)
        return sorted[Int(position.rounded())]
    }
}
