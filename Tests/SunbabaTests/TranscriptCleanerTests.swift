import Testing
@testable import Sunbaba

struct TranscriptCleanerTests {
    private func cleaned(_ text: String, _ language: String? = "en") -> String {
        TranscriptCleaner.clean(text, language: language).text
    }

    // MARK: Fillers

    @Test func fillerBetweenCommasGoesWithItsCommas() {
        #expect(cleaned("Can you, uh, send it today?") == "Can you send it today?")
        #expect(cleaned("I went, um, home.") == "I went home.")
    }

    @Test func fillerAtTheStartCapitalizesTheNextWord() {
        #expect(cleaned("Um, so I think we should go.") == "So I think we should go.")
        #expect(cleaned("Uh I think so.") == "I think so.")
    }

    @Test func fillerAfterASentenceCapitalizesTheNextWord() {
        #expect(cleaned("Hello. Um, how are you?") == "Hello. How are you?")
    }

    @Test func fillerWithoutPunctuationIsJustDropped() {
        #expect(cleaned("and then uh we left") == "and then we left")
    }

    @Test func fillerEndingASentenceHandsOverItsFullStop() {
        #expect(cleaned("It was great, um.") == "It was great.")
        #expect(cleaned("Should we go, uh?") == "Should we go?")
        #expect(cleaned("It was great, um. Then we left.") == "It was great. Then we left.")
    }

    @Test func fillerAtTheEndTakesADanglingCommaWithIt() {
        #expect(cleaned("Let's go, um") == "Let's go")
    }

    @Test func longerSpellingsAndCapitalsMatch() {
        #expect(cleaned("Ummm, okay.") == "Okay.")
        #expect(cleaned("We could, hmmm, wait.") == "We could wait.")
        #expect(cleaned("UH, yes.") == "Yes.")
    }

    @Test func aSentenceOfOnlyFillersDisappears() {
        #expect(cleaned("Um. Okay, let's start.") == "Okay, let's start.")
        #expect(cleaned("Um, uh.") == "")
    }

    @Test func severalFillersInARow() {
        #expect(cleaned("So, um, uh, the plan is fine.") == "So the plan is fine.")
    }

    // MARK: Repeats

    @Test func plainRepeatOfAStutterWordIsCollapsed() {
        #expect(cleaned("I I think we should go.") == "I think we should go.")
        #expect(cleaned("Put it on the the table.") == "Put it on the table.")
    }

    @Test func commaRepeatOfAStutterWordIsCollapsed() {
        #expect(cleaned("I, I think so.") == "I think so.")
    }

    @Test func dashOrEllipsisRestartIsCollapsedForAnyWord() {
        #expect(cleaned("We- we should go.") == "We should go.")
        #expect(cleaned("Send the... the report.") == "Send the report.")
        #expect(cleaned("It's on Monday— Monday morning.") == "It's on Monday morning.")
    }

    @Test func hyphenatedStutterIsCollapsed() {
        #expect(cleaned("I-I think so.") == "I think so.")
        #expect(cleaned("I-I-I don't know.") == "I don't know.")
    }

    @Test func tripleRepeatIsCollapsed() {
        #expect(cleaned("I, I, I think so.") == "I think so.")
    }

    @Test func fillerAndRestartTogether() {
        #expect(cleaned("Um, we- we should, uh, go.") == "We should go.")
    }

    @Test func countsWhatWasRemoved() {
        let result = TranscriptCleaner.clean("Um, I I think, uh, so.", language: "en")
        #expect(result.text == "I think so.")
        #expect(result.removedFillers == 2)
        #expect(result.removedRepeats == 1)
    }

    // MARK: Left alone

    @Test func cleanTextIsReturnedExactly() {
        let text = "Meet me at 3pm  near the station."
        let result = TranscriptCleaner.clean(text, language: "en")
        #expect(result.text == text)
        #expect(!result.changed)
    }

    @Test func wordsThatCanBeContentStay() {
        #expect(cleaned("I like it, you know, so I bought it.") == "I like it, you know, so I bought it.")
    }

    @Test func intendedRepeatsStay() {
        #expect(cleaned("No, no, that's fine.") == "No, no, that's fine.")
        #expect(cleaned("It was very very good.") == "It was very very good.")
        #expect(cleaned("I knew that that was wrong.") == "I knew that that was wrong.")
        #expect(cleaned("He had had enough.") == "He had had enough.")
        #expect(cleaned("It was so-so and then bye-bye.") == "It was so-so and then bye-bye.")
    }

    @Test func fillerSpellingsInsideOtherWordsStay() {
        #expect(cleaned("The umbrella and the hummus.") == "The umbrella and the hummus.")
        #expect(cleaned("To err is human.") == "To err is human.")
        #expect(cleaned("It is 5 mm wide.") == "It is 5 mm wide.")
    }

    @Test func fillerInsideQuotesOrBracketsStays() {
        #expect(cleaned("She said \"um\" a lot.") == "She said \"um\" a lot.")
    }

    @Test func numbersAreNotTreatedAsRepeats() {
        #expect(cleaned("The code is 1, 1, 2.") == "The code is 1, 1, 2.")
    }

    // MARK: Languages

    @Test func unknownOrMissingLanguageIsLeftAlone() {
        #expect(cleaned("Um, I I think so.", nil) == "Um, I I think so.")
        #expect(cleaned("Um, I I think so.", "ja") == "Um, I I think so.")
    }

    @Test func portugueseUmIsAWord() {
        #expect(cleaned("Eu tenho um carro.", "pt") == "Eu tenho um carro.")
    }

    @Test func germanFillersGoButErStays() {
        #expect(cleaned("Ich glaube, äh, er kommt morgen.", "de") == "Ich glaube er kommt morgen.")
        #expect(cleaned("Die Frau, die die Zeitung liest.", "de") == "Die Frau, die die Zeitung liest.")
    }

    @Test func frenchAndSpanishFillersGo() {
        #expect(cleaned("Je pense, euh, que oui.", "fr") == "Je pense que oui.")
        #expect(cleaned("Eh, vamos mañana.", "es") == "Vamos mañana.")
    }

    @Test func regionalLanguageCodesUseTheBaseList() {
        #expect(FillerLexicon.forLanguage("en-GB") != nil)
        #expect(FillerLexicon.forLanguage("EN") != nil)
        #expect(FillerLexicon.forLanguage("zh") == nil)
    }
}
