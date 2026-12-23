import Foundation
import SQLite3
import Testing
@testable import Sunbaba

struct HistoryTests {
    private func makeStore() throws -> (NotesStore, URL) {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("SunbabaHistoryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try NotesStore(url: folder.appendingPathComponent("Notes.sqlite")), folder)
    }

    private func dictation(_ text: String, at seconds: Double) -> Note {
        Note(createdAt: Date(timeIntervalSince1970: seconds), rawTranscript: text)
    }

    @Test func historyKeepsTheNewestThirty() throws {
        let (store, folder) = try makeStore()
        defer { try? FileManager.default.removeItem(at: folder) }

        for number in 1...31 {
            try store.addHistory(dictation("number \(number)", at: Double(number)))
        }

        let history = try store.history()
        #expect(history.count == NotesStore.historyLimit)
        #expect(history.first?.cleanedText == "number 31")
        #expect(history.last?.cleanedText == "number 2")
    }

    @Test func historyStaysOutOfNotes() throws {
        let (store, folder) = try makeStore()
        defer { try? FileManager.default.removeItem(at: folder) }

        try store.addHistory(dictation("only dictated", at: 1))

        #expect(try store.count() == 0)
        #expect(try store.notes(matching: "dictated").isEmpty)
        #expect(try store.appendToLatest("more") == nil)
        let exported = String(decoding: try store.exportData(), as: UTF8.self)
        #expect(!exported.contains("only dictated"))
    }

    @Test func appendSkipsANewerHistoryItem() throws {
        let (store, folder) = try makeStore()
        defer { try? FileManager.default.removeItem(at: folder) }

        try store.insert(dictation("shopping", at: 1))
        try store.addHistory(dictation("only dictated", at: 2))

        #expect(try store.appendToLatest("eggs")?.cleanedText == "shopping eggs")
        #expect(try store.history().map(\.cleanedText) == ["only dictated"])
    }

    @Test func savingADictationTwiceMakesOneNote() throws {
        let (store, folder) = try makeStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        let said = dictation("keep this", at: 1)
        let saved = Date(timeIntervalSince1970: 500)

        #expect(try store.saveAsNote(said, at: saved))
        #expect(try store.saveAsNote(said) == false)
        #expect(try store.count() == 1)
        #expect(try store.note(id: said.id)?.createdAt == saved)
    }

    @Test func clearingHistoryLeavesNotes() throws {
        let (store, folder) = try makeStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        try store.insert(dictation("a note", at: 1))
        try store.addHistory(dictation("a dictation", at: 2))

        try store.clearHistory()

        #expect(try store.history().isEmpty)
        #expect(try store.count() == 1)
    }

    @Test func aVersionOneDatabaseKeepsItsNotes() throws {
        let (store, folder) = try makeStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = store.url
        let note = dictation("from before", at: 1)
        try store.insert(note)
        try store.revise(id: note.id, cleanedText: "From before.")
        store.close()

        // Make the file look as version 1 left it.
        var handle: OpaquePointer?
        #expect(sqlite3_open(url.path, &handle) == SQLITE_OK)
        #expect(sqlite3_exec(handle, "DROP TABLE history; PRAGMA user_version = 1", nil, nil, nil) == SQLITE_OK)
        sqlite3_close(handle)

        let upgraded = try NotesStore(url: url)
        defer { upgraded.close() }
        #expect(try upgraded.note(id: note.id)?.cleanedText == "From before.")
        #expect(try upgraded.edits(of: note.id).count == 1)
        #expect(try upgraded.history().isEmpty)
    }

    @Test func aDictationGoesOnlyToHistoryByDefault() throws {
        let (store, folder) = try makeStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        var keeper = DictationKeeper()

        try keeper.record(dictation("hello", at: 1), in: store, keepsHistory: true, savesEveryNote: false)

        #expect(try store.history().count == 1)
        #expect(try store.count() == 0)
    }

    @Test func savingEveryDictationDoesNotDuplicateOnTheShortcut() throws {
        let (store, folder) = try makeStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        var keeper = DictationKeeper()

        try keeper.record(dictation("hello", at: 1), in: store, keepsHistory: true, savesEveryNote: true)

        #expect(try keeper.saveLast(in: store, keepsHistory: true) == .alreadySaved)
        #expect(try store.count() == 1)
    }

    @Test func theLastDictationCanBeSavedWithHistoryOff() throws {
        let (store, folder) = try makeStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        var keeper = DictationKeeper()

        try keeper.record(dictation("hello", at: 1), in: store, keepsHistory: false, savesEveryNote: false)

        #expect(try store.history().isEmpty)
        #expect(try keeper.saveLast(in: store, keepsHistory: false) == .saved)
        #expect(try store.count() == 1)
    }

    @Test func afterARelaunchTheNewestHistoryItemIsSaved() throws {
        let (store, folder) = try makeStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        try store.addHistory(dictation("older", at: 1))
        try store.addHistory(dictation("newer", at: 2))
        var keeper = DictationKeeper()

        #expect(try keeper.saveLast(in: store, keepsHistory: false) == .nothingToSave)
        #expect(try keeper.saveLast(in: store, keepsHistory: true) == .saved)
        #expect(try store.allNotes().map(\.cleanedText) == ["newer"])
    }

    @Test func forgettingDropsTheCopyInMemory() throws {
        let (store, folder) = try makeStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        var keeper = DictationKeeper()
        try keeper.record(dictation("hello", at: 1), in: store, keepsHistory: true, savesEveryNote: false)

        try store.clearHistory()
        keeper.forget()

        #expect(try keeper.saveLast(in: store, keepsHistory: true) == .nothingToSave)
    }

    @Test func aNoteTypedByHandWasNeverSaid() throws {
        #expect(!Note(rawTranscript: "", cleanedText: "typed").wasCleaned)
    }

    @Test func anEditKeepsTextAppendedMeanwhile() {
        let draft = NotesModel.Draft(noteID: UUID(), original: "buy milk", text: "Buy milk.")

        #expect(draft.merged(with: "buy milk") == "Buy milk.")
        #expect(draft.merged(with: "buy milk and eggs") == "Buy milk. and eggs")
    }

    @Test func theNoteShortcutCannotTakeDictationKeys() {
        let fn = Shortcut.fn

        #expect(Shortcut.controlOptionS.canSaveNotes(besides: fn))
        #expect(!Shortcut.controlOptionS.canSaveNotes(besides: .controlOptionS))
        #expect(!Shortcut.controlOptionSpace.canSaveNotes(besides: fn))
        #expect(!Shortcut(ModifierKey.rightCommand).canSaveNotes(besides: fn))
    }

    @Test func thePasteShortcutCannotTakeOtherKeys() {
        let fn = Shortcut.fn

        #expect(Shortcut.controlOptionV.canPasteLast(besides: fn, savingNotes: .controlOptionS))
        #expect(!Shortcut.controlOptionV.canPasteLast(besides: .controlOptionV, savingNotes: .controlOptionS))
        #expect(!Shortcut.controlOptionS.canPasteLast(besides: fn, savingNotes: .controlOptionS))
        #expect(!Shortcut.controlOptionSpace.canPasteLast(besides: fn, savingNotes: .controlOptionS))
    }

    @Test func theLastDictationIsKeptWithoutADatabase() throws {
        var keeper = DictationKeeper()
        #expect(try keeper.lastDictation(in: nil, keepsHistory: true) == nil)

        keeper.remember(Note(rawTranscript: "hello", cleanedText: "Hello."))

        #expect(try keeper.lastDictation(in: nil, keepsHistory: false)?.cleanedText == "Hello.")
    }

    @Test func historyIsOnAndSavingEverythingIsOffByDefault() throws {
        let name = "SunbabaHistoryTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = Preferences(defaults: defaults)

        #expect(preferences.isHistoryEnabled)
        #expect(!preferences.savesEveryDictationAsNote)
        #expect(ShortcutStore.saveNote(defaults: defaults).load() == .controlOptionS)
        #expect(ShortcutStore.pasteLast(defaults: defaults).load() == .controlOptionV)
    }
}
