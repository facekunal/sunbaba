import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?
    private let hotKey = HoldToTalkHotKey()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menuBar = MenuBarController()
        self.menuBar = menuBar

        // Dictation start/stop will hook in here once microphone capture lands.
        hotKey.onPress = { Log.hotKey.info("Hold-to-talk pressed") }
        hotKey.onRelease = { Log.hotKey.info("Hold-to-talk released") }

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
    }
}
