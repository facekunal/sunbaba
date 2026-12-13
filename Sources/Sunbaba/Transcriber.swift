import Foundation
import WhisperKit

/// On-device speech-to-text with WhisperKit.
///
/// The model is loaded at launch and kept in memory, so each dictation
/// only pays for inference. After a model is downloaded it lives in
/// Application Support and loads with no network.
///
/// Switching speed loads another model while the current one keeps
/// transcribing; it's swapped in only once it's ready (both are briefly
/// in memory), and kept out if it fails.
actor Transcriber {
    enum TranscriberError: Error {
        /// The model hasn't finished downloading, or its download failed.
        case notReady
        /// The download failed, for example with no network.
        case downloadFailed(Error)
    }

    /// What `prepare` is doing, for showing progress.
    enum LoadPhase: Sendable {
        /// Only when the model isn't on disk yet. `fraction` goes from 0 to 1.
        case downloading(fraction: Double)
        /// Loading the downloaded model into memory.
        case loading
    }

    private enum DefaultsKey {
        /// Optional override of the Auto model, for comparing models.
        static let variantOverride = "transcription.modelVariant"
        /// Set to false to turn off boosting quiet speech, for comparing.
        static let boostQuietSpeech = "transcription.boostQuietSpeech"
    }

    /// What was said, and the language Whisper heard it in.
    struct Transcript: Sendable, Equatable {
        let text: String
        /// Whisper's language code, such as "en". Nil when nothing was said.
        let language: String?

        static let empty = Transcript(text: "", language: nil)
    }

    /// Clips shorter than this are treated as accidental taps.
    static let minimumDuration: TimeInterval = 0.3

    private var whisperKit: WhisperKit?
    /// Dictionary words to give Whisper as a prompt; empty for none.
    private var promptWords: [String] = []
    /// The prompt's tokens, worked out once per model and word list.
    private var cachedPrompt: (model: ObjectIdentifier, words: [String], tokens: [Int])?
    /// The variant `whisperKit` was loaded from.
    private(set) var loadedVariant: String?
    /// A model being downloaded or loaded, to swap in once it's ready.
    private var loading: (variant: String, task: Task<WhisperKit, Error>)?
    /// Set while `loading` is still downloading.
    private var downloadingVariant: String?
    private let folders = ModelFolderStore()
    private let booster = QuietSpeechBooster()

    /// Where models and tokenizers are kept.
    static var modelsDirectory: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sunbaba/Models", isDirectory: true)
    }

    /// The Auto model: an override from defaults if set, otherwise
    /// WhisperKit's recommendation for this chip.
    static var recommendedVariant: String {
        UserDefaults.standard.string(forKey: DefaultsKey.variantOverride)
            ?? WhisperKit.recommendedModels().default
    }

    /// The model behind each speed on this Mac.
    static var speedVariants: [Speed: String] {
        ModelCatalog.variants(
            recommended: recommendedVariant,
            supported: WhisperKit.recommendedModels().supported
        )
    }

    /// Whether `variant` is on disk, so switching to it needs no download.
    static func isDownloaded(_ variant: String) -> Bool {
        ModelFolderStore().folder(for: variant) != nil
    }

    var isReady: Bool { whisperKit != nil }

    /// Sets the dictionary words Whisper reads before each dictation, to
    /// make it more likely to hear them. Empty turns the prompt off.
    func setPromptWords(_ words: [String]) {
        promptWords = words
    }

    /// Downloads `variant` if needed and loads it, reporting progress to
    /// `onPhase`, then makes it the model used for transcribing. Until
    /// then the current model, if any, keeps working. Safe to call again
    /// after a failure to retry: an interrupted download picks up from the
    /// files already fetched. While the same variant is loading, later
    /// calls wait for it.
    func prepare(variant: String, onPhase: (@Sendable (LoadPhase) -> Void)? = nil) async throws {
        if variant == loadedVariant, whisperKit != nil { return }
        if let loading, loading.variant == variant {
            _ = try await loading.task.value
            return
        }

        let task = Task { try await self.load(variant: variant, onPhase: onPhase) }
        loading = (variant, task)
        do {
            let loaded = try await task.value
            // A newer request may have replaced this one meanwhile.
            if loading?.variant == variant {
                whisperKit = loaded
                loadedVariant = variant
                loading = nil
                Log.transcription.info("Now using model \(variant, privacy: .public)")
            }
        } catch {
            // Keep the current model, and let a later call retry, for
            // example once the network is back.
            if loading?.variant == variant {
                loading = nil
            }
            throw error
        }
    }

    /// Transcribes in-memory audio. Returns empty text for silence or clips
    /// too short to be speech.
    func transcribe(_ audio: CapturedAudio) async throws -> Transcript {
        guard audio.duration >= Self.minimumDuration else { return .empty }
        let whisperKit: WhisperKit
        if let current = self.whisperKit {
            whisperKit = current
        } else if let loading, downloadingVariant != loading.variant {
            // Wait for a model that's loading from disk, which takes
            // seconds, but not for a download, which can take minutes.
            whisperKit = try await loading.task.value
        } else {
            // Nothing loaded or loading: retrying a failed download is the
            // user's choice, so don't start one here.
            throw TranscriberError.notReady
        }

        var options = DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: nil, // detect, so mixed and non-English speech works
            skipSpecialTokens: true,
            withoutTimestamps: true,
            chunkingStrategy: .vad // only matters for clips over 30 seconds
        )
        if let tokens = promptTokens(for: whisperKit) {
            options.promptTokens = tokens
            // Only the count is logged, never the words.
            Log.transcription.info("Prompted Whisper with \(tokens.count, privacy: .public) tokens of dictionary words")
        }
        let samples = boostIfQuiet(audio.samples)
        let results = try await whisperKit.transcribe(audioArray: samples, decodeOptions: options)
        let text = Self.clean(results.map(\.text).joined(separator: " "))
        // Long clips come back in pieces; the first one's language stands
        // for the whole clip.
        return Transcript(text: text, language: text.isEmpty ? nil : results.first?.language)
    }

    /// The dictionary words as prompt tokens for `whisperKit`'s tokenizer,
    /// or nil for no prompt.
    private func promptTokens(for whisperKit: WhisperKit) -> [Int]? {
        guard !promptWords.isEmpty, let tokenizer = whisperKit.tokenizer else { return nil }
        let model = ObjectIdentifier(whisperKit)
        if let cached = cachedPrompt, cached.model == model, cached.words == promptWords {
            return cached.tokens.isEmpty ? nil : cached.tokens
        }
        let special = tokenizer.specialTokens.specialTokenBegin
        // Whisper's prompts start with a space, like a word mid-sentence.
        let encode = { (text: String) in tokenizer.encode(text: " " + text).filter { $0 < special } }
        let tokens = WhisperPrompt.line(for: promptWords) { encode($0).count }.map(encode) ?? []
        cachedPrompt = (model, promptWords, tokens)
        return tokens.isEmpty ? nil : tokens
    }

    /// Turns up a dictation that came in very quietly, such as a whisper,
    /// so the model can hear it. Loud enough audio is returned as it is.
    private func boostIfQuiet(_ samples: [Float]) -> [Float] {
        if UserDefaults.standard.object(forKey: DefaultsKey.boostQuietSpeech) as? Bool == false {
            return samples
        }
        let result = booster.boost(samples)
        if result.gain > 1 {
            // Only the gain is logged, never the audio.
            Log.audio.info("Quiet speech turned up by \(result.gainDecibels, format: .fixed(precision: 1), privacy: .public) dB")
        }
        return result.samples
    }

    private func load(variant: String, onPhase: (@Sendable (LoadPhase) -> Void)?) async throws -> WhisperKit {
        let fileManager = FileManager.default
        let base = Self.modelsDirectory
        try fileManager.createDirectory(at: base, withIntermediateDirectories: true)

        let folder: URL
        if let savedPath = folders.folder(for: variant) {
            folder = URL(fileURLWithPath: savedPath, isDirectory: true)
            Log.transcription.info("Using downloaded model \(variant, privacy: .public)")
        } else {
            Log.transcription.info("Downloading model \(variant, privacy: .public)")
            downloadingVariant = variant
            defer { if downloadingVariant == variant { downloadingVariant = nil } }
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
            // one is downloaded again (resuming) next time.
            folders.remember(folder.path, for: variant)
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
