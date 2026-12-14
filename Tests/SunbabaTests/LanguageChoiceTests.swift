import Foundation
import Testing
@testable import Sunbaba

struct LanguageChoiceTests {
    // MARK: Pinned list

    @Test func pinnedCodesAreTidied() {
        let choice = LanguageChoice(pinned: [" EN ", "hi", "en-GB", "", "hi_IN", "fr"])
        #expect(choice.pinned == ["en", "hi", "fr"])
    }

    @Test func unknownCodesAreDropped() {
        let choice = LanguageChoice(pinned: ["en", "xx", "hi"], known: ["en", "hi", "fr"])
        #expect(choice.pinned == ["en", "hi"])
    }

    @Test func nothingPinnedIsAuto() {
        #expect(LanguageChoice(pinned: []).isAuto)
        #expect(LanguageChoice(pinned: ["", " "]).isAuto)
        #expect(!LanguageChoice(pinned: ["hi"]).isAuto)
    }

    // MARK: Plan

    @Test func autoDetectsAnyLanguage() {
        #expect(LanguageChoice(pinned: []).plan(modelIsMultilingual: true) == .detectAny)
    }

    @Test func oneLanguageIsUsedWithoutDetecting() {
        #expect(LanguageChoice(pinned: ["hi"]).plan(modelIsMultilingual: true) == .fixed("hi", .pinned))
    }

    @Test func severalLanguagesAreDetectedAmong() {
        #expect(LanguageChoice(pinned: ["en", "hi"]).plan(modelIsMultilingual: true) == .detectAmong(["en", "hi"]))
    }

    @Test func englishOnlyModelsAreAlwaysEnglish() {
        for pinned in [[], ["hi"], ["hi", "fr"]] {
            #expect(LanguageChoice(pinned: pinned).plan(modelIsMultilingual: false) == .fixed("en", .englishOnlyModel))
        }
    }

    // MARK: Pick

    @Test func detectedPinnedLanguageIsUsed() {
        #expect(LanguageChoice.pick(detected: "hi", among: ["en", "hi"]) == .init(code: "hi", how: .detected))
        #expect(LanguageChoice.pick(detected: "EN", among: ["en", "hi"]) == .init(code: "en", how: .detected))
    }

    @Test func otherDetectedLanguageFallsBackToTheFirst() {
        #expect(LanguageChoice.pick(detected: "ur", among: ["hi", "en"]) == .init(code: "hi", how: .fallback))
    }

    @Test func failedDetectionFallsBackToTheFirst() {
        #expect(LanguageChoice.pick(detected: nil, among: ["en", "hi"]) == .init(code: "en", how: .fallback))
    }

    // MARK: Models

    @Test func englishOnlyModelsAreKnownByName() {
        #expect(LanguageChoice.isEnglishOnly(variant: "openai_whisper-small.en"))
        #expect(LanguageChoice.isEnglishOnly(variant: "distil-whisper_distil-large-v3_594MB"))
        #expect(!LanguageChoice.isEnglishOnly(variant: "openai_whisper-large-v3-v20240930_626MB"))
        #expect(!LanguageChoice.isEnglishOnly(variant: "openai_whisper-small"))
    }

    // MARK: Options

    @Test func optionsHaveOneEntryPerCodeSortedByName() {
        let whisper = ["english": "en", "hindi": "hi", "spanish": "es", "castilian": "es", "german": "de"]
        let options = LanguageChoice.options(from: whisper) { _ in nil }
        #expect(options.map(\.code) == ["es", "en", "de", "hi"])
        // Of two names, the first alphabetically is used, so it never changes.
        #expect(options.first?.name == "Castilian")
    }

    @Test func optionsUseTheDisplayNameWhenThereIsOne() {
        let options = LanguageChoice.options(from: ["hindi": "hi", "english": "en"]) { code in
            code == "hi" ? "हिन्दी" : nil
        }
        #expect(options == [.init(code: "en", name: "English"), .init(code: "hi", name: "हिन्दी")])
    }

    @Test func summariesReadAsAList() {
        let names = ["en": "English", "hi": "Hindi", "fr": "French"]
        let name = { (code: String) in names[code] ?? code }
        #expect(LanguageChoice.summary(of: [], name: name) == "Auto")
        #expect(LanguageChoice.summary(of: ["hi"], name: name) == "Hindi")
        #expect(LanguageChoice.summary(of: ["en", "hi"], name: name) == "English and Hindi")
        #expect(LanguageChoice.summary(of: ["en", "hi", "fr"], name: name) == "English, Hindi and French")
    }
}
