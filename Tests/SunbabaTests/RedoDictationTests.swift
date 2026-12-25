import Carbon.HIToolbox
import Foundation
import Testing
@testable import Sunbaba

struct LastAudioTests {
    private func audio(seconds: Double = 1, value: Float = 0.1) -> CapturedAudio {
        CapturedAudio(samples: Array(repeating: value, count: Int(seconds * 16_000)), sampleRate: 16_000)
    }

    private func settings() -> DictationSettings {
        DictationSettings(global: Preferences(defaults: UserDefaults(suiteName: "SunbabaRedoTests-\(UUID().uuidString)")!))
    }

    private func keep(_ lastAudio: inout LastAudio, number: Int, value: Float = 0.1, seconds: Double = 1) {
        lastAudio.keep(audio(seconds: seconds, value: value), number: number, settings: settings(), target: nil)
    }

    @Test func aNewDictationReplacesTheKeptAudio() {
        var lastAudio = LastAudio()
        keep(&lastAudio, number: 1, value: 0.1)
        lastAudio.produced(number: 1, id: UUID(), text: "first")

        keep(&lastAudio, number: 2, value: 0.2)

        #expect(lastAudio.kept?.number == 2)
        #expect(lastAudio.kept?.audio.samples.first == 0.2)
        // Nothing of the first one is carried over.
        #expect(lastAudio.redoableID == nil)
        #expect(lastAudio.kept?.text == nil)
        #expect(!lastAudio.holds(1))
        #expect(lastAudio.holds(2))
    }

    @Test func anAccidentalTapKeepsTheEarlierDictation() {
        var lastAudio = LastAudio()
        keep(&lastAudio, number: 1)

        keep(&lastAudio, number: 2, seconds: 0.1)

        #expect(lastAudio.kept?.number == 1)
    }

    @Test func anOlderDictationFinishingLateChangesNothing() {
        var lastAudio = LastAudio()
        keep(&lastAudio, number: 1)
        keep(&lastAudio, number: 2)

        lastAudio.produced(number: 1, id: UUID(), text: "late")
        lastAudio.drop(number: 1)

        #expect(lastAudio.kept?.number == 2)
        #expect(lastAudio.redoableID == nil)
    }

    @Test func theEntryIsRedoableOnceItsTextIsIn() {
        var lastAudio = LastAudio()
        let id = UUID()
        keep(&lastAudio, number: 1)
        #expect(lastAudio.redoableID == nil)

        lastAudio.produced(number: 1, id: id, text: "hello")

        #expect(lastAudio.redoableID == id)
        #expect(lastAudio.kept?.text == "hello")
    }

    @Test func turningTheSettingOffDropsTheAudioAndKeepsNoMore() {
        var lastAudio = LastAudio()
        keep(&lastAudio, number: 1)

        lastAudio.isEnabled = false

        #expect(lastAudio.kept == nil)
        keep(&lastAudio, number: 2)
        #expect(lastAudio.kept == nil)

        lastAudio.isEnabled = true
        // What was dropped doesn't come back.
        #expect(lastAudio.kept == nil)
        keep(&lastAudio, number: 3)
        #expect(lastAudio.kept?.number == 3)
    }

    @Test func droppingForgetsTheAudio() {
        var lastAudio = LastAudio()
        keep(&lastAudio, number: 1)

        lastAudio.drop()

        #expect(lastAudio.kept == nil)
        #expect(!lastAudio.holds(1))
    }

    @Test func theSettingIsOnUnlessTurnedOff() {
        let preferences = Preferences(defaults: UserDefaults(suiteName: "SunbabaRedoTests-\(UUID().uuidString)")!)
        #expect(preferences.keepsLastAudio)

        preferences.keepsLastAudio = false

        #expect(!preferences.keepsLastAudio)
    }
}

struct RedoAvailabilityTests {
    private let variants: [Speed: String] = [.faster: "small", .auto: "medium", .moreAccurate: "large"]

    private func check(
        isEnabled: Bool = true, hasAudio: Bool = true, isBusy: Bool = false,
        variants: [Speed: String]? = nil, isDownloaded: Bool = true
    ) -> RedoAvailability {
        RedoAvailability.check(
            isEnabled: isEnabled, hasAudio: hasAudio, isBusy: isBusy,
            variants: variants ?? self.variants, isDownloaded: { _ in isDownloaded }
        )
    }

    /// The Speed setting isn't an input: only the More accurate model is used.
    @Test func itAlwaysUsesTheMoreAccurateModel() {
        #expect(check() == .ready("large"))
    }

    @Test func itIsUnavailableWithTheSettingOff() {
        #expect(check(isEnabled: false) == .turnedOff)
    }

    @Test func itSaysWhenThereIsNothingToRedo() {
        #expect(check(hasAudio: false) == .nothingKept)
    }

    @Test func itWaitsForADictationInProgress() {
        #expect(check(isBusy: true) == .busy)
    }

    /// Never falls back to the Auto model.
    @Test func itSaysWhenThisMacHasNoMoreAccurateModel() {
        #expect(check(variants: [.auto: "large"]) == .noModel)
    }

    @Test func itOffersTheDownloadWhenTheModelIsMissing() {
        #expect(check(isDownloaded: false) == .needsDownload("large"))
    }
}

struct PastedRangeTests {
    private func untouched(_ pasted: String, at location: Int, in value: String, cursor: Int? = nil, selected: Int = 0) -> Bool {
        let range = PastedRange(location: location, text: pasted)
        return range.isUntouched(
            value: value,
            selection: NSRange(location: cursor ?? location + (pasted as NSString).length, length: selected)
        )
    }

    @Test func theTextWithTheCursorAfterItIsUntouched() {
        #expect(untouched("world", at: 6, in: "hello world"))
        #expect(untouched("world", at: 6, in: "hello world and more"))
    }

    @Test func offsetsCountUTF16LikeAccessibility() {
        // The emoji takes two UTF-16 units and Devanagari marks one each.
        #expect(untouched("नमस्ते 👋", at: 3, in: "a: नमस्ते 👋"))
    }

    @Test func editedTextIsNotReplaced() {
        #expect(!untouched("world", at: 6, in: "hello World"))
        #expect(!untouched("world", at: 6, in: "hello wor"))
    }

    @Test func aMovedCursorOrASelectionIsNotReplaced() {
        #expect(!untouched("world", at: 6, in: "hello world", cursor: 3))
        #expect(!untouched("world", at: 6, in: "hello world!", cursor: 12))
        #expect(!untouched("world", at: 6, in: "hello world", selected: 1))
    }

    @Test func aRangeOutsideTheTextIsNotReplaced() {
        #expect(!untouched("world", at: 40, in: "hello"))
        #expect(!untouched("world", at: -1, in: "world"))
        #expect(!untouched("", at: 0, in: "world"))
    }
}

struct RedoCountingTests {
    @Test func aDictationStillWaitingIsCountedOnceAsItsRedo() {
        var uncounted = UncountedDictation()
        let old = UUID(), new = UUID()
        uncounted.hold(HeldDictation(id: old, text: "wrong", seconds: 2))

        let counting = uncounted.redone(old, as: new, text: "right words")

        #expect(counting == HeldDictation(id: new, text: "right words", seconds: 2))
        #expect(uncounted.waiting(old) == nil)
        #expect(uncounted.waiting(new) == counting)
    }

    @Test func aDictationAlreadyCountedIsNotCountedAgain() {
        var uncounted = UncountedDictation()

        #expect(uncounted.redone(UUID(), as: UUID(), text: "right") == nil)
    }
}

@MainActor
struct RedoButtonTests {
    @Test func theButtonShowsOnlyOnTheNewestEntryWithTheAudio() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("SunbabaRedoTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try NotesStore(url: folder.appendingPathComponent("Notes.sqlite"))
        let older = Note(createdAt: Date(timeIntervalSince1970: 1), rawTranscript: "older")
        let newest = Note(createdAt: Date(timeIntervalSince1970: 2), rawTranscript: "newest")
        try store.addHistory(older)
        try store.addHistory(newest)
        let model = NotesModel(store: store)

        #expect(!model.canRedo(newest))
        model.redoableID = newest.id
        #expect(model.canRedo(newest))
        #expect(!model.canRedo(older))
        // With History off, the audio belongs to a dictation that isn't listed.
        model.redoableID = UUID()
        #expect(!model.canRedo(newest))
        model.redoableID = older.id
        #expect(!model.canRedo(older))
    }
}

struct RedoShortcutTests {
    private let fn = Shortcut.fn

    @Test func theDefaultIsControlOptionR() {
        let defaults = UserDefaults(suiteName: "SunbabaRedoTests-\(UUID().uuidString)")!
        #expect(ShortcutStore.redoLast(defaults: defaults).load() == .controlOptionR)
        #expect(Shortcut.controlOptionR.canRedo(besides: fn, savingNotes: .controlOptionS, pasting: .controlOptionV))
    }

    @Test func itCannotTakeAnotherShortcutsKeys() {
        let taken = Shortcut.controlOptionR
        #expect(!taken.canRedo(besides: taken, savingNotes: .controlOptionS, pasting: .controlOptionV))
        #expect(!taken.canRedo(besides: fn, savingNotes: taken, pasting: .controlOptionV))
        #expect(!taken.canRedo(besides: fn, savingNotes: .controlOptionS, pasting: taken))
        #expect(!Shortcut.controlOptionSpace.canRedo(besides: fn, savingNotes: .controlOptionS, pasting: .controlOptionV))
        #expect(!fn.canRedo(besides: fn, savingNotes: .controlOptionS, pasting: .controlOptionV))
    }
}
