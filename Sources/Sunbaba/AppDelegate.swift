import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?
    private let hotKey = HoldToTalkHotKey()
    private let audioCapture = AudioCapture()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menuBar = MenuBarController()
        self.menuBar = menuBar

        hotKey.onPress = { [weak self] in self?.startDictation() }
        hotKey.onRelease = { [weak self] in self?.stopDictation() }

        let shortcut = HoldToTalkHotKey.Shortcut.controlOptionSpace
        do {
            try hotKey.register(shortcut)
            menuBar.setHotKeyHint("Hold \(shortcut.displayName) to talk")
            Log.hotKey.info("Registered hold-to-talk shortcut \(shortcut.displayName, privacy: .public)")
        } catch HoldToTalkHotKey.RegistrationError.shortcutInUse {
            menuBar.setHotKeyHint("\(shortcut.displayName) is used by another app")
            Log.hotKey.error("Shortcut \(shortcut.displayName, privacy: .public) is already in use")
        } catch {
            menuBar.setHotKeyHint("Couldn't set up \(shortcut.displayName)")
            Log.hotKey.error("Failed to register shortcut: \(String(describing: error), privacy: .public)")
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKey.unregister()
        _ = audioCapture.stop()
    }

    private func startDictation() {
        Log.hotKey.info("Hold-to-talk pressed")
        Task { @MainActor in
            do {
                try await self.audioCapture.start()
                if self.audioCapture.isCapturing {
                    Log.audio.info("Microphone capture started")
                }
            } catch AudioCapture.CaptureError.microphoneAccessDenied {
                // Guiding the user to System Settings comes with the permission setup issue.
                Log.audio.error("Microphone access is denied")
            } catch {
                Log.audio.error("Couldn't start microphone capture: \(String(describing: error), privacy: .public)")
            }
        }
    }

    private func stopDictation() {
        Log.hotKey.info("Hold-to-talk released")
        guard let audio = audioCapture.stop() else { return }
        // Only the length is logged, never the audio itself.
        Log.audio.info("Microphone released after \(audio.duration, format: .fixed(precision: 2), privacy: .public) s (\(audio.samples.count, privacy: .public) samples)")
        // Transcription will take `audio` from here. Until then it is dropped,
        // and it was never written to disk.
    }
}
