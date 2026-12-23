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
}
