import Foundation

// Polishing the last pasted dictation with a shortcut. These parts are free
// of AppKit so they can be tested on their own.

/// The last dictation Sunbaba pasted, so the polish shortcut knows what to
/// replace. Held in memory only: never written to disk or logged.
struct PasteRecord: Equatable {
    /// Tells this paste from later ones.
    let serial: Int
    /// Exactly what was pasted, a trailing line break included.
    let text: String
    /// The app it was pasted into.
    let processID: pid_t?
    let pastedAt: Date
    /// The transcript's language (Whisper's code), if known.
    let language: String?
    /// The History entry, and note, it came from.
    let noteID: UUID?
    /// Set once it has been polished; it isn't polished again.
    var isPolished = false
    /// Set when the user moves on: a key press, a click or another app in
    /// front. After that the text may not be where it was.
    var hasMovedOn = false

    /// How many characters to select back from the cursor.
    var characterCount: Int { text.count }
}

/// The dictation a paste came from, for `PasteRecord`.
struct PastedDictation: Equatable {
    /// Its History entry and note id, if it was kept.
    let noteID: UUID?
    /// Whisper's code for its language, if known.
    let language: String?
}

/// Why the polish shortcut does nothing, as the pill says it.
enum PolishRefusal: Equatable {
    case nothingToPolish
    case stillTranscribing
    case alreadyPolished
    case movedOn
    case tooLong
    case needsAccessibility
    case unsupportedLanguage
    case unavailable(String)

    var message: String {
        switch self {
        case .nothingToPolish: return "Nothing to polish"
        case .stillTranscribing: return "Still transcribing. Try again."
        case .alreadyPolished: return "Already polished"
        case .movedOn: return "Can't polish: you've moved on"
        case .tooLong: return "Too long"
        case .needsAccessibility: return "Polishing needs Accessibility"
        case .unsupportedLanguage: return "Can't polish this language"
        case .unavailable(let reason): return reason
        }
    }

    /// The longest text that is polished.
    static let characterLimit = 2_000

    /// The first reason not to polish `record`, or nil to go ahead. Checked
    /// in this order, so the message names what the user can act on first.
    static func check(
        record: PasteRecord?,
        isBusy: Bool,
        hasAccessibility: Bool,
        unavailableReason: String?,
        supportsLanguage: (String) -> Bool
    ) -> PolishRefusal? {
        if isBusy { return .stillTranscribing }
        guard let record, !PolishText(record.text).core.isEmpty else { return .nothingToPolish }
        if record.isPolished { return .alreadyPolished }
        if record.hasMovedOn { return .movedOn }
        if record.characterCount > characterLimit { return .tooLong }
        if !hasAccessibility { return .needsAccessibility }
        if let unavailableReason { return .unavailable(unavailableReason) }
        if let language = record.language, !supportsLanguage(language) { return .unsupportedLanguage }
        return nil
    }
}

/// Text split into the part the model sees and the whitespace around it,
/// which is put back unchanged.
struct PolishText: Equatable {
    let leading: String
    let core: String
    let trailing: String

    init(_ text: String) {
        let start = text.firstIndex { !$0.isWhitespace } ?? text.endIndex
        let end = text.lastIndex { !$0.isWhitespace }.map { text.index(after: $0) } ?? start
        leading = String(text[..<start])
        core = String(text[start..<max(start, end)])
        trailing = String(text[max(start, end)...])
    }

    /// The polished core with the original whitespace around it.
    func rebuilt(with polished: String) -> String {
        leading + polished.trimmingCharacters(in: .whitespacesAndNewlines) + trailing
    }
}

/// Checks on the model's answer. Any that fails keeps the original.
enum PolishCheck {
    /// The least character-pair overlap with the original, from 0 to 1.
    static let minimumSimilarity = 0.6

    /// Whether `polished` is a plausible polish of `original` (both without
    /// the whitespace around them). `keeping` is the personal dictionary.
    static func accepts(original: String, polished: String, keeping words: [String]) -> Bool {
        hasPlausibleLength(original: original, polished: polished)
            && similarity(original, polished) >= minimumSimilarity
            && keepsDictionaryWords(words, from: original, in: polished)
    }

    /// Not empty, and not far shorter or longer. Short text is let through
    /// unless it's empty or wildly longer, since fixing one word changes
    /// its length a lot.
    static func hasPlausibleLength(original: String, polished: String) -> Bool {
        let trimmed = polished.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let old = Double(original.count)
        let new = Double(trimmed.count)
        if original.count < 40 {
            return new <= 3 * old + 20
        }
        return new >= 0.5 * old && new <= 1.5 * old
    }

    /// The Dice coefficient of the two texts' character pairs, lowercased
    /// and without punctuation. Characters rather than words, because
    /// Chinese and Japanese aren't split by spaces.
    static func similarity(_ a: String, _ b: String) -> Double {
        let left = bigrams(of: a)
        let right = bigrams(of: b)
        let total = left.values.reduce(0, +) + right.values.reduce(0, +)
        guard total > 0 else { return normalized(a) == normalized(b) ? 1 : 0 }
        var shared = 0
        for (pair, count) in left {
            shared += min(count, right[pair] ?? 0)
        }
        return Double(2 * shared) / Double(total)
    }

    /// Every dictionary entry found in the original is in the answer too,
    /// spelled the same way.
    static func keepsDictionaryWords(_ words: [String], from original: String, in polished: String) -> Bool {
        words.allSatisfy { word in
            word.isEmpty || !original.contains(word) || polished.contains(word)
        }
    }

    /// Lowercased, punctuation and symbols dropped, runs of whitespace
    /// made one space.
    static func normalized(_ text: String) -> String {
        var result = ""
        var lastWasSpace = true
        for character in text.lowercased() {
            if character.isWhitespace {
                if !lastWasSpace { result.append(" ") }
                lastWasSpace = true
            } else if character.isPunctuation || character.isSymbol {
                continue
            } else {
                result.append(character)
                lastWasSpace = false
            }
        }
        if result.hasSuffix(" ") { result.removeLast() }
        return result
    }

    private static func bigrams(of text: String) -> [String: Int] {
        let characters = Array(normalized(text))
        guard characters.count >= 2 else {
            return characters.isEmpty ? [:] : [String(characters): 1]
        }
        var pairs: [String: Int] = [:]
        for index in 0..<(characters.count - 1) {
            pairs[String(characters[index...index + 1]), default: 0] += 1
        }
        return pairs
    }
}

/// How long the model gets to polish.
enum PolishBudget {
    private enum DefaultsKey {
        /// The base time limit in milliseconds, for tuning.
        static let base = "polish.budgetMilliseconds"
    }

    /// 3 s, or the base saved in `defaults`, plus 1 s for every whole 400
    /// characters: 3 s for 200, 4 s for 600, 8 s for 2,000.
    static func timeLimit(characters: Int, defaults: UserDefaults = .standard) -> Duration {
        let saved = defaults.integer(forKey: DefaultsKey.base)
        let base = saved > 0 ? saved : 3_000
        let extra = max(0, characters) / 400 * 1_000
        return .milliseconds(base + extra)
    }
}
