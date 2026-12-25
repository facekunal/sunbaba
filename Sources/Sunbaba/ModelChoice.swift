import Foundation

/// How fast text appears, chosen by switching the speech model. Sunbaba
/// has no speech output; this is about transcription speed.
enum Speed: String, CaseIterable, Identifiable {
    case faster
    case auto
    case moreAccurate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .faster: return "Faster"
        case .auto: return "Auto"
        case .moreAccurate: return "More accurate"
        }
    }
}

/// Picks the model behind each speed from the models WhisperKit lists as
/// supported on this Mac. Only multilingual models are offered, because
/// the language is detected or pinned rather than always English.
enum ModelCatalog {
    /// What's known about a WhisperKit model from its name.
    struct Traits: Equatable {
        /// 1 is fastest.
        let speedRank: Int
        /// Higher is more accurate. Compressed ("_626MB") models score a
        /// little below the full model they come from.
        let accuracy: Int
        let isCompressed: Bool
        /// Argmax's "_turbo" builds run the same model with a faster
        /// encoder, so they're preferred when all else is equal.
        let isTurbo: Bool
    }

    private static let prefix = "openai_whisper-"

    /// Families in WhisperKit's model repository. Speed and accuracy differ
    /// in order: large-v3-v20240930 (OpenAI's "turbo", with a 4-layer
    /// decoder) is faster than medium but about as accurate as large-v3.
    private static let families: [String: (speedRank: Int, accuracy: Int)] = [
        "tiny": (1, 10),
        "base": (2, 20),
        "small": (3, 30),
        "large-v3-v20240930": (4, 60),
        "medium": (5, 40),
        "large-v2": (6, 50),
        "large-v3": (7, 70),
    ]

    /// Nil for a model this picks nothing from: English-only (".en"),
    /// distilled (English-only), or not known.
    static func traits(of variant: String) -> Traits? {
        guard variant.hasPrefix(prefix) else { return nil }
        let rest = variant.dropFirst(prefix.count)
        guard let family = rest.split(separator: "_").first.map(String.init),
              !family.contains(".en"),
              let known = families[family]
        else { return nil }
        let isCompressed = compressedSizeMB(of: variant) != nil
        return Traits(
            speedRank: known.speedRank,
            accuracy: known.accuracy - (isCompressed ? 5 : 0),
            isCompressed: isCompressed,
            isTurbo: rest.contains("_turbo")
        )
    }

    /// The model for each speed. Auto is the recommended model (the one
    /// used before speeds existed). Faster is the most accurate model that
    /// is faster than Auto; More accurate is the most accurate model of
    /// all, if it beats Auto. A speed with no model is left out.
    static func variants(recommended: String, supported: [String]) -> [Speed: String] {
        var result: [Speed: String] = [.auto: recommended]
        guard let auto = traits(of: recommended) else { return result }

        let candidates = Set(supported)
            .subtracting([recommended])
            .compactMap { name in traits(of: name).map { (name: name, traits: $0) } }

        // Most accurate first; then faster; then a turbo build; then by
        // name, so the pick never depends on the order WhisperKit lists
        // them in.
        func better(_ a: (name: String, traits: Traits), _ b: (name: String, traits: Traits)) -> Bool {
            if a.traits.accuracy != b.traits.accuracy { return a.traits.accuracy > b.traits.accuracy }
            if a.traits.speedRank != b.traits.speedRank { return a.traits.speedRank < b.traits.speedRank }
            if a.traits.isTurbo != b.traits.isTurbo { return a.traits.isTurbo }
            return a.name < b.name
        }

        if let faster = candidates
            .filter({ $0.traits.speedRank < auto.speedRank })
            .sorted(by: better)
            .first {
            result[.faster] = faster.name
        }
        if let accurate = candidates
            .filter({ $0.traits.accuracy > auto.accuracy })
            .sorted(by: better)
            .first {
            result[.moreAccurate] = accurate.name
        }
        return result
    }

    /// Roughly how much a model downloads, in MB. Compressed models carry
    /// their size in their name; the others are approximate.
    static func approximateDownloadMB(of variant: String) -> Int? {
        if let size = compressedSizeMB(of: variant) { return size }
        guard variant.hasPrefix(prefix) else { return nil }
        let rest = variant.dropFirst(prefix.count)
        guard let family = rest.split(separator: "_").first.map(String.init) else { return nil }
        let base = family.replacingOccurrences(of: ".en", with: "")
        let sizes: [String: Int] = [
            "tiny": 75,
            "base": 145,
            "small": 485,
            "medium": 1_530,
            "large-v2": 3_100,
            "large-v3": 3_100,
            "large-v3-v20240930": 1_620,
        ]
        return sizes[base]
    }

    /// "about 480 MB", "about 1.6 GB", or nil if unknown.
    static func downloadSizeText(of variant: String) -> String? {
        guard let megabytes = approximateDownloadMB(of: variant) else { return nil }
        if megabytes < 1_000 {
            return "about \(megabytes) MB"
        }
        return "about \(String(format: "%.1f", Double(megabytes) / 1_000)) GB"
    }

    /// The size in a compressed model's name, such as 626 in "…_626MB".
    private static func compressedSizeMB(of variant: String) -> Int? {
        guard variant.hasSuffix("MB"),
              let last = variant.split(separator: "_").last
        else { return nil }
        return Int(last.dropLast(2))
    }
}

/// Remembers where each downloaded model is, so switching back to one
/// works offline. Stored as a plain dictionary of variant to folder path.
struct ModelFolderStore {
    static let key = "transcription.downloadedFolders"
    /// Before speeds, only one model's folder was remembered.
    static let legacyVariantKey = "transcription.downloadedVariant"
    static let legacyFolderKey = "transcription.downloadedFolder"

    var defaults: UserDefaults = .standard

    /// The remembered folder for `variant`, if it still exists.
    func folder(for variant: String, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> String? {
        let saved = (defaults.dictionary(forKey: Self.key) as? [String: String])?[variant]
            ?? legacyFolder(for: variant)
        guard let saved, exists(saved) else { return nil }
        return saved
    }

    /// Whether any model has ever been downloaded on this Mac.
    var hasDownloadedModel: Bool {
        !(defaults.dictionary(forKey: Self.key) ?? [:]).isEmpty
            || defaults.string(forKey: Self.legacyFolderKey) != nil
    }

    func remember(_ folder: String, for variant: String) {
        var folders = (defaults.dictionary(forKey: Self.key) as? [String: String]) ?? [:]
        if let legacyVariant = defaults.string(forKey: Self.legacyVariantKey),
           let legacyFolder = defaults.string(forKey: Self.legacyFolderKey),
           folders[legacyVariant] == nil {
            folders[legacyVariant] = legacyFolder
        }
        folders[variant] = folder
        defaults.set(folders, forKey: Self.key)
    }

    private func legacyFolder(for variant: String) -> String? {
        guard defaults.string(forKey: Self.legacyVariantKey) == variant else { return nil }
        return defaults.string(forKey: Self.legacyFolderKey)
    }
}

/// Small settings kept in the preferences.
struct Preferences {
    static let speedKey = "transcription.speed"
    static let pillKey = "indicator.enabled"
    static let cleanupKey = "cleanup.level"
    static let nearMissesKey = "dictionary.nearMisses"
    static let soundAlikesKey = "dictionary.appleModelHints"
    static let whisperHintsKey = "dictionary.whisperHints"
    static let languagesKey = "transcription.languages"
    static let handsFreeKey = "dictation.handsFree"
    static let historyKey = "notes.history"
    static let savesEveryNoteKey = "notes.saveEveryDictation"
    static let productivityCommandsKey = "dictation.productivityCommands"
    static let setupGuideKey = "setupGuide.state"
    static let voiceEditKey = "editing.voiceEdit"
    static let mediaKey = "dictation.media"
    static let keepsLastAudioKey = "redo.keepLastAudio"

    var defaults: UserDefaults = .standard

    /// Auto if nothing (or nothing readable) is saved.
    var speed: Speed {
        get { defaults.string(forKey: Self.speedKey).flatMap(Speed.init(rawValue:)) ?? .auto }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.speedKey) }
    }

    /// Where the first-run guide stands. Nil until the first launch has
    /// decided.
    var setupGuide: SetupGuide.State? {
        get { defaults.string(forKey: Self.setupGuideKey).flatMap(SetupGuide.State.init(rawValue:)) }
        nonmutating set { defaults.set(newValue?.rawValue, forKey: Self.setupGuideKey) }
    }

    /// Double-tap the shortcut for hands-free dictation. On unless turned off.
    var isHandsFreeEnabled: Bool {
        get { defaults.object(forKey: Self.handsFreeKey) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.handsFreeKey) }
    }

    /// The last dictations are kept in History unless turned off.
    var isHistoryEnabled: Bool {
        get { defaults.object(forKey: Self.historyKey) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.historyKey) }
    }

    /// Every dictation also becomes a note. Off unless turned on.
    var savesEveryDictationAsNote: Bool {
        get { defaults.bool(forKey: Self.savesEveryNoteKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.savesEveryNoteKey) }
    }

    /// Explicit voice commands are on unless the user turns them off.
    var areProductivityCommandsEnabled: Bool {
        get { defaults.object(forKey: Self.productivityCommandsKey) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.productivityCommandsKey) }
    }

    /// The shortcut that rewrites selected text. Off unless turned on.
    var isVoiceEditEnabled: Bool {
        get { defaults.bool(forKey: Self.voiceEditKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.voiceEditKey) }
    }

    /// Music and videos are left alone unless a choice says otherwise.
    var mediaWhileDictating: MediaWhileDictating {
        get { defaults.string(forKey: Self.mediaKey).flatMap(MediaWhileDictating.init(rawValue:)) ?? .off }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.mediaKey) }
    }

    /// The last dictation's audio is held in memory, to redo it with the
    /// More accurate model. On unless turned off.
    var keepsLastAudio: Bool {
        get { defaults.object(forKey: Self.keepsLastAudioKey) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.keepsLastAudioKey) }
    }

    /// The on-screen pill. On unless turned off.
    var isPillEnabled: Bool {
        get { defaults.object(forKey: Self.pillKey) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.pillKey) }
    }

    /// The pinned languages, as Whisper codes in the user's order. Empty
    /// (or nothing readable saved) means Auto.
    var languages: [String] {
        get { LanguageChoice(pinned: defaults.stringArray(forKey: Self.languagesKey) ?? []).pinned }
        nonmutating set { defaults.set(LanguageChoice(pinned: newValue).pinned, forKey: Self.languagesKey) }
    }

    /// Removing fillers if nothing (or nothing readable) is saved.
    var cleanup: CleanupLevel {
        get { defaults.string(forKey: Self.cleanupKey).flatMap(CleanupLevel.init(rawValue:)) ?? .fillers }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.cleanupKey) }
    }

    /// Dictionary words spelt almost right are fixed. Off unless turned on.
    var fixesNearMisses: Bool {
        get { defaults.bool(forKey: Self.nearMissesKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.nearMissesKey) }
    }

    /// Apple's model judges dictionary sound-alikes. Off unless turned on.
    var asksAboutSoundAlikes: Bool {
        get { defaults.bool(forKey: Self.soundAlikesKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.soundAlikesKey) }
    }

    /// Dictionary words are given to Whisper as a prompt. Off unless
    /// turned on, until it's been measured.
    var givesWhisperHints: Bool {
        get { defaults.bool(forKey: Self.whisperHintsKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.whisperHintsKey) }
    }
}
