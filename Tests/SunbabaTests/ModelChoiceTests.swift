import Foundation
import Testing
@testable import Sunbaba

struct ModelCatalogTests {
    /// WhisperKit 1.1.1's list for M1 Macs.
    private let m1Supported = [
        "openai_whisper-tiny", "openai_whisper-tiny.en",
        "openai_whisper-base", "openai_whisper-base.en",
        "openai_whisper-small", "openai_whisper-small.en",
        "openai_whisper-large-v2", "openai_whisper-large-v2_949MB",
        "openai_whisper-large-v3", "openai_whisper-large-v3_947MB",
        "distil-whisper_distil-large-v3", "distil-whisper_distil-large-v3_594MB",
        "openai_whisper-large-v3-v20240930_626MB",
    ]

    /// WhisperKit 1.1.1's list for M2, M3 and M4 Macs.
    private let m2Supported = [
        "openai_whisper-tiny", "openai_whisper-tiny.en",
        "openai_whisper-base", "openai_whisper-base.en",
        "openai_whisper-small", "openai_whisper-small.en",
        "openai_whisper-large-v2", "openai_whisper-large-v2_949MB",
        "openai_whisper-large-v2_turbo", "openai_whisper-large-v2_turbo_955MB",
        "openai_whisper-large-v3", "openai_whisper-large-v3_947MB",
        "openai_whisper-large-v3_turbo", "openai_whisper-large-v3_turbo_954MB",
        "distil-whisper_distil-large-v3", "distil-whisper_distil-large-v3_594MB",
        "distil-whisper_distil-large-v3_turbo", "distil-whisper_distil-large-v3_turbo_600MB",
        "openai_whisper-large-v3-v20240930", "openai_whisper-large-v3-v20240930_turbo",
        "openai_whisper-large-v3-v20240930_626MB", "openai_whisper-large-v3-v20240930_turbo_632MB",
    ]

    @Test func m1Choices() {
        let variants = ModelCatalog.variants(recommended: "openai_whisper-large-v3-v20240930_626MB", supported: m1Supported)
        #expect(variants[.auto] == "openai_whisper-large-v3-v20240930_626MB")
        #expect(variants[.faster] == "openai_whisper-small")
        #expect(variants[.moreAccurate] == "openai_whisper-large-v3")
    }

    @Test func m2Choices() {
        let variants = ModelCatalog.variants(recommended: "openai_whisper-large-v3-v20240930", supported: m2Supported)
        #expect(variants[.auto] == "openai_whisper-large-v3-v20240930")
        #expect(variants[.faster] == "openai_whisper-small")
        // Same model as large-v3 with a faster encoder.
        #expect(variants[.moreAccurate] == "openai_whisper-large-v3_turbo")
    }

    @Test func smallestModelHasNothingFaster() {
        let variants = ModelCatalog.variants(recommended: "openai_whisper-tiny", supported: m1Supported)
        #expect(variants[.faster] == nil)
        #expect(variants[.moreAccurate] == "openai_whisper-large-v3")
    }

    @Test func mostAccurateModelHasNothingMoreAccurate() {
        let variants = ModelCatalog.variants(recommended: "openai_whisper-large-v3", supported: m1Supported)
        #expect(variants[.moreAccurate] == nil)
        #expect(variants[.faster] == "openai_whisper-large-v3-v20240930_626MB")
    }

    @Test func englishOnlyModelsAreNeverPicked() {
        let supported = ["openai_whisper-base", "openai_whisper-tiny.en", "distil-whisper_distil-large-v3", "openai_whisper-small.en"]
        let variants = ModelCatalog.variants(recommended: "openai_whisper-base", supported: supported)
        #expect(variants == [.auto: "openai_whisper-base"])
    }

    @Test func unknownRecommendedModelOffersOnlyAuto() {
        let variants = ModelCatalog.variants(recommended: "distil-whisper_distil-large-v3", supported: m2Supported)
        #expect(variants == [.auto: "distil-whisper_distil-large-v3"])
    }

    @Test func listOrderDoesNotChangeThePick() {
        let forward = ModelCatalog.variants(recommended: "openai_whisper-large-v3-v20240930", supported: m2Supported)
        let reversed = ModelCatalog.variants(recommended: "openai_whisper-large-v3-v20240930", supported: m2Supported.reversed())
        #expect(forward == reversed)
    }

    @Test func traitsReadTheName() {
        #expect(ModelCatalog.traits(of: "openai_whisper-small.en") == nil)
        #expect(ModelCatalog.traits(of: "distil-whisper_distil-large-v3") == nil)
        #expect(ModelCatalog.traits(of: "openai_whisper-large-v3_947MB")?.isCompressed == true)
        #expect(ModelCatalog.traits(of: "openai_whisper-large-v3_turbo")?.isTurbo == true)
        let full = ModelCatalog.traits(of: "openai_whisper-large-v3-v20240930")
        let compressed = ModelCatalog.traits(of: "openai_whisper-large-v3-v20240930_626MB")
        #expect((full?.accuracy ?? 0) > (compressed?.accuracy ?? 0))
    }

    @Test func downloadSizes() {
        #expect(ModelCatalog.approximateDownloadMB(of: "openai_whisper-large-v3-v20240930_626MB") == 626)
        #expect(ModelCatalog.downloadSizeText(of: "openai_whisper-small") == "about 485 MB")
        #expect(ModelCatalog.downloadSizeText(of: "openai_whisper-large-v3-v20240930") == "about 1.6 GB")
        #expect(ModelCatalog.downloadSizeText(of: "openai_whisper-base.en") == "about 145 MB")
        #expect(ModelCatalog.downloadSizeText(of: "something-else") == nil)
    }
}

/// Stores on their own empty preferences, removed afterwards.
private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
    let name = "SunbabaTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    try body(defaults)
}

struct ModelFolderStoreTests {
    @Test func eachModelKeepsItsOwnFolder() throws {
        try withDefaults { defaults in
            let store = ModelFolderStore(defaults: defaults)
            store.remember("/models/small", for: "small")
            store.remember("/models/large", for: "large")
            #expect(store.folder(for: "small", exists: { _ in true }) == "/models/small")
            #expect(store.folder(for: "large", exists: { _ in true }) == "/models/large")
        }
    }

    @Test func unknownModelHasNoFolder() throws {
        try withDefaults { defaults in
            #expect(ModelFolderStore(defaults: defaults).folder(for: "small", exists: { _ in true }) == nil)
        }
    }

    @Test func deletedFolderIsNotOffered() throws {
        try withDefaults { defaults in
            let store = ModelFolderStore(defaults: defaults)
            store.remember("/models/small", for: "small")
            #expect(store.folder(for: "small", exists: { _ in false }) == nil)
        }
    }

    @Test func folderSavedBeforeSpeedsIsStillFound() throws {
        try withDefaults { defaults in
            defaults.set("old", forKey: ModelFolderStore.legacyVariantKey)
            defaults.set("/models/old", forKey: ModelFolderStore.legacyFolderKey)
            let store = ModelFolderStore(defaults: defaults)
            #expect(store.folder(for: "old", exists: { _ in true }) == "/models/old")
            #expect(store.folder(for: "new", exists: { _ in true }) == nil)
        }
    }

    @Test func rememberingANewModelKeepsTheOneSavedBeforeSpeeds() throws {
        try withDefaults { defaults in
            defaults.set("old", forKey: ModelFolderStore.legacyVariantKey)
            defaults.set("/models/old", forKey: ModelFolderStore.legacyFolderKey)
            let store = ModelFolderStore(defaults: defaults)
            store.remember("/models/new", for: "new")
            defaults.removeObject(forKey: ModelFolderStore.legacyVariantKey)
            #expect(store.folder(for: "old", exists: { _ in true }) == "/models/old")
            #expect(store.folder(for: "new", exists: { _ in true }) == "/models/new")
        }
    }
}

struct PreferencesTests {
    @Test func defaults() throws {
        try withDefaults { defaults in
            let preferences = Preferences(defaults: defaults)
            #expect(preferences.speed == .auto)
            #expect(preferences.isPillEnabled)
            #expect(preferences.languages.isEmpty)
        }
    }

    @Test func pinnedLanguagesLoadBackInOrder() throws {
        try withDefaults { defaults in
            Preferences(defaults: defaults).languages = ["hi", "EN", "hi"]
            #expect(Preferences(defaults: defaults).languages == ["hi", "en"])
            #expect(defaults.stringArray(forKey: Preferences.languagesKey) == ["hi", "en"])
            Preferences(defaults: defaults).languages = []
            #expect(Preferences(defaults: defaults).languages.isEmpty)
        }
    }

    @Test func unreadableLanguagesAreAuto() throws {
        try withDefaults { defaults in
            defaults.set("hi", forKey: Preferences.languagesKey)
            #expect(Preferences(defaults: defaults).languages.isEmpty)
        }
    }

    @Test func savedValuesLoadBack() throws {
        try withDefaults { defaults in
            let preferences = Preferences(defaults: defaults)
            preferences.speed = .faster
            preferences.isPillEnabled = false
            #expect(Preferences(defaults: defaults).speed == .faster)
            #expect(!Preferences(defaults: defaults).isPillEnabled)
        }
    }

    @Test func unreadableSpeedIsAuto() throws {
        try withDefaults { defaults in
            defaults.set("warp", forKey: Preferences.speedKey)
            #expect(Preferences(defaults: defaults).speed == .auto)
        }
    }
}
