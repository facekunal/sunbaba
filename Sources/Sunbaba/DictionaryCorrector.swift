import Foundation

/// Pastes the user's own words the way they write them. With `git` and
/// `GitHub` in the personal dictionary, "Git fetch origin on github"
/// becomes "git fetch origin on GitHub".
///
/// Each entry matches whatever its case in the text, but only as a whole
/// word: `git` leaves "digit", "GitHub", "git-flow", "src/git" and
/// "git.io" alone. The longest entry wins, so `Visual Studio Code` beats
/// `code`, and `Node.js` beats `Node`. A plural "s" or a possessive "'s"
/// right after an entry stays as it was ("PRs", "Kunal's").
///
/// It only fixes the case of words the text already has. Words Whisper
/// mishears ("Cooper Netties" for Kubernetes) are left for later steps.
/// It runs last, after the cleanup and the correction pass, so the user's
/// form is what's pasted, even at the start of a sentence.
struct DictionaryCorrector {
    struct Result: Equatable {
        let text: String
        /// Words or phrases whose case or spelling changed.
        let replaced: Int
    }

    /// One entry, split into characters.
    private struct Entry {
        let characters: [Character]
        /// Each character lowercased, for matching.
        let lowered: [String]
    }

    /// Entries keyed by their first character lowercased, longest first.
    private let entries: [String: [Entry]]

    var isEmpty: Bool { entries.isEmpty }

    /// `words` as the user writes them. Blank ones are skipped, and of two
    /// that differ only in case, the first wins.
    init(words: [String]) {
        var seen: Set<String> = []
        var byFirst: [String: [Entry]] = [:]
        for word in words {
            let form = Self.normalizedForm(word)
            guard let first = form.first,
                  form.contains(where: \.isWordCharacter),
                  seen.insert(form.lowercased()).inserted
            else { continue }
            let characters = Array(form)
            let entry = Entry(characters: characters, lowered: characters.map { $0.lowercased() })
            byFirst[first.lowercased(), default: []].append(entry)
        }
        entries = byFirst.mapValues { bucket in
            bucket.sorted { $0.characters.count > $1.characters.count }
        }
    }

    /// `word` with runs of spaces made single and the ends trimmed, the
    /// way it's stored and matched.
    static func normalizedForm(_ word: String) -> String {
        word.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    func apply(_ text: String) -> Result {
        guard !entries.isEmpty else { return Result(text: text, replaced: 0) }
        let characters = Array(text)
        let lowered = characters.map { $0.lowercased() }

        var output = ""
        var replaced = 0
        var index = 0
        while index < characters.count {
            if Self.startsWord(at: index, in: characters),
               let candidates = entries[lowered[index]],
               let match = firstMatch(candidates, at: index, characters: characters, lowered: lowered) {
                if match.written != String(characters[index..<match.end]) {
                    replaced += 1
                }
                output += match.written
                index = match.end
            } else {
                output.append(characters[index])
                index += 1
            }
        }
        return replaced == 0 ? Result(text: text, replaced: 0) : Result(text: output, replaced: replaced)
    }

    // MARK: - Matching

    /// The longest of `candidates` that matches at `start` as a whole
    /// word: where it ends in the text, and the entry written out with
    /// the text's own spaces and line breaks between its words.
    private func firstMatch(
        _ candidates: [Entry], at start: Int, characters: [Character], lowered: [String]
    ) -> (end: Int, written: String)? {
        for entry in candidates {
            guard let found = Self.match(entry, at: start, characters: characters, lowered: lowered)
            else { continue }
            if Self.endsWord(at: found.end, in: characters, lowered: lowered) {
                return found
            }
            // A plural: "PRs", "iPhones". The "s" stays as it was.
            if entry.characters.last?.isLetter == true,
               found.end < characters.count, lowered[found.end] == "s",
               Self.endsWord(at: found.end + 1, in: characters, lowered: lowered) {
                return found
            }
        }
        return nil
    }

    private static func match(
        _ entry: Entry, at start: Int, characters: [Character], lowered: [String]
    ) -> (end: Int, written: String)? {
        var position = start
        var written = ""
        for (offset, character) in entry.characters.enumerated() {
            if character == " " {
                // Any run of spaces or line breaks between the words.
                guard position < characters.count, characters[position].isWhitespace else { return nil }
                while position < characters.count, characters[position].isWhitespace {
                    written.append(characters[position])
                    position += 1
                }
            } else {
                guard position < characters.count, lowered[position] == entry.lowered[offset] else { return nil }
                written.append(character)
                position += 1
            }
        }
        return (position, written)
    }

    /// Characters that join two words into one when they sit between
    /// letters or digits: "git.io", "src/git", "kunal@", "snake_case",
    /// "don't", "git-flow".
    private static let joiners: Set<Character> = [".", "/", "\\", "@", "_", "'", "’", "-"]

    /// Whether a word can start at `index`: the character before isn't a
    /// letter or digit, or a joiner that follows one.
    private static func startsWord(at index: Int, in characters: [Character]) -> Bool {
        guard index > 0 else { return true }
        let before = characters[index - 1]
        if before.isWordCharacter { return false }
        if joiners.contains(before), index > 1, characters[index - 2].isWordCharacter { return false }
        return true
    }

    /// Whether a word can end at `index`: the next character isn't a
    /// letter or digit, or a joiner that leads to one. A possessive "'s"
    /// is fine.
    private static func endsWord(at index: Int, in characters: [Character], lowered: [String]) -> Bool {
        guard index < characters.count else { return true }
        let after = characters[index]
        if after.isWordCharacter { return false }
        guard joiners.contains(after), index + 1 < characters.count, characters[index + 1].isWordCharacter else {
            return true
        }
        // "Kunal's", but not "don't".
        let isPossessive = (after == "'" || after == "’")
            && lowered[index + 1] == "s"
            && (index + 2 == characters.count || !characters[index + 2].isWordCharacter)
        return isPossessive
    }
}
