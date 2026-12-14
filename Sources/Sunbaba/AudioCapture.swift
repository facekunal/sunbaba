import AVFoundation

/// Audio captured while the hotkey was held, kept in memory only.
struct CapturedAudio {
    /// Mono Float32 samples at `sampleRate`.
    let samples: [Float]
    let sampleRate: Double

    var duration: TimeInterval {
        Double(samples.count) / sampleRate
    }
}

/// Records from the default microphone with AVAudioEngine while dictation
/// is active.
///
/// Audio is converted to 16 kHz mono Float32 (what on-device speech models
/// expect) and held in memory. Nothing is written to disk. A new engine is
/// made for each capture and torn down on stop, so the microphone is
/// released as soon as the key is let go.
@MainActor
final class AudioCapture {
    enum CaptureError: Error {
        case microphoneAccessDenied
        case noInputDevice
        case converterUnavailable
        case engineFailed(Error)
    }

    /// Sample rate handed to the speech model.
    static let targetSampleRate: Double = 16_000
    /// Upper bound on one dictation, to bound memory (about 38 MB at 10 minutes).
    static let maxDuration: TimeInterval = 10 * 60

    private var engine: AVAudioEngine?
    private var buffer: SampleBuffer?
    /// Bumped by every start and stop, so a start that is still waiting on
    /// the permission prompt can tell that the key was already released.
    private var generation = 0
    /// The live voice level, written from the audio thread.
    private let meter = LevelMeter()

    var isCapturing: Bool { engine != nil }

    /// How loud the microphone is right now, from 0 to 1, for the
    /// on-screen pill. Only kept for drawing; never logged or stored.
    var voiceLevel: Double { isCapturing ? meter.level : 0 }

    /// Seconds recorded so far. It stops growing at `maxDuration`.
    var capturedDuration: TimeInterval {
        Double(buffer?.count ?? 0) / Self.targetSampleRate
    }

    func start() async throws {
        generation += 1
        let myGeneration = generation

        guard await Self.ensureMicrophoneAccess() else {
            throw CaptureError.microphoneAccessDenied
        }
        // The key was released (or another start began) while we waited.
        guard myGeneration == generation, engine == nil else { return }

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw CaptureError.noInputDevice
        }

        guard
            let targetFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: Self.targetSampleRate,
                channels: 1,
                interleaved: false
            ),
            let converter = AVAudioConverter(from: inputFormat, to: targetFormat)
        else {
            throw CaptureError.converterUnavailable
        }

        let buffer = SampleBuffer(
            maxSamples: Int(Self.maxDuration * Self.targetSampleRate)
        )
        input.installTap(
            onBus: 0,
            bufferSize: 4096,
            format: inputFormat,
            block: Self.makeTapBlock(converter: converter, targetFormat: targetFormat, buffer: buffer, meter: meter)
        )

        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw CaptureError.engineFailed(error)
        }

        meter.level = 0
        self.engine = engine
        self.buffer = buffer
    }

    /// Stops recording, releases the microphone and returns what was heard.
    /// Returns nil if nothing was being recorded.
    func stop() -> CapturedAudio? {
        generation += 1
        guard let engine else { return nil }

        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
        meter.level = 0

        let samples = buffer?.takeAll() ?? []
        buffer = nil
        return CapturedAudio(samples: samples, sampleRate: Self.targetSampleRate)
    }

    private nonisolated static func ensureMicrophoneAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        default:
            return false
        }
    }

    /// Built outside the main actor: the tap runs on an audio thread.
    private nonisolated static func makeTapBlock(
        converter: AVAudioConverter,
        targetFormat: AVAudioFormat,
        buffer: SampleBuffer,
        meter: LevelMeter
    ) -> AVAudioNodeTapBlock {
        return { inputBuffer, _ in
            let ratio = targetFormat.sampleRate / inputBuffer.format.sampleRate
            let capacity = AVAudioFrameCount((Double(inputBuffer.frameLength) * ratio).rounded(.up)) + 1
            guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else {
                return
            }

            // Hand the converter this one buffer, then report no more data.
            let supplied = Flag()
            var conversionError: NSError?
            let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
                if supplied.isSet {
                    inputStatus.pointee = .noDataNow
                    return nil
                }
                supplied.isSet = true
                inputStatus.pointee = .haveData
                return inputBuffer
            }

            guard status != .error, let channel = output.floatChannelData?[0] else { return }
            let samples = UnsafeBufferPointer(start: channel, count: Int(output.frameLength))
            buffer.append(samples)
            meter.level = VoiceLevel.normalized(rms: VoiceLevel.rms(samples))
        }
    }
}

/// Thread-safe, in-memory sample store written from the audio thread.
private final class SampleBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private let maxSamples: Int

    init(maxSamples: Int) {
        self.maxSamples = maxSamples
        // Room for about 30 seconds at 16 kHz before the array has to grow.
        samples.reserveCapacity(16_000 * 30)
    }

    func append(_ newSamples: UnsafeBufferPointer<Float>) {
        lock.lock()
        defer { lock.unlock() }
        let room = maxSamples - samples.count
        guard room > 0 else { return }
        samples.append(contentsOf: newSamples.prefix(room))
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return samples.count
    }

    func takeAll() -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        let result = samples
        samples = []
        return result
    }
}

/// The latest voice level, written from the audio thread and read on the
/// main thread. Holds one number, never audio.
private final class LevelMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0.0

    var level: Double {
        get {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            value = newValue
        }
    }
}

/// A mutable flag a converter callback can capture by reference.
private final class Flag: @unchecked Sendable {
    var isSet = false
}
