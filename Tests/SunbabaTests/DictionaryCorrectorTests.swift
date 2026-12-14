import Testing
@testable import Sunbaba

struct DictionaryCorrectorTests {
    private func corrected(_ text: String, _ words: [String]) -> String {
        DictionaryCorrector(words: words).apply(text).text
    }

    // MARK: Case

    @Test func entryIsPastedTheWayItsWritten() {
        #expect(corrected("Git fetch origin", ["git"]) == "git fetch origin")
        #expect(corrected("Push it to github.", ["GitHub"]) == "Push it to GitHub.")
        #expect(corrected("I love my Mac running MacOS", ["macOS"]) == "I love my Mac running macOS")
        #expect(corrected("Ask zoë first", ["Zoë"]) == "Ask Zoë first")
    }

    @Test func entryWithPunctuationOrDigits() {
        #expect(corrected("I write c++ on macos.", ["C++", "macOS"]) == "I write C++ on macOS.")
        #expect(corrected("Built with swift 6 today", ["Swift 6"]) == "Built with Swift 6 today")
    }

    // MARK: Whole words only

    @Test func onlyWholeWordsChange() {
        #expect(corrected("Use a digit, then GitHub", ["git"]) == "Use a digit, then GitHub")
        #expect(corrected("I use Git.", ["git"]) == "I use git.")
        #expect(corrected("(sunbaba), “sunbaba”", ["Sunbaba"]) == "(Sunbaba), “Sunbaba”")
    }

    @Test func wordsJoinedByPunctuationAreLeftAlone() {
        #expect(corrected("Try git-flow or src/git or git.io", ["git"]) == "Try git-flow or src/git or git.io")
        #expect(corrected("Mail kunal@example.com about github.com", ["Kunal", "GitHub"])
            == "Mail kunal@example.com about github.com")
        #expect(corrected("I don't know, ask don", ["Don"]) == "I don't know, ask Don")
    }

    @Test func pluralAndPossessiveStay() {
        #expect(corrected("Two prs from kunal's iphones", ["PR", "Kunal", "iPhone"])
            == "Two PRs from Kunal's iPhones")
        #expect(corrected("kunal’s idea", ["Kunal"]) == "Kunal’s idea")
    }

    // MARK: Phrases

    @Test func longestEntryWins() {
        #expect(corrected("Open visual studio code now", ["code", "Visual Studio Code"])
            == "Open Visual Studio Code now")
        #expect(corrected("Install node.js and node", ["Node", "Node.js"]) == "Install Node.js and Node")
    }

    @Test func phraseKeepsTheTextsSpacesAndLineBreaks() {
        #expect(corrected("visual\nstudio  code", ["Visual Studio Code"]) == "Visual\nStudio  Code")
        #expect(corrected("visual. Studio code", ["Visual Studio Code"]) == "visual. Studio code")
    }

    // MARK: The list

    @Test func blankAndRepeatedEntriesAreSkipped() {
        #expect(corrected("github", ["", "  ", "...", "Github", "GitHub"]) == "Github")
        #expect(corrected("open  sun   baba", ["  Sun   Baba "]) == "open  Sun   Baba")
    }

    @Test func noEntriesLeavesTextAlone() {
        let corrector = DictionaryCorrector(words: [])
        #expect(corrector.isEmpty)
        #expect(corrector.apply("Git fetch") == .init(text: "Git fetch", replaced: 0))
    }

    @Test func countsOnlyWordsThatChanged() {
        let result = DictionaryCorrector(words: ["GitHub"]).apply("GitHub and github and GITHUB")
        #expect(result == .init(text: "GitHub and GitHub and GitHub", replaced: 2))
    }

    // MARK: With the rest of the cleanup

    @Test func runsAfterSpokenPunctuation() {
        let punctuated = SpokenPunctuation.apply("Git comma then push full stop", language: "en").text
        #expect(corrected(punctuated, ["git"]) == "git, then push.")
    }
}
