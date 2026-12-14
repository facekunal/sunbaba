import Foundation

/// The part of Clean up speech that needs no model: fillers and stumbles
/// come out, then spoken punctuation becomes marks. The correction pass
/// (Apple's model) runs after this when it's turned on, and the personal
/// dictionary runs last.
///
/// The app and the text eval (`Evals/text`) both call this, so the eval
/// scores the same steps, in the same order, as what gets pasted.
enum CleanupSteps {
    struct Result: Equatable {
        /// The text after both steps.
        let text: String
        let cleaned: TranscriptCleaner.Result
        let punctuated: SpokenPunctuation.Result
    }

    /// Runs both steps on `text`, spoken in `language` (Whisper's code,
    /// such as "en").
    static func apply(_ text: String, language: String?) -> Result {
        let cleaned = TranscriptCleaner.clean(text, language: language)
        // Fillers come out first, so "um, comma" leaves just the comma.
        let punctuated = SpokenPunctuation.apply(cleaned.text, language: language)
        return Result(text: punctuated.text, cleaned: cleaned, punctuated: punctuated)
    }
}
