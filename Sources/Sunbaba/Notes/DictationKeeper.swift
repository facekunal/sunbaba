import Foundation

/// Decides where a finished dictation goes: History on its own, Notes only
/// when asked. It also remembers the last one, in memory, so the shortcut can
/// save it even with History off.
struct DictationKeeper {
    enum SaveResult: Equatable {
        case saved
        case alreadySaved
        case nothingToSave
    }

    private(set) var last: Note?

    /// Keeps the dictation in memory only, so it can be pasted again even
    /// without the database.
    mutating func remember(_ dictation: Note) {
        last = dictation
    }

    /// The last dictation. After a relaunch that's the newest one in
    /// History, unless History is off.
    func lastDictation(in store: NotesStore?, keepsHistory: Bool) throws -> Note? {
        try last ?? (keepsHistory ? store?.history().first : nil)
    }

    /// A dictation that was transcribed.
    mutating func record(_ dictation: Note, in store: NotesStore, keepsHistory: Bool, savesEveryNote: Bool) throws {
        last = dictation
        if keepsHistory { try store.addHistory(dictation) }
        if savesEveryNote { try store.insert(dictation) }
    }

    /// A dictation the user asked to keep as a note, by voice.
    mutating func saveAsNote(_ dictation: Note, in store: NotesStore) throws {
        last = dictation
        try store.saveAsNote(dictation)
    }

    /// Saves the last dictation as a note.
    mutating func saveLast(in store: NotesStore, keepsHistory: Bool, at date: Date = Date()) throws -> SaveResult {
        guard let dictation = try lastDictation(in: store, keepsHistory: keepsHistory) else { return .nothingToSave }
        return try store.saveAsNote(dictation, at: date) ? .saved : .alreadySaved
    }

    /// A dictation was polished from `old` to `new`. The copy in memory and
    /// History get the new text, and the raw transcript stays. A note gets
    /// it only while its text is still `old`, so a note edited since is
    /// never overwritten. With History off and no note, only the copy in
    /// memory changes.
    mutating func polished(_ id: UUID, from old: String, to new: String, in store: NotesStore?, at date: Date = Date()) throws {
        if var dictation = last, dictation.id == id, dictation.cleanedText == old {
            dictation.cleanedText = new
            dictation.updatedAt = date
            last = dictation
        }
        guard let store else { return }
        try store.reviseHistory(id: id, cleanedText: new, at: date)
        if let note = try store.note(id: id), note.cleanedText == old {
            try store.revise(id: id, cleanedText: new, at: date)
        }
    }

    /// Clearing History forgets the copy in memory too.
    mutating func forget() {
        last = nil
    }
}
