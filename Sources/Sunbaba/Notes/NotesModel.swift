import AppKit
import Foundation
import UniformTypeIdentifiers

/// What the Notes window shows, and what its buttons do. The store owns the
/// data; this keeps the list in step with it and handles the file panels.
@MainActor
final class NotesModel: ObservableObject {
    /// How far back the list looks.
    enum DateRange: String, CaseIterable, Identifiable {
        case anyTime
        case today
        case lastSevenDays
        case lastThirtyDays

        var id: String { rawValue }

        var title: String {
            switch self {
            case .anyTime: return "Any time"
            case .today: return "Today"
            case .lastSevenDays: return "Last 7 days"
            case .lastThirtyDays: return "Last 30 days"
            }
        }

        /// The first moment a note can have been made, or nil for any time.
        func start(now: Date = Date(), calendar: Calendar = .current) -> Date? {
            switch self {
            case .anyTime:
                return nil
            case .today:
                return calendar.startOfDay(for: now)
            case .lastSevenDays:
                return calendar.date(byAdding: .day, value: -7, to: now)
            case .lastThirtyDays:
                return calendar.date(byAdding: .day, value: -30, to: now)
            }
        }
    }

    /// Which list the window shows.
    enum Tab: String, CaseIterable, Identifiable {
        case notes = "Notes"
        case history = "History"

        var id: String { rawValue }
    }

    /// A note being written or edited. It lives here, not in the view, so a
    /// dictation arriving or the window closing doesn't lose it.
    struct Draft: Equatable {
        /// Nil for a new note.
        var noteID: UUID?
        /// The text when editing started.
        var original: String
        var text: String

        /// What to save over `current`, keeping anything appended by voice
        /// while the note was being edited.
        func merged(with current: String) -> String {
            guard current != original, current.hasPrefix(original) else { return text }
            return text + current.dropFirst(original.count)
        }
    }

    @Published var tab: Tab = .notes {
        didSet { reload() }
    }

    @Published var draft: Draft?
    @Published private(set) var history: [Note] = []
    @Published var historySelection: UUID?
    /// The ids in History that are already notes.
    @Published private(set) var savedIDs: Set<UUID> = []
    /// Called after History is cleared, to forget the copy in memory.
    var onClearHistory: (() -> Void)?
    /// The dictation whose audio is still held, so it can be redone.
    @Published var redoableID: UUID?
    var onRedo: (() -> Void)?

    /// Only the newest entry, and only with its own audio.
    func canRedo(_ dictation: Note) -> Bool {
        dictation.id == redoableID && dictation.id == history.first?.id
    }

    @Published var query = "" {
        didSet { reload() }
    }

    @Published var dateRange: DateRange = .anyTime {
        didSet { reload() }
    }

    @Published private(set) var notes: [Note] = []
    @Published var selection: UUID?
    /// Why notes can't be read or saved, or nil when they can.
    @Published private(set) var problem: String?

    private let store: NotesStore?

    /// `store` is nil when the database couldn't be opened, so the window
    /// says so instead of the app failing to start.
    init(store: NotesStore?) {
        self.store = store
        if store == nil {
            problem = "Couldn’t open the notes database, so notes can’t be shown or saved. Everything else works as usual."
        }
        reload()
    }

    /// The note selected in the list, if it's still there.
    var selectedNote: Note? {
        guard let selection = selection else { return nil }
        return notes.first { $0.id == selection }
    }

    /// Reads the list again, keeping the selection when its note is still
    /// in it.
    func reload() {
        guard let store = store else { return }
        do {
            notes = try store.notes(matching: query, from: dateRange.start())
            history = try store.history()
            savedIDs = Set(try history.map(\.id).filter { try store.contains($0) })
            problem = nil
        } catch {
            notes = []
            history = []
            problem = "Couldn’t read your notes: \(error.localizedDescription)"
        }
        if !history.contains(where: { $0.id == historySelection }) {
            historySelection = history.first?.id
        }
        if let selection = selection, notes.contains(where: { $0.id == selection }) {
            return
        }
        selection = notes.first?.id
    }

    var selectedDictation: Note? {
        history.first { $0.id == historySelection }
    }

    // MARK: - Writing

    func newNote() {
        draft = Draft(noteID: nil, original: "", text: "")
    }

    func edit(_ note: Note) {
        draft = Draft(noteID: note.id, original: note.cleanedText, text: note.cleanedText)
    }

    /// Saves the draft. A note typed by hand has no raw transcript, and an
    /// edit never touches one.
    func saveDraft() {
        guard let store = store, let draft = draft,
              !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        do {
            if let id = draft.noteID {
                if let current = try store.note(id: id) {
                    let text = draft.merged(with: current.cleanedText)
                    if text != current.cleanedText {
                        try store.revise(id: id, cleanedText: text)
                    }
                }
                self.draft = nil
                reload()
            } else {
                let note = Note(rawTranscript: "", cleanedText: draft.text)
                try store.insert(note)
                self.draft = nil
                // So the new note is in the list to be selected.
                query = ""
                dateRange = .anyTime
                selection = note.id
            }
        } catch {
            problem = "Couldn’t save that note: \(error.localizedDescription)"
        }
    }

    // MARK: - History

    func saveAsNote(_ dictation: Note) {
        guard let store = store else { return }
        do {
            try store.saveAsNote(dictation)
            reload()
        } catch {
            problem = "Couldn’t save that note: \(error.localizedDescription)"
        }
    }

    /// Empties History, once the window has confirmed it.
    func clearHistory() {
        guard let store = store else { return }
        do {
            try store.clearHistory()
            onClearHistory?()
            reload()
        } catch {
            problem = "Couldn’t clear History: \(error.localizedDescription)"
        }
    }

    /// Deletes a note and its edits, once the window has confirmed it.
    func delete(_ note: Note) {
        guard let store = store else { return }
        do {
            try store.delete(id: note.id)
            reload()
        } catch {
            problem = "Couldn’t delete that note: \(error.localizedDescription)"
        }
    }

    /// Puts a note's text on the clipboard.
    func copy(_ note: Note) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(note.cleanedText, forType: .string)
    }

    /// Saves every note as one JSON file, at a place the user picks.
    func exportNotes() {
        guard let store = store else { return }
        let panel = NSSavePanel()
        panel.title = "Export Notes"
        panel.nameFieldStringValue = "Sunbaba Notes.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.exportData().write(to: url, options: .atomic)
        } catch {
            problem = "Couldn’t export your notes: \(error.localizedDescription)"
        }
    }

    /// Adds the notes in a JSON file the user picks, skipping the ones that
    /// are already here.
    func importNotes() {
        guard let store = store else { return }
        let panel = NSOpenPanel()
        panel.title = "Import Notes"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.importNotes(from: try Data(contentsOf: url))
            reload()
        } catch {
            problem = "Couldn’t import those notes: \(error.localizedDescription)"
        }
    }
}
