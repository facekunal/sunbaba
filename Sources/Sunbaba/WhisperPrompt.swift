import Foundation

/// The line of dictionary words Whisper reads before decoding, such as
/// "Sunbaba, Kubernetes, GitHub.", which makes it more likely to hear and
/// spell those words.
///
/// Whisper keeps at most about 110 prompt tokens and drops the start of a
/// longer prompt, so the line is cut to a budget here instead, keeping the
/// words nearest the top of the list.
enum WhisperPrompt {
    /// Most tokens the line may take.
    static let tokenBudget = 100

    /// `words` as one line, in list order, for as many words as fit in
    /// `budget` by `count`. Nil if there are no words or none fit.
    static func line(for words: [String], budget: Int = tokenBudget, count: (String) -> Int) -> String? {
        var chosen: [String] = []
        var seen: Set<String> = []
        var line: String?
        for word in words {
            let form = DictionaryCorrector.normalizedForm(word)
            guard form.contains(where: \.isWordCharacter), seen.insert(form.lowercased()).inserted else { continue }
            let candidate = (chosen + [form]).joined(separator: ", ") + "."
            guard count(candidate) <= budget else { break }
            chosen.append(form)
            line = candidate
        }
        return line
    }
}
