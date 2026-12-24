import AppKit

/// Does what a voice command asks, and says so in the pill. The log gets
/// the kind of command, how it went and times, never names or speech.
@MainActor
struct CommandRunner {
    var show: (PillResult) -> Void

    /// `corrected` is the name with the personal dictionary's near misses
    /// fixed, tried only if the name as heard matches nothing.
    func perform(_ command: VoiceCommand, corrected: String?, allowedShortcuts: Set<String>) async {
        let started = ContinuousClock.now
        var action: CommandMatcher.Action
        do {
            switch command {
            case .open:
                let apps = await Task.detached { AppCatalog.scan() }.value
                action = CommandMatcher.openAction(command.name, apps: apps)
                if case .refuse(.noApp) = action, let corrected {
                    let retried = CommandMatcher.openAction(corrected, apps: apps)
                    if retried != .refuse(.noApp(corrected)) { action = retried }
                }
            case .run:
                let shortcuts = try await ShortcutsCLI.list()
                action = CommandMatcher.runAction(command.name, shortcuts: shortcuts, allowed: allowedShortcuts)
                if case .refuse(.noShortcut) = action, let corrected {
                    let retried = CommandMatcher.runAction(corrected, shortcuts: shortcuts, allowed: allowedShortcuts)
                    if retried != .refuse(.noShortcut(corrected)) { action = retried }
                }
            }
        } catch {
            log(command, "couldn't list Shortcuts", since: started, error: error)
            show(.problem(.productivityFailed("Couldn't list your Shortcuts")))
            return
        }

        switch action {
        case .refuse(let refusal):
            log(command, refusal.kind, since: started)
            show(.problem(.productivityFailed(refusal.message)))
        case .open(let app):
            let name = CommandRefusal.short(app.names[0])
            do {
                _ = try await NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration())
                log(command, "opened", since: started)
                show(.productivity("Opened \(name)"))
            } catch {
                log(command, "failed", since: started, error: error)
                show(.problem(.productivityFailed("Couldn't open \(name)")))
            }
        case .run(let shortcut):
            let name = CommandRefusal.short(shortcut.name)
            log(command, "started", since: started)
            show(.productivity("Running \(name)"))
            do {
                try await ShortcutsCLI.run(shortcut)
                log(command, "ran", since: started)
                show(.productivity("Ran \(name)"))
            } catch {
                log(command, "failed", since: started, error: error)
                show(.problem(.productivityFailed("Couldn't run \(name)")))
            }
        }
    }

    /// Only an error's domain and code: its description can hold an app's
    /// path or a Shortcut's name.
    private func log(_ command: VoiceCommand, _ outcome: String, since started: ContinuousClock.Instant, error: Error? = nil) {
        let elapsed = DictationTimings.milliseconds(ContinuousClock.now - started)
        if let error = error as NSError? {
            Log.command.error("Command \(command.kind, privacy: .public): \(outcome, privacy: .public) after \(elapsed, privacy: .public) ms (\(error.domain, privacy: .public) \(error.code, privacy: .public))")
        } else {
            Log.command.info("Command \(command.kind, privacy: .public): \(outcome, privacy: .public) after \(elapsed, privacy: .public) ms")
        }
    }
}
