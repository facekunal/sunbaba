import Foundation

// Usage statistics: how many dictations, words and seconds of speech for
// each local day. Only dates and numbers are kept, in a JSON file on this
// Mac. No text, audio or app names, and nothing is sent anywhere.

/// Counts the words in dictated text. A word is a run of letters, digits
/// and their marks, so Devanagari vowel signs and the virama stay inside
/// their word. An apostrophe or hyphen between two such characters joins
/// them ("don't", "e-mail"). Spaces, punctuation (including the danda),
/// symbols and emoji separate words and aren't counted.
enum WordCounter {
    static func count(_ text: String) -> Int {
        var count = 0
        var inWord = false
        /// A joiner seen right after a word character, waiting to see
        /// whether another word character follows.
        var pendingJoiner = false
        for character in text {
            if isWordCharacter(character) {
                if !inWord {
                    count += 1
                    inWord = true
                }
                pendingJoiner = false
            } else if inWord, !pendingJoiner, isJoiner(character) {
                pendingJoiner = true
            } else {
                inWord = false
                pendingJoiner = false
            }
        }
        return count
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.unicodeScalars.contains { scalar in
            let properties = scalar.properties
            if properties.isAlphabetic { return true }
            switch properties.generalCategory {
            case .decimalNumber, .letterNumber, .otherNumber,
                 .nonspacingMark, .spacingMark, .enclosingMark:
                return true
            default:
                return false
            }
        }
    }

    private static let joiners: Set<Character> = ["'", "’", "-", "‐"]

    private static func isJoiner(_ character: Character) -> Bool {
        joiners.contains(character)
    }
}

/// One day's counts.
struct DayUsage: Codable, Equatable {
    var dictations = 0
    var words = 0
    /// Seconds of speech recorded.
    var seconds: Double = 0

    static func + (lhs: DayUsage, rhs: DayUsage) -> DayUsage {
        DayUsage(
            dictations: lhs.dictations + rhs.dictations,
            words: lhs.words + rhs.words,
            seconds: lhs.seconds + rhs.seconds
        )
    }
}

/// A dictation waiting to be counted: its final text and the length of its
/// recording. Kept in memory only.
struct HeldDictation: Equatable {
    let id: UUID
    let text: String
    let seconds: Double
}

/// The dictation that couldn't be pasted and is waiting in the recovery
/// popup. It counts once it's pasted or copied. Only the newest is kept,
/// because a newer one replaces it in the popup.
struct UncountedDictation {
    private var held: HeldDictation?

    mutating func hold(_ dictation: HeldDictation) {
        held = dictation
    }

    /// The dictation with this id, if it's still waiting to be counted.
    func waiting(_ id: UUID) -> HeldDictation? {
        held?.id == id ? held : nil
    }

    /// Forgets it, so it can't be counted again.
    mutating func delivered(_ id: UUID) {
        if held?.id == id { held = nil }
    }
}

/// Totals for today, the last 7 days (today and the 6 before it) and all
/// time, as the window shows them.
struct UsageSummary: Equatable {
    var today = DayUsage()
    var lastSevenDays = DayUsage()
    var allTime = DayUsage()
}

/// Counts by local day. A day is named by its date, like "2026-12-23", in
/// the calendar's time zone, so a new day starts at local midnight.
struct UsageStats: Equatable {
    private(set) var days: [String: DayUsage] = [:]

    init(days: [String: DayUsage] = [:]) {
        self.days = days
    }

    /// The name of the day `date` falls on.
    static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Counts a dictation whose final text was pasted or copied. Text with
    /// nothing but spaces counts as empty and isn't counted. Returns
    /// whether it was counted.
    @discardableResult
    mutating func record(
        text: String,
        seconds: Double,
        at date: Date = Date(),
        calendar: Calendar = .current
    ) -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let key = Self.dayKey(for: date, calendar: calendar)
        var day = days[key] ?? DayUsage()
        day.dictations += 1
        day.words += WordCounter.count(text)
        day.seconds += max(0, seconds.isFinite ? seconds : 0)
        days[key] = day
        return true
    }

    func summary(now: Date = Date(), calendar: Calendar = .current) -> UsageSummary {
        let todayStart = calendar.startOfDay(for: now)
        let lastSeven = (0..<7).compactMap { offset -> String? in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: todayStart) else { return nil }
            return Self.dayKey(for: day, calendar: calendar)
        }
        var summary = UsageSummary()
        summary.today = days[Self.dayKey(for: now, calendar: calendar)] ?? DayUsage()
        summary.lastSevenDays = Set(lastSeven).reduce(DayUsage()) { $0 + (days[$1] ?? DayUsage()) }
        summary.allTime = days.values.reduce(DayUsage(), +)
        return summary
    }

    /// True when nothing has been counted.
    var isEmpty: Bool { days.isEmpty }
}

/// Keeps the statistics in a JSON file in Application Support. The file
/// holds a version number and, for each day, its date and three numbers.
struct UsageStore {
    private struct File: Codable {
        var version = 1
        var days: [String: DayUsage]
    }

    let url: URL

    static var defaultURL: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sunbaba/Usage.json", isDirectory: false)
    }

    init(url: URL = Self.defaultURL) {
        self.url = url
    }

    /// The saved statistics. Empty if there's no file yet; throws if the
    /// file is there but can't be read, so it isn't overwritten.
    func load() throws -> UsageStats {
        guard FileManager.default.fileExists(atPath: url.path) else { return UsageStats() }
        let data = try Data(contentsOf: url)
        let file = try JSONDecoder().decode(File.self, from: data)
        return UsageStats(days: file.days)
    }

    func save(_ stats: UsageStats) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(File(days: stats.days))
        try data.write(to: url, options: .atomic)
    }

    /// Removes the file, so every count is zero again.
    func reset() throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }
}

/// How the window writes the numbers.
enum UsageFormat {
    /// "0 s", "45 s", "12 min", "1 h 5 min". Seconds show only under a
    /// minute; longer times round down to whole minutes.
    static func duration(_ seconds: Double) -> String {
        let total = Int(max(0, seconds.isFinite ? seconds : 0))
        if total < 60 { return "\(total) s" }
        let minutes = total / 60
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }
}
