import Foundation
import Testing
@testable import Sunbaba

/// Output devices that exist only in memory, so no test touches the Mac's
/// volume.
private final class FakeOutput: OutputVolume {
    var defaultUID: String? = "speakers"
    var volumes: [String: Float] = ["speakers": 0.8]
    /// Rounds what is set to a multiple of this, as real devices do.
    var step: Float?
    var refusesChanges = false

    func defaultDeviceUID() -> String? { defaultUID }

    func volume(of uid: String) -> Float? { volumes[uid] }

    func setVolume(_ volume: Float, of uid: String) -> Bool {
        guard !refusesChanges, volumes[uid] != nil else { return false }
        volumes[uid] = step.map { (volume / $0).rounded() * $0 } ?? volume
        return true
    }
}

private func withLowerer(_ body: (VolumeLowerer, FakeOutput, UserDefaults) throws -> Void) throws {
    let name = "SunbabaTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let output = FakeOutput()
    try body(VolumeLowerer(output: output, defaults: defaults), output, defaults)
}

struct VolumeLowererTests {
    @Test func lowersThenPutsBack() throws {
        try withLowerer { lowerer, output, _ in
            lowerer.lower()
            #expect(output.volumes["speakers"] == 0.2)
            lowerer.restore()
            #expect(output.volumes["speakers"] == 0.8)
        }
    }

    @Test func restoringWithNothingLoweredChangesNothing() throws {
        try withLowerer { lowerer, output, _ in
            lowerer.restore()
            #expect(output.volumes["speakers"] == 0.8)
        }
    }

    @Test func aSecondRestoreDoesNothing() throws {
        try withLowerer { lowerer, output, _ in
            lowerer.lower()
            lowerer.restore()
            output.volumes["speakers"] = 0.2
            lowerer.restore()
            #expect(output.volumes["speakers"] == 0.2)
        }
    }

    @Test(arguments: [Float(0.5), 0.0, 0.2 + 1.0 / 64])
    func aChangeTheUserMakesIsKept(chosen: Float) throws {
        try withLowerer { lowerer, output, _ in
            lowerer.lower()
            output.volumes["speakers"] = chosen
            lowerer.restore()
            #expect(output.volumes["speakers"] == chosen)
        }
    }

    @Test func loweringTwiceStillPutsBackTheFirstLevel() throws {
        try withLowerer { lowerer, output, _ in
            lowerer.lower()
            lowerer.lower()
            #expect(output.volumes["speakers"] == 0.2)
            lowerer.restore()
            #expect(output.volumes["speakers"] == 0.8)
        }
    }

    @Test func aRoundedLevelIsStillPutBack() throws {
        try withLowerer { lowerer, output, _ in
            output.step = 0.15
            output.volumes["speakers"] = 0.9
            lowerer.lower()
            lowerer.restore()
            #expect(abs((output.volumes["speakers"] ?? 0) - 0.9) < 0.001)
        }
    }

    @Test func theNextLaunchPutsBackAfterACrash() throws {
        try withLowerer { lowerer, output, defaults in
            lowerer.lower()
            VolumeLowerer(output: output, defaults: defaults).restore()
            #expect(output.volumes["speakers"] == 0.8)
        }
    }

    @Test func theDeviceLoweredIsRestoredAfterTheOutputChanges() throws {
        try withLowerer { lowerer, output, _ in
            output.volumes["headphones"] = 0.6
            lowerer.lower()
            output.defaultUID = "headphones"
            lowerer.restore()
            #expect(output.volumes == ["speakers": 0.8, "headphones": 0.6])
        }
    }

    @Test func aDeviceThatWentAwayIsRestoredWhenItReturns() throws {
        try withLowerer { lowerer, output, _ in
            lowerer.lower()
            output.volumes["speakers"] = nil
            lowerer.restore()

            // Dictating on another device meanwhile doesn't lose it.
            output.volumes["headphones"] = 0.6
            output.defaultUID = "headphones"
            lowerer.lower()
            lowerer.restore()

            output.volumes["speakers"] = 0.2
            lowerer.restore()
            #expect(output.volumes == ["speakers": 0.8, "headphones": 0.6])
        }
    }

    @Test func aRestoreThatFailsIsTriedAgain() throws {
        try withLowerer { lowerer, output, _ in
            lowerer.lower()
            output.refusesChanges = true
            lowerer.restore()
            lowerer.lower()
            output.refusesChanges = false
            lowerer.restore()
            #expect(output.volumes["speakers"] == 0.8)
        }
    }

    @Test func aDeviceThatRefusesIsLeftAlone() throws {
        try withLowerer { lowerer, output, defaults in
            output.refusesChanges = true
            lowerer.lower()
            #expect(output.volumes["speakers"] == 0.8)
            #expect(defaults.object(forKey: VolumeLowerer.key) == nil)
        }
    }

    @Test func silenceAndMissingDevicesAreLeftAlone() throws {
        try withLowerer { lowerer, output, defaults in
            output.volumes["speakers"] = 0
            lowerer.lower()
            #expect(output.volumes["speakers"] == 0)

            output.volumes["speakers"] = nil
            lowerer.lower()
            output.defaultUID = nil
            lowerer.lower()
            #expect(defaults.object(forKey: VolumeLowerer.key) == nil)
        }
    }
}

struct MediaWhileDictatingPreferenceTests {
    @Test func offUnlessChosen() throws {
        let name = "SunbabaTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = Preferences(defaults: defaults)

        #expect(preferences.mediaWhileDictating == .off)
        preferences.mediaWhileDictating = .lowerVolume
        #expect(Preferences(defaults: defaults).mediaWhileDictating == .lowerVolume)
        defaults.set("mute everything", forKey: Preferences.mediaKey)
        #expect(preferences.mediaWhileDictating == .off)
    }
}
