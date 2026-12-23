import Foundation

/// One saved note: what the speaker said, and the text Sunbaba pasted.
///
/// The raw transcript is exactly what the speech model heard and is never
/// rewritten. Cleanup, the dictionary and later edits change `cleanedText`
/// only, and every edit is also kept in the note's history, so a note can
/// always be read back as it was spoken.
struct Note: Identifiable, Equatable, Codable {
    var id: UUID
    var createdAt: Date
    var updatedAt: Date
    /// What the speech model heard. Written once, never updated.
    var rawTranscript: String
    /// The text after cleanup, the dictionary and any edits.
    var cleanedText: String
    /// The app in front when the note was dictated, if it was known.
    var sourceApplication: String?

    init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        updatedAt: Date? = nil,
        rawTranscript: String,
        cleanedText: String? = nil,
        sourceApplication: String? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.rawTranscript = rawTranscript
        self.cleanedText = cleanedText ?? rawTranscript
        self.sourceApplication = sourceApplication
    }

    /// The first line of the note, for the list.
    var title: String {
        for line in cleanedText.split(separator: "\n", omittingEmptySubsequences: true) {
            let trimmed = String(line).trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            guard trimmed.count > Self.titleLength else { return trimmed }
            return String(trimmed.prefix(Self.titleLength)) + "…"
        }
        return "Empty note"
    }

    /// True when cleanup or an edit changed the text from what was said.
    /// A note typed by hand was never said.
    var wasCleaned: Bool {
        !rawTranscript.isEmpty && cleanedText != rawTranscript
    }

    private static let titleLength = 80
}

/// One saved version of a note's text. The raw transcript is never one of
/// these: it stays in `Note.rawTranscript` and is not rewritten.
struct NoteEdit: Identifiable, Equatable, Codable {
    var id: UUID
    var noteID: UUID
    var createdAt: Date
    var text: String

    init(id: UUID = UUID(), noteID: UUID, createdAt: Date = Date(), text: String) {
        self.id = id
        self.noteID = noteID
        self.createdAt = createdAt
        self.text = text
    }
}
