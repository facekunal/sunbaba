import Foundation

/// Scores for the audio eval: how far a transcript is from what was said.
enum EvalScoring {
    /// Errors against a reference, counted in words.
    struct WordErrors: Equatable {
        /// Words swapped, dropped and added.
        var errors = 0
        /// Words in the reference.
        var referenceWords = 0

        /// Errors per reference word, or nil with no reference words.
        var rate: Double? {
            referenceWords == 0 ? nil : Double(errors) / Double(referenceWords)
        }

        static func + (a: WordErrors, b: WordErrors) -> WordErrors {
            WordErrors(errors: a.errors + b.errors, referenceWords: a.referenceWords + b.referenceWords)
        }
    }

    /// Word errors in `hypothesis` against `reference`: the fewest words
    /// to swap, drop or add to turn one into the other. Case and
    /// punctuation are ignored, so this measures the words; whether the
    /// marks and capitals came out right is `isExact`.
    static func wordErrors(_ hypothesis: String, reference: String) -> WordErrors {
        let said = words(reference)
        let heard = words(hypothesis)
        return WordErrors(errors: editDistance(said, heard), referenceWords: said.count)
    }

    /// Whether `output` is exactly the reference, apart from spaces and
    /// line breaks at the ends.
    static func isExact(_ output: String, reference: String) -> Bool {
        output.trimmingCharacters(in: .whitespacesAndNewlines)
            == reference.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Lowercased words, with punctuation taken as a break between words.
    /// Apostrophes stay inside words ("don't"), and letters with marks,
    /// such as Hindi's vowel signs, stay whole.
    static func words(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        for character in text.lowercased() {
            if character.isLetter || character.isNumber || character == "'" || character == "’" {
                current.append(character == "’" ? "'" : character)
            } else if !current.isEmpty {
                result.append(current)
                current = ""
            }
        }
        if !current.isEmpty { result.append(current) }
        return result.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }.filter { !$0.isEmpty }
    }

    /// Levenshtein distance in words.
    static func editDistance(_ a: [String], _ b: [String]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = Array(repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let substitution = previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)
                current[j] = min(substitution, previous[j] + 1, current[j - 1] + 1)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    /// Dictionary words in the reference, and how many of them the output
    /// has written exactly as in the dictionary.
    struct DictionaryHits: Equatable {
        var expected = 0
        var right = 0

        static func + (a: DictionaryHits, b: DictionaryHits) -> DictionaryHits {
            DictionaryHits(expected: a.expected + b.expected, right: a.right + b.right)
        }
    }

    static func dictionaryHits(_ output: String, reference: String, entries: [String]) -> DictionaryHits {
        var hits = DictionaryHits()
        for entry in entries {
            let wanted = occurrences(of: entry, in: reference)
            guard wanted > 0 else { continue }
            hits.expected += wanted
            hits.right += min(wanted, occurrences(of: entry, in: output))
        }
        return hits
    }

    /// How often `entry` appears in `text` exactly, with no letter or
    /// digit right before or after it.
    static func occurrences(of entry: String, in text: String) -> Int {
        let entry = DictionaryCorrector.normalizedForm(entry)
        guard !entry.isEmpty else { return 0 }
        let characters = Array(text)
        let wanted = Array(entry)
        guard wanted.count <= characters.count else { return 0 }
        var count = 0
        var index = 0
        while index + wanted.count <= characters.count {
            if Array(characters[index..<(index + wanted.count)]) == wanted,
               index == 0 || !isWordCharacter(characters[index - 1]),
               index + wanted.count == characters.count || !isWordCharacter(characters[index + wanted.count]) {
                count += 1
                index += wanted.count
            } else {
                index += 1
            }
        }
        return count
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }

    /// How a step's answers went, most common first, such as "2 unavailable"
    /// or "1 corrected, 1 timed out". The reason after a colon is left off,
    /// so "unavailable: Apple Intelligence is off" counts as "unavailable".
    static func outcomeCounts(_ outcomes: [String]) -> String {
        var counts: [String: Int] = [:]
        for outcome in outcomes {
            let kind = outcome.split(separator: ":", maxSplits: 1).first.map(String.init) ?? outcome
            counts[kind, default: 0] += 1
        }
        return counts
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map { "\($0.value) \($0.key)" }
            .joined(separator: ", ")
    }

    /// Whether an outcome means the model never ran, so it has no time.
    static func isUnavailable(_ outcome: String?) -> Bool {
        outcome?.hasPrefix("unavailable") == true
    }

    /// The reasons given for "unavailable: …" outcomes, each once.
    static func unavailableReasons(_ outcomes: [String]) -> [String] {
        var reasons: [String] = []
        for outcome in outcomes where outcome.hasPrefix("unavailable: ") {
            let reason = String(outcome.dropFirst("unavailable: ".count))
            if !reasons.contains(reason) { reasons.append(reason) }
        }
        return reasons
    }

    /// The value `fraction` of the way up `values` (0.5 for the median),
    /// or nil for none.
    static func percentile(_ values: [Double], _ fraction: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let position = Int((Double(sorted.count - 1) * fraction).rounded())
        return sorted[min(max(position, 0), sorted.count - 1)]
    }

    static func milliseconds(_ duration: Duration) -> Double {
        let (seconds, attoseconds) = duration.components
        return Double(seconds) * 1000 + Double(attoseconds) / 1e15
    }
}

/// A plain-text table with columns lined up, for the eval's output.
struct TextTable {
    let headers: [String]
    /// Columns that line up on the right, such as numbers.
    var rightAligned: Set<Int> = []
    private(set) var rows: [[String]] = []

    init(_ headers: [String], rightAligned: Set<Int> = []) {
        self.headers = headers
        self.rightAligned = rightAligned
    }

    mutating func add(_ row: [String]) {
        rows.append(row)
    }

    var text: String {
        let all = [headers] + rows
        let widths = headers.indices.map { column in
            all.map { $0.indices.contains(column) ? $0[column].count : 0 }.max() ?? 0
        }
        return all.map { row in
            headers.indices.map { column in
                let cell = row.indices.contains(column) ? row[column] : ""
                let padding = String(repeating: " ", count: widths[column] - cell.count)
                return rightAligned.contains(column) ? padding + cell : cell + padding
            }
            .joined(separator: "  ")
            .replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        }
        .joined(separator: "\n")
    }

    /// "12.5%", or "-" for nil.
    static func percent(_ value: Double?) -> String {
        guard let value else { return "-" }
        return String(format: "%.1f%%", value * 100)
    }

    /// "812", or "-" for nil.
    static func milliseconds(_ value: Double?) -> String {
        guard let value else { return "-" }
        return String(format: "%.0f", value)
    }
}
