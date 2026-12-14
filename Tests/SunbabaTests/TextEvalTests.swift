import Foundation
import Testing
@testable import Sunbaba

/// The text eval from issue #43. Runs every case in `Evals/text/cases.tsv`
/// through the text steps the app runs after Whisper (fillers, restarts,
/// spoken punctuation, then the personal dictionary in
/// `Evals/text/dictionary.txt`) and prints how many come out right in each
/// category.
///
/// A case that comes out wrong fails the test, unless its row has a note
/// in the `gap` column saying it's a known gap. Gaps are counted but don't
/// fail, so the table shows where cleanup still falls short. When a gap
/// starts passing, the output says so, and its note can be taken out.
///
/// The correction pass (Apple's model) and near-miss fixes (macOS's
/// spelling dictionary) aren't in this eval: it only covers the steps
/// that give the same answer on any machine.
struct TextEvalTests {
    @Test func textEval() throws {
        let corpus = try TextEvalCorpus.load(from: TextEvalCorpus.defaultFolder)
        for problem in corpus.problems {
            Issue.record(Comment(rawValue: problem))
        }
        let report = corpus.run()
        print(report.summary)
        for result in report.results where !result.passed && result.testCase.gap == nil {
            let testCase = result.testCase
            Issue.record(Comment(rawValue: """
                Text eval case on line \(testCase.line) (\(testCase.category)) came out wrong.
                Whisper:  \(testCase.input.debugDescription)
                Expected: \(testCase.expected.debugDescription)
                Got:      \(result.output.debugDescription)
                """))
        }
    }

    // MARK: The eval's own parts

    @Test func cellsUnescape() {
        #expect(TextEvalCorpus.unescape(#"Dear Sam,\nmeet at 4"#) == "Dear Sam,\nmeet at 4")
        #expect(TextEvalCorpus.unescape(#"a\tb\\n"#) == "a\tb\\n")
        #expect(TextEvalCorpus.unescape("plain") == "plain")
    }

    @Test func rowsAreReadAndBadOnesReported() {
        let text = """
            # comment
            category\tlanguage\twhisper\tpasted\tgap

            fillers\ten\tUm, hi.\tHi.\t
            unchanged\t-\tHi.\tHi.\t
            hindi\thi\tumm haan\thaan\tno Hindi fillers yet
            broken\ten\tonly three
            """
        let corpus = TextEvalCorpus(tsv: text, dictionary: [])
        #expect(corpus.cases.count == 3)
        #expect(corpus.cases[0].language == "en")
        #expect(corpus.cases[0].gap == nil)
        #expect(corpus.cases[1].language == nil)
        #expect(corpus.cases[2].gap == "no Hindi fillers yet")
        #expect(corpus.cases[2].line == 6)
        #expect(corpus.problems.count == 1)
    }

    @Test func reportCountsPassesAndGapsPerCategory() {
        let text = """
            fillers\ten\tUm, hi.\tHi.\t
            fillers\ten\tUh, yes.\tWrong on purpose.\t
            hindi\thi\tumm haan\thaan\tno Hindi fillers yet
            """
        let report = TextEvalCorpus(tsv: text, dictionary: []).run()
        let fillers = report.categories.first { $0.name == "fillers" }
        #expect(fillers?.cases == 2)
        #expect(fillers?.passed == 1)
        #expect(report.categories.first { $0.name == "hindi" }?.gaps == 1)
        #expect(report.summary.contains("1 of 3"))
    }
}

/// The cases and dictionary of the text eval.
struct TextEvalCorpus {
    struct Case {
        /// Line number in the file, for pointing at a case.
        let line: Int
        let category: String
        /// Whisper's code, such as "en", or nil when Whisper gave none.
        let language: String?
        /// What Whisper returned.
        let input: String
        /// What should be pasted.
        let expected: String
        /// Why this case fails today, or nil if it should pass.
        let gap: String?
    }

    struct CaseResult {
        let testCase: Case
        let output: String
        var passed: Bool { output == testCase.expected }
    }

    struct Category {
        let name: String
        var cases = 0
        var passed = 0
        /// Cases marked as known gaps, passing or not.
        var gaps = 0
    }

    struct Report {
        let results: [CaseResult]
        let categories: [Category]

        /// The table printed by the test.
        var summary: String {
            let passed = results.filter(\.passed).count
            var lines = ["Text eval: \(passed) of \(results.count) cases right (\(Self.percent(passed, results.count)))"]
            let width = max(8, categories.map(\.name.count).max() ?? 0)
            lines.append("  " + "category".padding(toLength: width, withPad: " ", startingAt: 0)
                         + "  cases  right   rate  known gaps")
            for category in categories {
                let name = category.name.padding(toLength: width, withPad: " ", startingAt: 0)
                lines.append("  \(name)  \(Self.column(category.cases, 5))  \(Self.column(category.passed, 5))  "
                             + "\(Self.column(Self.percent(category.passed, category.cases), 5))  \(category.gaps)")
            }
            let fixed = results.filter { $0.testCase.gap != nil && $0.passed }
            for result in fixed {
                lines.append("Known gap on line \(result.testCase.line) now passes; its gap note can come out.")
            }
            let open = results.filter { $0.testCase.gap != nil && !$0.passed }
            if !open.isEmpty {
                lines.append("Known gaps still open:")
                for result in open {
                    lines.append("  line \(result.testCase.line) (\(result.testCase.category)): \(result.testCase.gap ?? "")")
                }
            }
            return lines.joined(separator: "\n")
        }

        private static func percent(_ part: Int, _ whole: Int) -> String {
            whole == 0 ? "-" : "\(Int((Double(part) / Double(whole) * 100).rounded()))%"
        }

        private static func column(_ value: Any, _ width: Int) -> String {
            let text = "\(value)"
            return String(repeating: " ", count: max(0, width - text.count)) + text
        }
    }

    /// `Evals/text` in this checkout.
    static var defaultFolder: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // SunbabaTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // the package
            .appendingPathComponent("Evals/text", isDirectory: true)
    }

    private(set) var cases: [Case] = []
    /// Rows that couldn't be read, as messages.
    private(set) var problems: [String] = []
    let dictionary: [String]

    static func load(from folder: URL) throws -> TextEvalCorpus {
        let tsv = try String(contentsOf: folder.appendingPathComponent("cases.tsv"), encoding: .utf8)
        let words = try String(contentsOf: folder.appendingPathComponent("dictionary.txt"), encoding: .utf8)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        return TextEvalCorpus(tsv: tsv, dictionary: words)
    }

    /// Reads tab-separated rows of category, language, what Whisper
    /// returned, what should be pasted, and a known-gap note (may be
    /// empty). Lines starting with "#", blank lines and the header row
    /// are skipped. `\n` in a cell is a line break, `\t` a tab and `\\`
    /// a backslash. A language of "-" means Whisper gave none.
    init(tsv: String, dictionary: [String]) {
        self.dictionary = dictionary
        for (offset, line) in tsv.components(separatedBy: "\n").enumerated() {
            let number = offset + 1
            let row = line.hasSuffix("\r") ? String(line.dropLast()) : line
            if row.trimmingCharacters(in: .whitespaces).isEmpty || row.hasPrefix("#") { continue }
            let cells = row.components(separatedBy: "\t")
            if cells.first == "category" { continue }
            guard cells.count == 4 || cells.count == 5 else {
                problems.append("cases.tsv line \(number) has \(cells.count) columns; it needs 5 (category, language, whisper, pasted, gap).")
                continue
            }
            let language = cells[1].trimmingCharacters(in: .whitespaces)
            let gap = cells.count == 5 ? cells[4].trimmingCharacters(in: .whitespaces) : ""
            cases.append(Case(
                line: number,
                category: cells[0].trimmingCharacters(in: .whitespaces),
                language: language.isEmpty || language == "-" ? nil : language,
                input: Self.unescape(cells[2]),
                expected: Self.unescape(cells[3]),
                gap: gap.isEmpty ? nil : gap
            ))
        }
    }

    /// Runs every case through the app's text steps.
    func run() -> Report {
        let corrector = DictionaryCorrector(words: dictionary)
        var results: [CaseResult] = []
        var categories: [Category] = []
        for testCase in cases {
            let tidied = CleanupSteps.apply(testCase.input, language: testCase.language).text
            let output = corrector.apply(tidied).text
            let result = CaseResult(testCase: testCase, output: output)
            results.append(result)

            if !categories.contains(where: { $0.name == testCase.category }) {
                categories.append(Category(name: testCase.category))
            }
            let index = categories.firstIndex { $0.name == testCase.category }!
            categories[index].cases += 1
            if result.passed { categories[index].passed += 1 }
            if testCase.gap != nil { categories[index].gaps += 1 }
        }
        return Report(results: results, categories: categories)
    }

    static func unescape(_ cell: String) -> String {
        var result = ""
        var escaping = false
        for character in cell {
            if escaping {
                switch character {
                case "n": result.append("\n")
                case "t": result.append("\t")
                default: result.append(character)
                }
                escaping = false
            } else if character == "\\" {
                escaping = true
            } else {
                result.append(character)
            }
        }
        if escaping { result.append("\\") }
        return result
    }
}
