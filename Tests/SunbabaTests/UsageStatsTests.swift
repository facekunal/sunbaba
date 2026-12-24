import Foundation
import Testing
@testable import Sunbaba

/// A Gregorian calendar in a fixed time zone, so day boundaries don't
/// depend on the Mac running the tests.
private func calendar(_ zone: String = "Asia/Kolkata") -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    return calendar
}

/// A moment by its local date and time in `calendar`.
private func date(
    _ year: Int, _ month: Int, _ day: Int,
    _ hour: Int = 12, _ minute: Int = 0, _ second: Int = 0,
    in calendar: Calendar = calendar()
) -> Date {
    calendar.date(from: DateComponents(
        year: year, month: month, day: day, hour: hour, minute: minute, second: second
    ))!
}

/// A store on its own file in a new temporary folder, removed afterwards.
private func withStore(_ body: (UsageStore) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("SunbabaTests.Usage.\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(UsageStore(url: folder.appendingPathComponent("Sunbaba/Usage.json")))
}

struct WordCounterTests {
    @Test func countsEnglishWords() {
        #expect(WordCounter.count("Send the report to Priya by Friday.") == 7)
        #expect(WordCounter.count("Hello, world! How are you?") == 5)
        #expect(WordCounter.count("  spaced   out\nover\tlines  ") == 4)
    }

    @Test func apostrophesAndHyphensInsideAWordJoinIt() {
        #expect(WordCounter.count("Don't re-send it, it’s fine.") == 5)
        #expect(WordCounter.count("The students' e-mail") == 3)
        #expect(WordCounter.count("well - known") == 2)
        #expect(WordCounter.count("yes -- no") == 2)
    }

    @Test func numbersAreWordsAndPunctuationIsNot() {
        #expect(WordCounter.count("The budget is about 10% over.") == 6)
        #expect(WordCounter.count("Meet at 3:30") == 4)
        #expect(WordCounter.count("... — !! ?") == 0)
        #expect(WordCounter.count("👍 🎉") == 0)
        #expect(WordCounter.count("") == 0)
    }

    @Test func countsHindiInDevanagari() {
        // Vowel signs, the virama and the anusvara stay inside their word,
        // and the danda separates.
        #expect(WordCounter.count("मैं कल दफ़्तर जाऊँगा।") == 4)
        #expect(WordCounter.count("क्या आप हिंदी बोलते हैं?") == 5)
        #expect(WordCounter.count("नमस्ते। धन्यवाद॥") == 2)
        #expect(WordCounter.count("कृष्ण ज्ञान") == 2)
    }

    @Test func countsMixedHindiAndEnglish() {
        #expect(WordCounter.count("मुझे meeting के लिए report चाहिए।") == 6)
        #expect(WordCounter.count("Kal office jaana hai, OK?") == 5)
        #expect(WordCounter.count("Zoom पर call करो") == 4)
    }
}

struct UsageCountingTests {
    @Test func recordAddsADictationItsWordsAndSeconds() {
        let calendar = calendar()
        var stats = UsageStats()
        let first = stats.record(text: "Hello there, Priya.", seconds: 2.5, at: date(2026, 12, 23), calendar: calendar)
        let second = stats.record(text: "नमस्ते", seconds: 1.25, at: date(2026, 12, 23, 18), calendar: calendar)
        #expect(first && second)
        #expect(stats.days == ["2026-12-23": DayUsage(dictations: 2, words: 4, seconds: 3.75)])
    }

    @Test func emptyTextIsNotCounted() {
        let calendar = calendar()
        var stats = UsageStats()
        let empty = stats.record(text: "", seconds: 3, at: date(2026, 12, 23), calendar: calendar)
        let blank = stats.record(text: " \n\t", seconds: 3, at: date(2026, 12, 23), calendar: calendar)
        #expect(!empty && !blank)
        #expect(stats.isEmpty)
    }

    @Test func textWithNoWordsStillCountsAsADictation() {
        var stats = UsageStats()
        stats.record(text: "?", seconds: 1, at: date(2026, 12, 23), calendar: calendar())
        #expect(stats.days["2026-12-23"] == DayUsage(dictations: 1, words: 0, seconds: 1))
    }

    @Test func badSecondsAddNothing() {
        var stats = UsageStats()
        stats.record(text: "one", seconds: -4, at: date(2026, 12, 23), calendar: calendar())
        stats.record(text: "two", seconds: .nan, at: date(2026, 12, 23), calendar: calendar())
        #expect(stats.days["2026-12-23"] == DayUsage(dictations: 2, words: 2, seconds: 0))
    }
}

struct UsageDayBoundaryTests {
    @Test func aNewDayStartsAtLocalMidnight() {
        let calendar = calendar()
        var stats = UsageStats()
        stats.record(text: "late", seconds: 1, at: date(2026, 12, 23, 23, 59, 59), calendar: calendar)
        stats.record(text: "early", seconds: 2, at: date(2026, 12, 24, 0, 0, 0), calendar: calendar)
        #expect(stats.days["2026-12-23"] == DayUsage(dictations: 1, words: 1, seconds: 1))
        #expect(stats.days["2026-12-24"] == DayUsage(dictations: 1, words: 1, seconds: 2))

        let justAfterMidnight = stats.summary(now: date(2026, 12, 24, 0, 0, 1), calendar: calendar)
        #expect(justAfterMidnight.today == DayUsage(dictations: 1, words: 1, seconds: 2))
    }

    @Test func dayFollowsTheLocalTimeZoneNotUTC() {
        // 20:00 UTC on the 23rd is 01:30 on the 24th in India.
        let utc = calendar("UTC")
        let moment = date(2026, 12, 23, 20, 0, 0, in: utc)
        #expect(UsageStats.dayKey(for: moment, calendar: utc) == "2026-12-23")
        #expect(UsageStats.dayKey(for: moment, calendar: calendar("Asia/Kolkata")) == "2026-12-24")
    }

    @Test func summaryHasTodayTheLastSevenDaysAndAllTime() {
        let calendar = calendar()
        var stats = UsageStats()
        // Today, 6 days ago (inside the week), 7 days ago (outside it).
        stats.record(text: "one two three", seconds: 3, at: date(2026, 12, 23, 9), calendar: calendar)
        stats.record(text: "four five", seconds: 2, at: date(2026, 12, 17, 9), calendar: calendar)
        stats.record(text: "six", seconds: 1, at: date(2026, 12, 16, 9), calendar: calendar)

        let summary = stats.summary(now: date(2026, 12, 23, 21), calendar: calendar)
        #expect(summary.today == DayUsage(dictations: 1, words: 3, seconds: 3))
        #expect(summary.lastSevenDays == DayUsage(dictations: 2, words: 5, seconds: 5))
        #expect(summary.allTime == DayUsage(dictations: 3, words: 6, seconds: 6))
    }

    @Test func nothingCountedTodayShowsZero() {
        let calendar = calendar()
        var stats = UsageStats()
        stats.record(text: "yesterday", seconds: 4, at: date(2026, 12, 22), calendar: calendar)
        let summary = stats.summary(now: date(2026, 12, 23), calendar: calendar)
        #expect(summary.today == DayUsage())
        #expect(summary.lastSevenDays == DayUsage(dictations: 1, words: 1, seconds: 4))
    }

    @Test func weekSpansADaylightSavingChange() {
        // Clocks go forward on 8 March 2026 in New York.
        let newYork = calendar("America/New_York")
        var stats = UsageStats()
        stats.record(text: "before", seconds: 1, at: date(2026, 3, 5, 0, 30, in: newYork), calendar: newYork)
        stats.record(text: "change", seconds: 1, at: date(2026, 3, 8, 23, 30, in: newYork), calendar: newYork)
        stats.record(text: "after", seconds: 1, at: date(2026, 3, 11, 23, 59, in: newYork), calendar: newYork)
        stats.record(text: "too old", seconds: 1, at: date(2026, 3, 4, 23, 59, in: newYork), calendar: newYork)
        #expect(stats.days.keys.sorted() == ["2026-03-04", "2026-03-05", "2026-03-08", "2026-03-11"])

        let summary = stats.summary(now: date(2026, 3, 11, 0, 15, in: newYork), calendar: newYork)
        #expect(summary.lastSevenDays.dictations == 3)
        #expect(summary.allTime.dictations == 4)
    }
}

struct UsagePersistenceTests {
    @Test func noFileYetMeansNoCounts() throws {
        try withStore { store in
            let loaded = try store.load()
            #expect(loaded.isEmpty)
        }
    }

    @Test func countsSurviveARestart() throws {
        try withStore { store in
            let calendar = calendar()
            var stats = UsageStats()
            stats.record(text: "मुझे report चाहिए", seconds: 2.5, at: date(2026, 12, 22), calendar: calendar)
            stats.record(text: "Hello there", seconds: 1.5, at: date(2026, 12, 23), calendar: calendar)
            try store.save(stats)

            // A new store on the same file, as after a relaunch.
            let reloaded = try UsageStore(url: store.url).load()
            #expect(reloaded == stats)
        }
    }

    @Test func fileHoldsOnlyDatesAndNumbers() throws {
        try withStore { store in
            var stats = UsageStats()
            stats.record(
                text: "Send the secret plan to Priya in Slack",
                seconds: 3,
                at: date(2026, 12, 23),
                calendar: calendar()
            )
            try store.save(stats)

            let data = try Data(contentsOf: store.url)
            let text = try #require(String(data: data, encoding: .utf8))
            #expect(!text.contains("secret"))
            #expect(!text.contains("Priya"))
            #expect(!text.contains("Slack"))

            let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(Set(json.keys) == ["version", "days"])
            #expect(json["version"] is NSNumber)
            let days = try #require(json["days"] as? [String: Any])
            for (key, value) in days {
                #expect(key.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil)
                let counts = try #require(value as? [String: Any])
                #expect(Set(counts.keys) == ["dictations", "words", "seconds"])
                #expect(counts.values.allSatisfy { $0 is NSNumber })
            }
        }
    }

    @Test func unreadableFileThrowsAndIsLeftAsItWas() throws {
        try withStore { store in
            try FileManager.default.createDirectory(
                at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            let junk = Data("not json".utf8)
            try junk.write(to: store.url)
            #expect(throws: (any Error).self) { try store.load() }
            let after = try Data(contentsOf: store.url)
            #expect(after == junk)
        }
    }
}

struct UsageResetTests {
    @Test func resetClearsEveryCount() throws {
        try withStore { store in
            var stats = UsageStats()
            stats.record(text: "count me", seconds: 2, at: date(2026, 12, 23), calendar: calendar())
            try store.save(stats)
            let saved = try store.load()
            #expect(!saved.isEmpty)

            try store.reset()
            #expect(!FileManager.default.fileExists(atPath: store.url.path))
            let cleared = try store.load()
            #expect(cleared.isEmpty)
            #expect(cleared.summary(now: date(2026, 12, 23), calendar: calendar()) == UsageSummary())
        }
    }

    @Test func resetWithNothingSavedIsFine() throws {
        try withStore { store in
            try store.reset()
            let loaded = try store.load()
            #expect(loaded.isEmpty)
        }
    }

    @Test func resetAlsoClearsAnUnreadableFile() throws {
        try withStore { store in
            try FileManager.default.createDirectory(
                at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try Data("not json".utf8).write(to: store.url)
            try store.reset()
            let loaded = try store.load()
            #expect(loaded.isEmpty)
        }
    }
}

struct UsageFormatTests {
    @Test func durationsReadNaturally() {
        #expect(UsageFormat.duration(0) == "0 s")
        #expect(UsageFormat.duration(44.9) == "44 s")
        #expect(UsageFormat.duration(60) == "1 min")
        #expect(UsageFormat.duration(59 * 60 + 59) == "59 min")
        #expect(UsageFormat.duration(3600) == "1 h")
        #expect(UsageFormat.duration(3600 + 5 * 60 + 30) == "1 h 5 min")
        #expect(UsageFormat.duration(-3) == "0 s")
    }
}

struct UncountedDictationTests {
    private let first = HeldDictation(id: UUID(), text: "send the report", seconds: 2)
    private let second = HeldDictation(id: UUID(), text: "thanks", seconds: 1)

    @Test func aHeldDictationWaitsUntilDelivered() {
        var uncounted = UncountedDictation()
        #expect(uncounted.waiting(first.id) == nil)
        uncounted.hold(first)
        #expect(uncounted.waiting(first.id) == first)
    }

    @Test func aDeliveredDictationIsNotCountedAgain() {
        var uncounted = UncountedDictation()
        uncounted.hold(first)
        uncounted.delivered(first.id)
        #expect(uncounted.waiting(first.id) == nil)
    }

    @Test func deliveringAnotherDictationLeavesTheHeldOne() {
        var uncounted = UncountedDictation()
        uncounted.hold(first)
        uncounted.delivered(second.id)
        #expect(uncounted.waiting(first.id) == first)
    }

    @Test func aNewerHeldDictationReplacesTheOlder() {
        var uncounted = UncountedDictation()
        uncounted.hold(first)
        uncounted.hold(second)
        #expect(uncounted.waiting(first.id) == nil)
        #expect(uncounted.waiting(second.id) == second)
    }
}
