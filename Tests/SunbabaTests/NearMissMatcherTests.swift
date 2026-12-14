import Testing
@testable import Sunbaba

struct NearMissMatcherTests {
    private let matcher = NearMissMatcher(words: [
        "Kunal", "GitHub", "Kubernetes", "OpenAI", "Sunbaba", "Rust", "Slack", "git",
    ])

    /// Stands in for macOS's spelling dictionary.
    private let realWords: Set<String> = [
        "rest", "slick", "canal", "kennel", "get", "hub", "open", "sun", "cooper", "take", "a", "that", "was",
        "the", "ask", "about", "it",
    ]

    private func isKnownWord(_ word: String) -> Bool {
        realWords.contains(word.lowercased())
    }

    /// The text with only the close near misses fixed.
    private func fixed(_ text: String) -> String {
        let close = matcher.candidates(in: text, isKnownWord: isKnownWord).filter(\.isClose)
        return NearMissMatcher.apply(close, to: text)
    }

    private func found(_ text: String) -> [String] {
        matcher.candidates(in: text, isKnownWord: isKnownWord)
            .map { "\($0.heard) -> \($0.entry)\($0.isClose ? "" : " (unsure)")" }
    }

    // MARK: Close enough to fix

    @Test func misspeltNameIsFixed() {
        #expect(fixed("Ask Kunel about it") == "Ask Kunal about it")
        #expect(fixed("(Kunel)") == "(Kunal)")
        #expect(fixed("Kunel's laptop") == "Kunal's laptop")
    }

    @Test func wordsSaidApartAreJoined() {
        #expect(fixed("Push to get hub.") == "Push to GitHub.")
        #expect(fixed("Use open AI models") == "Use OpenAI models")
        #expect(fixed("Sun Baba is ready") == "Sunbaba is ready")
        #expect(fixed("Kunel pushed to git hub") == "Kunal pushed to GitHub")
    }

    // MARK: Left for the model, or alone

    @Test func farOffSoundAlikeIsOnlyACandidate() {
        #expect(found("Deploy on Cooper Netties today") == ["Cooper Netties -> Kubernetes (unsure)"])
        #expect(fixed("Deploy on Cooper Netties today") == "Deploy on Cooper Netties today")
    }

    @Test func realWordsAreNeverFixedWithoutAsking() {
        #expect(found("Take a rest") == ["rest -> Rust (unsure)"])
        #expect(found("That was slick") == ["slick -> Slack (unsure)"])
        #expect(fixed("Take a rest") == "Take a rest")
    }

    @Test func pauseBetweenWordsKeepsThemApart() {
        #expect(found("Sun, Baba") == [])
    }

    @Test func wordsAlreadyRightAreSkipped() {
        #expect(found("Kunal and KUNAL") == [])
    }

    @Test func shortEntriesAreLeftOut() {
        #expect(NearMissMatcher(words: ["git", "PR", "Go"]).isEmpty)
    }

    // MARK: Sound and spelling

    @Test func soundKeyGroupsSimilarConsonants() {
        let kubernetes = NearMissMatcher.soundKey(NearMissMatcher.letters("Kubernetes"))
        #expect(kubernetes == ["2", "1", "6", "5", "3", "2"])
        #expect(NearMissMatcher.soundKey(NearMissMatcher.letters("Cooper Netties")) == kubernetes)
        #expect(NearMissMatcher.letters("Zoë's Node.js") == Array("zoesnodejs"))
    }

    @Test func editDistanceCountsLetters() {
        #expect(NearMissMatcher.editDistance(Array("kunel"), Array("kunal")) == 1)
        #expect(NearMissMatcher.editDistance(Array(""), Array("abc")) == 3)
        #expect(NearMissMatcher.editDistance(Array("kennel"), Array("kunal")) == 3)
    }
}
