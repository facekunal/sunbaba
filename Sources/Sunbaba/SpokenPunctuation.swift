import Foundation

/// Turns punctuation said out loud into the marks: "see you soon full stop"
/// becomes "see you soon.", and "he said quote I'm late unquote" becomes
/// `he said "I'm late"`.
///
/// Whisper writes these words out as words, often with its own guess at
/// punctuation around them ("Hello, comma, how are you?"). The spoken mark
/// replaces that guess, because the speaker said exactly what they wanted.
///
/// Like the rest of the cleanup, it's cautious about words that are also
/// ordinary content. A command right after "a", "the" and the like is left
/// as a word ("put a comma here", "add an Oxford comma"), "quote" only
/// counts when an "unquote" closes it, "open bracket" only when a "close
/// bracket" does, and "period" and "colon" only count
/// after a pause ("I'm done, period"), not in "the trial period" or "colon
/// cancer". "New line" needs a pause on one side, so "new line items" stays.
enum SpokenPunctuation {
    struct Result: Equatable {
        let text: String
        /// Spoken commands turned into marks or line breaks.
        let replaced: Int
    }

    /// Applies the spoken punctuation in `text`, spoken in `language`
    /// (Whisper's code, such as "en"). Text in a language without a list
    /// comes back untouched.
    static func apply(_ text: String, language: String?) -> Result {
        let unchanged = Result(text: text, replaced: 0)
        guard let phrases = Phrase.forLanguage(language) else { return unchanged }

        let tokens = text.split(whereSeparator: \.isWhitespace).map(TranscriptToken.init)
        let commands = findCommands(in: tokens, phrases: phrases)
        guard !commands.isEmpty else { return unchanged }

        var builder = Builder()
        var index = 0
        while index < tokens.count {
            if let command = commands[index] {
                builder.apply(command.kind, saidAs: Array(tokens[index..<(index + command.length)]))
                index += command.length
            } else {
                builder.append(tokens[index])
                index += 1
            }
        }
        return Result(text: builder.text, replaced: commands.count)
    }

    // MARK: - Finding commands

    enum Kind: Equatable {
        /// A mark that goes straight after the word before: ".", ",", "?".
        case mark(String)
        /// A line break, or two for a new paragraph.
        case lineBreak(String)
        case openQuote
        case closeQuote
        case openBracket
        case closeBracket
    }

    struct Command: Equatable {
        let kind: Kind
        /// How many words the speaker used for it.
        let length: Int
    }

    /// The commands in `tokens`, keyed by the index of their first word.
    private static func findCommands(in tokens: [TranscriptToken], phrases: [Phrase]) -> [Int: Command] {
        let words = tokens.map { Phrase.normalized($0.core) }
        var found: [(start: Int, command: Command)] = []

        var index = 0
        // Where the last command ended. A command said straight after
        // another counts as after a pause: "comma new line".
        var lastCommandEnd: Int?
        while index < tokens.count {
            let afterCommand = lastCommandEnd == index
            let match = phrases
                .filter { $0.matches(words, at: index, tokens: tokens, afterCommand: afterCommand) }
                .max { $0.words.count < $1.words.count }
            if let match,
               !followsDeterminer(index, words: words, tokens: tokens)
                || isQuoteUnquote(match, at: index, words: words, tokens: tokens, phrases: phrases) {
                found.append((index, Command(kind: match.kind, length: match.words.count)))
                index += match.words.count
                lastCommandEnd = index
            } else {
                index += 1
            }
        }

        // Quotes and brackets only count in pairs, so a lone "quote" or
        // "open bracket" stays as words.
        var commands: [Int: Command] = [:]
        var openQuote: (start: Int, command: Command)?
        var openBracket: (start: Int, command: Command)?
        for item in found {
            switch item.command.kind {
            case .openQuote:
                if openQuote == nil { openQuote = item }
            case .closeQuote:
                if let open = openQuote {
                    commands[open.start] = open.command
                    commands[item.start] = item.command
                    openQuote = nil
                }
            case .openBracket:
                if openBracket == nil { openBracket = item }
            case .closeBracket:
                if let open = openBracket {
                    commands[open.start] = open.command
                    commands[item.start] = item.command
                    openBracket = nil
                }
            case .mark, .lineBreak:
                commands[item.start] = item.command
            }
        }
        return commands
    }

    /// Whether `phrase` at `index` is the "quote" of "a quote unquote
    /// expert", which quotes the next word even after "a".
    private static func isQuoteUnquote(
        _ phrase: Phrase, at index: Int, words: [String], tokens: [TranscriptToken], phrases: [Phrase]
    ) -> Bool {
        guard phrase.kind == .openQuote else { return false }
        let next = index + phrase.words.count
        return phrases.contains { $0.kind == .closeQuote && $0.matches(words, at: next, tokens: tokens) }
    }

    /// Whether the word at `index` comes after "a", "the" or the like,
    /// which makes it a word in the sentence: "add a comma here". Up to two
    /// describing words may come between: "an Oxford comma", "a complete
    /// full stop".
    private static func followsDeterminer(_ index: Int, words: [String], tokens: [TranscriptToken]) -> Bool {
        var before = index - 1
        var describing = 0
        while before >= 0, tokens[before].trailing.isEmpty {
            if Phrase.determiners.contains(words[before]) { return true }
            guard describing < 2, Phrase.describingWords.contains(words[before]) else { return false }
            describing += 1
            before -= 1
        }
        return false
    }

    // MARK: - Rebuilding the text

    private struct Builder {
        private var tokens: [TranscriptToken] = []
        /// What goes before each token: a space, or a line break.
        private var separators: [String] = []
        /// Tokens whose last mark was spoken, so a second spoken mark adds
        /// to it ("?!") instead of replacing it.
        private var spokenMarkAt: Set<Int> = []

        private var pendingSeparator: String?
        private var pendingQuote = false
        private var pendingBracket = false
        /// "quote unquote" with nothing between quotes the next word: a
        /// "so-called" expert.
        private var quoteNextWordOnly = false
        private var capitalizeNext = false
        /// Whisper started a new sentence where the speaker said a comma
        /// or a colon, so its capital on the next word is a guess too.
        private var lowercaseNext = false

        var text: String {
            let body = zip(separators, tokens).enumerated()
                .map { item in (item.offset == 0 ? "" : item.element.0) + item.element.1.text }
                .joined()
            // A line break said last is kept, so the next dictation starts
            // on the new line.
            return body.isEmpty ? body : body + (pendingSeparator ?? "")
        }

        mutating func append(_ token: TranscriptToken) {
            var token = token
            if pendingBracket {
                token.leading = "(" + token.leading
                pendingBracket = false
            }
            if pendingQuote {
                token.leading = "\"" + token.leading
                pendingQuote = false
                if quoteNextWordOnly {
                    token.trailing = "\"" + token.trailing
                    quoteNextWordOnly = false
                }
            }
            if capitalizeNext {
                token.capitalizeFirstLetter()
            } else if lowercaseNext {
                token.lowercaseFirstLetterIfSentenceCase()
            }
            capitalizeNext = false
            lowercaseNext = false
            tokens.append(token)
            separators.append(pendingSeparator ?? " ")
            pendingSeparator = nil
        }

        mutating func apply(_ kind: Kind, saidAs words: [TranscriptToken]) {
            let said = words.last?.trailing ?? ""
            if tokens.isEmpty {
                // Whisper's capital went on the command, so the first real
                // word gets it.
                capitalizeNext = true
            }
            switch kind {
            case .mark(let mark):
                // A mark said before any words has nothing to follow.
                guard var previous = tokens.popLast() else { return }
                let index = tokens.count
                let guessEndedSentence = previous.endsSentence || said.contains(where: { ".?!।".contains($0) })
                if spokenMarkAt.contains(index) {
                    previous.trailing += mark
                } else {
                    let abbreviation = previous.isAbbreviation
                    var trailing = previous.trailing.droppingMarks()
                    // The full stop of "p.m." or "etc." is part of the
                    // word, so it stays: "5 p.m., then". It also ends a
                    // sentence, so a spoken full stop isn't added twice.
                    if abbreviation, trailing.isEmpty { trailing = "." }
                    if !(abbreviation && trailing == "." && mark == ".") {
                        trailing += mark
                    }
                    previous.trailing = trailing
                }
                tokens.append(previous)
                spokenMarkAt.insert(index)
                let endsSentence = ".?!।".contains(mark)
                capitalizeNext = endsSentence
                lowercaseNext = !endsSentence && guessEndedSentence

            case .lineBreak(let lineBreak):
                pendingSeparator = (pendingSeparator ?? "") + lineBreak
                // After a line break, a sentence that ended starts again
                // with a capital; one that carries on keeps its case.
                capitalizeNext = tokens.last?.endsSentence ?? true
                lowercaseNext = false

            case .openQuote:
                pendingQuote = true

            case .closeQuote:
                if pendingQuote {
                    quoteNextWordOnly = true
                    return
                }
                guard var previous = tokens.popLast() else { return }
                // Whisper's comma before "unquote" was only a pause.
                previous.trailing = previous.trailing.droppingDanglingPunctuation() + "\""
                // A mark Whisper put after "unquote" goes after the quote:
                // `"I'm late".`, unless the quote already ended in one.
                if let after = said.last(where: { ".?!,;:".contains($0) }),
                   !(previous.endsSentence && ".?!".contains(after)) {
                    previous.trailing.append(after)
                }
                tokens.append(previous)
                capitalizeNext = previous.endsSentence
                lowercaseNext = false

            case .openBracket:
                pendingBracket = true

            case .closeBracket:
                // "open bracket close bracket" with nothing between adds
                // nothing.
                if pendingBracket {
                    pendingBracket = false
                    return
                }
                guard var previous = tokens.popLast() else { return }
                // Whisper's comma before "close bracket" was only a pause.
                previous.trailing = previous.trailing.droppingDanglingPunctuation() + ")"
                // A mark Whisper put after "close bracket" goes after it:
                // "(after six).", but its full stop inside the brackets
                // stays where it is.
                if let after = said.last(where: { ".?!,;:".contains($0) }),
                   !(previous.endsSentence && ".?!".contains(after)) {
                    previous.trailing.append(after)
                }
                tokens.append(previous)
                capitalizeNext = previous.endsSentence
                lowercaseNext = false
            }
        }
    }
}

// MARK: - Phrases

extension SpokenPunctuation {
    /// One way of saying a command.
    struct Phrase {
        /// Normalized words, as `normalized(_:)` makes them.
        let words: [String]
        let kind: Kind
        /// Where a pause has to be for it to count, for words that are
        /// often content.
        var pause: Pause

        /// Where a command that's also an ordinary word needs a pause.
        enum Pause {
            /// Counts anywhere.
            case anywhere
            /// "I'm done, period", but not "the trial period".
            case before
            /// "Dear Sam, new line" or "okay new line, thanks", but not
            /// "two new line items".
            case beforeOrAfter
        }

        init(_ words: String, _ kind: Kind, pause: Pause = .anywhere) {
            self.words = words.split(separator: " ").map(String.init)
            self.kind = kind
            self.pause = pause
        }

        /// Whether the words at `index` say this command. `afterCommand`
        /// is true when another command ends just before, which counts as
        /// a pause.
        func matches(
            _ normalized: [String], at index: Int, tokens: [TranscriptToken], afterCommand: Bool = false
        ) -> Bool {
            guard index + words.count <= normalized.count,
                  Array(normalized[index..<(index + words.count)]) == words
            else { return false }
            // Brackets or quotes Whisper put around the command stay as
            // they are, so they stay balanced.
            guard tokens[index].leading.isEmpty else { return false }
            // Whisper's own punctuation inside a two-word command means
            // they weren't said together: "full, stop".
            guard tokens[index..<(index + words.count - 1)].allSatisfy({ $0.trailing.isEmpty }) else {
                return false
            }
            // A pause shows as Whisper's punctuation, or the end of the
            // dictation: "I'm done, period", "I'm done. Period.", "okay new
            // line".
            let pausedBefore = afterCommand || (index > 0 && !tokens[index - 1].trailing.isEmpty)
            let end = index + words.count
            let pausedAfter = end == tokens.count || !tokens[end - 1].trailing.isEmpty
            switch pause {
            case .anywhere: return true
            case .before: return pausedBefore
            case .beforeOrAfter: return pausedBefore || pausedAfter
            }
        }

        /// Lowercased letters only, so "Full-stop" and "fullstop" match.
        static func normalized(_ word: String) -> String {
            String(word.lowercased().filter(\.isLetter))
        }

        static func forLanguage(_ code: String?) -> [Phrase]? {
            guard let code,
                  let base = code.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first
            else { return nil }
            return phrases[String(base)]
        }

        /// Words that make the next one part of the sentence: "a comma".
        static let determiners: Set<String> = [
            "a", "an", "the", "this", "these", "those", "my", "your", "his", "her", "its", "our",
            "their", "every", "each", "another",
            // Hindi "a", as in "यहाँ एक कॉमा लगाओ".
            "एक", "ek",
        ]

        /// Words that can sit between a determiner and a command that's
        /// used as a word: "an Oxford comma", "a complete full stop".
        static let describingWords: Set<String> = [
            "oxford", "serial", "complete", "final", "extra", "missing", "stray", "single",
            "double", "trailing", "next", "last", "first", "second", "little", "big", "small",
            "tiny", "proper", "simple", "quick", "sudden", "abrupt", "whole", "same", "other",
        ]

        // English and Hindi for now. Other languages say these differently
        // ("virgule", "Komma") and some of those words are common content
        // ("point", "Punkt"), so each needs its own careful list.
        private static let phrases: [String: [Phrase]] = [
            "en": english,
            // People who speak Hindi often say the English words, and
            // Whisper writes them in Latin letters or in Devanagari, so
            // both count. A full stop said in Devanagari is the danda.
            "hi": english + [
                Phrase("कॉमा", .mark(",")),
                Phrase("अल्पविराम", .mark(",")),
                Phrase("फुल स्टॉप", .mark("।")),
                Phrase("फ़ुल स्टॉप", .mark("।")),
                Phrase("फुलस्टॉप", .mark("।")),
                Phrase("पूर्ण विराम", .mark("।")),
                Phrase("पूर्णविराम", .mark("।")),
                Phrase("क्वेश्चन मार्क", .mark("?")),
                Phrase("प्रश्नवाचक चिह्न", .mark("?")),
                Phrase("एक्सक्लेमेशन मार्क", .mark("!")),
                Phrase("कोलन", .mark(":"), pause: .before),
                Phrase("सेमीकोलन", .mark(";")),
                Phrase("न्यू लाइन", .lineBreak("\n"), pause: .beforeOrAfter),
                Phrase("नई लाइन", .lineBreak("\n"), pause: .beforeOrAfter),
                Phrase("न्यू पैराग्राफ", .lineBreak("\n\n")),
                Phrase("नया पैराग्राफ", .lineBreak("\n\n")),
            ],
        ]

        private static let english: [Phrase] = [
                Phrase("full stop", .mark(".")),
                Phrase("fullstop", .mark(".")),
                Phrase("period", .mark("."), pause: .before),
                Phrase("comma", .mark(",")),
                Phrase("question mark", .mark("?")),
                Phrase("exclamation mark", .mark("!")),
                Phrase("exclamation point", .mark("!")),
                Phrase("colon", .mark(":"), pause: .before),
                Phrase("semicolon", .mark(";")),
                Phrase("semi colon", .mark(";")),
                Phrase("new line", .lineBreak("\n"), pause: .beforeOrAfter),
                Phrase("newline", .lineBreak("\n"), pause: .beforeOrAfter),
                Phrase("new paragraph", .lineBreak("\n\n")),
                Phrase("quote", .openQuote),
                Phrase("open quote", .openQuote),
                Phrase("open quotes", .openQuote),
                Phrase("begin quote", .openQuote),
                Phrase("start quote", .openQuote),
                Phrase("unquote", .closeQuote),
                Phrase("end quote", .closeQuote),
                Phrase("end quotes", .closeQuote),
                Phrase("close quote", .closeQuote),
                Phrase("close quotes", .closeQuote),
                Phrase("open bracket", .openBracket),
                Phrase("open brackets", .openBracket),
                Phrase("open parenthesis", .openBracket),
                Phrase("open paren", .openBracket),
                Phrase("close bracket", .closeBracket),
                Phrase("close brackets", .closeBracket),
                Phrase("close parenthesis", .closeBracket),
                Phrase("close paren", .closeBracket),
                Phrase("end bracket", .closeBracket),
        ]
    }
}

extension TranscriptToken {
    /// Whether the full stop after this word belongs to it, as in "p.m.",
    /// "e.g.", "U.S." or "etc.".
    var isAbbreviation: Bool {
        guard trailing.hasPrefix("."), !trailing.hasPrefix("..") else { return false }
        return core.contains(".") || Self.abbreviations.contains(core.lowercased())
    }

    /// Common English abbreviations written without inner full stops.
    private static let abbreviations: Set<String> = [
        "etc", "mr", "mrs", "ms", "dr", "st", "jr", "sr", "vs", "inc", "ltd", "co", "corp",
        "approx", "dept", "est", "prof", "ave", "fig", "vol",
    ]

    /// "How" becomes "how", but "I", "I'm" and "NASA" stay as they are.
    mutating func lowercaseFirstLetterIfSentenceCase() {
        guard let first = core.first, first.isUppercase else { return }
        let rest = core.dropFirst()
        if core == "I" || rest.hasPrefix("'") || rest.hasPrefix("’") { return }
        if rest.contains(where: \.isUppercase) { return }
        core = first.lowercased() + rest
    }
}

extension String {
    /// Drops the marks Whisper guessed from the end: ".", ",", "?", "!",
    /// ":", ";" and ellipses. Closing quotes and brackets stay.
    func droppingMarks() -> String {
        var result = self
        while let last = result.last, ".,;:?!…।".contains(last) {
            result.removeLast()
        }
        return result
    }
}
