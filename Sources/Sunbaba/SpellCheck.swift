import AppKit

/// Asks macOS's spelling dictionary whether a word is a real word.
enum SpellCheck {
    /// Whether `word` is spelt right in `language` (Whisper's code, such as
    /// "en"), or in the user's languages when nil. In a language macOS has
    /// no spelling dictionary for, every word counts as known, so nothing
    /// is changed without asking.
    @MainActor
    static func isKnownWord(_ word: String, language: String?) -> Bool {
        let checker = NSSpellChecker.shared
        var dictionaryLanguage: String?
        if let code = language?.lowercased() {
            dictionaryLanguage = checker.availableLanguages.first { available in
                let lowered = available.lowercased()
                return lowered == code || lowered.hasPrefix(code + "_") || lowered.hasPrefix(code + "-")
            }
            guard dictionaryLanguage != nil else { return true }
        }
        let misspelt = checker.checkSpelling(
            of: word, startingAt: 0, language: dictionaryLanguage, wrap: false,
            inSpellDocumentWithTag: 0, wordCount: nil
        )
        return misspelt.location == NSNotFound
    }
}
