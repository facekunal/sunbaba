import Testing
@testable import Sunbaba

struct SpokenPunctuationTests {
    private func punctuated(_ text: String, _ language: String? = "en") -> String {
        SpokenPunctuation.apply(text, language: language).text
    }

    // MARK: Marks

    @Test func spokenMarksBecomePunctuation() {
        #expect(punctuated("Hello comma how are you question mark") == "Hello, how are you?")
        #expect(punctuated("See you soon full stop") == "See you soon.")
        #expect(punctuated("Note, colon, buy milk") == "Note: buy milk")
        #expect(punctuated("This is fine semicolon that is not") == "This is fine; that is not")
        #expect(punctuated("That's amazing exclamation mark") == "That's amazing!")
        #expect(punctuated("Write it full-stop") == "Write it.")
    }

    @Test func spokenMarkReplacesWhispersGuess() {
        #expect(punctuated("Hello, comma, how are you? Question mark.") == "Hello, how are you?")
        #expect(punctuated("See you soon. Full stop.") == "See you soon.")
    }

    @Test func spokenCommaUndoesWhispersNewSentence() {
        #expect(punctuated("Hello. Comma. How are you?") == "Hello, how are you?")
        // "I" and acronyms keep their capitals.
        #expect(punctuated("Wait. Comma. I think so") == "Wait, I think so")
        #expect(punctuated("Ship it. Comma. NASA said") == "Ship it, NASA said")
    }

    @Test func fullStopStartsANewSentence() {
        #expect(punctuated("See you soon full stop see you later") == "See you soon. See you later")
    }

    @Test func twoSpokenMarksBothStay() {
        #expect(punctuated("Really question mark exclamation mark") == "Really?!")
    }

    @Test func markBeforeAnyWordsIsDropped() {
        #expect(punctuated("Comma hello") == "Hello")
    }

    // MARK: Words that are also content

    @Test func periodOnlyCountsAfterAPause() {
        #expect(punctuated("I'm done, period.") == "I'm done.")
        #expect(punctuated("I'm done. Period. Thanks") == "I'm done. Thanks")
        #expect(punctuated("Let's extend the trial period") == "Let's extend the trial period")
        #expect(punctuated("The trial period ends Friday.") == "The trial period ends Friday.")
    }

    @Test func colonOnlyCountsAfterAPause() {
        #expect(punctuated("Note. Colon. Buy milk") == "Note: buy milk")
        #expect(punctuated("I had colon cancer screening") == "I had colon cancer screening")
    }

    @Test func newLineNeedsAPauseOnOneSide() {
        #expect(punctuated("Thanks, new line see you") == "Thanks,\nsee you")
        #expect(punctuated("We sell two new line items") == "We sell two new line items")
    }

    @Test func abbreviationKeepsItsFullStop() {
        #expect(punctuated("Meet me at 5 p.m. comma then we leave") == "Meet me at 5 p.m., then we leave")
        #expect(punctuated("Is it 5 p.m. question mark") == "Is it 5 p.m.?")
        #expect(punctuated("Bring pens, paper, etc. full stop") == "Bring pens, paper, etc.")
    }

    @Test func commandAfterADeterminerIsAWord() {
        #expect(punctuated("Put a comma here") == "Put a comma here")
        #expect(punctuated("Add a full stop after it") == "Add a full stop after it")
        #expect(punctuated("Cancer of the colon is treatable.") == "Cancer of the colon is treatable.")
        #expect(punctuated("Add an Oxford comma here") == "Add an Oxford comma here")
        #expect(punctuated("The car came to a complete full stop") == "The car came to a complete full stop")
    }

    // MARK: Quotes

    @Test func quoteUnquoteWrapsTheWordsBetween() {
        #expect(punctuated("He said quote I'm tired unquote") == "He said \"I'm tired\"")
        #expect(punctuated("He said that quote I'm late unquote") == "He said that \"I'm late\"")
        #expect(punctuated("Open quote hello close quote she said") == "\"Hello\" she said")
    }

    @Test func whispersPunctuationAroundQuotesIsTidied() {
        #expect(punctuated("He said, quote, I'm tired, unquote.") == "He said, \"I'm tired\".")
        #expect(punctuated("He said, quote, I'm tired. Unquote.") == "He said, \"I'm tired.\"")
    }

    @Test func loneQuoteStaysAWord() {
        #expect(punctuated("Can you get a quote for the roof?") == "Can you get a quote for the roof?")
        #expect(punctuated("I'll quote you on that.") == "I'll quote you on that.")
    }

    @Test func bracketsWrapTheWordsBetween() {
        #expect(punctuated("Call me open bracket after six close bracket") == "Call me (after six)")
        #expect(punctuated("The report open parenthesis draft close parenthesis is ready full stop") == "The report (draft) is ready.")
        #expect(punctuated("Call me, open bracket, after six, close bracket.") == "Call me, (after six).")
    }

    @Test func loneBracketStaysWords() {
        #expect(punctuated("Open bracket notation is common.") == "Open bracket notation is common.")
        #expect(punctuated("Add an open bracket here close bracket") == "Add an open bracket here close bracket")
    }

    @Test func quoteUnquoteTogetherQuotesTheNextWord() {
        #expect(punctuated("He's a quote unquote expert.") == "He's a \"expert\".")
    }

    // MARK: Line breaks

    @Test func newLineAndNewParagraphBreakTheText() {
        #expect(punctuated("Dear John comma new line thanks for the update full stop")
            == "Dear John,\nthanks for the update.")
        #expect(punctuated("First point full stop new paragraph second point")
            == "First point.\n\nSecond point")
        #expect(punctuated("Okay new line") == "Okay\n")
    }

    // MARK: Languages

    @Test func otherLanguagesAreLeftAlone() {
        #expect(punctuated("Hola comma qué tal", "es") == "Hola comma qué tal")
        #expect(punctuated("Hello comma there", nil) == "Hello comma there")
    }

    @Test func hindiCommandsInDevanagari() {
        #expect(punctuated("मैं कल आऊँगा कॉमा फिर बात करेंगे", "hi") == "मैं कल आऊँगा, फिर बात करेंगे")
        #expect(punctuated("कल मिलते हैं फुल स्टॉप", "hi") == "कल मिलते हैं।")
        #expect(punctuated("क्या तुम आओगे क्वेश्चन मार्क", "hi") == "क्या तुम आओगे?")
        #expect(punctuated("नमस्ते, नई लाइन कल मिलते हैं", "hi") == "नमस्ते,\nकल मिलते हैं")
    }

    @Test func hindiSpokenFullStopReplacesWhispersDanda() {
        #expect(punctuated("ठीक है। फुल स्टॉप", "hi") == "ठीक है।")
    }

    @Test func englishCommandsCountInHindi() {
        #expect(punctuated("Kal aaunga comma phir baat karenge", "hi") == "Kal aaunga, phir baat karenge")
    }

    @Test func hindiCommandAfterEkIsAWord() {
        #expect(punctuated("यहाँ एक कॉमा लगाओ", "hi") == "यहाँ एक कॉमा लगाओ")
    }

    @Test func countsTheCommands() {
        #expect(SpokenPunctuation.apply("Hi comma there full stop", language: "en").replaced == 2)
        #expect(SpokenPunctuation.apply("Nothing here", language: "en").replaced == 0)
    }
}
