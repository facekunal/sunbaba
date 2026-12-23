import Foundation

/// The explicit voice commands understood by dictation. Commands are only
/// recognized at the end of a dictation; this keeps ordinary speech that
/// starts with a similar phrase unchanged.
enum ProductivityCommand: Equatable {
    case newParagraph(prefix: String)
    case saveAsNote(text: String)
    case discard
    case appendToLastNote(text: String)

    /// Parses English commands case-insensitively. A trailing sentence mark
    /// or comma is allowed. When a command follows other words, those words must be
    /// separated by whitespace or punctuation; the command itself is never
    /// returned as dictation text.
    static func parse(_ input: String) -> Self? {
        let candidates: [(String, (String) -> Self)] = [
            ("append to last note", { .appendToLastNote(text: $0) }),
            ("append to the last note", { .appendToLastNote(text: $0) }),
            ("save as note", { .saveAsNote(text: $0) }),
            ("save as a note", { .saveAsNote(text: $0) }),
            ("new paragraph", { .newParagraph(prefix: $0) }),
            ("discard", { _ in .discard })
        ]
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let punctuation = CharacterSet(charactersIn: ",.!?;:")
        let comparable = trimmed.trimmingCharacters(in: punctuation)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = comparable.lowercased()
        for (phrase, make) in candidates {
            guard lower == phrase || lower.hasSuffix(phrase) else { continue }
            let start = lower.index(lower.endIndex, offsetBy: -phrase.count)
            if start != lower.startIndex {
                let boundary = lower[lower.index(before: start)]
                guard boundary.isWhitespace || ",.;:!?—".contains(boundary) else { continue }
            }
            var prefix = String(comparable[..<comparable.index(comparable.endIndex, offsetBy: -(phrase.count))])
            prefix = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
            prefix = prefix.trimmingCharacters(in: CharacterSet(charactersIn: ",.;:!?—-"))
            if phrase == "discard", !prefix.isEmpty { return nil }
            return make(prefix.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }
}
