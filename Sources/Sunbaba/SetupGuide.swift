import Foundation

/// The steps of the first-run guide and the rules around it. Kept free of
/// AppKit so they can be tested on their own.
enum SetupGuide {
    /// In the order they're shown.
    enum Step: Int, CaseIterable {
        case welcome, permissions, shortcut, model, tryIt, more

        var title: String {
            switch self {
            case .welcome: return "Welcome to Sunbaba"
            case .permissions: return "Allow two permissions"
            case .shortcut: return "Choose your shortcut"
            case .model: return "Get the speech model"
            case .tryIt: return "Try it"
            case .more: return "More to explore"
            }
        }

        var next: Step? { Step(rawValue: rawValue + 1) }
        var previous: Step? { Step(rawValue: rawValue - 1) }
    }

    /// Saved in the preferences.
    enum State: String {
        /// A first launch whose guide hasn't been closed yet.
        case pending
        /// Closed once, or not a new install.
        case finished
    }

    /// Whether to open the guide at launch. The first time, a Mac that
    /// already has a speech model is an existing install and is left alone.
    ///
    /// Call this before the model starts loading. A guide that's pending
    /// stays pending until it's closed, so it comes back after the restart
    /// macOS can ask for when a permission changes.
    static func opensAtLaunch(_ preferences: Preferences, models: ModelFolderStore) -> Bool {
        if let state = preferences.setupGuide {
            return state == .pending
        }
        let isNewInstall = !models.hasDownloadedModel
        preferences.setupGuide = isNewInstall ? .pending : .finished
        return isNewInstall
    }

    /// Whether a dictation goes straight into the guide's try-it box. It
    /// then needs no Accessibility permission, so the box works before the
    /// user has allowed it.
    static func takesDictation(step: Step, isWindowKey: Bool, targetProcess: pid_t?, ownProcess: pid_t) -> Bool {
        step == .tryIt && isWindowKey && targetProcess == ownProcess
    }
}
