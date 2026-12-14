import Foundation

/// The languages the user dictates in, pinned in the window (#41), and how
/// each dictation's language is picked from them.
///
/// With none pinned (Auto), Whisper detects the language from scratch. With
/// one pinned, every dictation is transcribed in it. With several, Whisper
/// detects the language but may only pick a pinned one, and the first one
/// pinned is the fallback.
///
/// Everything here is plain logic, so it's tested without a model.
struct LanguageChoice: Equatable {
    /// Whisper codes such as "en" or "hi", in the user's order, with no
    /// repeats. Empty means Auto.
    let pinned: [String]

    /// Tidies `codes`: lowercased, regional parts dropped ("en-GB" is
    /// "en"), repeats and blanks dropped, and, when `known` is given,
    /// codes Whisper doesn't know dropped. The order is kept.
    init(pinned codes: [String], known: Set<String>? = nil) {
        var seen: Set<String> = []
        var result: [String] = []
        for code in codes {
            guard let base = Self.baseCode(code),
                  known.map({ $0.contains(base) }) ?? true,
                  seen.insert(base).inserted
            else { continue }
            result.append(base)
        }
        pinned = result
    }

    var isAuto: Bool { pinned.isEmpty }

    /// How a dictation is transcribed.
    enum Plan: Equatable {
        /// Whisper detects any language, as it does with nothing pinned.
        case detectAny
        /// Transcribed in this language, with no detection step.
        case fixed(String, How)
        /// Whisper detects the language, but only among these.
        case detectAmong([String])
    }

    /// How the language was picked. Logged, so it holds no words.
    enum How: String, Equatable, Sendable {
        /// Nothing pinned; Whisper detected it.
        case auto
        /// The only language pinned.
        case pinned
        /// Detected among the pinned languages.
        case detected
        /// Detection couldn't settle on a pinned language, so the first
        /// one pinned.
        case fallback
        /// The model only knows English.
        case englishOnlyModel = "english-only model"
    }

    /// The language a dictation was transcribed in, and how it was picked.
    struct Pick: Equatable, Sendable {
        /// Nil when Whisper detected it freely (Auto); the transcript then
        /// carries what it heard.
        let code: String?
        let how: How

        static let auto = Pick(code: nil, how: .auto)
    }

    /// How to transcribe with a model that can (`modelIsMultilingual`) or
    /// can't take other languages than English.
    func plan(modelIsMultilingual: Bool) -> Plan {
        guard modelIsMultilingual else { return .fixed("en", .englishOnlyModel) }
        switch pinned.count {
        case 0: return .detectAny
        case 1: return .fixed(pinned[0], .pinned)
        default: return .detectAmong(pinned)
        }
    }

    /// The language to use when detection among `pinned` heard
    /// `detected` (nil if detection failed).
    static func pick(detected: String?, among pinned: [String]) -> Pick {
        if let detected = detected.flatMap(baseCode), pinned.contains(detected) {
            return Pick(code: detected, how: .detected)
        }
        return Pick(code: pinned.first, how: .fallback)
    }

    /// "en" for "EN", "en-GB" or "en_GB"; nil for a blank code.
    static func baseCode(_ code: String) -> String? {
        let base = code
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .split(whereSeparator: { $0 == "-" || $0 == "_" })
            .first
        return base.map(String.init).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Whether a WhisperKit model only knows English, going by its name:
    /// ".en" models and the distilled ones.
    static func isEnglishOnly(variant: String) -> Bool {
        variant.contains(".en") || variant.hasPrefix("distil-whisper")
    }

    // MARK: - Languages to choose from

    /// A language the user can pin.
    struct Option: Equatable, Identifiable {
        /// Whisper's code, such as "hi".
        let code: String
        /// Its name, such as "Hindi".
        let name: String

        var id: String { code }
    }

    /// The languages to offer, one per code, sorted by name.
    /// `whisperLanguages` maps Whisper's names to codes, as WhisperKit's
    /// `Constants.languages` does (a code can have two names, such as
    /// "spanish" and "castilian"). `displayName` gives a code's name in
    /// the user's language, if known; otherwise Whisper's name is used.
    static func options(
        from whisperLanguages: [String: String], displayName: (String) -> String?
    ) -> [Option] {
        // Whisper's names sorted, so a code with two always gets the same.
        var names: [String: String] = [:]
        for (name, code) in whisperLanguages.sorted(by: { $0.key < $1.key }) where names[code] == nil {
            names[code] = name
        }
        return names
            .map { code, whisperName in
                Option(code: code, name: displayName(code) ?? whisperName.capitalized)
            }
            .sorted {
                let order = $0.name.localizedCaseInsensitiveCompare($1.name)
                return order == .orderedSame ? $0.code < $1.code : order == .orderedAscending
            }
    }

    /// "Auto", "Hindi", "English and Hindi" or "English, Hindi and French",
    /// for the window and the log.
    static func summary(of pinned: [String], name: (String) -> String) -> String {
        let names = pinned.map(name)
        switch names.count {
        case 0: return "Auto"
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " and " + names.last!
        }
    }
}
