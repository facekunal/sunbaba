import Foundation
import WhisperKit

/// `Sunbaba eval <folder>`: the audio eval from issue #43.
///
/// Runs each clip through the same steps as a dictation (quiet boost,
/// Whisper, cleanup, the dictionary) with the app's own code, but nothing
/// is pasted, and prints the word error rate and how long each step took,
/// for each combination of settings asked for. Scores and timings only:
/// what was heard and pasted is printed or saved only with --transcripts.
///
/// It runs in the app's binary rather than a separate one, so it measures
/// exactly the code that ships. `scripts/eval.sh` builds and starts it.
@MainActor
enum AudioEval {
    /// The app's settings, so the eval uses the models the app has
    /// downloaded and the app's time limit for Apple's model.
    static let appDefaultsDomain = "com.facekunal.sunbaba"

    /// Runs the eval and exits with its status. Never returns.
    static func runFromCommandLine(_ arguments: [String]) -> Never {
        Task { @MainActor in
            let status = await run(arguments)
            exit(status)
        }
        dispatchMain()
    }

    /// Runs the eval, returning the exit status.
    static func run(_ arguments: [String]) async -> Int32 {
        let options: AudioEvalOptions
        let folder: ClipFolder
        do {
            options = try AudioEvalOptions.parse(arguments)
            folder = try ClipFolder(URL(fileURLWithPath: options.folder))
        } catch is AudioEvalOptions.HelpRequested {
            print(AudioEvalOptions.usage)
            return 0
        } catch {
            printError("\(error)")
            return 2
        }
        for problem in folder.problems { printError(problem) }

        let appDefaults = UserDefaults(suiteName: appDefaultsDomain) ?? .standard
        let machine = MachineInfo.current
        let budget = options.correctionBudgetMilliseconds.map { Duration.milliseconds($0) }
            ?? SelfCorrector.budget(in: appDefaults)
        print("Sunbaba audio eval, \(ISO8601DateFormatter().string(from: Date()))")
        print("Mac: \(machine.model) (\(machine.chip)), macOS \(machine.system)")
        print("Clips: \(folder.clips.count) in \(folder.categories.count) categories, dictionary of \(folder.dictionary.count) words")
        print("")

        // Each clip is read once, as 16 kHz mono like the microphone gives.
        var audio: [String: CapturedAudio] = [:]
        for clip in folder.clips {
            do {
                let samples = try AudioProcessor.loadAudioAsFloatArray(fromPath: clip.audio.path)
                audio[clip.name] = CapturedAudio(samples: samples, sampleRate: Double(WhisperKit.sampleRate))
            } catch {
                printError("Skipped \(clip.name): couldn't read it as audio (\(error)).")
            }
        }
        let clips = folder.clips.filter { audio[$0.name] != nil }
        guard !clips.isEmpty else {
            printError("No clips to run in \(options.folder). Each needs an audio file and a .txt with what was said.")
            return 1
        }

        let transcriber = Transcriber(defaults: appDefaults)
        let corrector = SelfCorrector(budget: budget)
        var pipeline = TextPipeline(corrector: corrector)
        pipeline.dictionary = DictionaryCorrector(words: folder.dictionary)
        pipeline.nearMisses = NearMissMatcher(words: folder.dictionary)

        let speedVariants = Transcriber.speedVariants(in: appDefaults)
        var runs: [RunResult] = []
        var loadedVariant: String?
        for setup in options.setups {
            let variant: String
            switch setup.model {
            case .speed(let speed):
                guard let found = speedVariants[speed] else {
                    printError("This Mac has no model for speed \(speed.rawValue), so \(setup) is skipped.")
                    continue
                }
                variant = found
            case .variant(let name):
                variant = name
            }

            if loadedVariant != variant {
                do {
                    try await load(variant, into: transcriber, appDefaults: appDefaults)
                } catch {
                    printError("Couldn't load \(variant): \(error). Skipping \(setup).")
                    continue
                }
                loadedVariant = variant
                // A model's first run is slower while Core ML gets ready,
                // so one clip is run once untimed.
                print("Warming up \(variant)…")
                _ = try? await transcriber.transcribeMeasured(audio[clips[0].name]!, boostQuietSpeech: false)
            }
            await transcriber.setPromptWords(setup.hints ? folder.dictionary : [])

            let settings = TextPipeline.Settings(
                cleanup: setup.cleanup,
                fixesNearMisses: setup.nearMisses,
                asksAboutSoundAlikes: setup.soundAlikes
            )
            print("")
            print("== \(setup) (\(variant)) ==")
            var results: [ClipResult] = []
            for clip in clips {
                // The app loads Apple's model while the user speaks.
                if settings.cleanup == .fillersAndCorrections { await corrector.prewarm() }
                if pipeline.mayAskAboutSoundAlikes(settings) { await corrector.prewarmSoundAlikes() }
                let started = ContinuousClock.now
                do {
                    let measured = try await transcriber.transcribeMeasured(audio[clip.name]!, boostQuietSpeech: setup.boost)
                    let (text, report) = await pipeline.run(measured.transcript, settings: settings)
                    let total = ContinuousClock.now - started
                    results.append(ClipResult(
                        clip: clip, seconds: audio[clip.name]!.duration, measured: measured, report: report,
                        pasted: text, total: total, dictionary: folder.dictionary,
                        keepsText: options.showsTranscripts
                    ))
                } catch {
                    printError("\(clip.name) failed: \(error)")
                }
            }
            let runResult = RunResult(
                setup: setup.description, model: variant,
                correctionBudgetMilliseconds: EvalScoring.milliseconds(budget), clips: results
            )
            print(runResult.clipTable)
            print("")
            print(runResult.categoryTable)
            for line in runResult.notes { print(line) }
            if options.showsTranscripts {
                print("")
                for result in results {
                    let said = clips.first { $0.name == result.name }?.reference ?? ""
                    print(result.name)
                    print("  said:   \(said)")
                    print("  heard:  \(result.heard ?? "")")
                    print("  pasted: \(result.pasted ?? "")")
                }
            }
            runs.append(runResult)
        }

        guard !runs.isEmpty else {
            printError("Nothing was run.")
            return 1
        }
        if runs.count > 1 {
            print("")
            print("== Comparison ==")
            print(RunResult.comparisonTable(runs))
        }

        if let path = options.jsonPath {
            let report = EvalReport(
                date: ISO8601DateFormatter().string(from: Date()),
                mac: machine.model, chip: machine.chip, macOS: machine.system,
                dictionaryWords: folder.dictionary.count, runs: runs
            )
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let url = URL(fileURLWithPath: path)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try encoder.encode(report).write(to: url)
                print("")
                print("Results saved to \(path)\(options.showsTranscripts ? ", with transcripts" : "").")
            } catch {
                printError("Couldn't save the results to \(path): \(error)")
                return 1
            }
        }
        return 0
    }

    /// Loads `variant`, downloading it first if the app hasn't.
    private static func load(_ variant: String, into transcriber: Transcriber, appDefaults: UserDefaults) async throws {
        if !Transcriber.isDownloaded(variant, defaults: appDefaults) {
            let size = ModelCatalog.downloadSizeText(of: variant).map { " (\($0))" } ?? ""
            print("Downloading \(variant)\(size)…")
        }
        let progress = DownloadProgress()
        print("Loading \(variant)…")
        try await transcriber.prepare(variant: variant) { phase in
            if case .downloading(let fraction) = phase { progress.report(fraction) }
        }
    }

    static func printError(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}

/// Prints a download's progress every 10 percent.
private final class DownloadProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var shown = -1

    func report(_ fraction: Double) {
        let tens = Int(fraction * 10)
        lock.lock()
        defer { lock.unlock() }
        guard tens > shown else { return }
        shown = tens
        print("  \(tens * 10)%")
    }
}

/// The Mac the eval ran on, for the baseline.
struct MachineInfo {
    let model: String
    let chip: String
    let system: String

    static var current: MachineInfo {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return MachineInfo(
            model: sysctl("hw.model") ?? "unknown Mac",
            chip: sysctl("machdep.cpu.brand_string") ?? "unknown chip",
            system: "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        )
    }

    private static func sysctl(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }
}

/// One clip's scores and timings with one setup. Text only with
/// --transcripts.
struct ClipResult: Codable {
    let name: String
    let category: String
    let seconds: Double
    /// Whisper's language code, nil when it heard nothing.
    let language: String?
    /// How the language was picked from the pinned ones (auto, pinned,
    /// detected, fallback). Nil in results from before #41.
    let languagePick: String?
    /// Detecting the language among several pinned ones; zero when there
    /// was no separate step. Not part of `whisperMilliseconds`.
    let languageMilliseconds: Double?
    /// How much quiet speech was turned up, 0 when it wasn't.
    let boostDecibels: Double
    let referenceWords: Int
    /// Word errors in what Whisper heard, before cleanup.
    let heardErrors: Int
    /// Word errors in what would be pasted.
    let pastedErrors: Int
    /// Whether what would be pasted is exactly the .txt.
    let exact: Bool
    let dictionaryWordsExpected: Int
    let dictionaryWordsRight: Int
    let boostMilliseconds: Double
    let whisperMilliseconds: Double
    let cleanupMilliseconds: Double
    /// What the correction pass did, nil when it wasn't run.
    let correction: String?
    let correctionMilliseconds: Double?
    /// Exact words, near misses and the sound-alike check together.
    let dictionaryMilliseconds: Double
    let soundAlike: String?
    let soundAlikeMilliseconds: Double?
    /// From having the audio to having the text to paste.
    let totalMilliseconds: Double
    let heard: String?
    let pasted: String?

    init(
        clip: ClipFolder.Clip, seconds: Double, measured: Transcriber.Measured, report: TextPipeline.Report,
        pasted: String, total: Duration, dictionary: [String], keepsText: Bool
    ) {
        let heardText = measured.transcript.text
        let heardScore = EvalScoring.wordErrors(heardText, reference: clip.reference)
        let pastedScore = EvalScoring.wordErrors(pasted, reference: clip.reference)
        let hits = EvalScoring.dictionaryHits(pasted, reference: clip.reference, entries: dictionary)
        name = clip.name
        category = clip.category
        self.seconds = seconds
        language = measured.transcript.language
        languagePick = measured.languagePick.how.rawValue
        languageMilliseconds = EvalScoring.milliseconds(measured.languageTime)
        boostDecibels = measured.boostGainDecibels
        referenceWords = heardScore.referenceWords
        heardErrors = heardScore.errors
        pastedErrors = pastedScore.errors
        exact = EvalScoring.isExact(pasted, reference: clip.reference)
        dictionaryWordsExpected = hits.expected
        dictionaryWordsRight = hits.right
        boostMilliseconds = EvalScoring.milliseconds(measured.boostTime)
        whisperMilliseconds = EvalScoring.milliseconds(measured.whisperTime)
        cleanupMilliseconds = EvalScoring.milliseconds(report.cleanupTime)
        correction = report.correction.map { Self.describe($0) }
        correctionMilliseconds = report.correctionTime.map(EvalScoring.milliseconds)
        dictionaryMilliseconds = EvalScoring.milliseconds(report.dictionaryTime)
        soundAlike = report.soundAlike.map { Self.describe($0) }
        soundAlikeMilliseconds = report.soundAlikeTime.map(EvalScoring.milliseconds)
        totalMilliseconds = EvalScoring.milliseconds(total)
        heard = keepsText ? heardText : nil
        self.pasted = keepsText ? pasted : nil
    }

    var heardScore: EvalScoring.WordErrors { .init(errors: heardErrors, referenceWords: referenceWords) }
    var pastedScore: EvalScoring.WordErrors { .init(errors: pastedErrors, referenceWords: referenceWords) }
    var wasBoosted: Bool { boostDecibels > 0 }
    /// Whether Apple's model was actually asked for corrections.
    var askedForCorrection: Bool { correction != nil && correction != "skipped" }

    static func describe(_ outcome: SelfCorrector.Outcome) -> String {
        switch outcome {
        case .corrected: return "corrected"
        case .nothingToCorrect: return "nothing to correct"
        case .skipped: return "skipped"
        case .timedOut: return "timed out"
        case .rejected: return "rejected"
        case .unavailable(let reason): return "unavailable: \(reason)"
        }
    }

    static func describe(_ outcome: SelfCorrector.SoundAlikeOutcome) -> String {
        switch outcome {
        case .chosen(let picked): return "picked \(picked.count)"
        case .timedOut: return "timed out"
        case .unavailable(let reason): return "unavailable: \(reason)"
        }
    }
}

/// All clips with one setup.
struct RunResult: Codable {
    let setup: String
    let model: String
    let correctionBudgetMilliseconds: Double
    let clips: [ClipResult]

    var clipTable: String {
        var table = TextTable(
            ["clip", "category", "secs", "lang", "boost dB", "WER heard", "WER pasted", "exact",
             "whisper ms", "total ms", "correction"],
            rightAligned: [2, 4, 5, 6, 8, 9]
        )
        for clip in clips {
            table.add([
                clip.name, clip.category, String(format: "%.1f", clip.seconds), clip.language ?? "-",
                clip.wasBoosted ? String(format: "%.1f", clip.boostDecibels) : "-",
                TextTable.percent(clip.heardScore.rate), TextTable.percent(clip.pastedScore.rate),
                clip.exact ? "yes" : "no",
                TextTable.milliseconds(clip.whisperMilliseconds), TextTable.milliseconds(clip.totalMilliseconds),
                clip.correction.map { "\($0) \(TextTable.milliseconds(clip.correctionMilliseconds)) ms" } ?? "-",
            ])
        }
        return table.text
    }

    /// Scores per category, then for all clips.
    var categoryTable: String {
        var table = TextTable(
            ["category", "clips", "WER heard", "WER pasted", "exact", "dict words", "boosted", "languages",
             "whisper ms med/p90", "total ms med/p90"],
            rightAligned: [1, 2, 3]
        )
        var categories: [String] = []
        for clip in clips where !categories.contains(clip.category) {
            categories.append(clip.category)
        }
        for category in categories {
            table.add(Self.summaryRow(category, clips.filter { $0.category == category }))
        }
        if categories.count > 1 {
            table.add(Self.summaryRow("all", clips))
        }
        return table.text
    }

    private static func summaryRow(_ name: String, _ clips: [ClipResult]) -> [String] {
        let heard = clips.map(\.heardScore).reduce(EvalScoring.WordErrors(), +)
        let pasted = clips.map(\.pastedScore).reduce(EvalScoring.WordErrors(), +)
        let dictionaryExpected = clips.map(\.dictionaryWordsExpected).reduce(0, +)
        let dictionaryRight = clips.map(\.dictionaryWordsRight).reduce(0, +)
        var languages: [String: Int] = [:]
        for clip in clips { languages[clip.language ?? "none", default: 0] += 1 }
        let languageText = languages.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map { "\($0.key) \($0.value)" }
            .joined(separator: ", ")
        return [
            name, "\(clips.count)", TextTable.percent(heard.rate), TextTable.percent(pasted.rate),
            "\(clips.filter(\.exact).count)/\(clips.count)",
            dictionaryExpected == 0 ? "-" : "\(dictionaryRight)/\(dictionaryExpected)",
            "\(clips.filter(\.wasBoosted).count)/\(clips.count)",
            languageText,
            medianAndP90(clips.map(\.whisperMilliseconds)),
            medianAndP90(clips.map(\.totalMilliseconds)),
        ]
    }

    private static func medianAndP90(_ values: [Double]) -> String {
        "\(TextTable.milliseconds(EvalScoring.percentile(values, 0.5))) / \(TextTable.milliseconds(EvalScoring.percentile(values, 0.9)))"
    }

    /// Lines answering the two checks left from issue #39: whether the
    /// quiet boost fires on normal speech, and how long Apple's model
    /// takes for corrections.
    var notes: [String] {
        var lines: [String] = []
        var categories: [String] = []
        for clip in clips where !categories.contains(clip.category) {
            categories.append(clip.category)
        }
        let boostParts = categories.map { category -> String in
            let inCategory = clips.filter { $0.category == category }
            let boosted = inCategory.filter(\.wasBoosted).map(\.boostDecibels)
            guard let low = boosted.min(), let high = boosted.max() else {
                return "0 of \(inCategory.count) in \(category)"
            }
            let range = low == high ? String(format: "+%.1f dB", low) : String(format: "+%.1f to +%.1f dB", low, high)
            return "\(boosted.count) of \(inCategory.count) in \(category) (\(range))"
        }
        lines.append("Quiet speech boost turned up \(boostParts.joined(separator: ", ")).")

        // Picking among several pinned languages takes its own pass (#41).
        let detected = clips.filter { $0.languagePick == "detected" || $0.languagePick == "fallback" }
        if !detected.isEmpty {
            let times = detected.compactMap(\.languageMilliseconds)
            lines.append("Language detection among the pinned languages: \(detected.count) of \(clips.count) clips: \(EvalScoring.outcomeCounts(detected.compactMap(\.languagePick))). Took \(TextTable.milliseconds(EvalScoring.percentile(times, 0.5))) / \(TextTable.milliseconds(EvalScoring.percentile(times, 0.9))) / \(TextTable.milliseconds(times.max())) ms (median / p90 / max), on top of whisper ms.")
        }

        let asked = clips.filter(\.askedForCorrection)
        if clips.contains(where: { $0.correction != nil }) {
            if asked.isEmpty {
                lines.append("Correction pass: no clip had a phrase like \"no wait\" or \"I mean\", so Apple's model wasn't asked.")
            } else {
                let outcomes = asked.compactMap(\.correction)
                var line = "Correction pass (time allowed \(TextTable.milliseconds(correctionBudgetMilliseconds)) ms): asked on \(asked.count) of \(clips.count) clips: \(EvalScoring.outcomeCounts(outcomes))."
                let reasons = EvalScoring.unavailableReasons(outcomes)
                if !reasons.isEmpty { line += " Unavailable because: \(reasons.joined(separator: "; "))." }
                // Only answers and time-outs have a time worth reading.
                let times = asked.filter { !EvalScoring.isUnavailable($0.correction) }.compactMap(\.correctionMilliseconds)
                if times.isEmpty {
                    line += " Apple's model never ran, so there are no times."
                } else {
                    line += " Took \(TextTable.milliseconds(EvalScoring.percentile(times, 0.5))) / \(TextTable.milliseconds(EvalScoring.percentile(times, 0.9))) / \(TextTable.milliseconds(times.max())) ms (median / p90 / max)."
                }
                lines.append(line)
            }
        }
        let soundAlikes = clips.filter { $0.soundAlike != nil }
        if !soundAlikes.isEmpty {
            let outcomes = soundAlikes.compactMap(\.soundAlike)
            var line = "Sound-alike check: asked on \(soundAlikes.count) clips: \(EvalScoring.outcomeCounts(outcomes))."
            let reasons = EvalScoring.unavailableReasons(outcomes)
            if !reasons.isEmpty { line += " Unavailable because: \(reasons.joined(separator: "; "))." }
            let times = soundAlikes.filter { !EvalScoring.isUnavailable($0.soundAlike) }.compactMap(\.soundAlikeMilliseconds)
            if times.isEmpty {
                line += " Apple's model never ran, so there are no times."
            } else {
                line += " Took \(TextTable.milliseconds(EvalScoring.percentile(times, 0.5))) / \(TextTable.milliseconds(times.max())) ms (median / max)."
            }
            lines.append(line)
        }
        return lines
    }

    /// One row per setup, for comparing them.
    static func comparisonTable(_ runs: [RunResult]) -> String {
        var table = TextTable(
            ["setup", "WER heard", "WER pasted", "exact", "dict words", "boosted",
             "whisper ms med/p90", "total ms med/p90", "correction pass"],
            rightAligned: [1, 2]
        )
        for run in runs {
            let row = summaryRow(run.setup, run.clips)
            let asked = run.clips.filter(\.askedForCorrection)
            table.add([row[0], row[2], row[3], row[4], row[5], row[6], row[8], row[9],
                       asked.isEmpty ? "-" : EvalScoring.outcomeCounts(asked.compactMap(\.correction))])
        }
        return table.text
    }
}

/// What --json saves.
struct EvalReport: Codable {
    let date: String
    let mac: String
    let chip: String
    let macOS: String
    let dictionaryWords: Int
    let runs: [RunResult]
}
