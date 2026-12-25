import Foundation

/// One edit, from releasing the edit shortcut: read the selection, hear the
/// instruction, rewrite, and paste over the selection. Anything that goes
/// wrong leaves the text as it was and says why.
@MainActor
struct VoiceEdit {
    enum Result: Equatable {
        /// Pasted over the selection. `original` is what was there.
        case replaced(original: String)
        /// Rewritten, but not safe to paste.
        case held(PasteHold, rewritten: String)
        /// Nothing was changed, and why, for the pill.
        case problem(String)
    }

    var readSelection: () async -> SelectionRead
    var transcribe: () async throws -> Transcriber.Transcript
    var rewrite: (_ text: String, _ instruction: String, _ language: String?) async -> SelectionRewriter.Outcome
    var replace: (EditSelection, String) async -> TextInserter.ReplaceOutcome

    /// Why the shortcut can't be used at all, checked before the microphone
    /// opens.
    static func blocker(isTrusted: Bool, unavailable: EditUnavailable?, isRedoing: Bool = false) -> String? {
        if let unavailable { return unavailable.shortText }
        // Both would paste, one over the other's text.
        if isRedoing { return "Still redoing. Try again." }
        return isTrusted ? nil : "Editing needs Accessibility"
    }

    func run() async -> Result {
        let selection: EditSelection
        switch await readSelection() {
        case .selection(let found): selection = found
        case .nothingSelected: return .problem("No text selected")
        case .keysHeld: return .problem("Let go of the keys and try again")
        case .secureField: return .problem("Can't edit a password field")
        case .terminal: return .problem("Can't edit text in a terminal")
        case .appChanged: return .problem("Not edited: you switched apps")
        }
        guard !isBlank(selection.text) else { return .problem("No text selected") }

        let instruction: Transcriber.Transcript
        do {
            instruction = try await transcribe()
        } catch Transcriber.TranscriberError.notReady {
            return .problem("Speech model isn't ready")
        } catch {
            Log.editing.error("Transcription failed: \(String(describing: error), privacy: .public)")
            return .problem("Couldn't transcribe")
        }
        guard !isBlank(instruction.text) else { return .problem("Didn't hear an instruction") }

        let rewritten: String
        switch await rewrite(selection.text, instruction.text, instruction.language) {
        case .rewritten(let text): rewritten = text
        case .unchanged: return .problem("Nothing to change")
        case .empty, .failed: return .problem("Couldn't rewrite that")
        case .tooLong: return .problem("Selection is too long")
        case .timedOut: return .problem("Rewrite took too long")
        case .unavailable(let reason): return .problem(reason)
        }

        switch await replace(selection, rewritten) {
        case .pasted: return .replaced(original: selection.text)
        case .held(let reason): return .held(reason, rewritten: rewritten)
        case .notTrusted: return .problem("Editing needs Accessibility")
        }
    }

    private func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
