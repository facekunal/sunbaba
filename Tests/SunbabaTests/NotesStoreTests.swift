import Foundation
import SQLite3
import Testing
@testable import Sunbaba

struct NotesStoreTests {
    /// A store on its own file in a fresh folder, and the folder to delete
    /// when the test is done.
    private func makeStore() throws -> (NotesStore, URL) {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("SunbabaNotesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = try NotesStore(url: folder.appendingPathComponent("Notes.sqlite"))
        return (store, folder)
    }

    private func remove(_ folder: URL) {
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func firstUseStartsEmpty() throws {
        let (store, folder) = try makeStore()
        defer { remove(folder) }

        #expect(try store.count() == 0)
        #expect(try store.allNotes().isEmpty)
        #expect(try store.contains(UUID()) == false)
    }

    @Test func aNoteComesBackAsItWentIn() throws {
        let (store, folder) = try makeStore()
        defer { remove(folder) }

        let created = Date(timeIntervalSince1970: 1_760_000_000)
        let note = Note(
            createdAt: created,
            rawTranscript: "um so the meeting is at four",
            cleanedText: "The meeting is at four.",
            sourceApplication: "Mail"
        )
        try store.insert(note)

        let found = try store.note(id: note.id)
        let saved = try #require(found)
        #expect(saved == note)
        #expect(saved.rawTranscript == "um so the meeting is at four")
        #expect(saved.cleanedText == "The meeting is at four.")
        #expect(saved.sourceApplication == "Mail")
    }

    @Test func aNoteWithoutASourceApplicationIsKept() throws {
        let (store, folder) = try makeStore()
        defer { remove(folder) }

        let note = Note(rawTranscript: "nothing was in front")
        try store.insert(note)

        let saved = try #require(try store.note(id: note.id))
        #expect(saved.sourceApplication == nil)
        #expect(saved.cleanedText == note.rawTranscript)
    }

    @Test func appendingPreservesRawTextAndStoresOnlyTheAdditionAsAnEdit() throws {
        let (store, folder) = try makeStore()
        defer { remove(folder) }

        let note = Note(rawTranscript: "what I said", cleanedText: "What I said")
        try store.insert(note)

        let updated = try #require(try store.appendToLatest("and one more thing"))
        #expect(updated.rawTranscript == "what I said")
        #expect(updated.cleanedText == "What I said and one more thing")
        #expect(try store.edits(of: note.id).map(\.text) == ["and one more thing"])
    }

    @Test func appendingWithoutANoteDoesNothing() throws {
        let (store, folder) = try makeStore()
        defer { remove(folder) }

        #expect(try store.appendToLatest("anything") == nil)
    }

    @Test func notesAreStillThereAfterReopening() throws {
        let (store, folder) = try makeStore()
        defer { remove(folder) }

        let url = store.url
        try store.insert(Note(rawTranscript: "buy milk", sourceApplication: "Notes"))
        store.close()

        let reopened = try NotesStore(url: url)
        defer { reopened.close() }
        #expect(try reopened.count() == 1)
        #expect(try reopened.allNotes().first?.rawTranscript == "buy milk")
        #expect(try reopened.allNotes().first?.sourceApplication == "Notes")
    }

    @Test func newestComesFirst() throws {
        let (store, folder) = try makeStore()
        defer { remove(folder) }

        let older = Note(createdAt: Date(timeIntervalSince1970: 1_700_000_000), rawTranscript: "older")
        let newer = Note(createdAt: Date(timeIntervalSince1970: 1_700_000_100), rawTranscript: "newer")
        try store.insert(older)
        try store.insert(newer)

        #expect(try store.allNotes().map(\.rawTranscript) == ["newer", "older"])
    }

    @Test func searchFindsTheWordsAndIgnoresCase() throws {
        let (store, folder) = try makeStore()
        defer { remove(folder) }

        try store.insert(Note(rawTranscript: "Send the invoice to Priya"))
        try store.insert(Note(rawTranscript: "Book a table for Friday"))

        #expect(try store.notes(matching: "invoice").count == 1)
        #expect(try store.notes(matching: "INVOICE").count == 1)
        #expect(try store.notes(matching: "pri").count == 1)
        #expect(try store.notes(matching: "table").count == 1)
        #expect(try store.notes(matching: "invoice table").isEmpty)
        #expect(try store.notes(matching: "  ").count == 2)
    }

    @Test func searchTreatsWildcardsAsText() throws {
        let (store, folder) = try makeStore()
        defer { remove(folder) }

        try store.insert(Note(rawTranscript: "50% off the coffee"))
        try store.insert(Note(rawTranscript: "the coffee is free"))

        #expect(try store.notes(matching: "50%").count == 1)
        #expect(try store.notes(matching: "%").count == 1)
        #expect(try store.notes(matching: "coffee").count == 2)
    }

    @Test func searchNarrowsByDate() throws {
        let (store, folder) = try makeStore()
        defer { remove(folder) }

        let old = Date(timeIntervalSince1970: 1_700_000_000)
        let recent = Date(timeIntervalSince1970: 1_760_000_000)
        try store.insert(Note(createdAt: old, rawTranscript: "old note"))
        try store.insert(Note(createdAt: recent, rawTranscript: "recent note"))

        #expect(try store.notes(from: recent.addingTimeInterval(-60)).map(\.rawTranscript) == ["recent note"])
        #expect(
            try store.notes(from: old.addingTimeInterval(-60), to: old.addingTimeInterval(60))
                .map(\.rawTranscript) == ["old note"]
        )
    }

    @Test func deletingRemovesTheNoteFromSearch() throws {
        let (store, folder) = try makeStore()
        defer { remove(folder) }

        let kept = Note(rawTranscript: "keep this")
        let gone = Note(rawTranscript: "delete this")
        try store.insert(kept)
        try store.insert(gone)

        #expect(try store.delete(id: gone.id))
        #expect(try store.notes(matching: "delete").isEmpty)
        #expect(try store.count() == 1)
        #expect(try store.note(id: gone.id) == nil)
        #expect(try store.delete(id: gone.id) == false)
    }

    @Test func editingKeepsWhatWasSaid() throws {
        let (store, folder) = try makeStore()
        defer { remove(folder) }

        let note = Note(rawTranscript: "um book a table for four people")
        try store.insert(note)

        let edited = try store.revise(id: note.id, cleanedText: "Book a table for four.")
        #expect(edited?.cleanedText == "Book a table for four.")
        #expect(edited?.rawTranscript == note.rawTranscript)

        let reread = try #require(try store.note(id: note.id))
        #expect(reread.rawTranscript == note.rawTranscript)
        #expect(reread.cleanedText == "Book a table for four.")
        #expect(reread.updatedAt > note.updatedAt)

        let edits = try store.edits(of: note.id)
        #expect(edits.count == 1)
        #expect(edits.first?.noteID == note.id)
        #expect(edits.first?.text == "Book a table for four.")

        #expect(try store.revise(id: UUID(), cleanedText: "no note") == nil)
    }

    @Test func editingAgainKeepsEveryVersion() throws {
        let (store, folder) = try makeStore()
        defer { remove(folder) }

        let note = Note(rawTranscript: "first words")
        try store.insert(note)
        try store.revise(id: note.id, cleanedText: "second words", at: Date(timeIntervalSince1970: 1_760_000_000))
        try store.revise(id: note.id, cleanedText: "third words", at: Date(timeIntervalSince1970: 1_760_000_100))

        let edits = try store.edits(of: note.id)
        #expect(edits.map(\.text) == ["second words", "third words"])
        #expect(try store.note(id: note.id)?.cleanedText == "third words")
    }

    @Test func exportingAndImportingAddsOnlyWhatIsMissing() throws {
        let (store, folder) = try makeStore()
        defer { remove(folder) }

        let first = Note(rawTranscript: "first note", sourceApplication: "Mail")
        let second = Note(rawTranscript: "second note")
        try store.insert(first)
        try store.insert(second)
        let data = try store.exportData()

        let (other, otherFolder) = try makeStore()
        defer { remove(otherFolder) }
        try other.insert(first)

        #expect(try other.importNotes(from: data) == 1)
        #expect(try other.count() == 2)
        #expect(try other.note(id: second.id)?.rawTranscript == "second note")
        #expect(try other.importNotes(from: data) == 0)
        #expect(try other.note(id: first.id)?.sourceApplication == "Mail")
    }

    @Test func aDatabaseFromANewerSunbabaIsRefused() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("SunbabaNotesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { remove(folder) }

        let url = folder.appendingPathComponent("Notes.sqlite")
        var handle: OpaquePointer?
        #expect(sqlite3_open(url.path, &handle) == SQLITE_OK)
        sqlite3_exec(handle, "PRAGMA user_version = \(NotesStore.schemaVersion + 1)", nil, nil, nil)
        sqlite3_close(handle)

        #expect(throws: NotesStore.Failure.self) {
            _ = try NotesStore(url: url)
        }
    }
}
