import Foundation

/// How much tidying a transcript gets before it's pasted.
enum CleanupLevel: String, CaseIterable, Identifiable {
    /// Paste exactly what the speech model heard.
    case off
    /// Take out fillers ("um", "uh") and stumbles ("I- I think").
    case fillers
    /// Fillers, plus words the speaker took back ("at 3, no wait, 4"),
    /// using Apple's on-device model where it's available.
    case fillersAndCorrections

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "Off"
        case .fillers: return "Remove fillers"
        case .fillersAndCorrections: return "Fillers and corrections"
        }
    }
}

/// Takes fillers and stumbles out of a transcript.
///
/// It only ever deletes words, so the result is always the spoken text with
/// pieces taken out: it can't add words or change meaning. It is
/// deliberately cautious. Words that are sometimes real content ("like",
/// "so", "you know") are left alone, and a language without a word list is
/// left untouched.
enum TranscriptCleaner {
    struct Result: Equatable {
        let text: String
        /// Filler words taken out.
        let removedFillers: Int
        /// Repeated words taken out, as in "I- I think".
        let removedRepeats: Int

        var changed: Bool { removedFillers + removedRepeats > 0 }
    }

    /// Cleans `text`, spoken in `language` (Whisper's code, such as "en").
    static func clean(_ text: String, language: String?) -> Result {
        let unchanged = Result(text: text, removedFillers: 0, removedRepeats: 0)
        guard let lexicon = FillerLexicon.forLanguage(language) else { return unchanged }

        let tokens = SpacedTokens(text)
        let (withoutFillers, removedFillers) = removeFillers(tokens, lexicon: lexicon)
        let (withoutRepeats, repeatedWords) = removeRepeats(withoutFillers, lexicon: lexicon)
        let (result, repeatedPhraseWords) = removePhraseRepeats(withoutRepeats, lexicon: lexicon)
        let removedRepeats = repeatedWords + repeatedPhraseWords

        guard removedFillers + removedRepeats > 0 else { return unchanged }
        return Result(
            text: result.text,
            removedFillers: removedFillers,
            removedRepeats: removedRepeats
        )
    }

    // MARK: - Fillers

    private static func removeFillers(_ tokens: SpacedTokens, lexicon: FillerLexicon) -> (SpacedTokens, Int) {
        // A filler inside brackets or quotes is left alone, so they stay
        // balanced. One written in capitals is an abbreviation: "the ER".
        let removed = tokens.tokens.map {
            $0.leading.isEmpty && !$0.isAllCapitals && lexicon.isFiller($0.core)
        }
        return (delete(tokens, where: removed), removed.filter { $0 }.count)
    }

    /// Deletes the tokens marked in `removed`, and mends the punctuation,
    /// capitals and line breaks around each gap.
    private static func delete(_ text: SpacedTokens, where removed: [Bool]) -> SpacedTokens {
        let tokens = text.tokens
        var kept: [TranscriptToken] = []
        var separators: [String] = []
        // The space or line break before the words taken out since the last
        // word kept, so a line break the speaker asked for survives.
        var removedSpace: String?
        var capitalizeNext = false

        for (index, token) in tokens.enumerated() {
            guard removed[index] else {
                var token = token
                if capitalizeNext {
                    token.capitalizeFirstLetter()
                    capitalizeNext = false
                }
                if kept.isEmpty {
                    separators.append(text.separators[0])
                } else {
                    separators.append(text.separators[index].keepingLineBreaks(of: removedSpace))
                }
                removedSpace = nil
                kept.append(token)
                continue
            }
            removedSpace = text.separators[index].keepingLineBreaks(of: removedSpace)

            let startsSentence = kept.last?.endsSentence ?? true
            // Only a capital straight after a full stop that's taken out
            // starts a new sentence: "great, um. Then". In "tomorrow. No
            // wait, Tuesday." the sentence carries on, and the capital is
            // a name's. Scripts without capitals, such as Devanagari,
            // can't show this, so there the full stop decides.
            let nextIndex = ((index + 1)..<tokens.count).first { !removed[$0] }
            let newSentenceFollows = nextIndex.map {
                guard tokens[$0 - 1].endsSentence, let first = tokens[$0].core.first else { return false }
                return first.isUppercase || (first.isLetter && !first.isCased)
            } ?? true
            // Punctuation before a line break belongs to that line: "Dear
            // Sam," stays as it is when the next line starts with "um".
            let afterLineBreak = removedSpace?.contains(where: \.isNewline) == true
            if startsSentence {
                // "Um, so I think" -> "So I think".
                capitalizeNext = true
            } else if afterLineBreak {
                continue
            } else if let ender = token.sentenceEnder, newSentenceFollows, var previous = kept.popLast() {
                // "It was great, um. Then" -> "It was great. Then". Not when
                // the sentence carries on: "Call Mom tomorrow. No wait,
                // today." -> "Call Mom today."
                previous.trailing = previous.trailing.droppingSoftPunctuation() + ender
                kept.append(previous)
                capitalizeNext = true
            } else if !token.trailing.isEmpty, var previous = kept.popLast() {
                // The word sat between commas or dashes:
                // "send it, uh, today" -> "send it today". But a comma that
                // closes a list item or an aside opened by an earlier comma
                // stays: "milk, eggs, um, bread" -> "milk, eggs, bread",
                // "is, like, um, about" -> "is, like, about".
                let closesEarlierComma = previous.trailing == "," && kept.last?.trailing.hasSuffix(",") == true
                if !closesEarlierComma {
                    previous.trailing = previous.trailing.droppingSoftPunctuation()
                }
                kept.append(previous)
            }
        }

        // "Let's go, um" -> "Let's go".
        let endsAfterLineBreak = removedSpace?.contains(where: \.isNewline) == true
        if removed.last == true, !endsAfterLineBreak, var last = kept.popLast() {
            last.trailing = last.trailing.droppingDanglingPunctuation()
            kept.append(last)
        }
        let tail = kept.isEmpty ? "" : text.tail.keepingLineBreaks(of: removedSpace)
        return SpacedTokens(tokens: kept, separators: separators, tail: tail)
    }

    // MARK: - Words the speaker took back

    /// The words of `text` as the correction pass numbers them, from 0.
    static func words(of text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// Deletes the words at `indices` (counted as in `words(of:)`) and mends
    /// the punctuation around them. Nil if the deletions look wrong: a
    /// number out of range, more than half of the words, or all of them.
    static func deleting(words indices: Set<Int>, from text: String) -> String? {
        let spaced = SpacedTokens(text)
        let tokens = spaced.tokens
        guard !indices.isEmpty else { return text }
        guard indices.allSatisfy(tokens.indices.contains),
              indices.count * 2 <= tokens.count,
              indices.count < tokens.count
        else { return nil }
        let removed = tokens.indices.map(indices.contains)
        return delete(spaced, where: removed).text
    }

    // MARK: - Repeats

    private static func removeRepeats(_ text: SpacedTokens, lexicon: FillerLexicon) -> (SpacedTokens, Int) {
        var result: [TranscriptToken] = []
        var separators: [String] = []
        var removed = 0

        for (token, separator) in zip(text.tokens, text.separators) {
            var token = token
            var separator = separator
            // "I-I think" -> "I think".
            if token.leading.isEmpty, let single = lexicon.collapsedHyphenStutter(token.core) {
                token.core = single
                removed += 1
            }
            if let previous = result.last, isStumble(previous, then: token, lexicon: lexicon) {
                result.removeLast()
                let startedSentence = result.last?.endsSentence ?? true
                if startedSentence, previous.core.first?.isUppercase == true {
                    // "We- we should" -> "We should".
                    token.capitalizeFirstLetter()
                }
                token.leading = previous.leading + token.leading
                // The word takes the false start's place, and any line
                // break between them.
                separator = separators.removeLast().keepingLineBreaks(of: separator)
                removed += 1
            }
            result.append(token)
            separators.append(separator)
        }
        return (SpacedTokens(tokens: result, separators: separators, tail: text.tail), removed)
    }

    /// Takes out a phrase of two to four words that's said again straight
    /// away: "we should we should go" -> "we should go", "can you send-
    /// can you send it" -> "can you send it". Each word taken out counts.
    private static func removePhraseRepeats(_ text: SpacedTokens, lexicon: FillerLexicon) -> (SpacedTokens, Int) {
        var tokens = text.tokens
        var separators = text.separators
        var removed = 0
        var index = 0
        while index < tokens.count {
            var collapsed = false
            for length in stride(from: 4, through: 2, by: -1) where index + 2 * length <= tokens.count {
                let first = Array(tokens[index..<(index + length)])
                let second = Array(tokens[(index + length)..<(index + 2 * length)])
                // A line break among them was asked for, so they stay.
                let spaces = separators[(index + 1)..<(index + 2 * length)]
                guard !spaces.contains(where: { $0.contains(where: \.isNewline) }),
                      isPhraseRestart(first, then: second, lexicon: lexicon)
                else { continue }

                var start = second[0]
                let startedSentence = index == 0 || tokens[index - 1].endsSentence
                if startedSentence, first[0].core.first?.isUppercase == true {
                    // "We should we should go" -> "We should go".
                    start.capitalizeFirstLetter()
                }
                start.leading = first[0].leading + start.leading
                tokens[index + length] = start
                let space = separators[index]
                tokens.removeSubrange(index..<(index + length))
                separators.removeSubrange(index..<(index + length))
                separators[index] = space
                removed += length
                collapsed = true
                break
            }
            // After a collapse, look again at the same place, for a phrase
            // said three times.
            if !collapsed { index += 1 }
        }
        return (SpacedTokens(tokens: tokens, separators: separators, tail: text.tail), removed)
    }

    /// Whether the phrase `first` is a false start that `second` repeats
    /// word for word.
    private static func isPhraseRestart(_ first: [TranscriptToken], then second: [TranscriptToken], lexicon: FillerLexicon) -> Bool {
        guard first.count >= 2, first.count == second.count, let last = first.last else { return false }
        for (index, (a, b)) in zip(first, second).enumerated() {
            guard !a.core.isEmpty,
                  a.core.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" }),
                  a.core.lowercased() == b.core.lowercased(),
                  b.leading.isEmpty,
                  index == 0 || a.leading.isEmpty
            else { return false }
            // Punctuation inside either phrase means they aren't one phrase.
            if index < first.count - 1, !(a.trailing.isEmpty && b.trailing.isEmpty) { return false }
        }
        // A dash or an ellipsis after a phrase that's then said again is a
        // restart: "can you send- can you send it".
        if ["-", "–", "—", "...", "…"].contains(last.trailing) {
            return true
        }
        // Without one, phrases are sometimes repeated on purpose ("thank
        // you, thank you", "come on, come on"), so only those that start
        // with a word nobody doubles on purpose ("we should, we should"),
        // or, with no pause at all, of three or more words.
        guard last.trailing.isEmpty || last.trailing == "," else { return false }
        let startsWithStutterWord = lexicon.stutterWords.contains(first[0].core.lowercased())
        return startsWithStutterWord || (last.trailing.isEmpty && first.count >= 3)
    }

    /// Whether `first` is a false start that `second` repeats.
    private static func isStumble(_ first: TranscriptToken, then second: TranscriptToken, lexicon: FillerLexicon) -> Bool {
        guard second.leading.isEmpty,
              !first.core.isEmpty,
              first.core.allSatisfy(\.isLetter),
              first.core.lowercased() == second.core.lowercased()
        else { return false }
        // A dash or an ellipsis after a word that's then said again is a
        // restart in any language: "we- we", "the... the".
        if ["-", "–", "—", "...", "…"].contains(first.trailing) {
            return true
        }
        // Plain or comma-separated repeats are often on purpose ("no, no",
        // "very very", "had had"), so only for words nobody doubles on
        // purpose: "I I", "the, the".
        return (first.trailing.isEmpty || first.trailing == ",")
            && lexicon.stutterWords.contains(first.core.lowercased())
    }
}

// MARK: - Word lists

/// Fillers and stumble-prone words for one language.
struct FillerLexicon {
    /// Words with no meaning of their own, lowercased. Runs of three or more
    /// of the same letter are shortened to two before looking a word up,
    /// so "ummm" matches "umm".
    let fillers: Set<String>
    /// Short words that are never doubled on purpose, so "I I" is a stumble.
    let stutterWords: Set<String>
    /// Phrases that often come with a self-correction, lowercased, words
    /// separated by single spaces. Only a hint that asking the model is
    /// worth it; the model decides.
    let correctionCues: [String]

    /// Whether `text` holds a phrase that often comes with a correction,
    /// such as "no wait" or "I mean", or a lone ", no,".
    func mightHoldCorrection(_ text: String) -> Bool {
        let lowered = text.lowercased()
        if lowered.contains(", no,") || lowered.contains(", no ") { return true }
        let words = lowered
            .split(whereSeparator: \.isWhitespace)
            .map { $0.filter { $0.isLetter || $0 == "'" || $0 == "’" } }
            .filter { !$0.isEmpty }
        let padded = " " + words.joined(separator: " ") + " "
        return correctionCues.contains { padded.contains(" \($0) ") }
    }

    /// The list for a Whisper language code such as "en", or nil if there
    /// isn't one.
    static func forLanguage(_ code: String?) -> FillerLexicon? {
        guard let code,
              let base = code.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first
        else { return nil }
        return lexicons[String(base)]
    }

    func isFiller(_ word: String) -> Bool {
        fillers.contains(Self.normalized(word))
    }

    /// "I-I" or "I-I-I" becomes "I" for a stutter word. "so-so" and
    /// "bye-bye" are left alone.
    func collapsedHyphenStutter(_ word: String) -> String? {
        let parts = word.split(whereSeparator: { "-–—".contains($0) })
        guard parts.count > 1,
              let first = parts.first,
              stutterWords.contains(first.lowercased()),
              parts.allSatisfy({ $0.lowercased() == first.lowercased() })
        else { return nil }
        return String(first)
    }

    private static func normalized(_ word: String) -> String {
        var result = ""
        var run = 0
        var last: Character?
        for character in word.lowercased() {
            run = character == last ? run + 1 : 1
            last = character
            if run <= 2 { result.append(character) }
        }
        return result
    }

    // Words that are real words somewhere are left out of that language's
    // list: "um" means "one" in Portuguese, "er" means "he" in German, and
    // "mm" can be millimetres. "Doubled on purpose" rules out words like
    // "that" ("I knew that that was wrong") and German "die" ("die Frau,
    // die die Zeitung liest").
    private static let lexicons: [String: FillerLexicon] = [
        "en": FillerLexicon(
            fillers: ["um", "umm", "uh", "uhh", "uhm", "er", "erm", "ah", "ahh", "hm", "hmm"],
            stutterWords: ["i", "the", "a", "an", "to", "we", "you", "and", "but", "of"],
            correctionCues: [
                "no wait", "wait no", "sorry", "i mean", "actually", "scratch that",
                "make that", "or rather", "rather", "correction", "let me rephrase", "no no",
            ]
        ),
        "de": FillerLexicon(
            fillers: ["äh", "ähh", "ähm", "öh", "öhm", "hm", "hmm"],
            stutterWords: ["ich", "wir", "und", "ein", "eine"],
            correctionCues: [
                "nein warte", "warte", "sorry", "ich meine", "eigentlich", "besser gesagt",
                "korrektur", "nein nein", "quatsch",
            ]
        ),
        "fr": FillerLexicon(
            fillers: ["euh", "euhh", "euhm", "heu", "hum"],
            stutterWords: ["je", "on", "et", "un", "une"],
            correctionCues: [
                "non attends", "attends", "pardon", "désolé", "je veux dire", "plutôt",
                "en fait", "enfin", "non non",
            ]
        ),
        // Hindi as Whisper writes it: in Devanagari, or in Latin letters
        // for mixed Hindi and English, which it often labels Hindi too, so
        // the English hesitation sounds count. "हम" ("we") and "अब"
        // ("now") are words, so only the drawn-out "हम्म" is a filler.
        "hi": FillerLexicon(
            fillers: [
                "um", "umm", "uh", "uhh", "uhm", "erm", "hm", "hmm",
                "उम", "उम्म", "अम्म", "अं", "हम्म", "ह्म्म",
            ],
            stutterWords: ["मैं", "मैंने", "हम", "i", "the", "a", "to", "and"],
            correctionCues: [
                "नहीं रुको", "रुको", "मेरा मतलब", "मतलब", "सॉरी", "नहीं नहीं",
                "no wait", "sorry", "i mean", "actually", "scratch that", "nahi nahi", "matlab",
            ]
        ),
        "es": FillerLexicon(
            fillers: ["eh", "ehh", "ehm", "em", "mmm"],
            stutterWords: ["yo", "el", "y", "un", "una"],
            correctionCues: [
                "no espera", "espera", "perdón", "perdona", "quiero decir", "digo",
                "mejor dicho", "en realidad", "no no",
            ]
        ),
    ]
}

// MARK: - Tokens

/// A transcript split into tokens, with the whitespace between them kept so
/// that line breaks survive the cleanup.
struct SpacedTokens {
    var tokens: [TranscriptToken]
    /// The whitespace before each token. The first is whatever the text
    /// starts with.
    var separators: [String]
    /// The whitespace after the last token, such as a line break said at
    /// the end.
    var tail: String

    var text: String {
        zip(separators, tokens).map { pair in pair.0 + pair.1.text }.joined() + tail
    }

    init(tokens: [TranscriptToken], separators: [String], tail: String) {
        self.tokens = tokens
        self.separators = separators
        self.tail = tail
    }

    /// Splits `text` on whitespace, as `TranscriptCleaner.words(of:)` does.
    init(_ text: String) {
        var tokens: [TranscriptToken] = []
        var separators: [String] = []
        var space = ""
        var word = ""
        for character in text {
            if character.isWhitespace {
                if !word.isEmpty {
                    tokens.append(TranscriptToken(Substring(word)))
                    word = ""
                }
                space.append(character)
            } else {
                if word.isEmpty {
                    separators.append(space)
                    space = ""
                }
                word.append(character)
            }
        }
        if !word.isEmpty {
            tokens.append(TranscriptToken(Substring(word)))
        }
        self.init(tokens: tokens, separators: separators, tail: space)
    }
}

/// One whitespace-separated piece of a transcript: a word with any
/// punctuation stuck to its front and back.
struct TranscriptToken {
    var leading: String
    var core: String
    var trailing: String

    var text: String { leading + core + trailing }

    init(_ raw: Substring) {
        let characters = Array(raw)
        var start = 0
        var end = characters.count
        while start < end, !characters[start].isWordCharacter { start += 1 }
        while end > start, !characters[end - 1].isWordCharacter { end -= 1 }
        leading = String(characters[..<start])
        core = String(characters[start..<end])
        trailing = String(characters[end...])
    }

    /// Ends with ".", "?", "!" or the Devanagari danda "।", but not an
    /// ellipsis.
    var endsSentence: Bool {
        let end = trailing.trimmingCharacters(in: CharacterSet(charactersIn: "\"'”’)]"))
        if end.hasSuffix("?") || end.hasSuffix("!") || end.hasSuffix("।") { return true }
        return end.hasSuffix(".") && !end.hasSuffix("..")
    }

    /// The sentence-ending mark after this word, if any.
    var sentenceEnder: String? {
        guard endsSentence else { return nil }
        if trailing.contains("?") { return "?" }
        if trailing.contains("!") { return "!" }
        if trailing.contains("।") { return "।" }
        return "."
    }

    /// Two or more letters, all capitals, as in an abbreviation: "ER".
    var isAllCapitals: Bool {
        core.count > 1 && core.allSatisfy(\.isUppercase)
    }

    mutating func capitalizeFirstLetter() {
        guard let first = core.first, first.isLowercase else { return }
        core = first.uppercased() + core.dropFirst()
    }
}

extension Character {
    var isWordCharacter: Bool { isLetter || isNumber }
    /// Whether this is a letter from a script with capitals, unlike
    /// Devanagari.
    var isCased: Bool { isUppercase || isLowercase }
}

extension String {
    /// This whitespace, or `other` if that holds more line breaks. Where
    /// words are taken out, the space left keeps any line break among them.
    func keepingLineBreaks(of other: String?) -> String {
        guard let other else { return self }
        return other.lineBreaks > lineBreaks ? other : self
    }

    private var lineBreaks: Int { filter(\.isNewline).count }

    /// Drops commas, dashes, colons, semicolons and ellipses from the end.
    func droppingSoftPunctuation() -> String {
        var result = self
        while let last = result.last, ",;:-–—….".contains(last) {
            result.removeLast()
        }
        return result
    }

    /// Drops a comma, dash, colon or semicolon left at the very end.
    func droppingDanglingPunctuation() -> String {
        var result = self
        while let last = result.last, ",;:-–—".contains(last) {
            result.removeLast()
        }
        return result
    }
}
