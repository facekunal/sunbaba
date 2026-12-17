import AppKit
import SwiftUI

/// The Notes window: the search and date filter across the top, the list on
/// the left, the note itself on the right.
struct NotesView: View {
    @ObservedObject var model: NotesModel

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            HSplitView {
                VStack(spacing: 0) {
                    noteList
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
                NoteDetail(note: model.selectedNote, model: model)
                    .frame(minWidth: 340)
            }
        }
        .frame(minWidth: 680, minHeight: 420)
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search notes", text: $model.query)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 240)
            Picker("Dates", selection: $model.dateRange) {
                ForEach(NotesModel.DateRange.allCases) { range in
                    Text(range.title).tag(range)
                }
            }
            .labelsHidden()
            .frame(width: 130)
            Spacer()
            Button("Export…") { model.exportNotes() }
            Button("Import…") { model.importNotes() }
        }
        .padding(10)
    }

    private var noteList: some View {
        List(selection: $model.selection) {
            ForEach(model.notes) { note in
                VStack(alignment: .leading, spacing: 2) {
                    Text(note.title)
                        .lineLimit(1)
                    Text(note.createdAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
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
            return "No notes yet. Hold your shortcut and speak, and what you said lands here."
        }
        return "No notes match."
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
