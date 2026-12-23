import Testing
@testable import Sunbaba

struct ProductivityCommandTests {
    @Test func commandsIgnoreCaseAndFinalPunctuation() {
        #expect(ProductivityCommand.parse("SAVE AS NOTE!") == .saveAsNote(text: ""))
        #expect(ProductivityCommand.parse("hello, new paragraph.") == .newParagraph(prefix: "hello"))
    }

    @Test func commandTextIsRemovedFromThePrefix() {
        #expect(ProductivityCommand.parse("Buy milk, save as note") == .saveAsNote(text: "Buy milk"))
        #expect(ProductivityCommand.parse("remember this append to last note") == .appendToLastNote(text: "remember this"))
    }

    @Test func similarWordsInTheMiddleOrWithoutABoundaryRemainSpeech() {
        #expect(ProductivityCommand.parse("save as note for later") == nil)
        #expect(ProductivityCommand.parse("please-save as note") == nil)
        #expect(ProductivityCommand.parse("I said discard") == nil)
        #expect(ProductivityCommand.parse("I said discardable") == nil)
    }

    @Test func discardNeverCarriesText() {
        #expect(ProductivityCommand.parse("DISCARD") == .discard)
        #expect(ProductivityCommand.parse("discard this") == nil)
    }

    @Test func commandsAcceptTheArticlesPeopleSay() {
        #expect(ProductivityCommand.parse("Save as a note.") == .saveAsNote(text: ""))
        #expect(ProductivityCommand.parse("Buy milk, save as a note") == .saveAsNote(text: "Buy milk"))
        #expect(ProductivityCommand.parse("Append to the last note.") == .appendToLastNote(text: ""))
        #expect(ProductivityCommand.parse("and eggs append to the last note") == .appendToLastNote(text: "and eggs"))
    }

    @Test func aTrailingCommaAfterACommandIsIgnored() {
        #expect(ProductivityCommand.parse("Buy milk, save as note,") == .saveAsNote(text: "Buy milk"))
        #expect(ProductivityCommand.parse("and eggs append to last note,") == .appendToLastNote(text: "and eggs"))
        #expect(ProductivityCommand.parse("Hello new paragraph,") == .newParagraph(prefix: "Hello"))
        #expect(ProductivityCommand.parse("New paragraph,") == .newParagraph(prefix: ""))
        #expect(ProductivityCommand.parse("Discard,") == .discard)
    }
}
