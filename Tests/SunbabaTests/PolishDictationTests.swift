import Foundation
import Testing
@testable import Sunbaba

struct PolishTextTests {
    @Test func whitespaceAroundTheTextIsKeptAside() {
        let parts = PolishText("  hello there world\n")
        #expect(parts.leading == "  ")
        #expect(parts.core == "hello there world")
        #expect(parts.trailing == "\n")
        #expect(parts.rebuilt(with: "Hello there, world.") == "  Hello there, world.\n")
    }

    @Test func theModelsOwnWhitespaceIsDropped() {
        let parts = PolishText("ok so\n")
        #expect(parts.rebuilt(with: "\n OK, so. \n") == "OK, so.\n")
    }

    @Test func textOfOnlyWhitespaceHasNoCore() {
        let parts = PolishText(" \n ")
        #expect(parts.core.isEmpty)
        #expect(parts.leading + parts.trailing == " \n ")
        #expect(PolishText("").core.isEmpty)
    }
}

struct PolishCheckTests {
    private let original = "so i was thinking we could maybe meet tomorrow at the office and go over the plan"

    @Test func aLightEditIsAccepted() {
        let polished = "So, I was thinking we could meet tomorrow at the office and go over the plan."
        #expect(PolishCheck.accepts(original: original, polished: polished, keeping: []))
    }

    @Test func anEmptyAnswerIsRejected() {
        #expect(!PolishCheck.accepts(original: original, polished: "  ", keeping: []))
        #expect(!PolishCheck.accepts(original: "hi", polished: "", keeping: []))
    }

    @Test func longTextMustStayWithinHalfAndOneAndAHalfTimes() {
        let long = String(repeating: "a", count: 100)
        #expect(PolishCheck.hasPlausibleLength(original: long, polished: String(repeating: "a", count: 50)))
        #expect(!PolishCheck.hasPlausibleLength(original: long, polished: String(repeating: "a", count: 49)))
        #expect(PolishCheck.hasPlausibleLength(original: long, polished: String(repeating: "a", count: 150)))
        #expect(!PolishCheck.hasPlausibleLength(original: long, polished: String(repeating: "a", count: 151)))
    }

    @Test func shortTextIsOnlyRejectedWhenWildlyLonger() {
        // Under 40 characters: up to 3× plus 20.
        #expect(PolishCheck.hasPlausibleLength(original: "thx", polished: "Thanks."))
        #expect(PolishCheck.hasPlausibleLength(original: "abcdefghij", polished: String(repeating: "x", count: 50)))
        #expect(!PolishCheck.hasPlausibleLength(original: "abcdefghij", polished: String(repeating: "x", count: 51)))
    }

    @Test func aSummaryIsRejected() {
        #expect(!PolishCheck.accepts(original: original, polished: "Meet tomorrow to review the plan.", keeping: []))
    }

    @Test func anAnswerToTheTextIsRejected() {
        let question = "what is the capital of france and how many people live there"
        let answer = "It's Paris, home to about two million people."
        #expect(!PolishCheck.accepts(original: question, polished: answer, keeping: []))
        // An answer that repeats most of the question can still pass
        // (about 0.67), so the instructions have to hold that line too.
    }

    @Test func similarityIgnoresCaseAndPunctuation() {
        #expect(PolishCheck.similarity("Hello, World!", "hello world") == 1)
        #expect(PolishCheck.similarity("abc", "xyz") == 0)
        #expect(PolishCheck.similarity("", "") == 1)
    }

    @Test func similarityWorksWithoutSpaces() {
        // Japanese isn't split by spaces; character pairs still compare it.
        let original = "明日の会議は十時からです"
        #expect(PolishCheck.similarity(original, "明日の会議は、十時からです。") >= PolishCheck.minimumSimilarity)
        #expect(PolishCheck.similarity(original, "天気がいいですね") < PolishCheck.minimumSimilarity)
    }

    @Test func dictionaryWordsMustSurviveUnchanged() {
        let original = "deploy it to kubernetes with Kunal"
        #expect(PolishCheck.keepsDictionaryWords(["Kunal", "GitHub"], from: original, in: "Deploy it to Kubernetes with Kunal."))
        #expect(!PolishCheck.keepsDictionaryWords(["Kunal"], from: original, in: "Deploy it to Kubernetes with Kunaal."))
        // A word that wasn't in the original doesn't have to be there.
        #expect(PolishCheck.keepsDictionaryWords(["GitHub"], from: original, in: "Deploy it."))
        #expect(!PolishCheck.accepts(
            original: original, polished: "Deploy it to Kubernetes with kunal.", keeping: ["Kunal"]
        ))
    }
}

struct PolishBudgetTests {
    @Test func theLimitGrowsWithTheText() {
        let defaults = UserDefaults(suiteName: "SunbabaPolishBudget-\(UUID().uuidString)")!
        #expect(PolishBudget.timeLimit(characters: 0, defaults: defaults) == .seconds(3))
        #expect(PolishBudget.timeLimit(characters: 200, defaults: defaults) == .seconds(3))
        #expect(PolishBudget.timeLimit(characters: 600, defaults: defaults) == .seconds(4))
        #expect(PolishBudget.timeLimit(characters: 2_000, defaults: defaults) == .seconds(8))
    }

    @Test func theBaseCanBeChangedInDefaults() {
        let defaults = UserDefaults(suiteName: "SunbabaPolishBudget-\(UUID().uuidString)")!
        defaults.set(5_000, forKey: "polish.budgetMilliseconds")
        #expect(PolishBudget.timeLimit(characters: 800, defaults: defaults) == .seconds(7))
    }
}

struct PolishRefusalTests {
    private func record(_ text: String = "hello there", language: String? = "en") -> PasteRecord {
        PasteRecord(serial: 1, text: text, processID: 42, pastedAt: Date(), language: language, noteID: UUID())
    }

    private func check(
        _ record: PasteRecord?,
        isBusy: Bool = false,
        hasAccessibility: Bool = true,
        unavailableReason: String? = nil,
        supports: Bool = true
    ) -> PolishRefusal? {
        PolishRefusal.check(
            record: record,
            isBusy: isBusy,
            hasAccessibility: hasAccessibility,
            unavailableReason: unavailableReason,
            supportsLanguage: { _ in supports }
        )
    }

    @Test func aFreshPasteCanBePolished() {
        #expect(check(record()) == nil)
        // An unknown language isn't refused; the model is asked.
        #expect(check(record(language: nil), supports: false) == nil)
    }

    @Test func eachReasonIsGiven() {
        #expect(check(nil) == .nothingToPolish)
        #expect(check(record(" \n")) == .nothingToPolish)
        #expect(check(record(), isBusy: true) == .stillTranscribing)
        var polished = record()
        polished.isPolished = true
        #expect(check(polished) == .alreadyPolished)
        var movedOn = record()
        movedOn.hasMovedOn = true
        #expect(check(movedOn) == .movedOn)
        #expect(check(record(String(repeating: "a", count: 2_001))) == .tooLong)
        #expect(check(record(String(repeating: "a", count: 2_000))) == nil)
        #expect(check(record(), hasAccessibility: false) == .needsAccessibility)
        #expect(check(record(), unavailableReason: "No model") == .unavailable("No model"))
        #expect(check(record(), supports: false) == .unsupportedLanguage)
    }

    @Test func busyComesFirst() {
        // While a dictation is coming, the record is about to change.
        #expect(check(nil, isBusy: true) == .stillTranscribing)
    }

    @Test func thePillMessagesAreTheIssues() {
        #expect(PolishRefusal.alreadyPolished.message == "Already polished")
        #expect(PolishRefusal.movedOn.message == "Can't polish: you've moved on")
        #expect(PolishRefusal.nothingToPolish.message == "Nothing to polish")
        #expect(PolishRefusal.tooLong.message == "Too long")
    }

    @Test func aTrailingLineBreakIsCounted() {
        #expect(record("Hi.\n").characterCount == 4)
        #expect(record("👍🏽 ok").characterCount == 4)
    }
}

struct PolisherPromptTests {
    @Test func onlyDictionaryWordsInTheTextAreListed() {
        let prompt = Polisher.prompt(for: "ask Kunal about it", keeping: ["Kunal", "GitHub", ""])
        #expect(prompt == "Keep these words exactly as written: Kunal\nText to polish:\nask Kunal about it")
        #expect(Polisher.prompt(for: "hi", keeping: []) == "Text to polish:\nhi")
    }

    @Test func quotesAroundTheWholeAnswerAreTakenOff() {
        #expect(Polisher.unwrapped(" \"Hello there.\"\n", original: "hello there") == "Hello there.")
        #expect(Polisher.unwrapped("“Hello there.”", original: "hello there") == "Hello there.")
        // Unless the original was quoted too, or the quotes are inside.
        #expect(Polisher.unwrapped("\"Hi,\" she said.", original: "hi she said") == "\"Hi,\" she said.")
        #expect(Polisher.unwrapped("\"Stop\"", original: "\"stop\"") == "\"Stop\"")
        #expect(Polisher.unwrapped("\"a\" and \"b\"", original: "a and b") == "\"a\" and \"b\"")
    }
}

struct PolishPillTests {
    @Test func polishingShowsUntilItEnds() {
        #expect(PillState.current(isListening: false, pendingTranscriptions: 0, result: nil, isPolishing: true) == .polishing)
        #expect(PillState.polishing.text == "Polishing…")
        // A dictation started meanwhile shows first.
        #expect(PillState.current(isListening: true, pendingTranscriptions: 0, result: nil, isPolishing: true) == .listening)
        #expect(PillState.current(isListening: false, pendingTranscriptions: 1, result: nil, isPolishing: true) == .transcribing)
        // An earlier result waits.
        #expect(PillState.current(isListening: false, pendingTranscriptions: 0, result: .done, isPolishing: true) == .polishing)
    }
}

struct PolishShortcutTests {
    private let fn = Shortcut.fn

    @Test func theDefaultIsControlOptionP() {
        let defaults = UserDefaults(suiteName: "SunbabaPolishTests-\(UUID().uuidString)")!
        #expect(ShortcutStore.polishLast(defaults: defaults).load() == .controlOptionP)
        #expect(Shortcut.controlOptionP.canPolish(
            besides: fn, savingNotes: .controlOptionS, pasting: .controlOptionV, redoing: .controlOptionR
        ))
    }

    @Test func itCannotTakeAnotherShortcutsKeys() {
        let taken = Shortcut.controlOptionP
        let others: [Shortcut] = [.controlOptionS, .controlOptionV, .controlOptionR]
        #expect(!taken.canPolish(besides: taken, savingNotes: others[0], pasting: others[1], redoing: others[2]))
        #expect(!taken.canPolish(besides: fn, savingNotes: taken, pasting: others[1], redoing: others[2]))
        #expect(!taken.canPolish(besides: fn, savingNotes: others[0], pasting: taken, redoing: others[2]))
        #expect(!taken.canPolish(besides: fn, savingNotes: others[0], pasting: others[1], redoing: taken))
        #expect(!Shortcut.controlOptionSpace.canPolish(besides: fn, savingNotes: others[0], pasting: others[1], redoing: others[2]))
        #expect(!fn.canPolish(besides: fn, savingNotes: others[0], pasting: others[1], redoing: others[2]))
    }
}

struct PolishStorageTests {
    private func makeStore() throws -> (NotesStore, URL) {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("SunbabaPolishTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try NotesStore(url: folder.appendingPathComponent("Notes.sqlite")), folder)
    }

    @Test func historyAndTheNoteGetThePolishedText() throws {
        let (store, folder) = try makeStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        var keeper = DictationKeeper()
        let dictation = Note(rawTranscript: "um so its done", cleanedText: "so its done")
        try keeper.record(dictation, in: store, keepsHistory: true, savesEveryNote: true)

        try keeper.polished(dictation.id, from: "so its done", to: "So, it's done.", in: store)

        #expect(try store.history().first?.cleanedText == "So, it's done.")
        #expect(try store.history().first?.rawTranscript == "um so its done")
        #expect(try store.note(id: dictation.id)?.cleanedText == "So, it's done.")
        #expect(try store.note(id: dictation.id)?.rawTranscript == "um so its done")
        #expect(keeper.last?.cleanedText == "So, it's done.")
    }

    @Test func anEditedNoteIsLeftAlone() throws {
        let (store, folder) = try makeStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        var keeper = DictationKeeper()
        let dictation = Note(rawTranscript: "so its done", cleanedText: "so its done")
        try keeper.record(dictation, in: store, keepsHistory: true, savesEveryNote: true)
        try store.revise(id: dictation.id, cleanedText: "edited by hand")

        try keeper.polished(dictation.id, from: "so its done", to: "So, it's done.", in: store)

        #expect(try store.note(id: dictation.id)?.cleanedText == "edited by hand")
        #expect(try store.history().first?.cleanedText == "So, it's done.")
    }

    @Test func withHistoryOffAndNoNoteNothingIsStored() throws {
        let (store, folder) = try makeStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        var keeper = DictationKeeper()
        let dictation = Note(rawTranscript: "so its done", cleanedText: "so its done")
        try keeper.record(dictation, in: store, keepsHistory: false, savesEveryNote: false)

        try keeper.polished(dictation.id, from: "so its done", to: "So, it's done.", in: store)

        #expect(try store.history().isEmpty)
        #expect(try store.count() == 0)
        #expect(try store.reviseHistory(id: dictation.id, cleanedText: "x") == false)
    }
}
