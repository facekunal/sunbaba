import Foundation

/// Finds words that sound like an entry in the personal dictionary but are
/// written differently: "Kunel" for Kunal, "get hub" for GitHub, "Cooper
/// Netties" for Kubernetes.
///
/// Words sound alike here when they have the same consonants once similar
/// ones are grouped (b with p, c with k and s, d with t, m with n) and the
/// vowels are dropped, much as Soundex does. That alone is loose, so a
/// match is only *close*, and changed without asking, when it's also spelt
/// almost the same: one letter off for most entries, two for long ones.
/// A single heard word that's a real word ("rest", "slick") is never
/// close, so it can't become "Rust" or "Slack". Matches that aren't close
/// are only candidates for Apple's model to judge in context.
///
/// Entries shorter than four letters ("git", "PR", "Go") are left out:
/// too many ordinary words sound like them.
struct NearMissMatcher {
    struct Candidate: Equatable, Sendable {
        /// Where the heard words are in the text, in characters, without
        /// punctuation around them or a possessive "'s".
        let range: Range<Int>
        let heard: String
        /// The dictionary entry, as the user writes it.
        let entry: String
        /// Spelt almost like the entry, so it can be changed without
        /// asking the model.
        let isClose: Bool
    }

    private struct Entry {
        let text: String
        let letters: [Character]
        let key: [String]
        let wordCount: Int
    }

    /// Fewest letters an entry needs to be matched loosely.
    static let minimumLetters = 4
    /// Most heard words matched to one entry.
    private static let maximumWords = 4

    private let entries: [Entry]

    var isEmpty: Bool { entries.isEmpty }

    init(words: [String]) {
        var seen: Set<String> = []
        var entries: [Entry] = []
        for word in words {
            let form = DictionaryCorrector.normalizedForm(word)
            let letters = Self.letters(form)
            guard letters.count >= Self.minimumLetters, seen.insert(form.lowercased()).inserted else { continue }
            entries.append(Entry(
                text: form,
                letters: letters,
                key: Self.soundKey(letters),
                wordCount: form.split(separator: " ").count
            ))
        }
        self.entries = entries
    }

    // MARK: - Finding near misses

    /// The near misses in `text`, left to right, none overlapping.
    /// `isKnownWord` says whether a single heard word is a real word,
    /// which keeps it from being changed without the model.
    func candidates(in text: String, isKnownWord: (String) -> Bool) -> [Candidate] {
        guard !entries.isEmpty else { return [] }
        let characters = Array(text)
        let words = Self.words(in: characters)
        var found: [Candidate] = []
        var index = 0
        while index < words.count {
            if let best = bestCandidate(at: index, words: words, characters: characters, isKnownWord: isKnownWord) {
                found.append(best.candidate)
                index += best.wordCount
            } else {
                index += 1
            }
        }
        return found
    }

    /// The best match starting at word `start`: a close one before a loose
    /// one, then the one spelt most like its entry.
    private func bestCandidate(
        at start: Int, words: [Word], characters: [Character], isKnownWord: (String) -> Bool
    ) -> (candidate: Candidate, wordCount: Int)? {
        var best: (candidate: Candidate, wordCount: Int, distance: Int)?
        for count in 1...Self.maximumWords where start + count <= words.count {
            let span = words[start..<(start + count)]
            // A pause, a mark or a bracket inside means the words weren't
            // said as one name.
            if count > 1, words[start + count - 2].hasTrailing || span.last!.hasLeading {
                break
            }
            let range = span.first!.core.lowerBound..<span.last!.matchEnd
            guard !range.isEmpty else { continue }
            let heard = String(characters[range])
            let heardLetters = Self.letters(heard)
            guard !heardLetters.isEmpty else { continue }
            let heardKey = Self.soundKey(heardLetters)

            for entry in entries where count <= entry.wordCount + 2 {
                // Already written right, or left alone on purpose by the
                // exact matching ("github.com").
                if heard.lowercased() == entry.text.lowercased() { continue }
                // Names are heard from their first sound: "a rest" isn't
                // "Rust", but "Cooper" can start "Kubernetes".
                guard Self.firstSound(heardLetters) == Self.firstSound(entry.letters) else { continue }
                let distance: Int
                if heardLetters == entry.letters {
                    distance = 0
                } else {
                    guard heardKey == entry.key else { continue }
                    distance = Self.editDistance(heardLetters, entry.letters)
                }
                let isClose = distance <= Self.closeLimit(for: entry.letters.count)
                    && (count > 1 || distance == 0 || !isKnownWord(heard))
                let isLoose = distance <= max(2, entry.letters.count * 3 / 5)
                guard isClose || isLoose else { continue }

                let candidate = Candidate(range: range, heard: heard, entry: entry.text, isClose: isClose)
                if let current = best {
                    let better = (isClose && !current.candidate.isClose)
                        || (isClose == current.candidate.isClose && distance < current.distance)
                    if !better { continue }
                }
                best = (candidate, count, distance)
            }
        }
        return best.map { ($0.candidate, $0.wordCount) }
    }

    /// Letters that may differ for a match to be close.
    private static func closeLimit(for letterCount: Int) -> Int {
        if letterCount >= 9 { return 2 }
        if letterCount >= 5 { return 1 }
        return 0
    }

    // MARK: - Changing the text

    /// `text` with each candidate's words replaced by its entry. The
    /// candidates must not overlap.
    static func apply(_ candidates: [Candidate], to text: String) -> String {
        guard !candidates.isEmpty else { return text }
        let characters = Array(text)
        var output = ""
        var position = 0
        for candidate in candidates.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            guard candidate.range.lowerBound >= position, candidate.range.upperBound <= characters.count else { continue }
            output += String(characters[position..<candidate.range.lowerBound])
            output += candidate.entry
            position = candidate.range.upperBound
        }
        output += String(characters[position...])
        return output
    }

    // MARK: - Words

    /// One run of characters between spaces.
    private struct Word {
        /// The word without punctuation around it.
        let core: Range<Int>
        /// Where a match may end: the core without a possessive "'s".
        let matchEnd: Int
        /// Punctuation before the core, such as a bracket or quote.
        let hasLeading: Bool
        /// Punctuation after the core, such as a comma or full stop.
        let hasTrailing: Bool
    }

    private static func words(in characters: [Character]) -> [Word] {
        var words: [Word] = []
        var index = 0
        while index < characters.count {
            guard !characters[index].isWhitespace else {
                index += 1
                continue
            }
            let start = index
            while index < characters.count, !characters[index].isWhitespace { index += 1 }
            var coreStart = start
            var coreEnd = index
            while coreStart < coreEnd, !characters[coreStart].isWordCharacter { coreStart += 1 }
            while coreEnd > coreStart, !characters[coreEnd - 1].isWordCharacter { coreEnd -= 1 }
            var matchEnd = coreEnd
            if coreEnd - coreStart > 2,
               characters[coreEnd - 2] == "'" || characters[coreEnd - 2] == "’",
               characters[coreEnd - 1].lowercased() == "s" {
                matchEnd = coreEnd - 2
            }
            words.append(Word(
                core: coreStart..<coreEnd,
                matchEnd: matchEnd,
                hasLeading: coreStart > start,
                hasTrailing: coreEnd < index || matchEnd < coreEnd
            ))
        }
        return words
    }

    // MARK: - Spelling and sound

    /// Lowercased letters and digits, without accents: "Node.js" is
    /// "nodejs", "Zoë" is "zoe".
    static func letters(_ text: String) -> [Character] {
        Array(text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .lowercased()
            .filter(\.isWordCharacter))
    }

    /// The consonant sounds of `letters`: similar consonants share a code,
    /// vowels and "h", "w", "y" are dropped, and repeats are merged.
    static func soundKey(_ letters: [Character]) -> [String] {
        var key: [String] = []
        for letter in letters {
            guard let code = soundCode(letter) else { continue }
            if key.last != code { key.append(code) }
        }
        return key
    }

    /// The sound code of the first letter, with all vowels alike.
    private static func firstSound(_ letters: [Character]) -> String {
        guard let first = letters.first else { return "" }
        return soundCode(first) ?? "vowel"
    }

    private static func soundCode(_ letter: Character) -> String? {
        switch letter {
        case "a", "e", "i", "o", "u", "y", "h", "w": return nil
        case "b", "f", "p", "v": return "1"
        case "c", "g", "j", "k", "q", "s", "x", "z": return "2"
        case "d", "t": return "3"
        case "l": return "4"
        case "m", "n": return "5"
        case "r": return "6"
        default: return "#" + String(letter)
        }
    }

    /// How many letters to add, remove or change to turn `a` into `b`.
    static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        guard !a.isEmpty else { return b.count }
        guard !b.isEmpty else { return a.count }
        var previous = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var current = [i + 1]
            for (j, y) in b.enumerated() {
                current.append(min(previous[j + 1] + 1, current[j] + 1, previous[j] + (x == y ? 0 : 1)))
            }
            previous = current
        }
        return previous[b.count]
    }
}
