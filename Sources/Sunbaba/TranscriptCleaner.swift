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

        let tokens = text.split(whereSeparator: \.isWhitespace).map(TranscriptToken.init)
        let (withoutFillers, removedFillers) = removeFillers(tokens, lexicon: lexicon)
        let (result, removedRepeats) = removeRepeats(withoutFillers, lexicon: lexicon)

        guard removedFillers + removedRepeats > 0 else { return unchanged }
        return Result(
            text: result.map(\.text).joined(separator: " "),
            removedFillers: removedFillers,
            removedRepeats: removedRepeats
        )
    }

    // MARK: - Fillers

    private static func removeFillers(_ tokens: [TranscriptToken], lexicon: FillerLexicon) -> ([TranscriptToken], Int) {
        // A filler inside brackets or quotes is left alone, so they stay
        // balanced.
        let removed = tokens.map { $0.leading.isEmpty && lexicon.isFiller($0.core) }
        return (delete(tokens, where: removed), removed.filter { $0 }.count)
    }

    /// Deletes the tokens marked in `removed`, and mends the punctuation and
    /// capitals around each gap.
    private static func delete(_ tokens: [TranscriptToken], where removed: [Bool]) -> [TranscriptToken] {
        var kept: [TranscriptToken] = []
        var capitalizeNext = false

        for (index, token) in tokens.enumerated() {
            guard removed[index] else {
                var token = token
                if capitalizeNext {
                    token.capitalizeFirstLetter()
                    capitalizeNext = false
                }
                kept.append(token)
                continue
            }

            let startsSentence = kept.last?.endsSentence ?? true
            let next = tokens[(index + 1)...].indices.first { !removed[$0] }.map { tokens[$0] }
            let newSentenceFollows = next.map { $0.core.first?.isUppercase == true } ?? true
            if startsSentence {
                // "Um, so I think" -> "So I think".
                capitalizeNext = true
            } else if let ender = token.sentenceEnder, newSentenceFollows, var previous = kept.popLast() {
                // "It was great, um. Then" -> "It was great. Then". Not when
                // the sentence carries on: "Call Mom tomorrow. No wait,
                // today." -> "Call Mom today."
                previous.trailing = previous.trailing.droppingSoftPunctuation() + ender
                kept.append(previous)
                capitalizeNext = true
            } else if !token.trailing.isEmpty, var previous = kept.popLast() {
                // The word sat between commas or dashes:
                // "send it, uh, today" -> "send it today".
                previous.trailing = previous.trailing.droppingSoftPunctuation()
                kept.append(previous)
            }
        }

        // "Let's go, um" -> "Let's go".
        if removed.last == true, var last = kept.popLast() {
            last.trailing = last.trailing.droppingDanglingPunctuation()
            kept.append(last)
        }
        return kept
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
        let tokens = text.split(whereSeparator: \.isWhitespace).map(TranscriptToken.init)
        guard !indices.isEmpty else { return text }
        guard indices.allSatisfy(tokens.indices.contains),
              indices.count * 2 <= tokens.count,
              indices.count < tokens.count
        else { return nil }
        let removed = tokens.indices.map(indices.contains)
        return delete(tokens, where: removed).map(\.text).joined(separator: " ")
    }

    // MARK: - Repeats

    private static func removeRepeats(_ tokens: [TranscriptToken], lexicon: FillerLexicon) -> ([TranscriptToken], Int) {
        var result: [TranscriptToken] = []
        var removed = 0

        for token in tokens {
            var token = token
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
                removed += 1
            }
            result.append(token)
        }
        return (result, removed)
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

    /// Ends with ".", "?" or "!", but not an ellipsis.
    var endsSentence: Bool {
        let end = trailing.trimmingCharacters(in: CharacterSet(charactersIn: "\"'”’)]"))
        if end.hasSuffix("?") || end.hasSuffix("!") { return true }
        return end.hasSuffix(".") && !end.hasSuffix("..")
    }

    /// The sentence-ending mark after this word, if any.
    var sentenceEnder: String? {
        guard endsSentence else { return nil }
        if trailing.contains("?") { return "?" }
        if trailing.contains("!") { return "!" }
        return "."
    }

    mutating func capitalizeFirstLetter() {
        guard let first = core.first, first.isLowercase else { return }
        core = first.uppercased() + core.dropFirst()
    }
}

extension Character {
    var isWordCharacter: Bool { isLetter || isNumber }
}

extension String {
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
