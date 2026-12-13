import Foundation
import Testing
@testable import Sunbaba

struct PersonalDictionaryTests {
    /// The error `body` throws, or nil if it doesn't.
    private func editError(_ body: () throws -> Void) -> PersonalDictionary.EditError? {
        do {
            try body()
            return nil
        } catch let error as PersonalDictionary.EditError {
            return error
        } catch {
            return nil
        }
    }

    @Test func addedWordIsTidiedAndSwitchedOn() throws {
        var dictionary = PersonalDictionary()
        let entry = try dictionary.add("  Visual   Studio Code ")
        #expect(entry.text == "Visual Studio Code")
        #expect(entry.isEnabled)
        #expect(dictionary.enabledWords == ["Visual Studio Code"])
    }

    @Test func blankLongAndRepeatedWordsAreRefused() throws {
        var dictionary = PersonalDictionary()
        try dictionary.add("GitHub")
        #expect(editError { _ = try dictionary.add("   ") } == .empty)
        #expect(editError { _ = try dictionary.add("...") } == .empty)
        #expect(editError { _ = try dictionary.add(String(repeating: "a", count: 81)) } == .tooLong)
        #expect(editError { _ = try dictionary.add("github") } == .duplicate("GitHub"))
        #expect(dictionary.entries.count == 1)
    }

    @Test func renameCanChangeJustTheCase() throws {
        var dictionary = PersonalDictionary()
        let github = try dictionary.add("Github")
        try dictionary.add("git")
        try dictionary.rename(github.id, to: "GitHub")
        #expect(dictionary.entries.map(\.text) == ["GitHub", "git"])
        #expect(editError { try dictionary.rename(github.id, to: "Git") } == .duplicate("git"))
        #expect(dictionary.entries.map(\.text) == ["GitHub", "git"])
    }

    @Test func switchedOffWordsStayButArentUsed() throws {
        var dictionary = PersonalDictionary()
        let git = try dictionary.add("git")
        try dictionary.add("GitHub")
        dictionary.setEnabled(git.id, false)
        #expect(dictionary.entries.count == 2)
        #expect(dictionary.enabledWords == ["GitHub"])
        dictionary.remove(git.id)
        #expect(dictionary.entries.map(\.text) == ["GitHub"])
    }

    @Test func searchIgnoresCase() throws {
        var dictionary = PersonalDictionary()
        try dictionary.add("GitHub")
        try dictionary.add("git")
        try dictionary.add("Kubernetes")
        #expect(dictionary.entries(matching: "GIT").map(\.text) == ["GitHub", "git"])
        #expect(dictionary.entries(matching: "  ").count == 3)
    }

    // MARK: Saving

    private func withFolder(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("SunbabaTests.\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder)
    }

    @Test func savedDictionaryLoadsBack() throws {
        try withFolder { folder in
            let store = PersonalDictionaryStore(url: folder.appendingPathComponent("Dictionary.json"))
            #expect(try store.load() == PersonalDictionary())

            var dictionary = PersonalDictionary()
            let git = try dictionary.add("git")
            try dictionary.add("Node.js")
            dictionary.setEnabled(git.id, false)
            try store.save(dictionary)
            #expect(try store.load() == dictionary)
        }
    }

    @Test func unreadableFileIsReportedNotEmptied() throws {
        try withFolder { folder in
            let url = folder.appendingPathComponent("Dictionary.json")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("not json".utf8).write(to: url)
            #expect(throws: (any Error).self) { try PersonalDictionaryStore(url: url).load() }
            #expect(try Data(contentsOf: url) == Data("not json".utf8))
        }
    }
}
