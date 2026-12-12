import Foundation

/// Everything that decides the red dot on the menu bar icon, the icon on
/// "Open Sunbaba…" and the line at the top of the window. Kept free of
/// AppKit so the rules can be tested on their own.
struct AppHealth: Equatable {
    var microphoneMissing = false
    var accessibilityMissing = false
    /// The speech model failed to download or load (including a failed
    /// speed change, while the old model keeps working).
    var modelFailed = false
    /// The shortcut couldn't be set up, for example because another app
    /// has it.
    var shortcutFailed = false
    /// A speech model is downloading.
    var isDownloading = false
    /// Whole percent of the download, while downloading.
    var downloadPercent: Int?
    /// A speech model is loaded and dictation works.
    var hasModel = false

    enum OpenItemIcon: Equatable {
        case warning
        case download
    }

    enum Headline: Equatable {
        case ready
        /// Getting ready, nothing for the user to do.
        case preparing(String)
        /// Something the user can fix.
        case attention(String)

        var text: String {
            switch self {
            case .ready: return "Ready to dictate"
            case .preparing(let text), .attention(let text): return text
            }
        }
    }

    var needsAttention: Bool {
        microphoneMissing || accessibilityMissing || modelFailed || shortcutFailed
    }

    /// A small red dot on the menu bar icon while a model downloads or
    /// something needs attention.
    var showsDot: Bool {
        needsAttention || isDownloading
    }

    /// Warning wins over download if both apply.
    var openItemIcon: OpenItemIcon? {
        if needsAttention { return .warning }
        if isDownloading { return .download }
        return nil
    }

    /// What most stops dictation from working, first.
    var headline: Headline {
        if microphoneMissing {
            return .attention("Microphone access is off")
        }
        if !hasModel {
            if modelFailed { return .attention("Speech model isn't ready") }
            if isDownloading {
                return .preparing("Downloading speech model… \(downloadPercent ?? 0)%")
            }
            return .preparing("Loading speech model…")
        }
        if shortcutFailed {
            return .attention("Shortcut couldn't be set up")
        }
        if accessibilityMissing {
            return .attention("Allow Accessibility to paste at the cursor")
        }
        if modelFailed {
            return .attention("Couldn't change speed")
        }
        return .ready
    }
}
