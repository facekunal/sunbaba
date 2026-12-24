import Foundation

/// What was said with the command shortcut held: "open <app>" or
/// "run <Shortcut>". The whole utterance is the command.
enum VoiceCommand: Equatable {
    case open(String)
    case run(String)

    /// The name as heard, for matching and the pill. Never logged.
    var name: String {
        switch self {
        case .open(let name), .run(let name): return name
        }
    }

    /// For the log, which never gets the name.
    var kind: String {
        switch self {
        case .open: return "open"
        case .run: return "run"
        }
    }

    func renamed(_ name: String) -> VoiceCommand {
        switch self {
        case .open: return .open(name)
        case .run: return .run(name)
        }
    }

    /// Nil unless `input` starts with "open" or "run" and names something.
    static func parse(_ input: String) -> VoiceCommand? {
        let marks = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: ",.!?;:-—–…\"'“”‘’"))
        let text = input.trimmingCharacters(in: marks)
        let verb = text.prefix(while: \.isLetter)
        let rest = text.dropFirst(verb.count)
        // "Opened" and "run-through" aren't commands.
        guard let next = rest.first, next.isWhitespace || ",.:;!?…—–".contains(next) else { return nil }
        let name = rest.trimmingCharacters(in: marks)
        guard !name.isEmpty else { return nil }
        switch verb.lowercased() {
        case "open": return .open(name)
        case "run": return .run(name)
        default: return nil
        }
    }
}

/// An installed app that can be opened by voice.
struct InstalledApp: Equatable, Sendable {
    /// The bundle identifier, or the path for an app without one. Two
    /// versions of an app can share it.
    let id: String
    let url: URL
    /// Every name it goes by; the first is shown.
    let names: [String]
}

/// One of the user's macOS Shortcuts.
struct VoiceShortcut: Equatable, Identifiable, Sendable {
    let id: String
    let name: String
}

/// Why a command ran nothing.
enum CommandRefusal: Equatable {
    case notUnderstood
    case noApp(String)
    case noShortcut(String)
    case severalApps(String)
    case severalShortcuts(String)
    /// The Shortcut isn't switched on for voice in the window.
    case notAllowed(String)

    /// For the pill, which is narrow.
    var message: String {
        switch self {
        case .notUnderstood: return "Say “open …” or “run …”"
        case .noApp(let name): return "No app called “\(Self.short(name))”"
        case .noShortcut(let name): return "No Shortcut “\(Self.short(name))”"
        case .severalApps(let name): return "Several match “\(Self.short(name))”"
        case .severalShortcuts(let name): return "Several match “\(Self.short(name))”"
        case .notAllowed(let name): return "“\(Self.short(name))” isn't allowed"
        }
    }

    /// The outcome without the name, for the log.
    var kind: String {
        switch self {
        case .notUnderstood: return "not understood"
        case .noApp, .noShortcut: return "no match"
        case .severalApps, .severalShortcuts: return "ambiguous"
        case .notAllowed: return "not allowed"
        }
    }

    static func short(_ name: String, limit: Int = 20) -> String {
        name.count <= limit ? name : String(name.prefix(limit - 1)) + "…"
    }
}

/// Finds what a command names. Case, accents, punctuation and spacing are
/// ignored, and nothing else: a Shortcut can send or delete things, so
/// there's no guessing at names that are merely close.
enum CommandMatcher {
    enum Match<Target: Equatable>: Equatable {
        case one(Target)
        case none
        case several
    }

    enum Action: Equatable {
        case open(InstalledApp)
        case run(VoiceShortcut)
        case refuse(CommandRefusal)
    }

    static func key(_ name: String) -> String {
        String(name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .lowercased()
            .filter(\.isWordCharacter))
    }

    /// `spoken` in full first, so "Open the Unarchiver" finds "The
    /// Unarchiver". Only if nothing has that name, without "the" or "my"
    /// in front, or "app" or "shortcut" after.
    static func match<Target: Equatable>(
        _ spoken: String, suffix: String, in targets: [Target], names: (Target) -> [String]
    ) -> Match<Target> {
        var forms = [spoken]
        let words = spoken.split(whereSeparator: \.isWhitespace).map(String.init)
        var trimmed = words[...]
        if let first = trimmed.first, ["the", "my"].contains(first.lowercased()) { trimmed = trimmed.dropFirst() }
        if let last = trimmed.last, key(last) == suffix { trimmed = trimmed.dropLast() }
        if trimmed.count < words.count { forms.append(trimmed.joined(separator: " ")) }

        for form in forms {
            let wanted = key(form)
            guard !wanted.isEmpty else { continue }
            let found = targets.filter { names($0).contains { key($0) == wanted } }
            if found.count > 1 { return .several }
            if let target = found.first { return .one(target) }
        }
        return .none
    }

    static func openAction(_ spoken: String, apps: [InstalledApp]) -> Action {
        switch match(spoken, suffix: "app", in: apps, names: \.names) {
        case .one(let app): return .open(app)
        case .none: return .refuse(.noApp(spoken))
        case .several: return .refuse(.severalApps(spoken))
        }
    }

    /// Matches against every Shortcut before looking at which are allowed,
    /// so switching one of two same-named ones off doesn't pick the other.
    static func runAction(_ spoken: String, shortcuts: [VoiceShortcut], allowed: Set<String>) -> Action {
        switch match(spoken, suffix: "shortcut", in: shortcuts, names: { [$0.name] }) {
        case .one(let shortcut):
            return allowed.contains(shortcut.id) ? .run(shortcut) : .refuse(.notAllowed(shortcut.name))
        case .none: return .refuse(.noShortcut(spoken))
        case .several: return .refuse(.severalShortcuts(spoken))
        }
    }
}
