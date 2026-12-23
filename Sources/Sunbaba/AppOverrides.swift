import Foundation

// Per-application dictation settings. Each app is matched by its bundle
// identifier, and anything an app doesn't set is inherited from the global
// settings in `Preferences`. Kept in this Mac's preferences only.

// Saved by name, so the stored value stays readable if cases are added.
extension CleanupLevel: Codable {
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let level = CleanupLevel(rawValue: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown cleanup level"))
        }
        self = level
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

extension Speed: Codable {
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let speed = Speed(rawValue: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown speed"))
        }
        self = speed
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// The settings one app changes. A nil field means the global setting
/// applies, so an override with nothing set changes nothing.
struct AppOverride: Codable, Equatable {
    var cleanup: CleanupLevel?
    /// Whisper codes in the app's order. Empty is Auto, which differs from
    /// nil: nil inherits the global languages.
    var languages: [String]?
    var speed: Speed?
    var isHandsFreeEnabled: Bool?
    var fixesNearMisses: Bool?
    var asksAboutSoundAlikes: Bool?
    var givesWhisperHints: Bool?
    var areProductivityCommandsEnabled: Bool?
    /// The app's name when it was last seen, shown in the list. Matching
    /// uses the bundle identifier only, so renames don't lose overrides.
    var displayName: String?

    /// True when no setting is overridden.
    var overridesNothing: Bool {
        cleanup == nil && languages == nil && speed == nil && isHandsFreeEnabled == nil
            && fixesNearMisses == nil && asksAboutSoundAlikes == nil
            && givesWhisperHints == nil && areProductivityCommandsEnabled == nil
    }
}

/// The settings a dictation uses: the global ones, with the app's overrides
/// on top of them.
struct DictationSettings: Equatable {
    var cleanup: CleanupLevel
    var languages: [String]
    var speed: Speed
    var isHandsFreeEnabled: Bool
    var fixesNearMisses: Bool
    var asksAboutSoundAlikes: Bool
    var givesWhisperHints: Bool
    var areProductivityCommandsEnabled: Bool

    /// The global settings as they are saved.
    init(global preferences: Preferences) {
        cleanup = preferences.cleanup
        languages = preferences.languages
        speed = preferences.speed
        isHandsFreeEnabled = preferences.isHandsFreeEnabled
        fixesNearMisses = preferences.fixesNearMisses
        asksAboutSoundAlikes = preferences.asksAboutSoundAlikes
        givesWhisperHints = preferences.givesWhisperHints
        areProductivityCommandsEnabled = preferences.areProductivityCommandsEnabled
    }

    /// Each setting the override sets replaces this value; the rest are
    /// inherited unchanged.
    func applying(_ override: AppOverride?) -> DictationSettings {
        guard let override else { return self }
        var result = self
        result.cleanup = override.cleanup ?? cleanup
        result.languages = override.languages ?? languages
        result.speed = override.speed ?? speed
        result.isHandsFreeEnabled = override.isHandsFreeEnabled ?? isHandsFreeEnabled
        result.fixesNearMisses = override.fixesNearMisses ?? fixesNearMisses
        result.asksAboutSoundAlikes = override.asksAboutSoundAlikes ?? asksAboutSoundAlikes
        result.givesWhisperHints = override.givesWhisperHints ?? givesWhisperHints
        result.areProductivityCommandsEnabled = override.areProductivityCommandsEnabled ?? areProductivityCommandsEnabled
        return result
    }
}

/// The app dictation goes to: its bundle identifier, and the name to show.
struct AppIdentity: Equatable {
    let bundleID: String
    let name: String
}

/// One app's entry as the settings list shows it.
struct AppOverrideRow: Equatable, Identifiable {
    let bundleID: String
    let name: String
    /// False when the app is no longer installed. Its overrides are kept
    /// and apply again if it comes back.
    let isInstalled: Bool
    let override: AppOverride

    var id: String { bundleID }
}

/// The per-app overrides, by bundle identifier, in the preferences.
struct AppOverrideStore {
    static let key = "apps.overrides"

    var defaults: UserDefaults = .standard

    /// Every override. Unreadable data reads as none, so a damaged entry
    /// never stops dictation.
    var all: [String: AppOverride] {
        get {
            guard let data = defaults.data(forKey: Self.key),
                  let overrides = try? JSONDecoder().decode([String: AppOverride].self, from: data)
            else { return [:] }
            return overrides
        }
        nonmutating set {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            guard let data = try? encoder.encode(newValue) else { return }
            defaults.set(data, forKey: Self.key)
        }
    }

    /// The override for exactly this bundle identifier, or nil when there
    /// is none or the identifier is missing.
    func override(for bundleID: String?) -> AppOverride? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        return all[bundleID]
    }

    /// Saves an app's override. An override that sets nothing is kept, so the
    /// app stays in the list as using the global settings.
    func set(_ override: AppOverride, for bundleID: String) {
        var overrides = all
        overrides[bundleID] = override
        all = overrides
    }

    /// Removes one app's overrides, so it uses the global settings again.
    func reset(_ bundleID: String) {
        var overrides = all
        overrides[bundleID] = nil
        all = overrides
    }

    /// Removes every app's overrides.
    func resetAll() {
        defaults.removeObject(forKey: Self.key)
    }
}
