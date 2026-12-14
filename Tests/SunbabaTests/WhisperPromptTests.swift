import Testing
@testable import Sunbaba

struct WhisperPromptTests {
    /// Counts words as tokens, close enough for these tests.
    private func words(_ text: String) -> Int {
        text.split(separator: " ").count
    }

    @Test func wordsBecomeOneLine() {
        #expect(WhisperPrompt.line(for: ["Sunbaba", "Kubernetes", "GitHub"], count: words) == "Sunbaba, Kubernetes, GitHub.")
    }

    @Test func blankAndRepeatedWordsAreSkipped() {
        #expect(WhisperPrompt.line(for: ["  ", "git", "Git", "..."], count: words) == "git.")
        #expect(WhisperPrompt.line(for: [], count: words) == nil)
    }

    @Test func lineStopsAtTheBudget() {
        let line = WhisperPrompt.line(for: ["one", "two", "three", "four"], budget: 2, count: words)
        #expect(line == "one, two.")
        #expect(WhisperPrompt.line(for: ["Visual Studio Code"], budget: 2, count: words) == nil)
    }

    @Test func soundAlikePromptNumbersTheFixes() {
        let candidates = [
            NearMissMatcher.Candidate(range: 10..<24, heard: "Cooper Netties", entry: "Kubernetes", isClose: false),
            NearMissMatcher.Candidate(range: 28..<32, heard: "rest", entry: "Rust", isClose: false),
        ]
        let prompt = SelfCorrector.soundAlikePrompt(text: "Deploy on Cooper Netties, then rest", candidates: candidates)
        #expect(prompt == """
            Dictated text: Deploy on Cooper Netties, then rest
            Possible fixes:
            1: "Cooper Netties" -> Kubernetes
            2: "rest" -> Rust
            """)
    }
}
