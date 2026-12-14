import Foundation

/// The steps between Whisper's text and what's pasted: Clean up speech
/// (fillers, spoken punctuation, then the correction pass when it's on),
/// and last the personal dictionary.
///
/// The app and the audio eval (`Sunbaba eval`) both run dictations
/// through this, so the eval measures exactly what the app does.
@MainActor
struct TextPipeline {
    /// The window's settings that change what these steps do.
    struct Settings: Equatable {
        var cleanup: CleanupLevel
        var fixesNearMisses: Bool
        var asksAboutSoundAlikes: Bool
    }

    /// What each step did and how long it took. Counts, outcomes and times
    /// only, never text.
    struct Report {
        /// Fillers, restarts and spoken punctuation.
        var cleanupTime: Duration = .zero
        /// Nil when the correction pass wasn't run (Clean up speech isn't
        /// on Fillers and corrections, or there was no text).
        var correction: SelfCorrector.Outcome?
        var correctionTime: Duration?
        /// Exact dictionary words, near misses and the sound-alike check.
        var dictionaryTime: Duration = .zero
        /// Dictionary words or phrases whose case or spelling changed.
        var dictionaryChanged = 0
        /// Nil when Apple's model wasn't asked about sound-alikes.
        var soundAlike: SelfCorrector.SoundAlikeOutcome?
        var soundAlikeTime: Duration?
        var nearMissesFixed = 0
    }

    let corrector: SelfCorrector
    var dictionary = DictionaryCorrector(words: [])
    var nearMisses = NearMissMatcher(words: [])

    init(corrector: SelfCorrector) {
        self.corrector = corrector
    }

    /// Whether Apple's model may be asked about sound-alikes with
    /// `settings`, so it's worth loading while the user speaks.
    func mayAskAboutSoundAlikes(_ settings: Settings) -> Bool {
        settings.asksAboutSoundAlikes && !nearMisses.isEmpty
    }

    /// The text to paste for `transcript`.
    func run(_ transcript: Transcriber.Transcript, settings: Settings) async -> (text: String, report: Report) {
        var report = Report()
        let cleaned = await cleanUp(transcript, level: settings.cleanup, report: &report)
        let started = ContinuousClock.now
        let text = await applyDictionary(cleaned, language: transcript.language, settings: settings, report: &report)
        report.dictionaryTime = ContinuousClock.now - started
        return (text, report)
    }

    /// Takes fillers and stumbles out, turns spoken punctuation ("comma")
    /// into marks, and drops words the speaker took back, as far as
    /// `level` asks.
    private func cleanUp(_ transcript: Transcriber.Transcript, level: CleanupLevel, report: inout Report) async -> String {
        guard level != .off else { return transcript.text }
        let cleanupStarted = ContinuousClock.now
        let steps = CleanupSteps.apply(transcript.text, language: transcript.language)
        report.cleanupTime = ContinuousClock.now - cleanupStarted
        // Only counts, times and the language are logged, never the words.
        Log.transcription.info("Cleanup (\(transcript.language ?? "no language", privacy: .public)): removed \(steps.cleaned.removedFillers, privacy: .public) fillers and \(steps.cleaned.removedRepeats, privacy: .public) repeated words, turned \(steps.punctuated.replaced, privacy: .public) spoken commands into punctuation")
        let text = steps.text
        guard level == .fillersAndCorrections, !text.isEmpty else { return text }

        let started = ContinuousClock.now
        let outcome = await corrector.correct(text, language: transcript.language)
        let duration = ContinuousClock.now - started
        report.correction = outcome
        report.correctionTime = duration
        let elapsed = DictationTimings.milliseconds(duration)
        switch outcome {
        case .corrected(let corrected, let dropped):
            Log.transcription.info("Correction pass removed \(dropped, privacy: .public) words in \(elapsed, privacy: .public) ms")
            return corrected
        case .nothingToCorrect:
            Log.transcription.info("Correction pass found nothing to remove in \(elapsed, privacy: .public) ms")
        case .skipped:
            break
        case .timedOut:
            Log.transcription.info("Correction pass gave up after \(elapsed, privacy: .public) ms; pasting without it")
        case .rejected:
            Log.transcription.info("Correction pass answer ignored: it would have removed too much")
        case .unavailable(let reason):
            Log.transcription.info("Correction pass unavailable: \(reason, privacy: .public)")
        }
        return text
    }

    /// Writes the words in the personal dictionary the way the user writes
    /// them, and, where turned on, fixes words that sound like them. Runs
    /// last, whatever Clean up speech is set to, so the user's form is
    /// what's pasted.
    private func applyDictionary(_ text: String, language: String?, settings: Settings, report: inout Report) async -> String {
        guard !dictionary.isEmpty, !text.isEmpty else { return text }
        let exact = dictionary.apply(text)
        report.dictionaryChanged = exact.replaced
        // Only counts are logged, never the words.
        Log.transcription.info("Dictionary changed \(exact.replaced, privacy: .public) words or phrases")

        let fixesNearMisses = settings.fixesNearMisses
        let asksModel = settings.asksAboutSoundAlikes
        guard fixesNearMisses || asksModel, !nearMisses.isEmpty else { return exact.text }
        let candidates = nearMisses.candidates(in: exact.text) { word in
            SpellCheck.isKnownWord(word, language: language)
        }
        guard !candidates.isEmpty else { return exact.text }

        var chosen = fixesNearMisses ? candidates.filter(\.isClose) : []
        let unsure = candidates.filter { !chosen.contains($0) }
        if asksModel, !unsure.isEmpty {
            let started = ContinuousClock.now
            let outcome = await corrector.chooseSoundAlikes(in: exact.text, candidates: unsure, language: language)
            let duration = ContinuousClock.now - started
            report.soundAlike = outcome
            report.soundAlikeTime = duration
            let elapsed = DictationTimings.milliseconds(duration)
            switch outcome {
            case .chosen(let picked):
                chosen += unsure.indices.filter { picked.contains($0) }.map { unsure[$0] }
                Log.transcription.info("Sound-alike check picked \(picked.count, privacy: .public) of \(unsure.count, privacy: .public) in \(elapsed, privacy: .public) ms")
            case .timedOut:
                Log.transcription.info("Sound-alike check gave up after \(elapsed, privacy: .public) ms")
            case .unavailable(let reason):
                Log.transcription.info("Sound-alike check unavailable: \(reason, privacy: .public)")
            }
        }
        report.nearMissesFixed = chosen.count
        Log.transcription.info("Dictionary fixed \(chosen.count, privacy: .public) near misses of \(candidates.count, privacy: .public) found")
        return NearMissMatcher.apply(chosen, to: exact.text)
    }
}
