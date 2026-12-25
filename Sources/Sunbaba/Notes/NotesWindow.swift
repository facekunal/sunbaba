import AppKit
import SwiftUI

/// The Notes window: Notes or History, with the list on the left and the text
/// on the right. Notes also have a search and a date filter.
struct NotesView: View {
    @ObservedObject var model: NotesModel
    @State private var isConfirmingClear = false

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            HSplitView {
                VStack(spacing: 0) {
                    if model.tab == .notes {
                        noteList
                            .disabled(model.draft != nil)
                    } else {
                        historyList
                    }
                    if let problem = model.problem {
                        Divider()
                        Text(problem)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(minWidth: 220, idealWidth: 270, maxWidth: 380)
                detail
                    .frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 680, minHeight: 420)
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Picker("Show", selection: $model.tab) {
                ForEach(NotesModel.Tab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            if model.tab == .notes {
                TextField("Search notes", text: $model.query)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 200)
                Picker("Dates", selection: $model.dateRange) {
                    ForEach(NotesModel.DateRange.allCases) { range in
                        Text(range.title).tag(range)
                    }
                }
                .labelsHidden()
                .frame(width: 130)
                Spacer()
                Button("New Note") { model.newNote() }
                    .disabled(model.draft != nil)
                Button("Export…") { model.exportNotes() }
                Button("Import…") { model.importNotes() }
            } else {
                Spacer()
                Button("Clear History…", role: .destructive) { isConfirmingClear = true }
                    .disabled(model.history.isEmpty)
            }
        }
        .padding(10)
        .alert("Clear History?", isPresented: $isConfirmingClear) {
            Button("Clear", role: .destructive) { model.clearHistory() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your recent dictations are removed for good. Notes stay.")
        }
    }

    @ViewBuilder private var detail: some View {
        if model.tab == .history {
            HistoryDetail(dictation: model.selectedDictation, model: model)
                .id(model.historySelection)
        } else if model.draft != nil {
            NoteEditor(model: model)
        } else {
            NoteDetail(note: model.selectedNote, model: model)
                .id(model.selection)
        }
    }

    private var historyList: some View {
        List(selection: $model.historySelection) {
            ForEach(model.history) { dictation in
                NoteRow(note: dictation)
                    .tag(dictation.id)
            }
        }
        .overlay {
            if model.history.isEmpty {
                Text("No history. With Keep History on, your last \(NotesStore.historyLimit) dictations show here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(24)
            }
        }
    }

    private var noteList: some View {
        List(selection: $model.selection) {
            ForEach(model.notes) { note in
                NoteRow(note: note)
                    .tag(note.id)
            }
        }
        .overlay {
            if model.notes.isEmpty {
                Text(emptyMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(24)
            }
        }
    }

    private var emptyMessage: String {
        if model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "No notes yet. Press New Note, say “save as note”, or save a dictation from History."
        }
        return "No notes match."
    }
}

private struct NoteRow: View {
    let note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(note.title)
                .lineLimit(1)
            Text(note.createdAt.formatted(date: .abbreviated, time: .shortened))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

/// Writing a new note, or changing one's text.
private struct NoteEditor: View {
    @ObservedObject var model: NotesModel
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.draft?.noteID == nil ? "New note" : "Editing note")
                .font(.headline)
            TextEditor(text: Binding(
                get: { model.draft?.text ?? "" },
                set: { model.draft?.text = $0 }
            ))
            .font(.body)
            .focused($isFocused)
            HStack {
                Spacer()
                // No Esc for this: one press would throw the text away.
                Button("Cancel", role: .cancel) { model.draft = nil }
                Button("Save") { model.saveDraft() }
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled((model.draft?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
        .onAppear { isFocused = true }
    }
}

/// A recent dictation: its text, and what can be done with it.
private struct HistoryDetail: View {
    let dictation: Note?
    @ObservedObject var model: NotesModel
    @State private var showsRawTranscript = false

    var body: some View {
        if let dictation = dictation {
            VStack(alignment: .leading, spacing: 10) {
                Text([dictation.createdAt.formatted(date: .abbreviated, time: .shortened), dictation.sourceApplication]
                    .compactMap { $0 }
                    .joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Divider()
                ScrollView {
                    Text(showsRawTranscript ? dictation.rawTranscript : dictation.cleanedText)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider()
                HStack(spacing: 12) {
                    Button("Copy") { model.copy(dictation) }
                    if model.canRedo(dictation) {
                        Button("Redo with More accurate") { model.onRedo?() }
                    }
                    if dictation.wasCleaned {
                        Toggle("Show what was said", isOn: $showsRawTranscript)
                            .toggleStyle(.checkbox)
                    }
                    Spacer()
                    let isSaved = model.savedIDs.contains(dictation.id)
                    Button(isSaved ? "Saved to Notes" : "Save as Note") { model.saveAsNote(dictation) }
                        .disabled(isSaved)
                }
            }
            .padding(14)
        } else {
            Text("Choose a dictation to read it.")
                .foregroundStyle(.secondary)
        }
    }
}

/// The note on the right: what was pasted, or, on request, what was heard.
private struct NoteDetail: View {
    let note: Note?
    @ObservedObject var model: NotesModel
    @State private var isConfirmingDelete = false
    @State private var showsRawTranscript = false

    var body: some View {
        if let note = note {
            VStack(alignment: .leading, spacing: 10) {
                Text(note.title)
                    .font(.headline)
                Text(subtitle(for: note))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Divider()
                ScrollView {
                    Text(showsRawTranscript ? note.rawTranscript : note.cleanedText)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider()
                HStack(spacing: 12) {
                    Button("Copy") { model.copy(note) }
                    Button("Edit") { model.edit(note) }
                    if note.wasCleaned {
                        Toggle("Show what was said", isOn: $showsRawTranscript)
                            .toggleStyle(.checkbox)
                    }
                    Spacer()
                    Button("Delete", role: .destructive) { isConfirmingDelete = true }
                }
            }
            .padding(14)
            .alert("Delete this note?", isPresented: $isConfirmingDelete) {
                Button("Delete", role: .destructive) { model.delete(note) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("“\(note.title)” is removed for good and won’t show up in search.")
            }
        } else {
            Text("Choose a note to read it.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func subtitle(for note: Note) -> String {
        var parts = [note.createdAt.formatted(date: .abbreviated, time: .shortened)]
        if let application = note.sourceApplication, !application.isEmpty {
            parts.append(application)
        }
        if note.updatedAt > note.createdAt.addingTimeInterval(1) {
            parts.append("Edited \(note.updatedAt.formatted(date: .abbreviated, time: .shortened))")
        }
        return parts.joined(separator: " · ")
    }
}

/// A plain `NSWindow` holding the Notes page. Reused while open, so the
/// search and the selection survive closing it.
@MainActor
final class NotesWindowController: NSObject, NSWindowDelegate {
    private let model: NotesModel
    private var window: NSWindow?

    init(model: NotesModel) {
        self.model = model
        super.init()
    }

    func show() {
        let window = self.window ?? makeWindow()
        // A note may have been dictated since the window was last open.
        model.reload()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let hosting = NSHostingController(rootView: NotesView(model: model))
        let window = NSWindow(contentViewController: hosting)
        window.title = "Notes"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 820, height: 520))
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window
        return window
    }
}
