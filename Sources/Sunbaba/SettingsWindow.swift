import AppKit
import ServiceManagement
import SwiftUI

/// What the window shows, and what its controls ask for. `AppDelegate`
/// keeps it up to date and handles the requests.
@MainActor
final class SettingsModel: ObservableObject {
    enum RecorderState: Equatable {
        case idle
        /// Waiting for keys. Escape cancels.
        case recording
        /// A plain key, or a combination without ⌘ or ⌃.
        case rejected
        /// Sunbaba's other shortcut has the one named.
        case clash(String)
        /// Another app has the shortcut named; the previous one stays.
        case taken(String)
        /// It couldn't be set up; the previous one stays.
        case failed(String)
    }

    /// Which shortcut the recorder is changing, and whose message shows.
    enum ShortcutTarget {
        case dictation
        /// Saves the last dictation as a note.
        case note
        /// Pastes the last dictation.
        case paste
        /// Edits the selected text by voice.
        case edit
        /// Redoes the last dictation with the More accurate model.
        case redo
    }

    enum ModelStatus: Equatable {
        case ready
        case loading
        case downloading(percent: Int)
        case failed(String)
    }

    enum LoginItemState: Equatable {
        case off
        case on
        /// Registered, but the user has to allow it in Login Items.
        case needsApproval
    }

    struct SpeedChoice: Equatable, Identifiable {
        let speed: Speed
        /// Nil if this Mac has no model for the speed.
        let variant: String?
        let isDownloaded: Bool
        let sizeText: String?

        var id: Speed { speed }
    }

    /// A speed waiting for the user to agree to its download.
    struct PendingDownload: Equatable, Identifiable {
        let speed: Speed
        let variant: String
        let sizeText: String?

        var id: Speed { speed }

        var message: String {
            let size = sizeText.map { " (\($0))" } ?? ""
            return "\(speed.title) uses \(variant)\(size). Dictation keeps working with the current model while it downloads."
        }
    }

    @Published var health = AppHealth()
    /// The shortcut that works right now, which is ⌃⌥Space while `fn`
    /// waits for Accessibility.
    @Published var activeShortcut = Shortcut.fn.displayName
    /// The chosen shortcut.
    @Published var shortcut = Shortcut.fn.displayName
    @Published var isFnShortcut = true
    /// The shortcut is a modifier key on its own, which macOS may also
    /// use when it's pressed twice.
    @Published var isModifierShortcut = true
    @Published var isHandsFreeEnabled = true
    @Published var mediaWhileDictating = MediaWhileDictating.off
    @Published var areProductivityCommandsEnabled = true
    /// Why the chosen shortcut isn't the one that works right now.
    @Published var shortcutNote: String?
    @Published var recorder: RecorderState = .idle
    @Published var recordingTarget: ShortcutTarget = .dictation
    @Published var noteShortcut = Shortcut.controlOptionS.displayName
    @Published var isDefaultNoteShortcut = true
    /// Why the save-as-note shortcut doesn't work, or nil.
    @Published var noteShortcutNote: String?
    @Published var pasteShortcut = Shortcut.controlOptionV.displayName
    @Published var isDefaultPasteShortcut = true
    /// Why the paste-last shortcut doesn't work, or nil.
    @Published var pasteShortcutNote: String?
    @Published var isVoiceEditEnabled = false
    @Published var editShortcut = Shortcut.controlOptionE.displayName
    @Published var isDefaultEditShortcut = true
    /// Why the edit shortcut doesn't work, or nil.
    @Published var editShortcutNote: String?
    /// Why selected text can't be rewritten on this Mac, or nil if it can.
    @Published var editUnavailableReason: String?
    @Published var keepsLastAudio = true
    @Published var redoShortcut = Shortcut.controlOptionR.displayName
    @Published var isDefaultRedoShortcut = true
    /// Why the redo shortcut doesn't work, or nil.
    @Published var redoShortcutNote: String?
    /// How the redo's model download is going, or nil.
    @Published var redoDownloadNote: String?
    @Published var isHistoryEnabled = true
    @Published var savesEveryDictationAsNote = false
    /// Dictations, words and time for today, the last 7 days and all time.
    @Published var usage = UsageSummary()
    /// Something has been counted, so there's something to reset.
    @Published var hasUsage = false
    /// Why the statistics can't be read or reset, or nil.
    @Published var usageError: String?

    @Published var speed: Speed = .auto
    @Published var speedChoices: [SpeedChoice] = []
    @Published var speedNote: String?
    @Published var pendingDownload: PendingDownload?
    @Published var modelStatus: ModelStatus = .loading
    /// The pinned languages as Whisper codes, in order. Empty is Auto.
    @Published var languages: [String] = []
    /// Every language Whisper knows, by name.
    @Published var languageOptions: [LanguageChoice.Option] = []
    /// The loaded model only knows English, so pinning does nothing.
    @Published var isEnglishOnlyModel = false

    @Published var cleanup: CleanupLevel = .fillers
    /// Why corrections can't run on this Mac, or nil if they can.
    @Published var correctionsNote: String?
    @Published var isPillEnabled = true
    @Published var loginItem: LoginItemState = .off
    @Published var loginItemError: String?

    /// The personal dictionary, in list order.
    @Published var dictionaryEntries: [DictionaryEntry] = []
    /// Why the dictionary can't be read or saved, or nil.
    @Published var dictionaryError: String?
    /// The dictionary file couldn't be read, so it can't be edited here.
    @Published var isDictionaryLocked = false
    @Published var fixesNearMisses = false
    @Published var asksAboutSoundAlikes = false
    @Published var givesWhisperHints = false

    /// The app dictation last went to, so its overrides can be added.
    @Published var dictationApp: AppIdentity?
    /// Saved app overrides, sorted by name.
    @Published var appRows: [AppOverrideRow] = []

    @Published var microphone: Permission.Status = .notDetermined
    @Published var accessibility: Permission.Status = .denied

    var onRecordShortcut: ((ShortcutTarget) -> Void)?
    var onResetNoteShortcut: (() -> Void)?
    var onResetPasteShortcut: (() -> Void)?
    var onSetVoiceEditEnabled: ((Bool) -> Void)?
    var onResetEditShortcut: (() -> Void)?
    var onSetKeepsLastAudio: ((Bool) -> Void)?
    var onResetRedoShortcut: (() -> Void)?
    var onSetHistoryEnabled: ((Bool) -> Void)?
    var onSetSavesEveryDictationAsNote: ((Bool) -> Void)?
    var onResetUsage: (() -> Void)?
    var onCancelRecording: (() -> Void)?
    var onResetShortcut: (() -> Void)?
    var onChooseSpeed: ((Speed) -> Void)?
    var onConfirmDownload: ((Speed) -> Void)?
    var onTryAgain: (() -> Void)?
    var onSetLanguages: (([String]) -> Void)?
    var onChooseCleanup: ((CleanupLevel) -> Void)?
    var onSetPillEnabled: ((Bool) -> Void)?
    var onSetHandsFreeEnabled: ((Bool) -> Void)?
    var onChooseMediaWhileDictating: ((MediaWhileDictating) -> Void)?
    var onSetProductivityCommandsEnabled: ((Bool) -> Void)?
    var onSetOpenAtLogin: ((Bool) -> Void)?
    var onOpenLoginItems: (() -> Void)?
    var onAllow: ((Permission) -> Void)?
    var onOpenKeyboardSettings: (() -> Void)?
    /// Each returns why the change wasn't made, or nil if it was.
    var onAddWord: ((String) -> String?)?
    var onRenameWord: ((UUID, String) -> String?)?
    var onSetWordEnabled: ((UUID, Bool) -> Void)?
    var onRemoveWord: ((UUID) -> Void)?
    var onSetFixesNearMisses: ((Bool) -> Void)?
    var onSetAsksAboutSoundAlikes: ((Bool) -> Void)?
    var onSetGivesWhisperHints: ((Bool) -> Void)?
    var onAddAppOverride: ((AppIdentity) -> Void)?
    var onSetAppOverride: ((String, AppOverride) -> Void)?
    var onResetAppOverride: ((String) -> Void)?
    var onResetAllAppOverrides: (() -> Void)?

    /// A model is downloading or loading, so speed can't change yet.
    var isModelBusy: Bool {
        switch modelStatus {
        case .loading, .downloading: return true
        case .ready, .failed: return false
        }
    }
}

/// A plain `NSWindow` holding the SwiftUI page. Reused while open; the app
/// comes forward to show it, but gets no Dock icon.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let model: SettingsModel
    private var window: NSWindow?

    /// The window became key, so permissions should be checked again
    /// (Accessibility sends no change notification).
    var onBecomeKey: (() -> Void)?
    var onClose: (() -> Void)?

    init(model: SettingsModel) {
        self.model = model
        super.init()
    }

    func show() {
        let window = self.window ?? makeWindow()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let hosting = NSHostingController(rootView: SettingsView(model: model))
        let window = NSWindow(contentViewController: hosting)
        window.title = "Sunbaba"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window
        return window
    }

    func windowDidBecomeKey(_ notification: Notification) {
        onBecomeKey?()
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}

/// Open at login, through `SMAppService`. Only works from the built
/// `.app`, not `swift run`.
enum LoginItem {
    static var state: SettingsModel.LoginItemState {
        switch SMAppService.mainApp.status {
        case .enabled: return .on
        case .requiresApproval: return .needsApproval
        default: return .off
        }
    }

    static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    static func openSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

/// A main menu that is never seen (Sunbaba has no menu bar of its own),
/// so ⌘W, ⌘Q, ⌘, and the editing keys work while a window is in front.
enum MainMenu {
    static func make() -> NSMenu {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Sunbaba")
        appMenu.addItem(withTitle: "Open Sunbaba…", action: #selector(AppDelegate.openWindow(_:)), keyEquivalent: ",")
        appMenu.addItem(withTitle: "Notes…", action: #selector(AppDelegate.openNotes(_:)), keyEquivalent: "n")
        appMenu.addItem(withTitle: "Setup Guide…", action: #selector(AppDelegate.openSetupGuide(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Sunbaba", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        // Without these, ⌘V does nothing in a text field, and pasting a
        // dictation into a note is a ⌘V.
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)

        return main
    }
}

/// Records a new shortcut from key presses in the window. Every key press
/// is swallowed while recording, so nothing types into the window.
@MainActor
final class ShortcutRecorderController {
    var onFinish: ((ShortcutRecorder.Outcome) -> Void)?

    private var recorder = ShortcutRecorder()
    private var monitor: Any?

    var isRecording: Bool { monitor != nil }

    func start() {
        stop()
        recorder = ShortcutRecorder()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            let isKeyDown = event.type == .keyDown
            let keyCode = event.keyCode
            let flags = event.modifierFlags.rawValue
            let characters = isKeyDown ? event.charactersIgnoringModifiers : nil
            let swallowed = self?.receive(isKeyDown: isKeyDown, keyCode: keyCode, flags: flags, characters: characters) ?? false
            return swallowed ? nil : event
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
    }

    private nonisolated func receive(isKeyDown: Bool, keyCode: UInt16, flags: UInt, characters: String?) -> Bool {
        // Local monitors call back on the main thread.
        MainActor.assumeIsolated {
            handle(isKeyDown: isKeyDown, keyCode: keyCode, flags: flags, characters: characters)
        }
    }

    private func handle(isKeyDown: Bool, keyCode: UInt16, flags: UInt, characters: String?) -> Bool {
        guard isRecording else { return false }
        let outcome = isKeyDown
            ? recorder.keyDown(keyCode: keyCode, flags: flags, characters: characters)
            : recorder.flagsChanged(keyCode: keyCode, flags: flags)
        if let outcome {
            stop()
            onFinish?(outcome)
        }
        return true
    }
}

// MARK: - Views

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                StatusHeader(model: model)
            }
            DictationSection(model: model)
            NotesSection(model: model)
            UsageSection(model: model)
            DictionarySection(model: model)
            ApplicationsSection(model: model)
            GeneralSection(model: model)
            PermissionsSection(model: model)
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 600)
        .alert(
            "Download a new speech model?",
            isPresented: Binding(
                get: { model.pendingDownload != nil },
                set: { if !$0 { model.pendingDownload = nil } }
            ),
            presenting: model.pendingDownload
        ) { pending in
            Button("Download") { model.onConfirmDownload?(pending.speed) }
            Button("Cancel", role: .cancel) {}
        } message: { pending in
            Text(pending.message)
        }
    }
}

private struct StatusHeader: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(model.health.headline.text)
                .font(.headline)
            Spacer()
            Text("Hold \(model.activeShortcut)")
                .foregroundStyle(.secondary)
        }
    }

    private var color: Color {
        switch model.health.headline {
        case .ready: return .green
        case .preparing: return .yellow
        case .attention: return .red
        }
    }
}

private struct DictationSection: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Section("Dictation") {
            ShortcutRow(model: model)
            if model.isFnShortcut {
                HStack {
                    Text("fn may also open the emoji picker. Set “Press 🌐 key to” to Do Nothing.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Keyboard Settings…") { model.onOpenKeyboardSettings?() }
                }
            }
            HandsFreeRow(model: model)
            VoiceEditRow(model: model)
            ProductivityCommandsRow(model: model)
            MediaRow(model: model)
            SpeedRow(model: model)
            ModelStatusRow(model: model)
            RedoRows(model: model)
            LanguagesRow(model: model)
            CleanupRow(model: model)
        }
    }
}

struct ShortcutRow: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent("Shortcut (hold to talk)") {
                HStack {
                    if model.recorder == .recording, model.recordingTarget == .dictation {
                        Text("Press keys…")
                            .foregroundStyle(.secondary)
                        Button("Cancel") { model.onCancelRecording?() }
                    } else {
                        Button {
                            model.onRecordShortcut?(.dictation)
                        } label: {
                            Label(model.shortcut, systemImage: "pencil")
                                .labelStyle(.titleAndIcon)
                        }
                        .disabled(model.recorder == .recording)
                        if !model.isFnShortcut {
                            Button("Reset") { model.onResetShortcut?() }
                                .disabled(model.recorder == .recording)
                        }
                    }
                }
            }
            if let message = recorderMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            if let note = model.shortcutNote {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var recorderMessage: String? {
        guard model.recordingTarget == .dictation else { return nil }
        switch model.recorder {
        case .idle:
            return nil
        case .recording:
            return "Press fn or a right-hand modifier on its own, or a key with ⌘ or ⌃. Esc cancels."
        case .rejected:
            return "Use fn, a right-hand modifier, or a key with ⌘ or ⌃, so it doesn't get in the way of typing."
        case .clash(let name):
            let use = name == model.editShortcut ? "edits selected text"
                : name == model.pasteShortcut ? "pastes the last dictation"
                : name == model.redoShortcut ? "redoes the last dictation" : "saves notes"
            return "\(name) \(use). Still using \(model.shortcut)."
        case .taken(let name):
            return "\(name) is used by another app. Still using \(model.shortcut)."
        case .failed(let name):
            return "Couldn't set up \(name). Still using \(model.shortcut)."
        }
    }
}

/// Rewriting selected text by voice, and its shortcut.
private struct VoiceEditRow: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Edit selected text by voice", isOn: Binding(
                get: { model.isVoiceEditEnabled },
                set: { model.onSetVoiceEditEnabled?($0) }
            ))
            // Off stays possible if the model goes away later.
            .disabled(model.editUnavailableReason != nil && !model.isVoiceEditEnabled)
            Text(model.editUnavailableReason
                ?? "Select text, hold the shortcut and say what to change, such as “make it shorter”.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if model.isVoiceEditEnabled {
            ActionShortcutRow(
                model: model,
                target: .edit,
                title: "Edit selected text (hold)",
                shortcut: model.editShortcut,
                isDefault: model.isDefaultEditShortcut,
                note: model.editShortcutNote,
                onReset: { model.onResetEditShortcut?() }
            )
        }
    }
}

/// A shortcut besides the dictation one.
private struct ActionShortcutRow: View {
    @ObservedObject var model: SettingsModel
    let target: SettingsModel.ShortcutTarget
    let title: String
    let shortcut: String
    let isDefault: Bool
    /// Why the shortcut doesn't work, or nil.
    let note: String?
    let onReset: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(title) {
                HStack {
                    if isRecording {
                        Text("Press keys…")
                            .foregroundStyle(.secondary)
                        Button("Cancel") { model.onCancelRecording?() }
                    } else {
                        Button {
                            model.onRecordShortcut?(target)
                        } label: {
                            Label(shortcut, systemImage: "pencil")
                                .labelStyle(.titleAndIcon)
                        }
                        .disabled(model.recorder == .recording)
                        if !isDefault {
                            Button("Reset", action: onReset)
                                .disabled(model.recorder == .recording)
                        }
                    }
                }
            }
            if let message = recorderMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var isRecording: Bool {
        model.recorder == .recording && model.recordingTarget == target
    }

    private var recorderMessage: String? {
        guard model.recordingTarget == target else { return nil }
        switch model.recorder {
        case .idle:
            return nil
        case .recording:
            return "Press a key with ⌘ or ⌃. Esc cancels."
        case .rejected:
            return "Use a key with ⌘ or ⌃."
        case .clash(let name):
            return "\(name) is used for \(use(of: name)). Still using \(shortcut)."
        case .taken(let name):
            return "\(name) is used by another app. Still using \(shortcut)."
        case .failed(let name):
            return "Couldn't set up \(name). Still using \(shortcut)."
        }
    }

    private func use(of name: String) -> String {
        if target != .note, name == model.noteShortcut { return "saving notes" }
        if target != .paste, name == model.pasteShortcut { return "pasting the last dictation" }
        if target != .edit, name == model.editShortcut { return "editing selected text" }
        if target != .redo, name == model.redoShortcut { return "redoing the last dictation" }
        return "dictation"
    }
}

/// Redoing the last dictation, and whether its audio is held for that.
private struct RedoRows: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Keep the last dictation’s audio for a redo", isOn: Binding(
                get: { model.keepsLastAudio },
                set: { model.onSetKeepsLastAudio?($0) }
            ))
            Text(model.redoDownloadNote ?? "Held in memory only, until the next dictation or quit. Turn it off to hold no audio.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        ActionShortcutRow(
            model: model,
            target: .redo,
            title: "Redo with More accurate",
            shortcut: model.redoShortcut,
            isDefault: model.isDefaultRedoShortcut,
            note: model.redoShortcutNote,
            onReset: { model.onResetRedoShortcut?() }
        )
        .disabled(!model.keepsLastAudio)
    }
}

private struct NotesSection: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Section("Notes") {
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Keep History", isOn: Binding(
                    get: { model.isHistoryEnabled },
                    set: { model.onSetHistoryEnabled?($0) }
                ))
                caption("Keeps your last \(NotesStore.historyLimit) dictations on this Mac and drops older ones. Turning it off stops adding to it; Clear History in the Notes window removes what’s there.")
            }
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Save every dictation as a note", isOn: Binding(
                    get: { model.savesEveryDictationAsNote },
                    set: { model.onSetSavesEveryDictationAsNote?($0) }
                ))
                caption("Off, a dictation becomes a note only when you ask.")
            }
            ActionShortcutRow(
                model: model,
                target: .note,
                title: "Save last dictation as note",
                shortcut: model.noteShortcut,
                isDefault: model.isDefaultNoteShortcut,
                note: model.noteShortcutNote,
                onReset: { model.onResetNoteShortcut?() }
            )
            VStack(alignment: .leading, spacing: 4) {
                ActionShortcutRow(
                    model: model,
                    target: .paste,
                    title: "Paste last dictation",
                    shortcut: model.pasteShortcut,
                    isDefault: model.isDefaultPasteShortcut,
                    note: model.pasteShortcutNote,
                    onReset: { model.onResetPasteShortcut?() }
                )
                caption("Pastes your latest dictation at the cursor, even with History off.")
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct UsageSection: View {
    @ObservedObject var model: SettingsModel
    @State private var isConfirmingReset = false

    var body: some View {
        Section("Usage") {
            Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow {
                    Text("")
                    header("Today")
                    header("Last 7 days")
                    header("All time")
                }
                row("Words", \.words) { $0.formatted() }
                row("Time", \.seconds) { UsageFormat.duration($0) }
                row("Dictations", \.dictations) { $0.formatted() }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Counts are kept on this Mac as dates and numbers only, never what you said.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Reset Statistics…") { isConfirmingReset = true }
                        .disabled(!model.hasUsage && model.usageError == nil)
                }
                if let error = model.usageError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .alert("Reset usage statistics?", isPresented: $isConfirmingReset) {
                Button("Reset", role: .destructive) { model.onResetUsage?() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Every count goes back to zero. This can’t be undone.")
            }
        }
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func row<Value>(
        _ title: String,
        _ value: KeyPath<DayUsage, Value>,
        format: @escaping (Value) -> String
    ) -> some View {
        GridRow {
            Text(title)
                .gridColumnAlignment(.leading)
            Text(format(model.usage.today[keyPath: value]))
                .monospacedDigit()
            Text(format(model.usage.lastSevenDays[keyPath: value]))
                .monospacedDigit()
            Text(format(model.usage.allTime[keyPath: value]))
                .monospacedDigit()
        }
    }
}

private struct HandsFreeRow: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Hands-free", isOn: Binding(
                get: { model.isHandsFreeEnabled },
                set: { model.onSetHandsFreeEnabled?($0) }
            ))
            Text("Double-tap \(model.activeShortcut) to talk without holding it, and tap it once to stop and paste. Esc cancels. It stops and pastes on its own at 10 minutes.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.isHandsFreeEnabled, model.isModifierShortcut {
                HStack {
                    Text("If pressing \(model.shortcut) twice also starts macOS Dictation, change Dictation’s shortcut in Keyboard Settings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Keyboard Settings…") { model.onOpenKeyboardSettings?() }
                }
            }
        }
    }
}

private struct ProductivityCommandsRow: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Voice productivity commands", isOn: Binding(
                get: { model.areProductivityCommandsEnabled },
                set: { model.onSetProductivityCommandsEnabled?($0) }
            ))
            Text("Recognizes “new paragraph”, “save as note”, “append to last note” and “discard” at the end of a dictation.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct MediaRow: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker("Music and videos", selection: Binding(
                get: { model.mediaWhileDictating },
                set: { model.onChooseMediaWhileDictating?($0) }
            )) {
                ForEach(MediaWhileDictating.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            if model.mediaWhileDictating == .lowerVolume {
                Text("Turns the Mac’s output volume down while the microphone is on, then puts it back. Some outputs, such as many HDMI displays, have no volume to change.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct SpeedRow: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker("Speed", selection: Binding(
                get: { model.speed },
                set: { model.onChooseSpeed?($0) }
            )) {
                ForEach(Speed.allCases) { speed in
                    Text(speed.title).tag(speed)
                }
            }
            .pickerStyle(.segmented)
            .disabled(model.isModelBusy)
            if let caption {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var caption: String? {
        if let note = model.speedNote { return note }
        guard let choice = model.speedChoices.first(where: { $0.speed == model.speed }),
              let variant = choice.variant
        else { return nil }
        return "Uses \(variant)"
    }
}

/// Auto, or the languages the user dictates in. The first is the
/// fallback when Sunbaba can't tell which of them was spoken.
private struct LanguagesRow: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent("Languages") {
                HStack {
                    if model.languages.isEmpty {
                        Text("Auto")
                            .foregroundStyle(.secondary)
                    }
                    Menu("Add") {
                        ForEach(unpinned) { option in
                            Button(option.name) { set(model.languages + [option.code]) }
                        }
                    }
                    .fixedSize()
                    .disabled(model.isEnglishOnlyModel)
                }
            }
            ForEach(Array(model.languages.enumerated()), id: \.element) { index, code in
                HStack {
                    Text(name(of: code))
                    if index == 0, model.languages.count > 1 {
                        Text("Fallback")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        move(from: index, to: index - 1)
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                    .help("Move up")
                    .disabled(index == 0)
                    Button {
                        move(from: index, to: index + 1)
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .help("Move down")
                    .disabled(index == model.languages.count - 1)
                    Button {
                        var languages = model.languages
                        languages.remove(at: index)
                        set(languages)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .help("Remove \(name(of: code))")
                }
                .buttonStyle(.borderless)
                .padding(.leading, 12)
            }
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var unpinned: [LanguageChoice.Option] {
        model.languageOptions.filter { !model.languages.contains($0.code) }
    }

    private func name(of code: String) -> String {
        model.languageOptions.first { $0.code == code }?.name ?? code
    }

    private func move(from index: Int, to destination: Int) {
        guard model.languages.indices.contains(destination) else { return }
        var languages = model.languages
        languages.swapAt(index, destination)
        set(languages)
    }

    private func set(_ languages: [String]) {
        model.onSetLanguages?(languages)
    }

    private var caption: String {
        if model.isEnglishOnlyModel {
            return "This speech model only knows English, so every dictation is in English."
        }
        let pinned = model.languages
        var lines: [String]
        switch pinned.count {
        case 0:
            lines = ["Whisper works out the language of each dictation. Add the languages you speak so it only picks one of them."]
        case 1:
            lines = ["Every dictation is transcribed in \(name(of: pinned[0]))."]
        default:
            let names = LanguageChoice.summary(of: pinned, name: name(of:))
            lines = ["Each dictation is transcribed in \(names), whichever Whisper hears. If it can't tell, \(name(of: pinned[0]))."]
        }
        let withoutCleanup = pinned.filter { FillerLexicon.forLanguage($0) == nil }
        if !withoutCleanup.isEmpty {
            let names = LanguageChoice.summary(of: withoutCleanup, name: name(of:))
            lines.append("Clean up speech has no word list for \(names) yet, so those dictations are pasted as heard.")
        }
        return lines.joined(separator: " ")
    }
}

private struct CleanupRow: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker("Clean up speech", selection: Binding(
                get: { model.cleanup },
                set: { model.onChooseCleanup?($0) }
            )) {
                ForEach(CleanupLevel.allCases) { level in
                    Text(level.title).tag(level)
                }
            }
            if let caption {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var caption: String? {
        let fillers = "Takes out “um”, “uh” and restarts like “I- I”, and turns “comma” or “full stop” into the mark (English and Hindi), before pasting."
        switch model.cleanup {
        case .off:
            return nil
        case .fillers:
            return fillers
        case .fillersAndCorrections:
            if let note = model.correctionsNote {
                return "\(note) Until then, only fillers are removed."
            }
            return "Also drops words you take back, as in “at 3, no wait, 4”, using Apple’s on-device model. Nothing leaves this Mac."
        }
    }
}

private struct DictionarySection: View {
    @ObservedObject var model: SettingsModel
    @State private var isEditing = false

    var body: some View {
        Section("Dictionary") {
            LabeledContent {
                Button("Edit Words…") { isEditing = true }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Personal dictionary")
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let error = model.dictionaryError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            DictionaryOption(
                title: "Fix near misses",
                caption: "Also fixes words spelt almost like one of yours, such as “Kunel” for Kunal or “get hub” for GitHub. Real words and words under four letters are left alone.",
                isOn: model.fixesNearMisses,
                set: model.onSetFixesNearMisses
            )
            DictionaryOption(
                title: "Ask Apple’s model about sound-alikes",
                caption: model.correctionsNote.map { "\($0) Until then, this is skipped." }
                    ?? "Words that sound like one of yours but aren’t spelt like it, such as “Cooper Netties” for Kubernetes, are checked by Apple’s on-device model, which only picks from your words. Adds up to 400 ms when there’s one.",
                isOn: model.asksAboutSoundAlikes,
                set: model.onSetAsksAboutSoundAlikes
            )
            DictionaryOption(
                title: "Give your words to Whisper",
                caption: "Whisper reads your words before each dictation, so it’s more likely to hear them. Not measured yet: it may slow transcription, or put your words into very short or silent clips.",
                isOn: model.givesWhisperHints,
                set: model.onSetGivesWhisperHints
            )
        }
        .disabled(model.isDictionaryLocked)
        .sheet(isPresented: $isEditing) {
            DictionaryEditor(model: model)
        }
    }

    private var summary: String {
        let total = model.dictionaryEntries.count
        guard total > 0 else {
            return "Words and names pasted the way you write them, like git, GitHub or iPhone."
        }
        let on = model.dictionaryEntries.filter(\.isEnabled).count
        let words = total == 1 ? "1 word" : "\(total) words"
        return on == total ? "\(words), pasted the way you write them." : "\(words), \(on) switched on."
    }
}

/// A switch for one way the dictionary is used, with what it does.
private struct DictionaryOption: View {
    let title: String
    let caption: String
    let isOn: Bool
    let set: ((Bool) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(title, isOn: Binding(get: { isOn }, set: { set?($0) }))
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The sheet for adding, changing, switching off and removing words.
private struct DictionaryEditor: View {
    @ObservedObject var model: SettingsModel
    @Environment(\.dismiss) private var dismiss
    @State private var newWord = ""
    @State private var addError: String?
    @State private var search = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Personal dictionary")
                .font(.headline)
            Text("Sunbaba pastes these exactly as written here, whatever case it heard: with “git” listed, “Git fetch origin” is pasted as “git fetch origin”. Only whole words change, so “git” leaves “digit” and “GitHub” alone. The list stays on this Mac.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Add a word or phrase", text: $newWord)
                    .onSubmit(add)
                Button("Add", action: add)
                    .disabled(DictionaryCorrector.normalizedForm(newWord).isEmpty)
            }
            if let addError {
                Text(addError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            if !model.dictionaryEntries.isEmpty {
                TextField("Search", text: $search)
            }
            List {
                ForEach(visibleEntries) { entry in
                    DictionaryRow(entry: entry, model: model)
                }
            }
            .overlay {
                if visibleEntries.isEmpty {
                    Text(model.dictionaryEntries.isEmpty ? "No words yet" : "No matches")
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 460, height: 540)
    }

    private var visibleEntries: [DictionaryEntry] {
        PersonalDictionary(entries: model.dictionaryEntries).entries(matching: search)
    }

    private func add() {
        guard !DictionaryCorrector.normalizedForm(newWord).isEmpty else { return }
        if let message = model.onAddWord?(newWord) {
            addError = message
        } else {
            addError = nil
            newWord = ""
        }
    }
}

private struct DictionaryRow: View {
    let entry: DictionaryEntry
    @ObservedObject var model: SettingsModel
    @State private var text: String
    @State private var error: String?
    @FocusState private var isFocused: Bool

    init(entry: DictionaryEntry, model: SettingsModel) {
        self.entry = entry
        self.model = model
        _text = State(initialValue: entry.text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Toggle("Use", isOn: Binding(
                    get: { entry.isEnabled },
                    set: { model.onSetWordEnabled?(entry.id, $0) }
                ))
                .labelsHidden()
                .help(entry.isEnabled ? "Switch off" : "Switch on")
                TextField("Word or phrase", text: $text)
                    .textFieldStyle(.plain)
                    .focused($isFocused)
                    .onSubmit(commit)
                    .foregroundStyle(entry.isEnabled ? Color.primary : Color.secondary)
                Button {
                    model.onRemoveWord?(entry.id)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Remove")
            }
            if let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused { commit() }
        }
        .onChange(of: entry.text) { _, saved in
            text = saved
        }
    }

    private func commit() {
        guard text != entry.text else {
            error = nil
            return
        }
        error = model.onRenameWord?(entry.id, text)
    }
}

struct ModelStatusRow: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        switch model.modelStatus {
        case .ready:
            EmptyView()
        case .loading:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Loading speech model…")
                Spacer()
                if model.health.hasModel {
                    Text("Current model still works")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        case .downloading(let percent):
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(percent), total: 100)
                HStack {
                    Text("Downloading speech model… \(percent)%")
                    Spacer()
                    if model.health.hasModel {
                        Text("Current model still works")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        case .failed(let reason):
            HStack {
                Text(reason)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Try Again") { model.onTryAgain?() }
            }
        }
    }
}

private struct GeneralSection: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Section("General") {
            Toggle("On-screen indicator", isOn: Binding(
                get: { model.isPillEnabled },
                set: { model.onSetPillEnabled?($0) }
            ))
            Toggle("Open at login", isOn: Binding(
                get: { model.loginItem != .off },
                set: { model.onSetOpenAtLogin?($0) }
            ))
            if model.loginItem == .needsApproval {
                HStack {
                    Text("Allow Sunbaba in Login Items to finish turning this on.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Login Items…") { model.onOpenLoginItems?() }
                }
            }
            if let error = model.loginItemError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }
}

private struct PermissionsSection: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Section("Permissions") {
            PermissionRow(permission: .microphone, status: model.microphone) {
                model.onAllow?(.microphone)
            }
            PermissionRow(permission: .accessibility, status: model.accessibility) {
                model.onAllow?(.accessibility)
            }
        }
    }
}

struct PermissionRow: View {
    let permission: Permission
    let status: Permission.Status
    let onAllow: () -> Void

    var body: some View {
        LabeledContent {
            if status == .granted {
                Text("Allowed")
                    .foregroundStyle(.secondary)
            } else {
                Button("Allow…", action: onAllow)
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(permission.name)
                Text("Needed \(permission.reason)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
