import Foundation
import SQLite3

/// Keeps notes in a local SQLite database, at
/// `~/Library/Application Support/Sunbaba/Notes.sqlite` unless another file
/// is passed in.
///
/// The database is created on first use and versioned with `user_version`,
/// so a later release can migrate it. Only text is stored here, never audio,
/// and a note's raw transcript is written once and never updated: cleanup and
/// edits change `cleanedText` and add a row to the note's edits.
///
/// Notes and History are separate tables. Notes are only what the user asked
/// to keep; History is the last `historyLimit` dictations, added on its own
/// and dropped as newer ones arrive. Search, export and "append to last note"
/// see notes only.
final class NotesStore {
    /// A failure from the database, with the message SQLite gave.
    struct Failure: LocalizedError {
        let message: String

        var errorDescription: String? { message }
    }

    /// The schema this build writes, and the newest it can open.
    static let schemaVersion = 2

    /// The export file's own version. History isn't exported, so it didn't
    /// change with the schema.
    static let archiveVersion = 1

    /// How many dictations History keeps.
    static let historyLimit = 30

    /// SQLite needs to be told to copy a bound string instead of borrowing
    /// it, which is what `SQLITE_TRANSIENT` means.
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private static let columns = "id, created_at, updated_at, raw_transcript, cleaned_text, source_application"

    let url: URL
    private var database: OpaquePointer?

    static var defaultURL: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sunbaba/Notes.sqlite", isDirectory: false)
    }

    init(url: URL = NotesStore.defaultURL) throws {
        self.url = url
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        var handle: OpaquePointer?
        let status = sqlite3_open_v2(
            url.path,
            &handle,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
            nil
        )
        guard status == SQLITE_OK, let opened = handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "code \(status)"
            if let handle = handle { sqlite3_close(handle) }
            throw Failure(message: "Couldn’t open the notes database: \(message)")
        }
        database = opened
        // Another copy of Sunbaba may be holding the file for a moment.
        sqlite3_busy_timeout(opened, 3_000)
        do {
            try migrate()
        } catch {
            sqlite3_close(opened)
            database = nil
            throw error
        }
    }

    deinit {
        if let database = database { sqlite3_close(database) }
    }

    /// Closes the file. Anything after this throws.
    func close() {
        if let database = database { sqlite3_close(database) }
        database = nil
    }

    // MARK: - Notes

    /// Every note, newest first.
    func allNotes() throws -> [Note] {
        try notes()
    }

    /// The newest note, if one exists.
    func latestNote() throws -> Note? {
        try notes().first
    }

    /// Appends text to the newest note. The raw transcript is untouched and
    /// the addition is retained as its own edit-history entry.
    @discardableResult
    func appendToLatest(_ addition: String, at date: Date = Date()) throws -> Note? {
        let addition = addition.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !addition.isEmpty, let note = try latestNote() else { return nil }
        let separator = note.cleanedText.isEmpty || note.cleanedText.hasSuffix("\n") || note.cleanedText.hasSuffix(" ") ? "" : " "
        let updatedText = note.cleanedText + separator + addition
        try execute("BEGIN IMMEDIATE")
        do {
            let edit = try prepare("INSERT INTO note_edits (id, note_id, created_at, text) VALUES (?, ?, ?, ?)")
            defer { sqlite3_finalize(edit) }
            try bind(UUID().uuidString, at: 1, in: edit)
            try bind(note.id.uuidString, at: 2, in: edit)
            try bind(date, at: 3, in: edit)
            try bind(addition, at: 4, in: edit)
            try run(edit)

            let update = try prepare("UPDATE notes SET cleaned_text = ?, updated_at = ? WHERE id = ?")
            defer { sqlite3_finalize(update) }
            try bind(updatedText, at: 1, in: update)
            try bind(date, at: 2, in: update)
            try bind(note.id.uuidString, at: 3, in: update)
            try run(update)
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
        return try self.note(id: note.id)
    }

    /// How many notes are stored.
    func count() throws -> Int {
        let statement = try prepare("SELECT count(*) FROM notes")
        defer { sqlite3_finalize(statement) }
        guard try step(statement) else { return 0 }
        return Int(sqlite3_column_int64(statement, 0))
    }

    /// Whether a note with this id is stored.
    func contains(_ id: UUID) throws -> Bool {
        let statement = try prepare("SELECT 1 FROM notes WHERE id = ? LIMIT 1")
        defer { sqlite3_finalize(statement) }
        try bind(id.uuidString, at: 1, in: statement)
        return try step(statement)
    }

    /// One note, or nil if it isn't there.
    func note(id: UUID) throws -> Note? {
        let statement = try prepare("SELECT \(Self.columns) FROM notes WHERE id = ? LIMIT 1")
        defer { sqlite3_finalize(statement) }
        try bind(id.uuidString, at: 1, in: statement)
        guard try step(statement) else { return nil }
        return note(from: statement)
    }

    /// The notes whose text contains `query` and that were made between
    /// `from` and `to`, newest first. A blank query and nil dates match
    /// every note.
    ///
    /// The search is a plain substring match, so it needs no index and never
    /// guesses at what was meant. SQLite's LIKE ignores case for ASCII only,
    /// which suits the dictations it is matching.
    func notes(matching query: String = "", from: Date? = nil, to: Date? = nil) throws -> [Note] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var conditions: [String] = []
        if !trimmed.isEmpty {
            conditions.append("(cleaned_text LIKE ? ESCAPE '\\' OR raw_transcript LIKE ? ESCAPE '\\')")
        }
        if from != nil { conditions.append("created_at >= ?") }
        if to != nil { conditions.append("created_at <= ?") }

        var sql = "SELECT \(Self.columns) FROM notes"
        if !conditions.isEmpty {
            sql += " WHERE " + conditions.joined(separator: " AND ")
        }
        sql += " ORDER BY created_at DESC, rowid DESC"

        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        var index: Int32 = 1
        if !trimmed.isEmpty {
            let pattern = "%\(Self.escapedForLike(trimmed))%"
            try bind(pattern, at: index, in: statement)
            index += 1
            try bind(pattern, at: index, in: statement)
            index += 1
        }
        if let from = from {
            try bind(from, at: index, in: statement)
            index += 1
        }
        if let to = to {
            try bind(to, at: index, in: statement)
            index += 1
        }

        var notes: [Note] = []
        while try step(statement) {
            notes.append(note(from: statement))
        }
        return notes
    }

    /// Saves `note`. Its raw transcript is written here and never updated
    /// afterwards.
    func insert(_ note: Note) throws {
        try insert(note, into: "notes")
    }

    private func insert(_ note: Note, into table: String) throws {
        let statement = try prepare("""
            INSERT INTO \(table) (\(Self.columns))
            VALUES (?, ?, ?, ?, ?, ?)
            """)
        defer { sqlite3_finalize(statement) }
        try bind(note.id.uuidString, at: 1, in: statement)
        try bind(note.createdAt, at: 2, in: statement)
        try bind(note.updatedAt, at: 3, in: statement)
        try bind(note.rawTranscript, at: 4, in: statement)
        try bind(note.cleanedText, at: 5, in: statement)
        try bindOptional(note.sourceApplication, at: 6, in: statement)
        try run(statement)
    }

    /// Replaces a note's cleaned text and keeps the new text in its edits.
    /// The raw transcript is left exactly as it was. Returns the note as it
    /// is now, or nil if there's no note with that id.
    @discardableResult
    func revise(id: UUID, cleanedText: String, at date: Date = Date()) throws -> Note? {
        guard try note(id: id) != nil else { return nil }
        try execute("BEGIN IMMEDIATE")
        do {
            let edit = try prepare("INSERT INTO note_edits (id, note_id, created_at, text) VALUES (?, ?, ?, ?)")
            defer { sqlite3_finalize(edit) }
            try bind(UUID().uuidString, at: 1, in: edit)
            try bind(id.uuidString, at: 2, in: edit)
            try bind(date, at: 3, in: edit)
            try bind(cleanedText, at: 4, in: edit)
            try run(edit)

            let update = try prepare("UPDATE notes SET cleaned_text = ?, updated_at = ? WHERE id = ?")
            defer { sqlite3_finalize(update) }
            try bind(cleanedText, at: 1, in: update)
            try bind(date, at: 2, in: update)
            try bind(id.uuidString, at: 3, in: update)
            try run(update)
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
        return try note(id: id)
    }

    /// The text saved for a note by `revise`, oldest first.
    func edits(of id: UUID) throws -> [NoteEdit] {
        let statement = try prepare("""
            SELECT id, note_id, created_at, text FROM note_edits
            WHERE note_id = ? ORDER BY created_at ASC, rowid ASC
            """)
        defer { sqlite3_finalize(statement) }
        try bind(id.uuidString, at: 1, in: statement)
        var edits: [NoteEdit] = []
        while try step(statement) {
            edits.append(NoteEdit(
                id: UUID(uuidString: string(at: 0, in: statement)) ?? UUID(),
                noteID: UUID(uuidString: string(at: 1, in: statement)) ?? id,
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 2)),
                text: string(at: 3, in: statement)
            ))
        }
        return edits
    }

    /// Removes a note and its edits. Returns whether there was one.
    @discardableResult
    func delete(id: UUID) throws -> Bool {
        let statement = try prepare("DELETE FROM notes WHERE id = ?")
        defer { sqlite3_finalize(statement) }
        try bind(id.uuidString, at: 1, in: statement)
        try run(statement)
        return changes > 0
    }

    /// Makes a note of a dictation, dated when it's saved so it lists first
    /// and is the "last note". The note keeps the dictation's id, so saving
    /// it twice does nothing. Returns whether a note was added.
    @discardableResult
    func saveAsNote(_ dictation: Note, at date: Date = Date()) throws -> Bool {
        guard try !contains(dictation.id) else { return false }
        var note = dictation
        note.createdAt = date
        note.updatedAt = date
        try insert(note)
        return true
    }

    // MARK: - History

    /// Adds a dictation to History and drops all but the newest
    /// `historyLimit`.
    func addHistory(_ dictation: Note) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try insert(dictation, into: "history")
            try execute("""
                DELETE FROM history WHERE id NOT IN (
                    SELECT id FROM history ORDER BY created_at DESC, rowid DESC LIMIT \(Self.historyLimit)
                )
                """)
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    /// Replaces the cleaned text of a dictation in History, for example once
    /// it has been polished. The raw transcript is left exactly as it was.
    /// Returns whether there was an entry with that id.
    @discardableResult
    func reviseHistory(id: UUID, cleanedText: String, at date: Date = Date()) throws -> Bool {
        let statement = try prepare("UPDATE history SET cleaned_text = ?, updated_at = ? WHERE id = ?")
        defer { sqlite3_finalize(statement) }
        try bind(cleanedText, at: 1, in: statement)
        try bind(date, at: 2, in: statement)
        try bind(id.uuidString, at: 3, in: statement)
        try run(statement)
        return changes > 0
    }

    /// The dictations in History, newest first.
    func history() throws -> [Note] {
        let statement = try prepare("SELECT \(Self.columns) FROM history ORDER BY created_at DESC, rowid DESC")
        defer { sqlite3_finalize(statement) }
        var dictations: [Note] = []
        while try step(statement) {
            dictations.append(note(from: statement))
        }
        return dictations
    }

    /// Removes every dictation from History. Notes stay.
    func clearHistory() throws {
        try execute("DELETE FROM history")
        // So the cleared text doesn't linger in the write-ahead log.
        try execute("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    // MARK: - Export and import

    /// The JSON file `exportData` writes and `importNotes(from:)` reads.
    struct Archive: Codable, Equatable {
        var version: Int
        var exportedAt: Date
        var notes: [Note]
    }

    /// Every note as one JSON file: the backup, and what an import reads
    /// back.
    func exportData() throws -> Data {
        let archive = Archive(version: Self.archiveVersion, exportedAt: Date(), notes: try allNotes())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(archive)
    }

    /// Adds the notes in `data` that aren't stored yet, and returns how many
    /// were added. Notes already here are left as they are.
    @discardableResult
    func importNotes(from data: Data) throws -> Int {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let archive = try decoder.decode(Archive.self, from: data)
        var added = 0
        for note in archive.notes {
            if try contains(note.id) { continue }
            try insert(note)
            added += 1
        }
        return added
    }

    // MARK: - Schema

    /// Creates the tables on first use and records the version. A file from
    /// a newer Sunbaba is refused rather than written to.
    private func migrate() throws {
        try execute("PRAGMA journal_mode = WAL")
        try execute("PRAGMA foreign_keys = ON")
        // Dictations dropped from History are overwritten, not just unlinked.
        try execute("PRAGMA secure_delete = ON")
        if try userVersion() < 1 {
            try execute("""
                CREATE TABLE IF NOT EXISTS notes (
                    id TEXT PRIMARY KEY NOT NULL,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL,
                    raw_transcript TEXT NOT NULL,
                    cleaned_text TEXT NOT NULL,
                    source_application TEXT
                )
                """)
            try execute("CREATE INDEX IF NOT EXISTS notes_created_at ON notes (created_at)")
            try execute("""
                CREATE TABLE IF NOT EXISTS note_edits (
                    id TEXT PRIMARY KEY NOT NULL,
                    note_id TEXT NOT NULL REFERENCES notes (id) ON DELETE CASCADE,
                    created_at REAL NOT NULL,
                    text TEXT NOT NULL
                )
                """)
            try execute("CREATE INDEX IF NOT EXISTS note_edits_note ON note_edits (note_id, created_at)")
            try execute("PRAGMA user_version = 1")
        }
        // Version 2 adds History. Notes saved by version 1 stay notes.
        if try userVersion() < 2 {
            try execute("""
                CREATE TABLE IF NOT EXISTS history (
                    id TEXT PRIMARY KEY NOT NULL,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL,
                    raw_transcript TEXT NOT NULL,
                    cleaned_text TEXT NOT NULL,
                    source_application TEXT
                )
                """)
            try execute("PRAGMA user_version = 2")
        }
        let version = try userVersion()
        guard version <= Self.schemaVersion else {
            throw Failure(message: "The notes database was written by a newer Sunbaba (version \(version)). Update Sunbaba to open it.")
        }
    }

    private func userVersion() throws -> Int {
        let statement = try prepare("PRAGMA user_version")
        defer { sqlite3_finalize(statement) }
        guard try step(statement) else { return 0 }
        return Int(sqlite3_column_int(statement, 0))
    }

    // MARK: - SQLite

    private func prepare(_ sql: String) throws -> OpaquePointer {
        guard let database = database else { throw Failure(message: "The notes database is closed.") }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
              let statement = statement else {
            throw Failure(message: String(cString: sqlite3_errmsg(database)))
        }
        return statement
    }

    private func execute(_ sql: String) throws {
        guard let database = database else { throw Failure(message: "The notes database is closed.") }
        var error: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(database, sql, nil, nil, &error) == SQLITE_OK else {
            let message = error.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(database))
            if let error = error { sqlite3_free(error) }
            throw Failure(message: message)
        }
    }

    /// Steps once: true when a row is ready, false when the statement is
    /// done.
    @discardableResult
    private func step(_ statement: OpaquePointer) throws -> Bool {
        switch sqlite3_step(statement) {
        case SQLITE_ROW:
            return true
        case SQLITE_DONE:
            return false
        default:
            throw Failure(message: lastErrorMessage())
        }
    }

    /// Runs a statement that returns no rows.
    private func run(_ statement: OpaquePointer) throws {
        _ = try step(statement)
    }

    private func lastErrorMessage() -> String {
        guard let database = database else { return "The notes database is closed." }
        return String(cString: sqlite3_errmsg(database))
    }

    private var changes: Int32 {
        guard let database = database else { return 0 }
        return sqlite3_changes(database)
    }

    private func bind(_ text: String, at index: Int32, in statement: OpaquePointer) throws {
        guard sqlite3_bind_text(statement, index, text, -1, Self.transient) == SQLITE_OK else {
            throw Failure(message: lastErrorMessage())
        }
    }

    private func bindOptional(_ text: String?, at index: Int32, in statement: OpaquePointer) throws {
        guard let text = text else {
            guard sqlite3_bind_null(statement, index) == SQLITE_OK else {
                throw Failure(message: lastErrorMessage())
            }
            return
        }
        try bind(text, at: index, in: statement)
    }

    private func bind(_ value: Date, at index: Int32, in statement: OpaquePointer) throws {
        guard sqlite3_bind_double(statement, index, value.timeIntervalSince1970) == SQLITE_OK else {
            throw Failure(message: lastErrorMessage())
        }
    }

    private func string(at index: Int32, in statement: OpaquePointer) -> String {
        guard let pointer = sqlite3_column_text(statement, index) else { return "" }
        return String(cString: pointer)
    }

    private func optionalString(at index: Int32, in statement: OpaquePointer) -> String? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL,
              let pointer = sqlite3_column_text(statement, index) else { return nil }
        return String(cString: pointer)
    }

    private func note(from statement: OpaquePointer) -> Note {
        Note(
            id: UUID(uuidString: string(at: 0, in: statement)) ?? UUID(),
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 1)),
            updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 2)),
            rawTranscript: string(at: 3, in: statement),
            cleanedText: string(at: 4, in: statement),
            sourceApplication: optionalString(at: 5, in: statement)
        )
    }

    /// `%`, `_` and the escape character itself are matched literally in a
    /// search, as they are typed.
    private static func escapedForLike(_ text: String) -> String {
        var escaped = ""
        for character in text {
            switch character {
            case "\\", "%", "_":
                escaped.append("\\")
                escaped.append(character)
            default:
                escaped.append(character)
            }
        }
        return escaped
    }
}
