import Foundation
import Testing
@testable import Sunbaba

/// Stores on their own empty preferences, removed afterwards.
private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
    let name = "SunbabaTests.AppOverrides.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    try body(defaults)
}

struct AppOverrideMatchingTests {
    @Test func overrideMatchesOnlyTheExactBundleIdentifier() throws {
        try withDefaults { defaults in
            let store = AppOverrideStore(defaults: defaults)
            store.set(AppOverride(cleanup: .off), for: "com.apple.mail")
            #expect(store.override(for: "com.apple.mail")?.cleanup == .off)
            #expect(store.override(for: "com.apple.mail.helper") == nil)
            #expect(store.override(for: "com.apple") == nil)
            #expect(store.override(for: "COM.APPLE.MAIL") == nil)
        }
    }

    @Test func missingOrEmptyBundleIdentifierMatchesNothing() throws {
        try withDefaults { defaults in
            let store = AppOverrideStore(defaults: defaults)
            store.set(AppOverride(cleanup: .off), for: "com.apple.mail")
            #expect(store.override(for: nil) == nil)
            #expect(store.override(for: "") == nil)
        }
    }
}

struct AppOverrideInheritanceTests {
    private func globals(_ defaults: UserDefaults) -> Preferences {
        var preferences = Preferences(defaults: defaults)
        preferences.cleanup = .off
        preferences.speed = .moreAccurate
        preferences.languages = ["fr", "en"]
        preferences.isHandsFreeEnabled = false
        return preferences
    }

    @Test func noOverrideUsesTheGlobalSettings() throws {
        try withDefaults { defaults in
            let global = DictationSettings(global: globals(defaults))
            #expect(global.applying(nil) == global)
        }
    }

    @Test func emptyOverrideChangesNothing() throws {
        try withDefaults { defaults in
            let global = DictationSettings(global: globals(defaults))
            #expect(global.applying(AppOverride()) == global)
        }
    }

    @Test func setFieldsReplaceAndTheRestAreInherited() throws {
        try withDefaults { defaults in
            let global = DictationSettings(global: globals(defaults))
            let effective = global.applying(AppOverride(cleanup: .fillers, speed: .faster))
            #expect(effective.cleanup == .fillers)
            #expect(effective.speed == .faster)
            #expect(effective.languages == ["fr", "en"])
            #expect(effective.isHandsFreeEnabled == false)
        }
    }

    @Test func explicitFalseOverridesAGlobalTrue() throws {
        try withDefaults { defaults in
            var preferences = Preferences(defaults: defaults)
            preferences.areProductivityCommandsEnabled = true
            let global = DictationSettings(global: preferences)
            let effective = global.applying(AppOverride(areProductivityCommandsEnabled: false))
            #expect(effective.areProductivityCommandsEnabled == false)
        }
    }

    @Test func emptyLanguagesMeansAutoAndIsNotInherited() throws {
        try withDefaults { defaults in
            let global = DictationSettings(global: globals(defaults))
            #expect(global.applying(AppOverride(languages: [])).languages == [])
            #expect(global.applying(AppOverride(languages: nil)).languages == ["fr", "en"])
        }
    }

    @Test func editingAnOverrideLeavesTheGlobalSettingsUnchanged() throws {
        try withDefaults { defaults in
            let preferences = globals(defaults)
            let store = AppOverrideStore(defaults: defaults)
            store.set(AppOverride(cleanup: .fillersAndCorrections, languages: [], speed: .faster), for: "com.example.app")
            #expect(preferences.cleanup == .off)
            #expect(preferences.speed == .moreAccurate)
            #expect(preferences.languages == ["fr", "en"])
            #expect(DictationSettings(global: preferences).applying(nil).cleanup == .off)
        }
    }

    @Test func otherAppsStayOnTheGlobalSettings() throws {
        try withDefaults { defaults in
            let preferences = globals(defaults)
            let store = AppOverrideStore(defaults: defaults)
            store.set(AppOverride(cleanup: .fillers), for: "com.example.one")
            let other = DictationSettings(global: preferences).applying(store.override(for: "com.example.two"))
            #expect(other == DictationSettings(global: preferences))
        }
    }

    @Test func removingAnOverrideRestoresTheGlobalValueImmediately() throws {
        try withDefaults { defaults in
            let preferences = globals(defaults)
            let store = AppOverrideStore(defaults: defaults)
            store.set(AppOverride(cleanup: .fillers, speed: .faster), for: "com.example.app")
            #expect(DictationSettings(global: preferences).applying(store.override(for: "com.example.app")).cleanup == .fillers)
            store.reset("com.example.app")
            let effective = DictationSettings(global: preferences).applying(store.override(for: "com.example.app"))
            #expect(effective == DictationSettings(global: preferences))
        }
    }

    @Test func resetOfOneAppKeepsTheOthers() throws {
        try withDefaults { defaults in
            let store = AppOverrideStore(defaults: defaults)
            store.set(AppOverride(cleanup: .off), for: "com.example.one")
            store.set(AppOverride(speed: .faster), for: "com.example.two")
            store.reset("com.example.one")
            #expect(store.override(for: "com.example.one") == nil)
            #expect(store.override(for: "com.example.two")?.speed == .faster)
        }
    }

    @Test func resetAllRemovesEveryOverride() throws {
        try withDefaults { defaults in
            let store = AppOverrideStore(defaults: defaults)
            store.set(AppOverride(cleanup: .off), for: "com.example.one")
            store.set(AppOverride(speed: .faster), for: "com.example.two")
            store.resetAll()
            #expect(store.all.isEmpty)
        }
    }
}

struct AppOverridePersistenceTests {
    @Test func overridesSurviveANewStore() throws {
        try withDefaults { defaults in
            AppOverrideStore(defaults: defaults).set(
                AppOverride(cleanup: .fillersAndCorrections, languages: ["de"], displayName: "Mail"),
                for: "com.apple.mail"
            )
            let restored = AppOverrideStore(defaults: defaults).override(for: "com.apple.mail")
            #expect(restored?.cleanup == .fillersAndCorrections)
            #expect(restored?.languages == ["de"])
            #expect(restored?.displayName == "Mail")
        }
    }

    @Test func anEmptyOverrideIsKeptAsAnAppEntry() throws {
        try withDefaults { defaults in
            let store = AppOverrideStore(defaults: defaults)
            store.set(AppOverride(displayName: "Notes"), for: "com.apple.Notes")
            #expect(store.all.keys.contains("com.apple.Notes"))
            #expect(store.override(for: "com.apple.Notes")?.overridesNothing == true)
        }
    }

    @Test func unreadableSavedDataReadsAsNoOverrides() throws {
        try withDefaults { defaults in
            defaults.set(Data("not json".utf8), forKey: AppOverrideStore.key)
            let store = AppOverrideStore(defaults: defaults)
            #expect(store.all.isEmpty)
            #expect(store.override(for: "com.apple.mail") == nil)
        }
    }

    @Test func speedAndCleanupRoundTripThroughCodable() throws {
        for speed in Speed.allCases {
            let data = try JSONEncoder().encode(speed)
            #expect(try JSONDecoder().decode(Speed.self, from: data) == speed)
        }
        for level in CleanupLevel.allCases {
            let data = try JSONEncoder().encode(level)
            #expect(try JSONDecoder().decode(CleanupLevel.self, from: data) == level)
        }
    }
}
