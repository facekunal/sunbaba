import AppKit

@main
@MainActor
enum SunbabaApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        // Menu bar only: no Dock icon and no main window.
        app.setActivationPolicy(.accessory)
        app.run()
        // `delegate` stays alive until run() returns at quit.
        _ = delegate
    }
}
