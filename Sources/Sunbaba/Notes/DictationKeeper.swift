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

    /// A dictation that was pasted.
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

    /// Saves the last dictation as a note. After a relaunch that's the newest
    /// one in History, unless History is off.
    mutating func saveLast(in store: NotesStore, keepsHistory: Bool, at date: Date = Date()) throws -> SaveResult {
        let newest = try last ?? (keepsHistory ? store.history().first : nil)
        guard let dictation = newest else { return .nothingToSave }
        return try store.saveAsNote(dictation, at: date) ? .saved : .alreadySaved
    }

    /// Clearing History forgets the copy in memory too.
    mutating func forget() {
        last = nil
    }
}
