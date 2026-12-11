import Foundation
import WhisperKit

/// On-device speech-to-text with WhisperKit.
///
/// The model is loaded once, at launch, and kept in memory, so each
/// dictation only pays for inference. After the first download the model
/// and tokenizer live in Application Support and load with no network.
actor Transcriber {
    enum TranscriberError: Error {
        case notReady
    }

    private enum DefaultsKey {
        /// Optional override of the model variant, for comparing models.
        static let variantOverride = "transcription.modelVariant"
        static let downloadedVariant = "transcription.downloadedVariant"
        static let downloadedFolder = "transcription.downloadedFolder"
    }

    /// Clips shorter than this are treated as accidental taps.
    static let minimumDuration: TimeInterval = 0.3

    private var whisperKit: WhisperKit?
    private var loadTask: Task<WhisperKit, Error>?

    /// Where models and tokenizers are kept.
    static var modelsDirectory: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sunbaba/Models", isDirectory: true)
    }

    /// The model this Mac will use: an override from defaults if set,
    /// otherwise WhisperKit's recommendation for this chip.
    static var modelVariant: String {
        UserDefaults.standard.string(forKey: DefaultsKey.variantOverride)
            ?? WhisperKit.recommendedModels().default
    }

    var isReady: Bool { whisperKit != nil }

    /// Downloads the model if needed and loads it. Safe to call more than
    /// once; later calls wait for the first load.
    func prepare() async throws {
        _ = try await loadedWhisperKit()
    }

    /// Transcribes in-memory audio. Returns an empty string for silence or
    /// clips too short to be speech.
    func transcribe(_ audio: CapturedAudio) async throws -> String {
        guard audio.duration >= Self.minimumDuration else { return "" }
        let whisperKit = try await loadedWhisperKit()

        let options = DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: nil, // detect, so mixed and non-English speech works
            skipSpecialTokens: true,
            withoutTimestamps: true,
            chunkingStrategy: .vad // only matters for clips over 30 seconds
        )
        let results = try await whisperKit.transcribe(audioArray: audio.samples, decodeOptions: options)
        return Self.clean(results.map(\.text).joined(separator: " "))
    }

    private func loadedWhisperKit() async throws -> WhisperKit {
        if let whisperKit { return whisperKit }
        if let loadTask { return try await loadTask.value }

        let task = Task { try await Self.load() }
        loadTask = task
        do {
            let loaded = try await task.value
            whisperKit = loaded
            loadTask = nil
            return loaded
        } catch {
            // Let a later call retry, for example once the network is back.
            loadTask = nil
            throw error
        }
    }

    private static func load() async throws -> WhisperKit {
        let defaults = UserDefaults.standard
        let fileManager = FileManager.default
        let base = modelsDirectory
        try fileManager.createDirectory(at: base, withIntermediateDirectories: true)

        let variant = modelVariant
        let folder: URL
        if defaults.string(forKey: DefaultsKey.downloadedVariant) == variant,
           let savedPath = defaults.string(forKey: DefaultsKey.downloadedFolder),
           fileManager.fileExists(atPath: savedPath) {
            folder = URL(fileURLWithPath: savedPath, isDirectory: true)
            Log.transcription.info("Using downloaded model \(variant, privacy: .public)")
        } else {
            // Progress UI for this first download comes with the model download issue.
            Log.transcription.info("Downloading model \(variant, privacy: .public)")
            folder = try await WhisperKit.download(variant: variant, downloadBase: base)
            defaults.set(variant, forKey: DefaultsKey.downloadedVariant)
            defaults.set(folder.path, forKey: DefaultsKey.downloadedFolder)
        }

        let started = Date()
        let config = WhisperKitConfig(
            downloadBase: base, // the tokenizer is cached here too
            modelFolder: folder.path,
            verbose: false, // keeps transcript text out of WhisperKit's own logs
            load: true,
            download: false
        )
        let whisperKit = try await WhisperKit(config)
        Log.transcription.info("Model loaded in \(Date().timeIntervalSince(started), format: .fixed(precision: 2), privacy: .public) s")
        return whisperKit
    }

    /// Trims whitespace and drops Whisper's placeholder for silence.
    private static func clean(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let placeholders: Set<String> = ["[BLANK_AUDIO]", "[ Silence ]", "(silence)"]
        return placeholders.contains(trimmed) ? "" : trimmed
    }
}
