import Foundation
import WhisperKit

/// On-device speech-to-text with WhisperKit.
///
/// The model is loaded once, at launch, and kept in memory, so each
/// dictation only pays for inference. After the first download the model
/// and tokenizer live in Application Support and load with no network.
actor Transcriber {
    enum TranscriberError: Error {
        /// The model hasn't finished downloading, or its download failed.
        case notReady
        /// The first-run download failed, for example with no network.
        case downloadFailed(Error)
    }

    /// What `prepare` is doing, for showing progress.
    enum LoadPhase: Sendable {
        /// First run only. `fraction` goes from 0 to 1.
        case downloading(fraction: Double)
        /// Loading the downloaded model into memory.
        case loading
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
    private var isDownloading = false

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

    /// Downloads the model if needed and loads it, reporting progress to
    /// `onPhase`. Safe to call again after a failure to retry: an
    /// interrupted download picks up from the files already fetched.
    /// While a load is running, later calls wait for it.
    func prepare(onPhase: (@Sendable (LoadPhase) -> Void)? = nil) async throws {
        _ = try await loadedWhisperKit(onPhase: onPhase)
    }

    /// Transcribes in-memory audio. Returns an empty string for silence or
    /// clips too short to be speech.
    func transcribe(_ audio: CapturedAudio) async throws -> String {
        guard audio.duration >= Self.minimumDuration else { return "" }
        // Wait for a model that's loading from disk, which takes seconds,
        // but not for a download, which can take minutes, and don't start
        // one here: retrying a failed download is the user's choice.
        if whisperKit == nil, isDownloading || loadTask == nil {
            throw TranscriberError.notReady
        }
        let whisperKit = try await loadedWhisperKit(onPhase: nil)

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

    private func loadedWhisperKit(onPhase: (@Sendable (LoadPhase) -> Void)?) async throws -> WhisperKit {
        if let whisperKit { return whisperKit }
        if let loadTask { return try await loadTask.value }

        let task = Task { try await self.load(onPhase: onPhase) }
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

    private func load(onPhase: (@Sendable (LoadPhase) -> Void)?) async throws -> WhisperKit {
        let defaults = UserDefaults.standard
        let fileManager = FileManager.default
        let base = Self.modelsDirectory
        try fileManager.createDirectory(at: base, withIntermediateDirectories: true)

        let variant = Self.modelVariant
        let folder: URL
        if defaults.string(forKey: DefaultsKey.downloadedVariant) == variant,
           let savedPath = defaults.string(forKey: DefaultsKey.downloadedFolder),
           fileManager.fileExists(atPath: savedPath) {
            folder = URL(fileURLWithPath: savedPath, isDirectory: true)
            Log.transcription.info("Using downloaded model \(variant, privacy: .public)")
        } else {
            Log.transcription.info("Downloading model \(variant, privacy: .public)")
            isDownloading = true
            defer { isDownloading = false }
            onPhase?(.downloading(fraction: 0))
            let started = Date()
            do {
                folder = try await WhisperKit.download(variant: variant, downloadBase: base) { progress in
                    onPhase?(.downloading(fraction: progress.fractionCompleted))
                }
            } catch {
                throw TranscriberError.downloadFailed(error)
            }
            // Saved only once the download has finished, so an interrupted
            // one is downloaded again (resuming) at the next launch.
            defaults.set(variant, forKey: DefaultsKey.downloadedVariant)
            defaults.set(folder.path, forKey: DefaultsKey.downloadedFolder)
            Log.transcription.info("Model downloaded in \(Date().timeIntervalSince(started), format: .fixed(precision: 1), privacy: .public) s")
        }

        onPhase?(.loading)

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
