import Carbon.HIToolbox
import Foundation
import Testing
@testable import Sunbaba

struct VoiceCommandParsingTests {
    @Test(arguments: [
        ("Open Safari.", VoiceCommand.open("Safari")),
        ("open, Google Chrome", .open("Google Chrome")),
        (" Run Morning Routine! ", .run("Morning Routine")),
        ("\"Open Node.js.\"", .open("Node.js")),
    ])
    func commandIsRecognized(input: String, command: VoiceCommand) {
        #expect(VoiceCommand.parse(input) == command)
    }

    @Test(arguments: ["", "open", "Run.", "Opened the door", "run-through", "please open Safari", "close Safari"])
    func anythingElseIsNot(input: String) {
        #expect(VoiceCommand.parse(input) == nil)
    }
}

struct CommandMatchingTests {
    private func app(_ name: String) -> InstalledApp {
        InstalledApp(id: name, url: URL(fileURLWithPath: "/Applications/\(name).app"), names: [name])
    }

    private let morning = VoiceShortcut(id: "1", name: "Morning Routine")

    @Test(arguments: ["visual studio code", "VisualStudio-Code", "the Visual Studio Code app"])
    func caseSpacingAndPunctuationAreIgnored(spoken: String) {
        let code = app("Visual Studio Code")
        #expect(CommandMatcher.openAction(spoken, apps: [app("Xcode"), code]) == .open(code))
    }

    @Test func aNameThatStartsWithTheWins() {
        let apps = [app("Unarchiver"), app("The Unarchiver")]
        #expect(CommandMatcher.openAction("the unarchiver", apps: apps) == .open(apps[1]))
    }

    @Test func unknownAndAmbiguousAppsOpenNothing() {
        let apps = [app("Note Pad"), app("Notepad")]
        #expect(CommandMatcher.openAction("Sketch", apps: apps) == .refuse(.noApp("Sketch")))
        #expect(CommandMatcher.openAction("notepad", apps: apps) == .refuse(.severalApps("notepad")))
        // Close isn't good enough.
        #expect(CommandMatcher.openAction("note", apps: apps) == .refuse(.noApp("note")))
        #expect(CommandMatcher.openAction("!!", apps: apps) == .refuse(.noApp("!!")))
    }

    @Test func onlyAnAllowedShortcutRuns() {
        #expect(CommandMatcher.runAction("morning routine", shortcuts: [morning], allowed: ["1"]) == .run(morning))
        #expect(CommandMatcher.runAction("my morning routine shortcut", shortcuts: [morning], allowed: ["1"]) == .run(morning))
        #expect(CommandMatcher.runAction("morning routine", shortcuts: [morning], allowed: []) == .refuse(.notAllowed("Morning Routine")))
        #expect(CommandMatcher.runAction("evening", shortcuts: [morning], allowed: ["1"]) == .refuse(.noShortcut("evening")))
    }

    @Test func twoShortcutsWithOneNameRunNeitherEvenIfOnlyOneIsAllowed() {
        let twin = VoiceShortcut(id: "2", name: "morning-routine")
        #expect(CommandMatcher.runAction("Morning Routine", shortcuts: [morning, twin], allowed: ["1"])
            == .refuse(.severalShortcuts("Morning Routine")))
    }

    @Test func longNamesAreShortenedForThePill() {
        let name = String(repeating: "a", count: 60)
        let refusals: [CommandRefusal] = [
            .noApp(name), .noShortcut(name), .severalApps(name), .severalShortcuts(name), .notAllowed(name),
        ]
        for refusal in refusals {
            #expect(refusal.message.count <= 40)
        }
    }
}

struct CommandTargetTests {
    @Test func listedShortcutsAreParsed() {
        let output = """
        Morning (work) (0A1B2C3D-0000-4000-8000-000000000001)
        not a shortcut line
        No Identifier (abc)
        """
        #expect(ShortcutsCLI.parse(output) == [
            VoiceShortcut(id: "0A1B2C3D-0000-4000-8000-000000000001", name: "Morning (work)")
        ])
    }

    @Test func appsAreFoundInFoldersAndSubfolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SunbabaTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for path in ["One.app", "Utilities/Two.app"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        let apps = AppCatalog.scan(folders: [root], extras: [])
        #expect(Set(apps.compactMap(\.names.last)) == ["One", "Two"])
    }

    /// Makes apps with an `Info.plist` at `paths` under a temporary folder.
    private func withApps(_ paths: [String], identifier: String, _ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SunbabaTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for path in paths {
            let contents = root.appendingPathComponent(path).appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let plist = try PropertyListSerialization.data(
                fromPropertyList: ["CFBundleIdentifier": identifier], format: .xml, options: 0
            )
            try plist.write(to: contents.appendingPathComponent("Info.plist"))
        }
        try body(root)
    }

    @Test func versionsSharingAnIdentifierKeepTheirOwnNames() throws {
        try withApps(["Editor-beta.app", "Editor.app"], identifier: "test.editor") { root in
            let apps = AppCatalog.scan(folders: [root], extras: [])
            for name in ["Editor", "Editor-beta"] {
                guard case .open(let app) = CommandMatcher.openAction(name, apps: apps) else {
                    Issue.record("\(name) wasn't found")
                    continue
                }
                #expect(app.url.lastPathComponent == "\(name).app")
            }
        }
    }

    @Test func twoCopiesOfAnAppAreOne() throws {
        try withApps(["a/Editor.app", "b/Editor.app"], identifier: "test.editor") { root in
            let folders = ["a", "b"].map { root.appendingPathComponent($0) }
            let apps = AppCatalog.scan(folders: folders, extras: [])
            #expect(apps.count == 1)
            #expect(apps.first?.url.path.contains("/a/") == true)
        }
    }

    @Test func safariAndFinderAreFoundOnThisMac() {
        let apps = AppCatalog.scan()
        for name in ["Safari", "Finder"] {
            #expect(CommandMatcher.openAction(name, apps: apps) != .refuse(.noApp(name)))
        }
    }
}

struct CommandShortcutTests {
    private func canRunCommands(_ shortcut: Shortcut, dictation: Shortcut = .fn) -> Bool {
        shortcut.canRunCommands(besides: dictation, savingNotes: .controlOptionS, pasting: .controlOptionV)
    }

    @Test func defaultIsFree() {
        #expect(canRunCommands(.controlOptionC))
    }

    @Test func cannotShareKeysWithOtherShortcuts() {
        #expect(!canRunCommands(.controlOptionC, dictation: .controlOptionC))
        #expect(!canRunCommands(.controlOptionSpace))
        #expect(!canRunCommands(.controlOptionS))
        #expect(!canRunCommands(.controlOptionV))
        #expect(!canRunCommands(.fn))
    }

    @Test func aCommandTakesTheMicrophoneFromAHold() {
        var gesture = DictationGesture()
        var hold = CommandHold()
        _ = gesture.press(at: .now)
        let actions = hold.press(interrupting: &gesture)
        #expect(actions == [.discard])
        // The dictation key's release then pastes nothing.
        let released = gesture.release(at: .now)
        #expect(released == [])
        let first = hold.end(), second = hold.end()
        #expect(first && !second)
    }

    @Test func aCommandIsIgnoredDuringHandsFree() {
        var gesture = DictationGesture()
        var hold = CommandHold()
        let start = ContinuousClock.now
        _ = gesture.press(at: start)
        _ = gesture.release(at: start + .milliseconds(100))
        _ = gesture.press(at: start + .milliseconds(200))
        #expect(gesture.isHandsFree)
        let actions = hold.press(interrupting: &gesture)
        #expect(actions == nil)
        let ended = hold.end()
        #expect(!ended)
    }
}
