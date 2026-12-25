import CoreML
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

    /// A transcript with how it was made, for the audio eval. Holds only
    /// times, the gain and how the language was picked besides the
    /// transcript.
    struct Measured: Sendable {
        let transcript: Transcript
        /// How the language was picked from the pinned ones.
        let languagePick: LanguageChoice.Pick
        /// Detecting the language among several pinned ones, zero when
        /// there was no separate detection step.
        let languageTime: Duration
        /// How much quiet speech was turned up, 0 when it was left alone.
        let boostGainDecibels: Double
        /// Measuring the level and, if quiet, turning it up.
        let boostTime: Duration
        /// Whisper itself.
        let whisperTime: Duration

        static let empty = Measured(
            transcript: .empty, languagePick: .auto, languageTime: .zero,
            boostGainDecibels: 0, boostTime: .zero, whisperTime: .zero
        )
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
    private let defaults: UserDefaults
    private let folders: ModelFolderStore
    private let booster = QuietSpeechBooster()

    /// `defaults` holds the downloaded models' folders and the settings
    /// for comparing models. The audio eval passes the app's own, so it
    /// uses the models the app has downloaded.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        folders = ModelFolderStore(defaults: defaults)
    }

    /// Where models and tokenizers are kept.
    static var modelsDirectory: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sunbaba/Models", isDirectory: true)
    }

    /// The Auto model: an override from defaults if set, otherwise
    /// WhisperKit's recommendation for this chip.
    static var recommendedVariant: String { recommendedVariant(in: .standard) }

    static func recommendedVariant(in defaults: UserDefaults) -> String {
        defaults.string(forKey: DefaultsKey.variantOverride)
            ?? WhisperKit.recommendedModels().default
    }

    /// The model behind each speed on this Mac.
    static var speedVariants: [Speed: String] { speedVariants(in: .standard) }

    static func speedVariants(in defaults: UserDefaults) -> [Speed: String] {
        ModelCatalog.variants(
            recommended: recommendedVariant(in: defaults),
            supported: WhisperKit.recommendedModels().supported
        )
    }

    /// Whether `variant` is on disk, so switching to it needs no download.
    static func isDownloaded(_ variant: String, defaults: UserDefaults = .standard) -> Bool {
        ModelFolderStore(defaults: defaults).folder(for: variant) != nil
    }

    /// Whether quiet speech is turned up before transcribing: yes unless
    /// turned off for comparing.
    static func boostsQuietSpeech(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: DefaultsKey.boostQuietSpeech) as? Bool != false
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
    /// `languages` replaces the pinned languages for this dictation, such as
    /// an app's own. Nil uses the pinned ones.
    func transcribe(_ audio: CapturedAudio, languages: [String]? = nil) async throws -> Transcript {
        try await transcribeMeasured(audio, boostQuietSpeech: Self.boostsQuietSpeech(in: defaults), languages: languages).transcript
    }

    /// Transcribes with the loaded model, but only if it's `variant`; nil if
    /// it isn't. Takes its own prompt words, so it leaves the ones set for
    /// dictation alone.
    func transcribe(_ audio: CapturedAudio, ifLoaded variant: String, languages: [String]?, promptWords: [String]) async throws -> Transcript? {
        guard variant == loadedVariant, whisperKit != nil else { return nil }
        return try await transcribeMeasured(
            audio, boostQuietSpeech: Self.boostsQuietSpeech(in: defaults), languages: languages, promptWords: promptWords
        ).transcript
    }

    /// The languages pinned in the window, read from `defaults` for each
    /// dictation, so a change counts from the next one. The audio eval
    /// passes the app's defaults, so it uses them too.
    static func pinnedLanguages(in defaults: UserDefaults = .standard) -> LanguageChoice {
        LanguageChoice(pinned: Preferences(defaults: defaults).languages, known: Constants.languageCodes)
    }

    /// The languages Whisper knows, to pin in the window.
    static func languageOptions(locale: Locale = .current) -> [LanguageChoice.Option] {
        LanguageChoice.options(from: Constants.languages) { code in
            locale.localizedString(forLanguageCode: code).map { $0.capitalized(with: locale) }
        }
    }

    /// Transcribes like `transcribe`, timing the steps. `boostQuietSpeech`
    /// turns very quiet speech up first.
    func transcribeMeasured(_ audio: CapturedAudio, boostQuietSpeech: Bool, languages: [String]? = nil, promptWords: [String]? = nil) async throws -> Measured {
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

        let boostStarted = ContinuousClock.now
        let boosted = boostQuietSpeech ? boostIfQuiet(audio.samples) : (samples: audio.samples, gainDecibels: 0.0)
        let boostTime = ContinuousClock.now - boostStarted

        let languageStarted = ContinuousClock.now
        let pick = await pickLanguage(for: boosted.samples, whisperKit: whisperKit, languages: languages)
        let languageTime = ContinuousClock.now - languageStarted
        // Only the code and how it was picked are logged, never the words.
        Log.transcription.info("Language \(pick.code ?? "detected by Whisper", privacy: .public) (\(pick.how.rawValue, privacy: .public))")

        var options = DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: pick.code,
            // WhisperKit (1.1.1) only detects the language when asked:
            // with a nil language and no detection it writes English into
            // the prompt, so Auto was in effect English before #41.
            detectLanguage: pick.code == nil,
            skipSpecialTokens: true,
            withoutTimestamps: true,
            chunkingStrategy: .vad // only matters for clips over 30 seconds
        )
        if let tokens = promptTokens(for: whisperKit, words: promptWords ?? self.promptWords) {
            options.promptTokens = tokens
            // Only the count is logged, never the words.
            Log.transcription.info("Prompted Whisper with \(tokens.count, privacy: .public) tokens of dictionary words")
        }
        let whisperStarted = ContinuousClock.now
        let results = try await whisperKit.transcribe(audioArray: boosted.samples, decodeOptions: options)
        let whisperTime = ContinuousClock.now - whisperStarted
        let text = Self.clean(results.map(\.text).joined(separator: " "))
        // A pinned language is the one the clip was transcribed in. Under
        // Auto, long clips come back in pieces, and the first one's
        // language stands for the whole clip.
        let language = pick.code ?? results.first?.language
        return Measured(
            transcript: Transcript(text: text, language: text.isEmpty ? nil : language),
            languagePick: pick,
            languageTime: languageTime,
            boostGainDecibels: boosted.gainDecibels,
            boostTime: boostTime,
            whisperTime: whisperTime
        )
    }

    // MARK: - Language

    /// The language to transcribe `samples` in, from the pinned ones.
    private func pickLanguage(for samples: [Float], whisperKit: WhisperKit, languages: [String]?) async -> LanguageChoice.Pick {
        let choice = languages.map { LanguageChoice(pinned: $0, known: Constants.languageCodes) } ?? Self.pinnedLanguages(in: defaults)
        switch choice.plan(modelIsMultilingual: whisperKit.textDecoder.isModelMultilingual) {
        case .detectAny:
            return .auto
        case .fixed(let code, let how):
            return LanguageChoice.Pick(code: code, how: how)
        case .detectAmong(let codes):
            let detected: String?
            do {
                detected = try await detectLanguage(among: codes, in: samples, whisperKit: whisperKit)
            } catch {
                Log.transcription.error("Language detection failed: \(String(describing: error), privacy: .public)")
                detected = nil
            }
            return LanguageChoice.pick(detected: detected, among: codes)
        }
    }

    /// The most likely of `codes` for the first 30 seconds of `samples`.
    ///
    /// Does what WhisperKit's `detectLangauge(audioArray:)` does, except
    /// that the sampler can only pick one of `codes`: WhisperKit's own call
    /// reports just the single most likely language of all, which may not
    /// be pinned. It costs one more pass of the audio encoder.
    private func detectLanguage(among codes: [String], in samples: [Float], whisperKit: WhisperKit) async throws -> String? {
        guard let tokenizer = whisperKit.tokenizer else { return nil }
        let allowed = Set(codes.compactMap { tokenizer.convertTokenToId("<|\($0)|>") })
        guard !allowed.isEmpty else { return nil }
        let blocked = tokenizer.allLanguageTokens.subtracting(allowed)

        let decoder = whisperKit.textDecoder
        let windowSamples = whisperKit.featureExtractor.windowSamples ?? Constants.defaultWindowSamples
        guard let window = whisperKit.audioProcessor.padOrTrim(fromArray: samples, startAt: 0, toLength: windowSamples),
              let features = try await whisperKit.featureExtractor.logMelSpectrogram(fromAudio: window),
              let encoded = try await whisperKit.audioEncoder.encodeFeatures(features)
        else { return nil }

        let options = DecodingOptions(verbose: false)
        let inputs = try decoder.prepareDecoderInputs(withPrompt: [tokenizer.specialTokens.startOfTranscriptToken])
        let sampler = PinnedLanguageSampler(
            blockedTokens: blocked,
            base: GreedyTokenSampler(temperature: 0, eotToken: tokenizer.specialTokens.endToken, decodingOptions: options)
        )
        let result = try await decoder.detectLanguage(
            from: encoded, using: inputs, sampler: sampler, options: options, temperature: 0
        )
        return result.language
    }

    /// The dictionary words as prompt tokens for `whisperKit`'s tokenizer,
    /// or nil for no prompt.
    private func promptTokens(for whisperKit: WhisperKit, words promptWords: [String]) -> [Int]? {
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
    private func boostIfQuiet(_ samples: [Float]) -> (samples: [Float], gainDecibels: Double) {
        let result = booster.boost(samples)
        guard result.gain > 1 else { return (result.samples, 0) }
        // Only the gain is logged, never the audio.
        Log.audio.info("Quiet speech turned up by \(result.gainDecibels, format: .fixed(precision: 1), privacy: .public) dB")
        return (result.samples, result.gainDecibels)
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

/// Greedy sampling that never picks a blocked token. Language detection
/// samples a single language token, so blocking every language that isn't
/// pinned makes it pick the most likely pinned one.
private struct PinnedLanguageSampler: TokenSampling {
    /// Indexes into the [1, 1, vocabulary] logits.
    private let blockedIndexes: [[Int]]
    private let base: GreedyTokenSampler

    init(blockedTokens: Set<Int>, base: GreedyTokenSampler) {
        blockedIndexes = blockedTokens.sorted().map { [0, 0, $0] }
        self.base = base
    }

    func update(tokens: [Int], logits: MLMultiArray, logProbs: [Float]) async -> SamplingResult {
        logits.fill(indexes: blockedIndexes, with: -FloatType.infinity)
        return await base.update(tokens: tokens, logits: logits, logProbs: logProbs)
    }

    func finalize(tokens: [Int], logProbs: [Float]) -> SamplingResult {
        base.finalize(tokens: tokens, logProbs: logProbs)
    }
}
