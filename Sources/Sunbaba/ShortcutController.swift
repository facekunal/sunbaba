import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// What a press of the edit shortcut means while dictation may be going on.
/// The two share the microphone, so only one records at a time.
enum EditPress: Equatable {
    case start
    /// The dictation shortcut is a modifier that is also one of the edit
    /// shortcut's keys, so its hold wasn't meant as dictation.
    case discardDictationThenStart
    case ignore

    static func decide(dictation: DictationGesture.State, isModifierHeld: Bool) -> EditPress {
        switch dictation {
        case .idle: return .start
        case .held where isModifierHeld: return .discardDictationThenStart
        case .held, .tapped, .handsFree, .waitingForRelease: return .ignore
        }
    }
}

/// Carbon tells hot keys apart by these, so each needs its own.
enum HotKeyID: UInt32, CaseIterable {
    case dictation = 1
    case escape = 2
    case saveNote = 3
    case pasteLast = 4
    case redo = 20
    case edit = 69
}

/// Listens for the chosen hold-to-talk shortcut: through Carbon for a key
/// combination, through `ModifierKeyMonitor` for a modifier on its own.
/// `DictationGesture` turns its presses and releases into holds, and into
/// double-taps for hands-free dictation.
@MainActor
final class ShortcutController {
    enum ChangeResult: Equatable {
        case applied
        /// A plain key, or a combination without ⌘ or ⌃.
        case rejected
        /// Sunbaba's other shortcut has it.
        case clash
        /// Another app has it. The previous shortcut stays.
        case taken
        /// It couldn't be registered for another reason. The previous
        /// shortcut stays.
        case failed
    }

    /// Open the microphone.
    var onStart: (() -> Void)?
    /// Close the microphone, then transcribe and paste.
    var onStop: (() -> Void)?
    /// The recording isn't wanted (another key during a hold, a lone tap,
    /// Esc in hands-free): drop it.
    var onDiscard: (() -> Void)?
    /// Hands-free dictation started or ended.
    var onHandsFreeChange: (() -> Void)?
    /// The save-as-note shortcut was pressed.
    var onSaveNote: (() -> Void)?
    /// The paste-last-dictation shortcut was pressed.
    var onPasteLast: (() -> Void)?
    /// The edit shortcut was pressed, let go, or stopped being listened
    /// for while down.
    var onEditStart: (() -> Void)?
    var onEditStop: (() -> Void)?
    var onEditCancel: (() -> Void)?
    /// The redo-last-dictation shortcut was pressed.
    var onRedo: (() -> Void)?
    /// What's listened for changed, or setting it up failed.
    var onChange: (() -> Void)?

    private let store = ShortcutStore()
    private let hotKey = HoldToTalkHotKey(id: HotKeyID.dictation.rawValue)
    private let monitor = ModifierKeyMonitor()
    /// Esc, registered only while hands-free is on, so it can cancel.
    private let escape = HoldToTalkHotKey(id: HotKeyID.escape.rawValue)
    private let noteStore = ShortcutStore.saveNote()
    private let noteHotKey = HoldToTalkHotKey(id: HotKeyID.saveNote.rawValue)
    /// Why the save-as-note shortcut doesn't work, if it doesn't.
    private(set) var noteFailure: String?
    private let pasteStore = ShortcutStore.pasteLast()
    private let pasteHotKey = HoldToTalkHotKey(id: HotKeyID.pasteLast.rawValue)
    /// Why the paste-last shortcut doesn't work, if it doesn't.
    private(set) var pasteFailure: String?
    private let editStore = ShortcutStore.editSelection()
    private let editHotKey = HoldToTalkHotKey(id: HotKeyID.edit.rawValue)
    /// Why the edit shortcut doesn't work, if it doesn't.
    private(set) var editFailure: String?
    private let redoStore = ShortcutStore.redoLast()
    private let redoHotKey = HoldToTalkHotKey(id: HotKeyID.redo.rawValue)
    /// Why the redo shortcut doesn't work, if it doesn't.
    private(set) var redoFailure: String?
    /// Off, the redo shortcut isn't registered, so other apps get its keys.
    var isRedoEnabled = true {
        didSet {
            // With nothing listening yet, `activate` registers it later.
            guard isRedoEnabled != oldValue, plan != nil else { return }
            registerRedoShortcut()
            onChange?()
        }
    }
    private var gesture = DictationGesture()
    private var doubleTapTimer: Timer?
    private(set) var plan: ShortcutPlan?
    /// Why the shortcut couldn't be set up, if it couldn't.
    private(set) var failure: String?
    /// While the window records a new shortcut, nothing is listened for.
    private(set) var isSuspended = false
    private var accessibilityTimer: Timer?

    /// The saved shortcut, `fn` by default.
    var configured: Shortcut { store.load() }

    /// The saved save-as-note shortcut, ⌃⌥S by default.
    var noteShortcut: Shortcut { noteStore.load() }

    /// The saved paste-last shortcut, ⌃⌥V by default.
    var pasteShortcut: Shortcut { pasteStore.load() }

    /// The saved edit shortcut, ⌃⌥E by default.
    var editShortcut: Shortcut { editStore.load() }

    /// Off by default. Off, the edit shortcut isn't registered.
    var isEditEnabled = false {
        didSet {
            guard isEditEnabled != oldValue, plan != nil, !isSuspended else { return }
            registerEditShortcut()
            onChange?()
        }
    }
    /// The saved redo shortcut, ⌃⌥R by default.
    var redoShortcut: Shortcut { redoStore.load() }

    /// Double-tap to start hands-free. Off, every release pastes.
    var isHandsFreeEnabled: Bool {
        get { gesture.isHandsFreeEnabled }
        set { gesture.isHandsFreeEnabled = newValue }
    }

    /// A hands-free dictation is going on.
    var isHandsFree: Bool { gesture.isHandsFree }

    /// The shortcut that works right now, as in "Tap fn to stop".
    var activeName: String { (plan?.active ?? configured).displayName }

    /// How to start dictation, or why the shortcut isn't available.
    var hint: String {
        failure ?? plan?.hint ?? "Hold \(configured.displayName) to talk"
    }

    init() {
        hotKey.onPress = { [weak self] in self?.dictationPressed() }
        hotKey.onRelease = { [weak self] in self?.perform { $0.release(at: .now) } }
        monitor.onPress = { [weak self] in self?.dictationPressed() }
        monitor.onRelease = { [weak self] in self?.perform { $0.release(at: .now) } }
        monitor.onDiscard = { [weak self] in self?.perform { $0.otherKeyPressed() } }
        noteHotKey.onPress = { [weak self] in self?.onSaveNote?() }
        pasteHotKey.onPress = { [weak self] in self?.onPasteLast?() }
        editHotKey.onPress = { [weak self] in self?.editPressed() }
        editHotKey.onRelease = { [weak self] in self?.onEditStop?() }
        redoHotKey.onPress = { [weak self] in self?.onRedo?() }
        escape.onPress = { [weak self] in
            Log.hotKey.info("Hands-free cancelled with Esc")
            self?.cancel()
        }
    }

    private func dictationPressed() {
        // The edit shortcut has the microphone.
        guard !editHotKey.isHeld else { return }
        perform { $0.press(at: .now) }
    }

    private func editPressed() {
        switch EditPress.decide(dictation: gesture.state, isModifierHeld: monitor.isHeld) {
        case .start:
            onEditStart?()
        case .discardDictationThenStart:
            perform { $0.otherKeyPressed() }
            onEditStart?()
        case .ignore:
            break
        }
    }

    /// Ends a hands-free dictation, or a tap waiting for a second one, with
    /// nothing pasted. A hold is left to its release.
    func cancel() {
        perform { $0.cancel() }
    }

    /// The recording is as long as it can be: a hands-free dictation stops
    /// and pastes.
    func reachedTimeLimit() {
        perform { $0.reachedLimit() }
    }

    /// Starts listening, or switches if the permission or the saved
    /// shortcut has changed. Safe to call often.
    func refresh() {
        guard !isSuspended else { return }
        let wanted = ShortcutPlan(configured: store.load(), accessibilityTrusted: AXIsProcessTrusted())

        // Switching mid-hold or mid-hands-free would lose the release or
        // the stopping tap and leave the microphone open, so wait for the
        // next call.
        if wanted != plan, !hotKey.isHeld, !monitor.isHeld, !editHotKey.isHeld, !gesture.isBusy {
            plan = wanted
            activate(wanted)
        }
        // Keep checking while the fallback stands in, or a switch is waiting.
        watchForAccessibility(wanted.active != wanted.configured || wanted != plan)
    }

    func stop() {
        watchForAccessibility(false)
        hotKey.unregister()
        monitor.stop()
        escape.unregister()
        noteHotKey.unregister()
        pasteHotKey.unregister()
        unregisterEditShortcut()
        redoHotKey.unregister()
        doubleTapTimer?.invalidate()
        doubleTapTimer = nil
        plan = nil
    }

    /// Stops listening, for example while a new shortcut is recorded.
    /// `unregister()` doesn't report a release, so a dictation in progress
    /// is discarded rather than left recording.
    func suspend() {
        guard !isSuspended else { return }
        isSuspended = true
        stop()
        perform { $0.reset() }
    }

    /// Listens again, for whichever shortcut is saved now.
    func resume() {
        guard isSuspended else { return }
        isSuspended = false
        refresh()
    }

    /// Saves a new shortcut if it's allowed and free. A combination is
    /// tried with Carbon first, so a taken one leaves the old one saved.
    /// The new shortcut is listened for once `resume()` is called (at once,
    /// if this wasn't suspended).
    func change(to shortcut: Shortcut) -> ChangeResult {
        guard shortcut.isAllowed else { return .rejected }
        guard !assignments.isTaken(shortcut, changing: .dictation) else { return .clash }
        let wasSuspended = isSuspended
        suspend()
        defer {
            if !wasSuspended { resume() }
        }
        if shortcut.modifierKey == nil {
            do {
                try hotKey.register(shortcut)
                hotKey.unregister()
            } catch HoldToTalkHotKey.RegistrationError.shortcutInUse {
                Log.hotKey.error("Shortcut \(shortcut.displayName, privacy: .public) is already in use")
                return .taken
            } catch {
                Log.hotKey.error("Failed to register shortcut: \(String(describing: error), privacy: .public)")
                return .failed
            }
        }
        store.save(shortcut)
        Log.hotKey.info("Shortcut changed to \(shortcut.displayName, privacy: .public)")
        return .applied
    }

    /// Like `change(to:)`, for the save-as-note shortcut.
    func changeNoteShortcut(to shortcut: Shortcut) -> ChangeResult {
        guard shortcut.isAllowed, shortcut.modifierKey == nil else { return .rejected }
        guard !assignments.isTaken(shortcut, changing: .saveNote) else { return .clash }
        return changeAction(to: shortcut, hotKey: noteHotKey, store: noteStore, name: "Save-as-note")
    }

    /// Like `change(to:)`, for the paste-last shortcut.
    func changePasteShortcut(to shortcut: Shortcut) -> ChangeResult {
        guard shortcut.isAllowed, shortcut.modifierKey == nil else { return .rejected }
        guard !assignments.isTaken(shortcut, changing: .pasteLast) else { return .clash }
        return changeAction(to: shortcut, hotKey: pasteHotKey, store: pasteStore, name: "Paste-last")
    }

    /// Like `change(to:)`, for the redo shortcut.
    func changeRedoShortcut(to shortcut: Shortcut) -> ChangeResult {
        guard shortcut.isAllowed, shortcut.modifierKey == nil else { return .rejected }
        guard !assignments.isTaken(shortcut, changing: .redo) else { return .clash }
        return changeAction(to: shortcut, hotKey: redoHotKey, store: redoStore, name: "Redo")
    }

    /// Like `change(to:)`, for the edit shortcut.
    func changeEditShortcut(to shortcut: Shortcut) -> ChangeResult {
        guard shortcut.isAllowed, shortcut.modifierKey == nil else { return .rejected }
        guard !assignments.isTaken(shortcut, changing: .edit) else { return .clash }
        return changeAction(to: shortcut, hotKey: editHotKey, store: editStore, name: "Edit-selection")
    }

    /// The keys every shortcut has now.
    private var assignments: ShortcutAssignments {
        ShortcutAssignments(
            dictation: configured, saveNote: noteShortcut, pasteLast: pasteShortcut,
            redo: redoShortcut, edit: editShortcut
        )
    }

    /// `unregister()` reports no release, so an edit that is recording is
    /// cancelled.
    private func unregisterEditShortcut() {
        let wasHeld = editHotKey.isHeld
        editHotKey.unregister()
        if wasHeld { onEditCancel?() }
    }

    private func registerEditShortcut() {
        unregisterEditShortcut()
        editFailure = nil
        guard isEditEnabled else { return }
        let shortcut = editShortcut
        let use = shortcut.hasSameKeys(as: noteShortcut) ? "saving notes"
            : shortcut.hasSameKeys(as: pasteShortcut) ? "pasting the last dictation"
            : shortcut.hasSameKeys(as: redoShortcut) ? "redoing the last dictation"
            : "dictation"
        editFailure = register(
            shortcut, on: editHotKey,
            isFree: shortcut.canEditSelection(
                besides: configured, savingNotes: noteShortcut, pasting: pasteShortcut, redoing: redoShortcut
            ),
            usedBy: use
        )
    }

    private func changeAction(to shortcut: Shortcut, hotKey: HoldToTalkHotKey, store: ShortcutStore, name: String) -> ChangeResult {
        let wasSuspended = isSuspended
        suspend()
        defer {
            if !wasSuspended { resume() }
        }
        do {
            try hotKey.register(shortcut)
            hotKey.unregister()
        } catch HoldToTalkHotKey.RegistrationError.shortcutInUse {
            Log.hotKey.error("Shortcut \(shortcut.displayName, privacy: .public) is already in use")
            return .taken
        } catch {
            Log.hotKey.error("Failed to register shortcut: \(String(describing: error), privacy: .public)")
            return .failed
        }
        store.save(shortcut)
        Log.hotKey.info("\(name, privacy: .public) shortcut changed to \(shortcut.displayName, privacy: .public)")
        return .applied
    }

    private func registerNoteShortcut() {
        let shortcut = noteShortcut
        // A dictation shortcut chosen before this one existed wins.
        noteFailure = register(
            shortcut, on: noteHotKey,
            isFree: shortcut.canSaveNotes(besides: configured),
            usedBy: "dictation"
        )
    }

    private func registerPasteShortcut() {
        let shortcut = pasteShortcut
        // So do shortcuts for dictation or notes chosen before this one.
        pasteFailure = register(
            shortcut, on: pasteHotKey,
            isFree: shortcut.canPasteLast(besides: configured, savingNotes: noteShortcut),
            usedBy: shortcut.hasSameKeys(as: noteShortcut) ? "saving notes" : "dictation"
        )
    }

    private func registerRedoShortcut() {
        guard isRedoEnabled else {
            redoHotKey.unregister()
            redoFailure = nil
            return
        }
        let shortcut = redoShortcut
        // So do shortcuts chosen before this one existed.
        redoFailure = register(
            shortcut, on: redoHotKey,
            isFree: shortcut.canRedo(besides: configured, savingNotes: noteShortcut, pasting: pasteShortcut),
            usedBy: shortcut.hasSameKeys(as: noteShortcut) ? "saving notes"
                : shortcut.hasSameKeys(as: pasteShortcut) ? "pasting the last dictation" : "dictation"
        )
    }

    /// Returns why the shortcut doesn't work, or nil if it does.
    private func register(_ shortcut: Shortcut, on hotKey: HoldToTalkHotKey, isFree: Bool, usedBy: String) -> String? {
        hotKey.unregister()
        guard isFree else { return "\(shortcut.displayName) is used for \(usedBy). Choose another." }
        do {
            try hotKey.register(shortcut)
            return nil
        } catch {
            Log.hotKey.error("Failed to register \(shortcut.displayName, privacy: .public): \(String(describing: error), privacy: .public)")
            return "Couldn't set up \(shortcut.displayName). Another app may be using it."
        }
    }

    private func activate(_ plan: ShortcutPlan) {
        hotKey.unregister()
        monitor.stop()
        defer { onChange?() }
        registerNoteShortcut()
        registerPasteShortcut()
        registerEditShortcut()
        registerRedoShortcut()

        let shortcut = plan.active
        if let key = shortcut.modifierKey {
            monitor.start(key)
            failure = nil
            Log.hotKey.info("Watching for \(shortcut.displayName, privacy: .public)")
            return
        }
        do {
            try hotKey.register(shortcut)
            failure = nil
            Log.hotKey.info("Registered hold-to-talk shortcut \(shortcut.displayName, privacy: .public)")
        } catch HoldToTalkHotKey.RegistrationError.shortcutInUse {
            failure = "\(shortcut.displayName) is used by another app"
            Log.hotKey.error("Shortcut \(shortcut.displayName, privacy: .public) is already in use")
        } catch {
            failure = "Couldn't set up \(shortcut.displayName)"
            Log.hotKey.error("Failed to register shortcut: \(String(describing: error), privacy: .public)")
        }
    }

    /// Feeds one event to the gesture and passes on what it means.
    private func perform(_ event: (inout DictationGesture) -> [DictationGesture.Action]) {
        let wasHandsFree = gesture.isHandsFree
        let actions = event(&gesture)
        for action in actions {
            switch action {
            case .start: onStart?()
            case .stop: onStop?()
            case .discard: onDiscard?()
            }
        }
        scheduleDoubleTapTimer()
        if gesture.isHandsFree != wasHandsFree {
            handsFreeChanged()
        }
    }

    private func handsFreeChanged() {
        if gesture.isHandsFree {
            Log.hotKey.info("Hands-free dictation started")
            // Carbon, so it works with either kind of shortcut and needs no
            // permission. While it's registered, Esc goes only to Sunbaba.
            do {
                try escape.register(Self.escapeKey)
            } catch {
                Log.hotKey.error("Couldn't register Esc to cancel hands-free: \(String(describing: error), privacy: .public)")
            }
        } else {
            escape.unregister()
        }
        onHandsFreeChange?()
    }

    private static let escapeKey = Shortcut(keyCode: UInt16(kVK_Escape), modifiers: 0, displayName: "Esc")

    /// After a tap, waits out the double-tap window, then throws the tap's
    /// recording away if no second tap came.
    private func scheduleDoubleTapTimer() {
        doubleTapTimer?.invalidate()
        doubleTapTimer = nil
        guard let deadline = gesture.doubleTapDeadline else { return }
        let wait = (deadline - .now).components
        let seconds = max(0, Double(wait.seconds) + Double(wait.attoseconds) / 1e18)
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.perform { $0.doubleTapWindowEnded() } }
        }
        RunLoop.main.add(timer, forMode: .common)
        doubleTapTimer = timer
    }

    /// macOS sends no notification when Accessibility is granted, so check
    /// while the fallback is standing in.
    private func watchForAccessibility(_ needed: Bool) {
        guard needed else {
            accessibilityTimer?.invalidate()
            accessibilityTimer = nil
            return
        }
        guard accessibilityTimer == nil else { return }
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        // Common modes, so it also fires while the menu is open.
        RunLoop.main.add(timer, forMode: .common)
        accessibilityTimer = timer
    }
}
