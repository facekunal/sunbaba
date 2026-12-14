import Foundation

/// What `Sunbaba eval` was asked to run: a folder of clips and the
/// settings to try. Each setting can take several values ("on,off"), and
/// the eval runs every combination.
struct AudioEvalOptions: Equatable {
    /// Which speech model to use.
    enum Model: Hashable, CustomStringConvertible {
        /// The model behind a Speed setting on this Mac.
        case speed(Speed)
        /// A WhisperKit model by name, such as "openai_whisper-small".
        case variant(String)

        var description: String {
            switch self {
            case .speed(let speed): return "speed \(speed.rawValue)"
            case .variant(let name): return name
            }
        }
    }

    /// One combination of settings.
    struct Setup: Hashable, CustomStringConvertible {
        var model: Model
        var boost: Bool
        var cleanup: CleanupLevel
        var hints: Bool
        var nearMisses: Bool
        var soundAlikes: Bool

        var description: String {
            var parts = [model.description, "boost \(boost ? "on" : "off")", "cleanup \(AudioEvalOptions.name(of: cleanup))"]
            if hints { parts.append("hints on") }
            if nearMisses { parts.append("near misses on") }
            if soundAlikes { parts.append("sound-alikes on") }
            return parts.joined(separator: ", ")
        }
    }

    struct UsageError: Error, Equatable, CustomStringConvertible {
        let description: String
    }

    /// --help: print the usage and exit without an error.
    struct HelpRequested: Error, Equatable {}

    var folder: String
    var models: [Model] = [.speed(.auto)]
    var boost: [Bool] = [true]
    var cleanup: [CleanupLevel] = [.fillers]
    var hints: [Bool] = [false]
    var nearMisses: [Bool] = [false]
    var soundAlikes: [Bool] = [false]
    /// How long the correction pass and the sound-alike check may take,
    /// nil for the app's setting (400 ms unless changed).
    var correctionBudgetMilliseconds: Int?
    /// Print and save what Whisper heard and what would be pasted.
    var showsTranscripts = false
    /// Where to save the results as JSON, if anywhere.
    var jsonPath: String?

    /// Every combination, grouped by model so each model loads once.
    var setups: [Setup] {
        var result: [Setup] = []
        for model in self.models {
            for boost in self.boost {
                for cleanup in self.cleanup {
                    for hints in self.hints {
                        for nearMisses in self.nearMisses {
                            for soundAlikes in self.soundAlikes {
                                result.append(Setup(
                                    model: model, boost: boost, cleanup: cleanup, hints: hints,
                                    nearMisses: nearMisses, soundAlikes: soundAlikes
                                ))
                            }
                        }
                    }
                }
            }
        }
        return result
    }

    static let usage = """
        Usage: scripts/eval.sh <folder> [options]

        Runs every clip in <folder> through Sunbaba's steps (quiet boost, Whisper,
        cleanup, dictionary) without pasting, and prints word error rate and timings.
        Each clip is an audio file (.wav, .m4a, .caf, .aiff, .mp3) with a .txt of the
        same name holding what should be pasted. Subfolders are categories.
        A dictionary.txt in <folder> is the personal dictionary, one entry per line.

        Options (a comma list runs each value, and the eval runs every combination):
          --speed faster,auto,accurate   Speed settings to try (default auto; "all" for each)
          --model <name>[,<name>]        WhisperKit models by name, instead of --speed
          --boost on,off                 Turn up quiet speech (default on; "both" for each)
          --cleanup off,fillers,corrections
                                         Clean up speech (default fillers; "all" for each)
          --hints on,off                 Give the dictionary words to Whisper (default off)
          --near-misses on,off           Fix near misses of dictionary words (default off)
          --sound-alikes on,off          Ask Apple's model about sound-alikes (default off)
          --correction-budget <ms>       Time allowed for Apple's model (default: the app's, 400)
          --transcripts                  Also print and save what was heard and pasted
          --json <file>                  Save the results to <file>
        """

    static func parse(_ arguments: [String]) throws -> AudioEvalOptions {
        var folder: String?
        var options = AudioEvalOptions(folder: "")
        var index = 0
        func value(for flag: String) throws -> String {
            index += 1
            guard index < arguments.count, !arguments[index].hasPrefix("--") else {
                throw UsageError(description: "\(flag) needs a value.")
            }
            return arguments[index]
        }

        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--speed":
                options.models = try list(try value(for: argument), all: Speed.allCases.map(\.rawValue)).map { (name: String) throws -> Model in
                    guard let speed = speed(named: name) else {
                        throw UsageError(description: "Unknown speed \"\(name)\". Use faster, auto or accurate.")
                    }
                    return .speed(speed)
                }
            case "--model":
                options.models = try list(try value(for: argument), all: []).map { Model.variant($0) }
            case "--boost":
                options.boost = try switches(try value(for: argument), flag: argument)
            case "--cleanup":
                options.cleanup = try list(try value(for: argument), all: CleanupLevel.allCases.map(\.rawValue)).map { (name: String) throws -> CleanupLevel in
                    guard let level = cleanupLevel(named: name) else {
                        throw UsageError(description: "Unknown cleanup \"\(name)\". Use off, fillers or corrections.")
                    }
                    return level
                }
            case "--hints":
                options.hints = try switches(try value(for: argument), flag: argument)
            case "--near-misses":
                options.nearMisses = try switches(try value(for: argument), flag: argument)
            case "--sound-alikes":
                options.soundAlikes = try switches(try value(for: argument), flag: argument)
            case "--correction-budget":
                let text = try value(for: argument)
                guard let milliseconds = Int(text), milliseconds > 0 else {
                    throw UsageError(description: "--correction-budget needs a number of milliseconds, such as 2000.")
                }
                options.correctionBudgetMilliseconds = milliseconds
            case "--transcripts":
                options.showsTranscripts = true
            case "--json":
                options.jsonPath = try value(for: argument)
            case "--help", "-h":
                throw HelpRequested()
            default:
                if argument.hasPrefix("-") {
                    throw UsageError(description: "Unknown option \(argument).\n\n\(usage)")
                }
                guard folder == nil else {
                    throw UsageError(description: "Give one folder of clips; \"\(argument)\" is a second one.")
                }
                folder = argument
            }
            index += 1
        }
        guard let folder else { throw UsageError(description: usage) }
        options.folder = folder
        return options
    }

    /// "on" for true, "off" for false, "both" for each.
    private static func switches(_ text: String, flag: String) throws -> [Bool] {
        try list(text, all: ["on", "off"], allWord: "both").map { (word: String) throws -> Bool in
            switch word {
            case "on", "yes", "true": return true
            case "off", "no", "false": return false
            default: throw UsageError(description: "\(flag) takes on, off or both, not \"\(word)\".")
            }
        }
    }

    /// The comma-separated values in `text`, with `allWord` standing for
    /// every value in `all`. Repeats are dropped.
    private static func list(_ text: String, all: [String], allWord: String = "all") throws -> [String] {
        var result: [String] = []
        for part in text.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where !part.isEmpty {
            let values = part.lowercased() == allWord && !all.isEmpty ? all : [part]
            for value in values where !result.contains(value) {
                result.append(value)
            }
        }
        guard !result.isEmpty else { throw UsageError(description: "An option was given an empty value.") }
        return result
    }

    private static func speed(named name: String) -> Speed? {
        switch name.lowercased() {
        case "faster", "fast": return .faster
        case "auto": return .auto
        case "accurate", "moreaccurate", "more-accurate": return .moreAccurate
        default: return nil
        }
    }

    private static func cleanupLevel(named name: String) -> CleanupLevel? {
        switch name.lowercased() {
        case "off": return .off
        case "fillers": return .fillers
        case "corrections", "fillersandcorrections": return .fillersAndCorrections
        default: return nil
        }
    }

    /// The name `--cleanup` takes for `level`.
    static func name(of level: CleanupLevel) -> String {
        switch level {
        case .off: return "off"
        case .fillers: return "fillers"
        case .fillersAndCorrections: return "corrections"
        }
    }
}
