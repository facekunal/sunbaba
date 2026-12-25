import AudioToolbox
import CoreAudio
import Foundation

/// What happens to music and videos while the microphone is on.
enum MediaWhileDictating: String, CaseIterable, Identifiable {
    case off
    case lowerVolume

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "Off"
        case .lowerVolume: return "Lower volume"
        }
    }
}

/// The volume of the Mac's output devices, known by their UIDs, which stay
/// the same when a device is unplugged and plugged back in.
protocol OutputVolume {
    /// The device sound is playing through now.
    func defaultDeviceUID() -> String?
    /// From 0 to 1. Nil if the device is gone or has no volume control.
    func volume(of uid: String) -> Float?
    /// False if it couldn't be set.
    func setVolume(_ volume: Float, of uid: String) -> Bool
}

/// Turns the output volume down for a dictation and puts it back after.
///
/// What was lowered is saved before the volume changes, so a crash or a
/// force quit can be made good on the next launch.
struct VolumeLowerer {
    static let key = "media.loweredVolumes"
    /// The level while dictating, as a share of the level before.
    static let share: Float = 0.25
    /// A level this close to the one set here is still ours. Smaller than
    /// the finest step of the volume keys (1/64).
    static let tolerance: Float = 0.01

    private struct Lowered: Codable {
        let original: Float
        let requested: Float
        /// What the device reported afterwards; some round.
        var applied: Float
    }

    let output: OutputVolume
    var defaults: UserDefaults = .standard

    func lower() {
        // Never take an already lowered level for the user's own.
        restore()
        var pending = saved()
        guard let uid = output.defaultDeviceUID(),
              pending[uid] == nil,
              let current = output.volume(of: uid),
              current > 0
        else { return }
        let target = current * Self.share
        pending[uid] = Lowered(original: current, requested: target, applied: target)
        save(pending)
        if output.setVolume(target, of: uid) {
            pending[uid]?.applied = output.volume(of: uid) ?? target
            Log.audio.info("Lowered other audio")
        } else {
            pending[uid] = nil
        }
        save(pending)
    }

    /// Puts back every level lowered here. A level the user has changed
    /// since is kept. A device that is unplugged stays saved, to be put
    /// back when it returns.
    func restore() {
        var pending = saved()
        guard !pending.isEmpty else { return }
        for (uid, lowered) in pending {
            guard let current = output.volume(of: uid) else { continue }
            let isOurs = [lowered.requested, lowered.applied]
                .contains { abs(current - $0) <= Self.tolerance }
            if !isOurs {
                Log.audio.info("Kept the volume set during dictation")
            } else if output.setVolume(lowered.original, of: uid) {
                Log.audio.info("Restored the volume")
            } else {
                continue
            }
            pending[uid] = nil
        }
        save(pending)
    }

    private func saved() -> [String: Lowered] {
        defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([String: Lowered].self, from: $0) } ?? [:]
    }

    private func save(_ pending: [String: Lowered]) {
        if pending.isEmpty {
            defaults.removeObject(forKey: Self.key)
        } else {
            defaults.set(try? JSONEncoder().encode(pending), forKey: Self.key)
        }
    }
}

/// The real devices, through Core Audio. Uses the same main volume as the
/// volume keys, which keeps the left and right balance.
struct SystemOutputVolume: OutputVolume {
    func defaultDeviceUID() -> String? {
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown
        else { return nil }

        address = Self.address(kAudioDevicePropertyDeviceUID)
        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid) == noErr else { return nil }
        return uid?.takeRetainedValue() as String?
    }

    func volume(of uid: String) -> Float? {
        guard let device = device(uid: uid) else { return nil }
        var address = Self.volumeAddress
        var volume = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        var isSettable: DarwinBoolean = false
        guard AudioObjectHasProperty(device, &address),
              AudioObjectIsPropertySettable(device, &address, &isSettable) == noErr,
              isSettable.boolValue,
              AudioObjectGetPropertyData(device, &address, 0, nil, &size, &volume) == noErr
        else { return nil }
        return volume
    }

    func setVolume(_ volume: Float, of uid: String) -> Bool {
        guard let device = device(uid: uid) else { return false }
        var address = Self.volumeAddress
        var value = Float32(volume)
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &value) == noErr
    }

    private func device(uid: String) -> AudioObjectID? {
        var address = Self.address(kAudioHardwarePropertyTranslateUIDToDevice)
        var name = uid as CFString
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = withUnsafeMutablePointer(to: &name) {
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject), &address,
                UInt32(MemoryLayout<CFString>.size), $0, &size, &device
            )
        }
        guard status == noErr, device != kAudioObjectUnknown else { return nil }
        return device
    }

    private static var volumeAddress: AudioObjectPropertyAddress {
        address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput)
    }

    private static func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
}
