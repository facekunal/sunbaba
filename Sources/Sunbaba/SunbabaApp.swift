import AppKit

@main
@MainActor
enum SunbabaApp {
    static func main() {
        // `Sunbaba eval <folder>` runs the audio eval instead of the app.
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.first == "eval" {
            AudioEval.runFromCommandLine(Array(arguments.dropFirst()))
        }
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
