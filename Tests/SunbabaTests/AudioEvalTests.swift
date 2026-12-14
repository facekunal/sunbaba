import Foundation
import Testing
@testable import Sunbaba

/// The parts of the audio eval that need no audio: scoring, options and
/// reading the clip folder.
struct EvalScoringTests {
    @Test func outcomesAreCountedWithoutReasons() {
        let outcomes = ["unavailable: Apple Intelligence is off", "unavailable: Apple Intelligence is off"]
        #expect(EvalScoring.outcomeCounts(outcomes) == "2 unavailable")
        #expect(EvalScoring.unavailableReasons(outcomes) == ["Apple Intelligence is off"])
        #expect(EvalScoring.outcomeCounts(["timed out", "corrected", "corrected"]) == "2 corrected, 1 timed out")
        #expect(EvalScoring.isUnavailable("unavailable: off"))
        #expect(!EvalScoring.isUnavailable("timed out"))
        #expect(!EvalScoring.isUnavailable(nil))
    }

    @Test func wordErrorRateCountsSwapsDropsAndAdds() {
        let perfect = EvalScoring.wordErrors("Meet at four.", reference: "meet at four")
        #expect(perfect == .init(errors: 0, referenceWords: 3))
        #expect(perfect.rate == 0)

        // One swapped, one dropped, one added.
        let score = EvalScoring.wordErrors("meet them at five", reference: "meet at four pm")
        #expect(score.errors == 3)
        #expect(score.referenceWords == 4)
        #expect(score.rate == 0.75)
    }

    @Test func fillersAndSpokenPunctuationCountAsErrorsBeforeCleanup() {
        let heard = EvalScoring.wordErrors("Um, see you soon full stop", reference: "See you soon.")
        #expect(heard.errors == 3)
        let pasted = EvalScoring.wordErrors("See you soon.", reference: "See you soon.")
        #expect(pasted.errors == 0)
    }

    @Test func wordsIgnoreCaseAndPunctuationButKeepApostrophes() {
        #expect(EvalScoring.words("Don't — STOP, now!") == ["don't", "stop", "now"])
        #expect(EvalScoring.words("It’s 5 p.m.") == ["it's", "5", "p", "m"])
        #expect(EvalScoring.words("मैं कल ऑफिस आऊँगा।") == ["मैं", "कल", "ऑफिस", "आऊँगा"])
        #expect(EvalScoring.words("  ") == [])
    }

    @Test func noReferenceWordsHasNoRate() {
        #expect(EvalScoring.wordErrors("", reference: "").rate == nil)
        #expect(EvalScoring.wordErrors("hello", reference: "").errors == 1)
    }

    @Test func exactIgnoresOnlySpaceAtTheEnds() {
        #expect(EvalScoring.isExact("See you soon.\n", reference: "See you soon."))
        #expect(!EvalScoring.isExact("see you soon.", reference: "See you soon."))
    }

    @Test func dictionaryHitsCountWordsWrittenExactly() {
        let hits = EvalScoring.dictionaryHits(
            "Push to github and git, then GitHub", reference: "Push to GitHub and git, then GitHub",
            entries: ["GitHub", "git", "macOS"]
        )
        #expect(hits == .init(expected: 3, right: 2))
        #expect(EvalScoring.occurrences(of: "git", in: "digit git-flow git") == 2)
        #expect(EvalScoring.occurrences(of: "Visual Studio Code", in: "Open Visual Studio Code") == 1)
    }

    @Test func percentilesPickFromTheSortedValues() {
        #expect(EvalScoring.percentile([], 0.5) == nil)
        #expect(EvalScoring.percentile([30, 10, 20], 0.5) == 20)
        #expect(EvalScoring.percentile([1, 2, 3, 4, 5, 6, 7, 8, 9, 10], 0.9) == 9)
        #expect(EvalScoring.milliseconds(.milliseconds(812)) == 812)
    }

    @Test func tablesLineUpTheirColumns() {
        var table = TextTable(["clip", "ms"], rightAligned: [1])
        table.add(["a", "5"])
        table.add(["longer", "120"])
        #expect(table.text == "clip     ms\na         5\nlonger  120")
        #expect(TextTable.percent(0.125) == "12.5%")
        #expect(TextTable.percent(nil) == "-")
    }
}

struct AudioEvalOptionsTests {
    @Test func defaultsMatchTheAppsDefaults() throws {
        let options = try AudioEvalOptions.parse(["clips"])
        #expect(options.folder == "clips")
        #expect(options.setups == [
            .init(model: .speed(.auto), boost: true, cleanup: .fillers, hints: false, nearMisses: false, soundAlikes: false),
        ])
        #expect(!options.showsTranscripts)
        #expect(options.jsonPath == nil)
    }

    @Test func listsRunEveryCombinationGroupedByModel() throws {
        let options = try AudioEvalOptions.parse(["clips", "--speed", "faster,auto", "--boost", "both", "--cleanup", "corrections"])
        #expect(options.setups.count == 4)
        #expect(options.setups.map(\.model) == [.speed(.faster), .speed(.faster), .speed(.auto), .speed(.auto)])
        #expect(options.setups.map(\.boost) == [true, false, true, false])
        #expect(options.setups.allSatisfy { $0.cleanup == .fillersAndCorrections })
    }

    @Test func allAndNamedModels() throws {
        #expect(try AudioEvalOptions.parse(["c", "--speed", "all"]).models == [.speed(.faster), .speed(.auto), .speed(.moreAccurate)])
        #expect(try AudioEvalOptions.parse(["c", "--model", "openai_whisper-small"]).models == [.variant("openai_whisper-small")])
        #expect(try AudioEvalOptions.parse(["c", "--cleanup", "all"]).cleanup == [.off, .fillers, .fillersAndCorrections])
    }

    @Test func otherFlags() throws {
        let options = try AudioEvalOptions.parse([
            "--hints", "on", "--near-misses", "off,on", "--sound-alikes", "on",
            "--correction-budget", "2000", "--transcripts", "--json", "out.json", "clips",
        ])
        #expect(options.hints == [true])
        #expect(options.nearMisses == [false, true])
        #expect(options.soundAlikes == [true])
        #expect(options.correctionBudgetMilliseconds == 2000)
        #expect(options.showsTranscripts)
        #expect(options.jsonPath == "out.json")
        #expect(options.folder == "clips")
    }

    @Test func mistakesAreExplained() {
        #expect(throws: AudioEvalOptions.UsageError.self) { try AudioEvalOptions.parse([]) }
        #expect(throws: AudioEvalOptions.UsageError.self) { try AudioEvalOptions.parse(["c", "--speed", "warp"]) }
        #expect(throws: AudioEvalOptions.UsageError.self) { try AudioEvalOptions.parse(["c", "--boost", "maybe"]) }
        #expect(throws: AudioEvalOptions.UsageError.self) { try AudioEvalOptions.parse(["c", "--json"]) }
        #expect(throws: AudioEvalOptions.UsageError.self) { try AudioEvalOptions.parse(["c", "--correction-budget", "soon"]) }
        #expect(throws: AudioEvalOptions.UsageError.self) { try AudioEvalOptions.parse(["c", "d"]) }
        #expect(throws: AudioEvalOptions.UsageError.self) { try AudioEvalOptions.parse(["c", "--fast"]) }
    }

    @Test func helpIsNotAMistake() {
        #expect(throws: AudioEvalOptions.HelpRequested()) { try AudioEvalOptions.parse(["--help"]) }
        #expect(throws: AudioEvalOptions.HelpRequested()) { try AudioEvalOptions.parse(["clips", "-h"]) }
    }

    @Test func setupsDescribeThemselves() {
        let setup = AudioEvalOptions.Setup(
            model: .speed(.auto), boost: false, cleanup: .fillersAndCorrections, hints: true, nearMisses: false, soundAlikes: false
        )
        #expect(setup.description == "speed auto, boost off, cleanup corrections, hints on")
    }
}

struct ClipFolderTests {
    private func makeFolder(_ files: [String: String]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("sunbaba-eval-\(UUID().uuidString)", isDirectory: true)
        for (path, contents) in files {
            let url = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: url, atomically: true, encoding: .utf8)
        }
        return folder
    }

    @Test func findsClipsWithTheirTextAndCategory() throws {
        let folder = try makeFolder([
            "quiet/b.wav": "", "quiet/b.txt": "Second.\n",
            "quiet/a.wav": "", "quiet/a.txt": "First.",
            "top.m4a": "", "top.txt": "Top.",
            "desk/missing.wav": "",
            "desk/notes.md": "not a clip",
            "dictionary.txt": "# my words\nGitHub\n\n  Kunal  \n",
        ])
        defer { try? FileManager.default.removeItem(at: folder) }

        let clips = try ClipFolder(folder)
        #expect(clips.clips.map(\.name) == ["quiet/a.wav", "quiet/b.wav", "top.m4a"])
        #expect(clips.clips.map(\.category) == ["quiet", "quiet", "-"])
        #expect(clips.clips.map(\.reference) == ["First.", "Second.", "Top."])
        #expect(clips.categories == ["quiet", "-"])
        #expect(clips.dictionary == ["GitHub", "Kunal"])
        #expect(clips.problems.count == 1)
        #expect(clips.problems.first?.contains("desk/missing.wav") == true)
    }

    @Test func aMissingFolderIsAnError() {
        #expect(throws: AudioEvalOptions.UsageError.self) {
            try ClipFolder(URL(fileURLWithPath: "/no/such/sunbaba/folder"))
        }
    }
}
