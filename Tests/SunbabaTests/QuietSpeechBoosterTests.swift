import Foundation
import Testing
@testable import Sunbaba

struct QuietSpeechBoosterTests {
    private let booster = QuietSpeechBooster()

    @Test func normalSpeechIsLeftAlone() {
        let clip = Clip.speech(level: 0.08)
        let result = booster.boost(clip)
        #expect(result.gain == 1)
        #expect(result.samples == clip)
    }

    @Test func whisperingIsTurnedUpToANormalLevel() {
        let result = booster.boost(Clip.speech(level: 0.004))
        #expect(result.gain > 5)
        let level = Clip.speechLevel(result.samples)
        #expect(level > 0.02 && level <= 0.06)
    }

    @Test func boostedSpeechStaysWithinFullScale() {
        let result = booster.boost(Clip.speech(level: 0.004))
        #expect(result.samples.allSatisfy { abs($0) <= 1 })
        #expect(result.samples.map(abs).max()! <= booster.peakCeiling + 0.001)
    }

    @Test func aWordInALongQuietHoldIsStillFound() {
        let result = booster.boost(Clip.speech(level: 0.004, seconds: 10, speakingFraction: 0.05))
        #expect(result.gain > 5)
    }

    @Test func roomNoiseWithoutSpeechIsLeftAlone() {
        let clip = Clip.noise(level: 0.002, seconds: 3)
        #expect(booster.boost(clip).gain == 1)
    }

    @Test func silenceIsLeftAlone() {
        let clip = [Float](repeating: 0, count: 48_000)
        #expect(booster.boost(clip).gain == 1)
    }

    @Test func emptyAudioIsLeftAlone() {
        #expect(booster.boost([]).gain == 1)
    }

    @Test func gainIsCappedForExtremelyQuietSpeech() {
        let result = booster.boost(Clip.speech(level: 0.0008, noise: 0.0001))
        #expect(result.gain <= booster.maxGain)
        #expect(result.gain > 10)
    }

    @Test func aLoudClickDoesNotChangeTheBoost() {
        let clean = Clip.speech(level: 0.004)
        var clicked = clean
        clicked[10_000] = 0.9
        let cleanGain = booster.boost(clean).gain
        #expect(abs(booster.boost(clicked).gain - cleanGain) < 0.5)
    }

    @Test func percentileReadsFromTheSortedValues() {
        let values: [Float] = [5, 1, 4, 2, 3]
        #expect(QuietSpeechBooster.percentile(values, 0) == 1)
        #expect(QuietSpeechBooster.percentile(values, 0.5) == 3)
        #expect(QuietSpeechBooster.percentile(values, 1) == 5)
        #expect(QuietSpeechBooster.percentile([], 0.5) == 0)
    }

    @Test func framesMeasureLevelAndPeak() {
        let frames = QuietSpeechBooster.frames(of: [0.5, -0.5, 0.5, -0.5, 0.1, -0.2, 0.1, 0.1], length: 4)
        #expect(frames.count == 2)
        #expect(abs(frames[0].rms - 0.5) < 0.0001)
        #expect(frames[1].peak == 0.2)
    }
}

/// Made-up audio at 16 kHz: bursts of noise for words, with pauses, over
/// faint room noise. Deterministic, so the tests always see the same clip.
private enum Clip {
    static let sampleRate = 16_000

    static func speech(
        level: Float,
        seconds: Double = 3,
        noise: Float = 0.0005,
        speakingFraction: Double = 0.6
    ) -> [Float] {
        var random = SeededRandom(seed: 7)
        var samples = Self.noise(level: noise, seconds: seconds, random: &random)
        var start = 0
        while start < samples.count {
            let length = Int(Double(sampleRate) * (0.2 + 0.3 * random.unit()))
            if random.unit() < speakingFraction {
                let end = min(start + length, samples.count)
                for index in start..<end {
                    // Rises and falls over the word, like a voice.
                    let envelope = Float(sin(Double.pi * Double(index - start) / Double(length)))
                    samples[index] += random.signed() * level * 2.4 * envelope
                }
            }
            start += length
        }
        return samples
    }

    static func noise(level: Float, seconds: Double) -> [Float] {
        var random = SeededRandom(seed: 11)
        return noise(level: level, seconds: seconds, random: &random)
    }

    /// Uniform noise; its root-mean-square is `level`.
    private static func noise(level: Float, seconds: Double, random: inout SeededRandom) -> [Float] {
        let count = Int(seconds * Double(sampleRate))
        return (0..<count).map { _ in random.signed() * level * Float(3).squareRoot() }
    }

    /// Root-mean-square of the frames well above the quietest ones.
    static func speechLevel(_ samples: [Float]) -> Float {
        let frames = QuietSpeechBooster.frames(of: samples, length: 320)
        let floor = QuietSpeechBooster.percentile(frames.map(\.rms), 0.1)
        let speech = frames.filter { $0.rms > floor * 2 }
        let meanSquare = speech.reduce(Float(0)) { $0 + $1.rms * $1.rms } / Float(speech.count)
        return meanSquare.squareRoot()
    }
}

/// A small linear congruential generator.
private struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    /// From 0 up to 1.
    mutating func unit() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(state >> 11) / Double(1 << 53)
    }

    /// From -1 up to 1.
    mutating func signed() -> Float {
        Float(unit() * 2 - 1)
    }
}
