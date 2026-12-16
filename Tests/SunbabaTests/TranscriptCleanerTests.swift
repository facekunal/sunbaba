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
        #expect(cleaned("Uh, yes.") == "Yes.")
    }

    @Test func wordsInCapitalsAreAbbreviations() {
        #expect(cleaned("Take him to the ER.") == "Take him to the ER.")
        #expect(cleaned("Um, take him to the ER.") == "Take him to the ER.")
    }

    @Test func lineBreaksSurvive() {
        #expect(cleaned("Dear Sam,\num, meet at 4") == "Dear Sam,\nmeet at 4")
        #expect(cleaned("First line\nI I think so") == "First line\nI think so")
        #expect(cleaned("Okay um\n") == "Okay\n")
    }

    @Test func aSentenceOfOnlyFillersDisappears() {
        #expect(cleaned("Um. Okay, let's start.") == "Okay, let's start.")
        #expect(cleaned("Um, uh.") == "")
    }

    @Test func severalFillersInARow() {
        #expect(cleaned("So, um, uh, the plan is fine.") == "So the plan is fine.")
        // A comma that closes a list item or an aside stays.
        #expect(cleaned("Pick up milk, eggs, um, bread.") == "Pick up milk, eggs, bread.")
        #expect(cleaned("The budget is, like, um, about 10% over.") == "The budget is, like, about 10% over.")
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

    @Test func repeatedPhraseIsCollapsed() {
        #expect(cleaned("We should we should go.") == "We should go.")
        #expect(cleaned("I think, I think we should go.") == "I think we should go.")
        #expect(cleaned("We should we should we should go.") == "We should go.")
        #expect(cleaned("Okay. We should we should go.") == "Okay. We should go.")
    }

    @Test func multiWordRestartIsCollapsed() {
        #expect(cleaned("Can you send- can you send it?") == "Can you send it?")
        #expect(cleaned("Tell her... tell her I said hi.") == "Tell her I said hi.")
    }

    @Test func intendedPhraseRepeatsStay() {
        #expect(cleaned("Thank you, thank you, everyone.") == "Thank you, thank you, everyone.")
        #expect(cleaned("Come on, come on, we're late.") == "Come on, come on, we're late.")
        #expect(cleaned("Dear Sam,\nDear Sam, hi") == "Dear Sam,\nDear Sam, hi")
    }

    @Test func countsRepeatedPhraseWords() {
        let result = TranscriptCleaner.clean("We should we should go.", language: "en")
        #expect(result.removedRepeats == 2)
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

    @Test func hindiFillersGoInBothScripts() {
        #expect(cleaned("मुझे कल, उम्म, ऑफिस जाना है।", "hi") == "मुझे कल ऑफिस जाना है।")
        #expect(cleaned("Kal meeting hai, um, 4 baje.", "hi") == "Kal meeting hai 4 baje.")
        #expect(cleaned("हम्म, ठीक है।", "hi") == "ठीक है।")
    }

    @Test func hindiDandaEndsASentence() {
        #expect(cleaned("मीटिंग अच्छी थी, उम्म।", "hi") == "मीटिंग अच्छी थी।")
        #expect(cleaned("मीटिंग अच्छी थी, उम्म। फिर हम गए।", "hi") == "मीटिंग अच्छी थी। फिर हम गए।")
    }

    @Test func hindiWordsThatLookLikeFillersStay() {
        #expect(cleaned("हम कल चलेंगे।", "hi") == "हम कल चलेंगे।")
        #expect(cleaned("मैं धीरे धीरे चलूँगा।", "hi") == "मैं धीरे धीरे चलूँगा।")
    }

    @Test func hindiStumblesGo() {
        #expect(cleaned("मैं मैं कल आऊँगा।", "hi") == "मैं कल आऊँगा।")
    }

    @Test func hindiCorrectionPhrasesAreNoticed() {
        let hindi = FillerLexicon.forLanguage("hi")!
        #expect(hindi.mightHoldCorrection("तीन बजे, मेरा मतलब चार बजे।"))
        #expect(hindi.mightHoldCorrection("Teen baje, sorry, chaar baje."))
        #expect(!hindi.mightHoldCorrection("कल मिलते हैं।"))
    }

    @Test func regionalLanguageCodesUseTheBaseList() {
        #expect(FillerLexicon.forLanguage("en-GB") != nil)
        #expect(FillerLexicon.forLanguage("EN") != nil)
        #expect(FillerLexicon.forLanguage("zh") == nil)
    }
}

struct SelfCorrectionTests {
    private func deleting(_ indices: Set<Int>, from text: String) -> String? {
        TranscriptCleaner.deleting(words: indices, from: text)
    }

    // MARK: Deleting the words the model picked

    @Test func takesOutTheWordsAndTheCorrectionPhrase() {
        #expect(deleting([3, 4, 5], from: "Let's meet at 3, no wait, 4 pm.") == "Let's meet at 4 pm.")
        #expect(deleting([3, 4], from: "Send it to John, sorry, Jane.") == "Send it to Jane.")
    }

    @Test func aFullStopInsideTheCorrectionDoesNotSplitTheSentence() {
        #expect(deleting([2, 3, 4], from: "Call Mom tomorrow. No wait, today.") == "Call Mom today.")
    }

    @Test func aCorrectionEndingInANameOrDayKeepsTheSentence() {
        #expect(deleting([2, 3, 4], from: "Call Mom tomorrow. No wait, Tuesday.") == "Call Mom Tuesday.")
        #expect(deleting([3, 4], from: "Send it to John. Sorry, Priya.") == "Send it to Priya.")
    }

    @Test func lineBreaksSurviveACorrection() {
        #expect(deleting([4, 5, 6], from: "Dear Sam,\nmeet at 3 no wait 4") == "Dear Sam,\nmeet at 4")
        #expect(deleting([2, 3], from: "Meet at 3 sorry 4\n") == "Meet at 4\n")
    }

    @Test func correctionAtTheStartCapitalizesWhatFollows() {
        #expect(deleting([0, 1], from: "No wait, make it Friday.") == "Make it Friday.")
    }

    @Test func nothingToDeleteReturnsTheTextAsIs() {
        #expect(deleting([], from: "Meet at 4 pm.") == "Meet at 4 pm.")
    }

    @Test func answersThatLookWrongAreRefused() {
        // Out of range.
        #expect(deleting([7], from: "Meet at 4 pm.") == nil)
        #expect(deleting([-1], from: "Meet at 4 pm.") == nil)
        // More than half the words, or all of them.
        #expect(deleting([0, 1, 2], from: "Meet at 4 pm.") == nil)
        #expect(deleting([0], from: "Hello.") == nil)
    }

    @Test func halfTheWordsIsStillAllowed() {
        #expect(deleting([0, 1], from: "Tuesday, sorry, Wednesday works.") == "Wednesday works.")
    }

    // MARK: When to ask the model

    @Test func correctionPhrasesAreNoticed() {
        let english = FillerLexicon.forLanguage("en")!
        #expect(english.mightHoldCorrection("Let's meet at 3, no wait, 4 pm."))
        #expect(english.mightHoldCorrection("Send it to John, I mean Jane."))
        #expect(english.mightHoldCorrection("At 3, no, 4."))
        #expect(english.mightHoldCorrection("Scratch that."))
        #expect(!english.mightHoldCorrection("I like it, so I bought it."))
        #expect(!english.mightHoldCorrection("Nobody knows."))
    }

    @Test func otherLanguagesHaveTheirOwnPhrases() {
        #expect(FillerLexicon.forLanguage("de")!.mightHoldCorrection("Um drei, ich meine um vier."))
        #expect(FillerLexicon.forLanguage("fr")!.mightHoldCorrection("À trois, non attends, à quatre."))
        #expect(FillerLexicon.forLanguage("es")!.mightHoldCorrection("A las tres, perdón, a las cuatro."))
    }

    @Test func wordsAreNumberedFromOneForTheModel() {
        #expect(SelfCorrector.numberedPrompt(for: ["meet", "at", "3,"]) == "Dictated text: 1:meet 2:at 3:3,")
    }

    // MARK: Time limit

    @Test func quickWorkReturnsItsResult() async throws {
        let value = try await Deadline.run(within: .seconds(2)) { 42 }
        #expect(value == 42)
    }

    @Test func slowWorkGivesUpWithoutWaiting() async throws {
        let started = ContinuousClock.now
        let value = try await Deadline.run(within: .milliseconds(50)) { () async throws -> Int in
            // Ignores cancellation on purpose.
            try? await Task.sleep(for: .seconds(3))
            return 1
        }
        #expect(value == nil)
        #expect(ContinuousClock.now - started < .seconds(1))
    }
}
