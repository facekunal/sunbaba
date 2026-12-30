import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?
    private let shortcuts = ShortcutController()
    private let audioCapture = AudioCapture()
    private let volumeLowerer = VolumeLowerer(output: SystemOutputVolume())
    private let transcriber = Transcriber()
    private let corrector = SelfCorrector()
    private let textInserter = TextInserter()
    private let pill = PillController()
    private let preferences = Preferences()
    private let appOverrides = AppOverrideStore()
    /// The app dictation goes to: the last one in front that isn't Sunbaba.
    private var dictationApp: AppIdentity?
    private let settings = SettingsModel()
    private lazy var settingsWindow = SettingsWindowController(model: settings)
    private lazy var setupGuide = SetupGuideWindowController(settings: settings)
    private let recorder = ShortcutRecorderController()
    private let dictionaryStore = PersonalDictionaryStore()
    private var dictionary = PersonalDictionary()
    /// The notes database. Nil when it can't be opened, so a broken file
    /// never stops Sunbaba from dictating.
    private lazy var notesStore: NotesStore? = {
        do {
            return try NotesStore()
        } catch {
            Log.notes.error("Couldn't open the notes database: \(String(describing: error), privacy: .public)")
            return nil
        }
    }()
    private lazy var notes = NotesModel(store: notesStore)
    private var keeper = DictationKeeper()
    private let recovery = RecoveryPanelController()
    /// The paste-last shortcut is being handled.
    private var isPastingLast = false
    /// The last dictation's audio, in memory only, for a redo.
    private var lastAudio = LastAudio()
    /// The redo being run.
    private var redoTask: Task<Void, Never>?
    /// Its transcription step, the only one that's safe to cancel.
    private var redoTranscription: Task<Transcriber.Transcript, Error>?
    /// The More accurate model being downloaded for a redo.
    private var redoDownload: String?
    /// Stands for the redo among the dictations in flight.
    private static let redoNumber = -1
    /// The last dictation pasted, in memory only, for the polish shortcut.
    private var pasteRecord: PasteRecord?
    /// Counts pastes, to tell a record from a later one.
    private var pasteSerial = 0
    /// Notices when the user types or clicks after a paste.
    private let pasteWatcher = PasteWatcher()
    private let polisher = Polisher()
    /// The polish shortcut is being handled.
    private var isPolishing = false
    private lazy var notesWindow = NotesWindowController(model: notes)
    /// Cleanup and the dictionary, shared with the audio eval.
    private lazy var textPipeline = TextPipeline(corrector: corrector)
    /// The dictionary file is there but couldn't be read, so it's neither
    /// used nor saved over.
    private var isDictionaryLocked = false
    private let usageStore = UsageStore()
    /// Dictations, words and seconds of speech for each day. Only dates and
    /// numbers, never what was said.
    private var usage = UsageStats()
    /// The dictation held back in the recovery popup, not counted yet.
    private var uncounted = UncountedDictation()
    /// The usage file is there but couldn't be read, so nothing is counted
    /// or saved over it until the statistics are reset.
    private var isUsageLocked = false

    /// Numbers of the dictations recorded but not yet pasted. More than one
    /// can be in flight if the key is pressed again while the last is
    /// transcribing.
    private var dictationsInFlight: Set<Int> = []
    /// True from the start of loading a speech model until it's ready or
    /// has failed.
    private var isLoadingModel = false
    /// True while a speech model downloads.
    private var isDownloadingModel = false
    /// The download percent last shown, to update only when it changes.
    private var shownDownloadPercent: Int?
    /// True once any speech model is loaded; stays true through a speed
    /// change, because the old model keeps working.
    private var hasModel = false
    /// Why the last download or load failed, until it's retried.
    private var modelFailure: String?
    /// The speed a failed change was to, so Try Again retries it.
    private var failedSpeed: Speed?
    /// The speed in use before a change, to go back to if it fails.
    private var speedBeforeChange: Speed?
    private var missingPermissions: [Permission] = []
    /// The app in front when the current hands-free dictation started, to
    /// say so if the text lands somewhere else. Never logged.
    private var handsFreeStartApp: pid_t?
    /// Updates the hands-free clock and stops at the length limit.
    private var handsFreeTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make()
        // In case Sunbaba quit mid-dictation with the volume turned down.
        volumeLowerer.restore()

        let menuBar = MenuBarController()
        self.menuBar = menuBar
        menuBar.onMenuWillOpen = { [weak self] in self?.refreshPermissions() }
        menuBar.onOpenWindow = { [weak self] in self?.openWindow(nil) }
        menuBar.onOpenNotes = { [weak self] in self?.openNotes(nil) }
        menuBar.onOpenSetupGuide = { [weak self] in self?.openSetupGuide(nil) }

        observeFrontmostApp()
        shortcuts.onSaveNote = { [weak self] in self?.saveLastDictation() }
        shortcuts.onPasteLast = { [weak self] in self?.pasteLastDictation() }
        shortcuts.onRedo = { [weak self] in self?.redoLastDictation() }
        shortcuts.onPolish = { [weak self] in self?.polishLastDictation() }
        pasteWatcher.onMovedOn = { [weak self] in self?.pasteRecord?.hasMovedOn = true }
        pasteWatcher.isShortcut = { [weak self] keyCode, flags in
            guard let shortcut = self?.shortcuts.polishShortcut else { return false }
            return keyCode == shortcut.keyCode && ShortcutRecorder.carbonModifiers(flags: flags) == shortcut.modifiers
        }
        notes.onRedo = { [weak self] in self?.redoLastDictation() }
        lastAudio.isEnabled = preferences.keepsLastAudio
        shortcuts.isRedoEnabled = preferences.keepsLastAudio
        recovery.isPaused = { [weak self] in self?.audioCapture.isCapturing ?? false }
        notes.onClearHistory = { [weak self] in
            self?.keeper.forget()
            self?.uncounted = UncountedDictation()
            self?.dropLastAudio()
            self?.forgetPaste()
        }
        shortcuts.onStart = { [weak self] in self?.startDictation() }
        shortcuts.onStop = { [weak self] in self?.stopDictation() }
        shortcuts.onDiscard = { [weak self] in self?.discardDictation() }
        shortcuts.onHandsFreeChange = { [weak self] in self?.handsFreeChanged() }
        shortcuts.onChange = { [weak self] in self?.shortcutChanged() }

        pill.level = { [weak self] in self?.audioCapture.voiceLevel ?? 0 }
        pill.isEnabled = preferences.isPillEnabled

        loadDictionary()
        loadUsage()
        connectSettings()

        // "Today" moves on at local midnight, even with the window open.
        _ = NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshUsage() }
        }

        // Accessibility sends no change notification, so check again
        // whenever Sunbaba comes forward.
        _ = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPermissions() }
        }

        // Also starts listening for the shortcut.
        refreshPermissions()
        refreshSpeedChoices()
        refreshLoginItem()
        // Decided before the model loads, which is what tells a new install
        // from an existing one.
        let opensGuide = SetupGuide.opensAtLaunch(preferences, models: ModelFolderStore())
        loadSpeechModel()
        if opensGuide {
            openSetupGuide(nil)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        recorder.stop()
        shortcuts.stop()
        _ = stopCapture()
        dropLastAudio()
        forgetPaste()
    }

    /// Brings the window forward, or opens it.
    @objc func openWindow(_ sender: Any?) {
        refreshPermissions()
        refreshLoginItem()
        settingsWindow.show()
    }

    /// Shows the Notes window: saved notes and recent dictations.
    @objc func openNotes(_ sender: Any?) {
        notesWindow.show()
    }

    /// Shows the first-run guide, from the start unless it's already open.
    @objc func openSetupGuide(_ sender: Any?) {
        refreshPermissions()
        setupGuide.show()
    }

    // MARK: - Dictation

    private func startDictation() {
        Log.hotKey.info("Hold-to-talk pressed")
        let pressed = ContinuousClock.now
        Task { @MainActor in
            do {
                // The microphone starts first; the pill is drawn after.
                try await self.audioCapture.start()
                if self.audioCapture.isCapturing {
                    let elapsed = DictationTimings.milliseconds(ContinuousClock.now - pressed)
                    Log.latency.info("Microphone started \(elapsed, privacy: .public) ms after the shortcut was pressed")
                    if self.preferences.mediaWhileDictating == .lowerVolume {
                        self.volumeLowerer.lower()
                    }
                }
                if self.currentSettings.cleanup == .fillersAndCorrections {
                    // Load the language model while the user speaks.
                    let corrector = self.corrector
                    Task { await corrector.prewarm() }
                }
                if self.textPipeline.mayAskAboutSoundAlikes(self.pipelineSettings(self.currentSettings)) {
                    let corrector = self.corrector
                    Task { await corrector.prewarmSoundAlikes() }
                }
                self.updateIndicator()
            } catch AudioCapture.CaptureError.microphoneAccessDenied {
                Log.audio.error("Microphone access is denied")
                self.pill.show(.problem(.microphoneOff))
                self.setupGuide.report(.problem("Microphone access is off. Go back and allow it."))
                // Nothing is recording, so don't wait for a second tap or
                // a tap to stop. A hold still ends on its release.
                self.shortcuts.cancel()
            } catch {
                Log.audio.error("Couldn't start microphone capture: \(String(describing: error), privacy: .public)")
                self.pill.show(.problem(.microphoneFailed))
                self.setupGuide.report(.problem("The microphone couldn't start. Try again."))
                self.shortcuts.cancel()
            }
            self.updateIndicator()
        }
    }

    private func stopDictation() {
        Log.hotKey.info("Hold-to-talk released")
        var timings = DictationTimings(released: .now)
        // Where the text is meant to go, whatever comes forward later.
        let target = PasteTarget(NSWorkspace.shared.frontmostApplication)
        let startApp = handsFreeStartApp
        handsFreeStartApp = nil
        guard let audio = stopCapture() else {
            updateIndicator()
            // Nothing was recording, so say why. Only on a real release: fn
            // also goes down for fn-arrow, and a dialog then would take the
            // keystroke.
            if Permission.microphone.status == .denied {
                Task { @MainActor in
                    await PermissionRequester.explain(.microphone)
                    self.refreshPermissions()
                }
            }
            return
        }
        timings.micStopped = .now
        // Only the length is logged, never the audio itself.
        Log.audio.info("Microphone released after \(audio.duration, format: .fixed(precision: 2), privacy: .public) s (\(audio.samples.count, privacy: .public) samples)")
        let effective = currentSettings
        keepLastAudio(audio, number: timings.number, effective: effective, target: target)
        transcribe(audio, timings: timings, effective: effective, target: target, handsFreeStartApp: startApp)
    }

    /// Stops the microphone and throws the audio away, when another key was
    /// pressed during the hold (fn-Delete, for example), a tap had no
    /// second tap, Esc cancelled hands-free, or the shortcut was suspended
    /// mid-hold.
    private func discardDictation() {
        Log.hotKey.info("Recording discarded")
        _ = stopCapture()
        updateIndicator()
    }

    /// Every way a recording ends goes through here, so the volume is
    /// always put back.
    private func stopCapture() -> CapturedAudio? {
        // Before the microphone closes: AirPods may change mode, and with
        // it their volume, when it does.
        volumeLowerer.restore()
        return audioCapture.stop()
    }

    // MARK: - Hands-free

    private func handsFreeChanged() {
        handsFreeTimer?.invalidate()
        handsFreeTimer = nil
        if shortcuts.isHandsFree {
            handsFreeStartApp = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.handsFreeTick() }
            }
            // Common modes, so it also fires while a menu is open.
            RunLoop.main.add(timer, forMode: .common)
            handsFreeTimer = timer
        } else {
            // Stopping has already taken it; a cancel drops it.
            handsFreeStartApp = nil
        }
        updateIndicator()
    }

    private func handsFreeTick() {
        if audioCapture.capturedDuration >= AudioCapture.maxDuration {
            Log.audio.info("Hands-free dictation reached \(Int(AudioCapture.maxDuration), privacy: .public) s; stopping and pasting")
            shortcuts.reachedTimeLimit()
            return
        }
        updateIndicator()
    }

    /// What the pill shows during a hands-free dictation, or nil.
    private var handsFreeStatus: HandsFreeStatus? {
        guard shortcuts.isHandsFree else { return nil }
        return HandsFreeStatus(
            keyName: shortcuts.activeName,
            elapsedSeconds: Int(audioCapture.capturedDuration),
            limitSeconds: Int(AudioCapture.maxDuration)
        )
    }

    /// `effective` is the settings for the app the dictation went to, taken
    /// at release.
    private func transcribe(_ audio: CapturedAudio, timings: DictationTimings, effective: DictationSettings, target: PasteTarget?, handsFreeStartApp: pid_t? = nil) {
        let number = timings.number
        dictationsInFlight.insert(number)
        updateIndicator()
        Task { @MainActor in
            var timings = timings
            defer {
                self.finishDictation(number)
                // Only times are logged, never the audio or the text.
                Log.latency.info("Dictation \(timings.number, privacy: .public) (\(audio.duration, format: .fixed(precision: 2), privacy: .public) s of audio): \(timings.summary, privacy: .public)")
            }
            do {
                await self.prepareModel(for: effective.speed)
                await self.transcriber.setPromptWords(effective.givesWhisperHints && !self.isDictionaryLocked ? self.dictionary.enabledWords : [])
                let transcript = try await self.transcriber.transcribe(audio, languages: effective.languages)
                timings.transcribed = .now
                // Only lengths are logged, never the text.
                Log.transcription.info("Transcribed \(audio.duration, format: .fixed(precision: 2), privacy: .public) s of audio into \(transcript.text.count, privacy: .public) characters")
                if effective.areProductivityCommandsEnabled,
                   let command = ProductivityCommand.parse(transcript.text) {
                    if let placed = await self.handle(command, language: transcript.language, dictation: number, audioSeconds: audio.duration, effective: effective, target: target, handsFreeStartApp: handsFreeStartApp) {
                        timings.placed = placed
                    }
                    return
                }
                let (text, _) = await self.textPipeline.run(transcript, settings: self.pipelineSettings(effective))
                timings.cleaned = .now
                if !text.isEmpty {
                    let id = self.recordDictation(rawTranscript: transcript.text, cleanedText: text, target: target)
                    let dictation = HeldDictation(id: id, text: text, seconds: audio.duration)
                    self.lastDictationProduced(text, id: id, number: number)
                    timings.placed = await self.insert(text, into: target, dictation: number, handsFreeStartApp: handsFreeStartApp, counting: dictation, polishable: PastedDictation(noteID: id, language: transcript.language))
                } else {
                    self.setupGuide.report(.nothingHeard)
                }
            } catch Transcriber.TranscriberError.notReady {
                Log.transcription.error("Dictation dropped: the speech model isn't ready")
                self.pill.show(.problem(self.isDownloadingModel ? .modelDownloading : .modelNotReady))
                self.setupGuide.report(.problem("The speech model isn't ready yet."))
            } catch {
                Log.transcription.error("Transcription failed: \(String(describing: error), privacy: .public)")
                self.pill.show(.problem(.transcriptionFailed))
                self.setupGuide.report(.problem("Couldn't transcribe that. Try again."))
            }
            // `audio` was never written to disk. `lastAudio` may still hold it
            // in memory for a redo.
        }
    }

    private func handle(
        _ command: ProductivityCommand,
        language: String?,
        dictation number: Int,
        audioSeconds: Double,
        effective: DictationSettings,
        target: PasteTarget?,
        handsFreeStartApp: pid_t?
    ) async -> ContinuousClock.Instant? {
        // Only a new paragraph leaves a dictation to redo.
        switch command {
        case .newParagraph:
            break
        case .discard, .saveAsNote, .appendToLastNote:
            lastAudio.drop(number: number)
            refreshRedoButton()
        }
        switch command {
        case .discard:
            pill.show(.productivity("Discarded"))
            return nil
        case .newParagraph(let prefix):
            let transcript = Transcriber.Transcript(text: prefix, language: language)
            let (text, _) = await textPipeline.run(transcript, settings: pipelineSettings(effective))
            // Said on its own, it's just the line break, which isn't worth
            // keeping in History.
            var held: HeldDictation?
            var noteID: UUID?
            if !text.isEmpty {
                let id = recordDictation(rawTranscript: prefix, cleanedText: text + "\n", target: target)
                noteID = id
                // A line break on its own is an empty dictation and isn't counted.
                held = HeldDictation(id: id, text: text, seconds: audioSeconds)
                lastDictationProduced(text + "\n", id: id, number: number)
            } else {
                lastAudio.drop(number: number)
            }
            return await insert(text + "\n", into: target, dictation: number, handsFreeStartApp: handsFreeStartApp, counting: held, polishable: PastedDictation(noteID: noteID, language: language))
        case .saveAsNote(let content):
            guard !content.isEmpty else { pill.show(.productivity("Nothing to save")); return nil }
            let transcript = Transcriber.Transcript(text: content, language: language)
            let (text, _) = await textPipeline.run(transcript, settings: pipelineSettings(effective))
            guard !text.isEmpty else { pill.show(.productivity("Nothing to save")); return nil }
            guard saveNote(rawTranscript: content, cleanedText: text, target: target) else {
                pill.show(.problem(.productivityFailed("Notes aren't available")))
                return nil
            }
            pill.show(.productivity("Saved as note"))
            return nil
        case .appendToLastNote(let content):
            guard !content.isEmpty else { pill.show(.productivity("Nothing to append")); return nil }
            let transcript = Transcriber.Transcript(text: content, language: language)
            let (text, _) = await textPipeline.run(transcript, settings: pipelineSettings(effective))
            guard !text.isEmpty, let store = notesStore else {
                pill.show(.problem(.productivityFailed("No notes available")))
                return nil
            }
            do {
                guard try store.appendToLatest(text) != nil else {
                    pill.show(.problem(.productivityFailed("No previous note")))
                    return nil
                }
                notes.reload()
                pill.show(.productivity("Appended to last note"))
            } catch {
                Log.notes.error("Couldn't append to a note: \(String(describing: error), privacy: .public)")
                pill.show(.problem(.productivityFailed("Couldn't append note")))
            }
            return nil
        }
    }

    /// The cleanup and dictionary settings for a dictation.
    private func pipelineSettings(_ effective: DictationSettings) -> TextPipeline.Settings {
        TextPipeline.Settings(
            cleanup: effective.cleanup,
            fixesNearMisses: effective.fixesNearMisses,
            asksAboutSoundAlikes: effective.asksAboutSoundAlikes
        )
    }

    // MARK: - Per-app settings

    /// The settings for the app dictation is going to.
    private var currentSettings: DictationSettings {
        effectiveSettings(for: dictationApp?.bundleID)
    }

    /// The global settings with the app's overrides on top.
    private func effectiveSettings(for bundleID: String?) -> DictationSettings {
        DictationSettings(global: preferences).applying(appOverrides.override(for: bundleID))
    }

    private func observeFrontmostApp() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.frontmostAppChanged() }
        }
        frontmostAppChanged()
    }

    /// Follows the app in front. Sunbaba doesn't count, so opening Settings
    /// keeps the app you were in.
    private func frontmostAppChanged() {
        // Another app in front, Sunbaba's own window included: the pasted
        // text can't be polished any more.
        if let record = pasteRecord, !record.hasMovedOn,
           NSWorkspace.shared.frontmostApplication?.processIdentifier != record.processID {
            pasteRecord?.hasMovedOn = true
            pasteWatcher.stop()
        }
        if let app = NSWorkspace.shared.frontmostApplication,
           let bundleID = app.bundleIdentifier,
           bundleID != Bundle.main.bundleIdentifier {
            let name = app.localizedName ?? bundleID
            dictationApp = AppIdentity(bundleID: bundleID, name: name)
            // Apps can be renamed; the list shows the name it was last seen with.
            if var override = appOverrides.override(for: bundleID), override.displayName != name {
                override.displayName = name
                appOverrides.set(override, for: bundleID)
                refreshAppRows()
            }
        }
        settings.dictationApp = dictationApp
        refreshAppSettings()
    }

    /// Hands-free is the one setting read between dictations, so it follows
    /// the app in front.
    private func refreshAppSettings() {
        shortcuts.isHandsFreeEnabled = currentSettings.isHandsFreeEnabled
    }

    private func appOverrideChanged() {
        refreshAppRows()
        refreshAppSettings()
    }

    /// Shows the saved overrides in the settings list, by name. An app that
    /// isn't installed any more keeps its row.
    private func refreshAppRows() {
        settings.appRows = appOverrides.all
            .map { bundleID, override in
                AppOverrideRow(
                    bundleID: bundleID,
                    name: override.displayName ?? bundleID,
                    isInstalled: NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil,
                    override: override
                )
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Uses the model for the dictation's speed when this app sets one and
    /// that model is already downloaded. Otherwise, or if it won't load, the
    /// current model is used.
    private func prepareModel(for speed: Speed) async {
        let wanted = variant(for: speed)
        let loaded = await transcriber.loadedVariant
        // Never start a second load while the model is still loading or downloading.
        guard wanted != loaded, !settings.isModelBusy, Transcriber.isDownloaded(wanted) else { return }
        do {
            try await transcriber.prepare(variant: wanted)
        } catch {
            Log.transcription.error("Couldn't load the app's speed model; using the current one: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: - Personal dictionary

    private func loadDictionary() {
        do {
            dictionary = try dictionaryStore.load()
            isDictionaryLocked = false
            settings.dictionaryError = nil
        } catch {
            Log.transcription.error("Couldn't read the personal dictionary: \(String(describing: error), privacy: .public)")
            isDictionaryLocked = true
            settings.dictionaryError = "Couldn’t read your dictionary file, so it isn’t used. It’s left as it was, in ~/Library/Application Support/Sunbaba/Dictionary.json."
        }
        dictionaryChanged()
    }

    /// Makes `change` to the dictionary and saves it. Returns why it
    /// wasn't made, or nil.
    private func editDictionary(_ change: (inout PersonalDictionary) throws -> Void) -> String? {
        guard !isDictionaryLocked else { return settings.dictionaryError }
        var edited = dictionary
        do {
            try change(&edited)
        } catch let error as PersonalDictionary.EditError {
            return error.message
        } catch {
            return error.localizedDescription
        }
        guard edited != dictionary else { return nil }
        dictionary = edited
        do {
            try dictionaryStore.save(edited)
            settings.dictionaryError = nil
        } catch {
            Log.transcription.error("Couldn't save the personal dictionary: \(String(describing: error), privacy: .public)")
            settings.dictionaryError = "Couldn’t save your dictionary, so this change lasts only until Sunbaba quits: \(error.localizedDescription)"
        }
        dictionaryChanged()
        return nil
    }

    private func dictionaryChanged() {
        let words = isDictionaryLocked ? [] : dictionary.enabledWords
        textPipeline.dictionary = DictionaryCorrector(words: words)
        textPipeline.nearMisses = NearMissMatcher(words: words)
        settings.dictionaryEntries = dictionary.entries
        settings.isDictionaryLocked = isDictionaryLocked
        updateWhisperPrompt()
    }

    /// Gives Whisper the dictionary words as a prompt, or none.
    private func updateWhisperPrompt() {
        let words = preferences.givesWhisperHints && !isDictionaryLocked ? dictionary.enabledWords : []
        let transcriber = self.transcriber
        Task { await transcriber.setPromptWords(words) }
    }

    /// Removes a dictation from the ones in flight. Called as soon as its
    /// text is placed, and again when it ends for any reason; the second
    /// call does nothing.
    private func finishDictation(_ number: Int) {
        guard dictationsInFlight.remove(number) != nil else { return }
        updateIndicator()
    }

    /// Pastes or copies the text, and returns when it reached the cursor
    /// or the clipboard, for the latency log. Nil if it was held back and
    /// shown in the recovery popup instead.
    ///
    /// `counting` is what to add to the usage statistics once the text is
    /// pasted or copied, now or later from the popup or the paste-last
    /// shortcut. Nil for text that is already counted or never is.
    ///
    /// `polishable` is the dictation the text came from; once pasted, the
    /// polish shortcut can act on it.
    @discardableResult
    private func insert(_ text: String, into target: PasteTarget?, dictation number: Int?, handsFreeStartApp: pid_t?, counting: HeldDictation?, polishable: PastedDictation? = nil) async -> ContinuousClock.Instant? {
        if setupGuide.takesDictation(for: target) {
            setupGuide.receive(text)
            pill.show(.done)
            if let number { finishDictation(number) }
            if let counting { countDelivered(counting) }
            return ContinuousClock.now
        }
        // Where the text is about to go, so a redo can replace it there.
        var anchor: PasteAnchor?
        let remembersPlace = number.map { lastAudio.holds($0) } ?? false
        let outcome = await textInserter.insert(text, into: target, beforePaste: {
            if remembersPlace, let front = NSWorkspace.shared.frontmostApplication {
                anchor = PasteAnchor.capture(processID: front.processIdentifier, text: text)
            }
            return true
        }) { [weak self] in
            // Command-V just went out: say so now, not after the clipboard
            // restore wait. After hands-free, also say if the text went
            // to another app than the one in front at the start.
            let front = NSWorkspace.shared.frontmostApplication
            if let handsFreeStartApp, let front, front.processIdentifier != handsFreeStartApp {
                self?.pill.show(.pastedInto(front.localizedName ?? "another app"))
            } else {
                self?.pill.show(.done)
            }
            if let number { self?.finishDictation(number) }
            // Watched from now, so a key pressed while the clipboard waits
            // to be restored counts too.
            if let polishable { self?.rememberPaste(text, of: polishable) }
        }
        switch outcome {
        case .pasted(let sentAt):
            if let number { lastAudio.anchored(number: number, at: anchor) }
            Log.transcription.info("Pasted \(text.count, privacy: .public) characters at the cursor")
            if let counting { countDelivered(counting) }
            return sentAt
        case .copiedOnly:
            let copiedAt = ContinuousClock.now
            Log.transcription.error("Accessibility isn't allowed; copied the text instead of pasting")
            pill.show(.problem(.copiedOnly))
            refreshPermissions()
            if let counting { countDelivered(counting) }
            return copiedAt
        case .held(let reason):
            // Neither the text nor the app names are logged.
            Log.transcription.info("Held back \(text.count, privacy: .public) characters: \(reason == .noTextField ? "no text field" : "app changed", privacy: .public)")
            if let number { finishDictation(number) }
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                pill.show(.problem(.notPasted))
            } else {
                let shortcut = shortcuts.pasteFailure == nil ? shortcuts.pasteShortcut.displayName : nil
                if let counting { uncounted.hold(counting) }
                recovery.show(text, reason: reason, pasteShortcut: shortcut) { [weak self] in
                    // Nil if the paste-last shortcut got there first.
                    guard let self, let counting, let waiting = self.uncounted.waiting(counting.id) else { return }
                    self.countDelivered(waiting)
                }
            }
            return nil
        }
    }

    /// The paste-last-dictation shortcut: pastes into whatever is in front.
    private func pasteLastDictation() {
        // The last one isn't in yet; don't paste the one before it.
        guard dictationsInFlight.isEmpty, !audioCapture.isCapturing else {
            pill.show(.problem(.productivityFailed("Still transcribing. Try again.")))
            return
        }
        guard !isPastingLast, !textInserter.isBusy else { return }
        let dictation: Note?
        do {
            dictation = try keeper.lastDictation(in: notesStore, keepsHistory: preferences.isHistoryEnabled)
        } catch {
            Log.notes.error("Couldn't read History: \(String(describing: error), privacy: .public)")
            dictation = nil
        }
        guard let dictation else {
            pill.show(.problem(.productivityFailed("Nothing to paste")))
            return
        }
        isPastingLast = true
        Task { @MainActor in
            defer { self.isPastingLast = false }
            await self.waitForModifierRelease()
            self.recovery.close()
            // Counted here only if it was held back and hasn't been since.
            await self.insert(dictation.cleanedText, into: nil, dictation: nil, handsFreeStartApp: nil, counting: self.uncounted.waiting(dictation.id), polishable: PastedDictation(noteID: dictation.id, language: nil))
        }
    }

    /// A shortcut's own keys must be up before Command-V, or the app may see
    /// them along with it.
    private func waitForModifierRelease() async {
        let deadline = ContinuousClock.now + .seconds(2)
        while !NSEvent.modifierFlags.isDisjoint(with: [.control, .option, .shift, .command]),
              ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(30))
        }
    }

    // MARK: - Redo

    private func keepLastAudio(_ audio: CapturedAudio, number: Int, effective: DictationSettings, target: PasteTarget?) {
        lastAudio.keep(audio, number: number, settings: effective, target: target)
        // A newer dictation supersedes a redo still running.
        if lastAudio.holds(number) { stopRedo() }
        refreshRedoButton()
    }

    private func dropLastAudio() {
        lastAudio.drop()
        stopRedo()
        refreshRedoButton()
    }

    /// A redo of audio that's gone or superseded: its result is thrown away.
    /// `redoTask` stays until it has unwound and let go of its model.
    private func stopRedo() {
        redoTranscription?.cancel()
        finishDictation(Self.redoNumber)
    }

    private func lastDictationProduced(_ text: String, id: UUID, number: Int) {
        lastAudio.produced(number: number, id: id, text: text)
        refreshRedoButton()
    }

    private func refreshRedoButton() {
        notes.redoableID = lastAudio.redoableID
    }

    private func setKeepsLastAudio(_ isOn: Bool) {
        preferences.keepsLastAudio = isOn
        settings.keepsLastAudio = isOn
        if !isOn { dropLastAudio() }
        lastAudio.isEnabled = isOn
        shortcuts.isRedoEnabled = isOn
    }

    /// From the redo shortcut or the button on the newest History entry.
    private func redoLastDictation() {
        guard redoTask == nil else {
            pill.show(.problem(.productivityFailed("Already redoing")))
            return
        }
        let availability = RedoAvailability.check(
            isEnabled: preferences.keepsLastAudio,
            hasAudio: lastAudio.kept != nil,
            // An insert still going on hasn't recorded where its text is.
            isBusy: audioCapture.isCapturing || !dictationsInFlight.isEmpty || isPastingLast
                || textInserter.isBusy || isLoadingModel,
            variants: speedVariants,
            isDownloaded: { Transcriber.isDownloaded($0) }
        )
        switch availability {
        case .turnedOff:
            pill.show(.problem(.productivityFailed("Keeping the last audio is off")))
        case .nothingKept:
            pill.show(.problem(.productivityFailed("Nothing to redo")))
        case .busy:
            pill.show(.problem(.productivityFailed("Still busy. Try again.")))
        case .noModel:
            pill.show(.problem(.productivityFailed("This Mac has no More accurate model")))
        case .needsDownload(let variant):
            // Its alert waits for the shortcut's event handler to return.
            RunLoop.main.perform { [weak self] in
                MainActor.assumeIsolated { self?.offerRedoDownload(of: variant) }
            }
        case .ready(let variant):
            guard let kept = lastAudio.kept else { return }
            startRedo(of: kept, variant: variant)
        }
    }

    private func startRedo(of kept: LastAudio.Kept, variant: String) {
        dictationsInFlight.insert(Self.redoNumber)
        updateIndicator()
        redoTask = Task { @MainActor in
            defer {
                self.redoTask = nil
                self.redoTranscription = nil
                self.finishDictation(Self.redoNumber)
            }
            let started = ContinuousClock.now
            do {
                let effective = kept.settings
                let transcription = Task { try await self.redoTranscript(of: kept, variant: variant) }
                self.redoTranscription = transcription
                let transcript = try await transcription.value
                // Only the time is logged, never the audio or the text.
                let elapsed = DictationTimings.milliseconds(ContinuousClock.now - started)
                Log.latency.info("Redo of dictation \(kept.number, privacy: .public) (\(kept.audio.duration, format: .fixed(precision: 2), privacy: .public) s of audio): model and transcription \(elapsed, privacy: .public) ms")

                // A redo never saves, appends or discards; only "new
                // paragraph" is honoured.
                var spoken = transcript
                var suffix = ""
                if effective.areProductivityCommandsEnabled,
                   case .newParagraph(let prefix) = ProductivityCommand.parse(transcript.text) {
                    spoken = Transcriber.Transcript(text: prefix, language: transcript.language)
                    suffix = "\n"
                }
                let (cleaned, _) = await self.textPipeline.run(spoken, settings: self.pipelineSettings(effective))
                // A newer dictation, or the audio being dropped, ends it.
                guard self.lastAudio.holds(kept.number) else { return }
                guard !cleaned.isEmpty else {
                    self.pill.show(.problem(.productivityFailed("Nothing heard")))
                    return
                }
                self.finishDictation(Self.redoNumber)
                await self.deliverRedo(cleaned + suffix, rawTranscript: spoken.text, language: spoken.language, number: kept.number)
            } catch {
                // Stopped on purpose, so not a failure.
                guard self.lastAudio.holds(kept.number) else { return }
                Log.transcription.error("Redo failed: \(String(describing: error), privacy: .public)")
                self.pill.show(.problem(.transcriptionFailed))
            }
        }
    }

    /// Transcribes with the More accurate model. It's used as it is if the
    /// Speed setting already loaded it; otherwise it's loaded for this redo
    /// only and freed afterwards, so dictation keeps its own model.
    private func redoTranscript(of kept: LastAudio.Kept, variant: String) async throws -> Transcriber.Transcript {
        let effective = kept.settings
        let words = effective.givesWhisperHints && !isDictionaryLocked ? dictionary.enabledWords : []
        if let transcript = try await transcriber.transcribe(kept.audio, ifLoaded: variant, languages: effective.languages, promptWords: words) {
            return transcript
        }
        let accurate = Transcriber()
        try await accurate.prepare(variant: variant)
        try Task.checkCancellation()
        await accurate.setPromptWords(words)
        return try await accurate.transcribe(kept.audio, languages: effective.languages)
    }

    /// Replaces the pasted text if it's verifiably still there, and otherwise
    /// shows the new text with Copy. Never pastes a second copy.
    private func deliverRedo(_ text: String, rawTranscript: String, language: String?, number: Int) async {
        guard let kept = lastAudio.kept, kept.number == number else { return }
        if kept.anchor?.pasted.text == text {
            pill.show(.productivity("Same text"))
            return
        }

        // The redone text is a new History entry; the old one's transcript
        // is never rewritten. It's counted only if the first try wasn't.
        var counting: HeldDictation?
        var noteID = kept.entryID
        if let entryID = kept.entryID, kept.text == text {
            counting = uncounted.waiting(entryID)
        } else {
            let id = recordDictation(rawTranscript: rawTranscript, cleanedText: text, target: kept.target)
            noteID = id
            if let oldID = kept.entryID {
                counting = uncounted.redone(oldID, as: id, text: text)
            } else {
                counting = HeldDictation(id: id, text: text, seconds: kept.audio.duration)
            }
            lastDictationProduced(text, id: id, number: number)
        }

        guard let anchor = kept.anchor, Permission.accessibility.status == .granted else {
            showRedone(text, counting: counting)
            return
        }
        await waitForModifierRelease()
        guard lastAudio.holds(number) else { return }
        let target = PasteTarget(processID: anchor.processID, name: kept.target?.name ?? "another app")
        let pastedFrom = PastedDictation(noteID: noteID, language: language)
        let outcome = await textInserter.insert(text, into: target, beforePaste: { [weak self] in
            guard let self, !self.audioCapture.isCapturing, self.lastAudio.holds(number) else { return false }
            return anchor.select()
        }) { [weak self] in
            self?.pill.show(.done)
            self?.rememberPaste(text, of: pastedFrom)
        }
        switch outcome {
        case .pasted:
            Log.transcription.info("Replaced the dictation with its redo")
            lastAudio.anchored(number: number, at: anchor.replaced(with: text))
            if let counting { countDelivered(counting) }
        case .copiedOnly:
            pill.show(.problem(.copiedOnly))
            if let counting { countDelivered(counting) }
        case .held:
            // Nothing to show if a newer dictation replaced this one.
            guard lastAudio.holds(number) else { return }
            showRedone(text, counting: counting)
        }
    }

    private func showRedone(_ text: String, counting: HeldDictation?) {
        Log.transcription.info("Showing the redone text to copy")
        let shortcut = shortcuts.pasteFailure == nil ? shortcuts.pasteShortcut.displayName : nil
        if let counting { uncounted.hold(counting) }
        recovery.show(text, reason: .redone, pasteShortcut: shortcut) { [weak self] in
            guard let self, let counting, let waiting = self.uncounted.waiting(counting.id) else { return }
            self.countDelivered(waiting)
        }
    }

    /// Asks before downloading the More accurate model. The Speed setting and
    /// the model in use stay as they are.
    private func offerRedoDownload(of variant: String) {
        guard redoDownload == nil else {
            pill.show(.problem(.productivityFailed("Still downloading that model")))
            return
        }
        let size = ModelCatalog.downloadSizeText(of: variant).map { " (\($0))" } ?? ""
        let alert = NSAlert()
        alert.messageText = "Download the More accurate model?"
        alert.informativeText = "A redo uses \(variant)\(size), which isn’t downloaded yet. Your Speed setting stays as it is."
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        // Set first, so another press while the alert is up can't open a second.
        redoDownload = variant
        guard alert.runModal() == .alertFirstButtonReturn else {
            redoDownload = nil
            return
        }
        settings.redoDownloadNote = "Downloading the More accurate model…"
        Task { @MainActor in
            do {
                // Loaded once to be sure it works, then freed.
                try await Transcriber().prepare(variant: variant) { phase in
                    Task { @MainActor in self.showRedoDownload(phase) }
                }
                self.redoDownload = nil
                self.settings.redoDownloadNote = nil
                self.pill.show(.productivity("More accurate model ready. Redo again."))
            } catch {
                Log.transcription.error("Couldn't get the model for a redo: \(String(describing: error), privacy: .public)")
                self.redoDownload = nil
                self.settings.redoDownloadNote = "Couldn’t download the More accurate model. Redo again to retry."
                self.pill.show(.problem(.productivityFailed("Couldn't download the model")))
            }
            self.refreshSpeedChoices()
        }
    }

    private func showRedoDownload(_ phase: Transcriber.LoadPhase) {
        guard redoDownload != nil, case .downloading(let fraction) = phase else { return }
        let percent = Int((min(max(fraction, 0), 1) * 100).rounded(.down))
        settings.redoDownloadNote = "Downloading the More accurate model… \(percent)%"
    }

    // MARK: - Polish

    /// Notes what was just pasted, and where, so the polish shortcut can
    /// find it. Held in memory only, and replaced by the next paste.
    private func rememberPaste(_ text: String, of dictation: PastedDictation) {
        pasteSerial += 1
        pasteRecord = PasteRecord(
            serial: pasteSerial,
            text: text,
            processID: NSWorkspace.shared.frontmostApplication?.processIdentifier,
            pastedAt: Date(),
            language: dictation.language,
            noteID: dictation.noteID
        )
        pasteWatcher.start()
    }

    private func forgetPaste() {
        pasteRecord = nil
        pasteWatcher.stop()
    }

    /// The polish shortcut: polishes the last pasted dictation with Apple's
    /// on-device model and puts the result where it was pasted.
    private func polishLastDictation() {
        // A second press, or the key repeating, while one is running.
        guard !isPolishing else { return }
        if let refusal = PolishRefusal.check(
            record: pasteRecord,
            isBusy: !dictationsInFlight.isEmpty || audioCapture.isCapturing,
            hasAccessibility: Permission.accessibility.status == .granted,
            unavailableReason: Polisher.unavailableReason,
            supportsLanguage: Polisher.supports(language:)
        ) {
            // Never the text, only why.
            Log.transcription.info("Didn't polish: \(refusal.message, privacy: .public)")
            pill.show(.problem(.productivityFailed(refusal.message)))
            if refusal == .needsAccessibility { refreshPermissions() }
            return
        }
        guard let record = pasteRecord else { return }
        isPolishing = true
        updateIndicator()
        Task { @MainActor in
            let message = await self.polish(record)
            self.isPolishing = false
            self.updateIndicator()
            switch message {
            case .success(let text): self.pill.show(.productivity(text))
            case .failure(let problem): self.pill.show(.problem(.productivityFailed(problem.text)))
            }
        }
    }

    private struct PolishProblem: Error {
        let text: String
    }

    /// Polishes, then replaces. Returns what the pill says.
    private func polish(_ record: PasteRecord) async -> Result<String, PolishProblem> {
        let started = ContinuousClock.now
        let words = isDictionaryLocked ? [] : dictionary.enabledWords
        let budget = PolishBudget.timeLimit(characters: record.characterCount)
        let outcome = await polisher.polish(record.text, keeping: words, within: budget)
        // Only counts, times and outcomes are logged, never the text.
        let elapsed = DictationTimings.milliseconds(ContinuousClock.now - started)
        Log.latency.info("Polish of \(record.characterCount, privacy: .public) characters: model \(elapsed, privacy: .public) ms, \(outcome.logName, privacy: .public)")

        switch outcome {
        case .polished(let text):
            return await replacePolished(record, with: text)
        case .unchanged:
            if pasteRecord?.serial == record.serial { pasteRecord?.isPolished = true }
            return .success("Polished")
        case .timedOut, .rejected, .failed:
            return .failure(PolishProblem(text: "Couldn't polish"))
        case .unavailable(let reason):
            return .failure(PolishProblem(text: reason))
        }
    }

    /// Selects the pasted text back from the cursor, checks it, and pastes
    /// the polished text over it. Nothing changes unless the selection is
    /// exactly what was pasted.
    private func replacePolished(_ record: PasteRecord, with text: String) async -> Result<String, PolishProblem> {
        // The shortcut's keys must be up, or the app sees ⌃⌥ with the arrows.
        await waitForModifierRelease()
        let outcome = await textInserter.replace(record.text, with: text) { [weak self] in
            guard let self, let current = self.pasteRecord, current.serial == record.serial,
                  !current.hasMovedOn, !self.audioCapture.isCapturing, self.dictationsInFlight.isEmpty
            else { return false }
            return NSWorkspace.shared.frontmostApplication?.processIdentifier == record.processID
        }
        switch outcome {
        case .replaced:
            Log.transcription.info("Replaced \(record.characterCount, privacy: .public) characters with \(text.count, privacy: .public) polished ones")
            if pasteRecord?.serial == record.serial {
                pasteRecord = PasteRecord(
                    serial: record.serial,
                    text: text,
                    processID: record.processID,
                    pastedAt: record.pastedAt,
                    language: record.language,
                    noteID: record.noteID,
                    isPolished: true,
                    hasMovedOn: pasteRecord?.hasMovedOn ?? false
                )
            }
            if let id = record.noteID {
                do {
                    try keeper.polished(id, from: record.text, to: text, in: notesStore)
                    notes.reload()
                } catch {
                    Log.notes.error("Couldn't keep the polished text: \(String(describing: error), privacy: .public)")
                }
            }
            return .success("Polished")
        case .needsAccessibility:
            refreshPermissions()
            return .failure(PolishProblem(text: PolishRefusal.needsAccessibility.message))
        case .movedOn:
            return .failure(PolishProblem(text: PolishRefusal.movedOn.message))
        case .notFound:
            Log.transcription.info("Didn't polish: the selection wasn't the pasted text")
            return .failure(PolishProblem(text: "Couldn't find the text"))
        }
    }

    // MARK: - Notes

    private func dictation(rawTranscript: String, cleanedText: String, target: PasteTarget?) -> Note {
        Note(
            rawTranscript: rawTranscript,
            cleanedText: cleanedText,
            sourceApplication: target?.name ?? NSWorkspace.shared.frontmostApplication?.localizedName
        )
    }

    /// Keeps a dictation in History, and in Notes too if every one is
    /// saved. Only text is stored, never audio. A failure here is logged and
    /// never gets in the way of the dictation. Returns the dictation's id.
    private func recordDictation(rawTranscript: String, cleanedText: String, target: PasteTarget?) -> UUID {
        let dictation = dictation(rawTranscript: rawTranscript, cleanedText: cleanedText, target: target)
        keeper.remember(dictation)
        guard let notesStore = notesStore else { return dictation.id }
        do {
            try keeper.record(
                dictation,
                in: notesStore,
                keepsHistory: preferences.isHistoryEnabled,
                savesEveryNote: preferences.savesEveryDictationAsNote
            )
            notes.reload()
        } catch {
            Log.notes.error("Couldn't keep a dictation: \(String(describing: error), privacy: .public)")
        }
        return dictation.id
    }

    /// Saves a dictation as a note because the user said to.
    private func saveNote(rawTranscript: String, cleanedText: String, target: PasteTarget?) -> Bool {
        let dictation = dictation(rawTranscript: rawTranscript, cleanedText: cleanedText, target: target)
        keeper.remember(dictation)
        guard let notesStore = notesStore else { return false }
        do {
            try keeper.saveAsNote(dictation, in: notesStore)
            // Only the length is logged, never the text.
            Log.notes.info("Saved a note of \(cleanedText.count, privacy: .public) characters")
            notes.reload()
            return true
        } catch {
            Log.notes.error("Couldn't save a note: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    /// The save-as-note shortcut.
    private func saveLastDictation() {
        // The last one isn't in yet; don't save the one before it.
        guard dictationsInFlight.isEmpty, !audioCapture.isCapturing else {
            pill.show(.problem(.productivityFailed("Still transcribing. Try again.")))
            return
        }
        guard let notesStore = notesStore else {
            pill.show(.problem(.productivityFailed("Notes aren't available")))
            return
        }
        do {
            switch try keeper.saveLast(in: notesStore, keepsHistory: preferences.isHistoryEnabled) {
            case .saved:
                notes.reload()
                pill.show(.productivity("Saved as note"))
            case .alreadySaved:
                pill.show(.productivity("Already in Notes"))
            case .nothingToSave:
                pill.show(.problem(.productivityFailed("Nothing to save")))
            }
        } catch {
            Log.notes.error("Couldn't save a note: \(String(describing: error), privacy: .public)")
            pill.show(.problem(.productivityFailed("Couldn't save the note")))
        }
    }

    // MARK: - Usage statistics

    private func loadUsage() {
        do {
            usage = try usageStore.load()
            isUsageLocked = false
            settings.usageError = nil
        } catch {
            Log.usage.error("Couldn't read the usage statistics: \(String(describing: error), privacy: .public)")
            usage = UsageStats()
            isUsageLocked = true
            settings.usageError = "Couldn’t read your usage file, so dictations aren’t counted. It’s left as it was, in ~/Library/Application Support/Sunbaba/Usage.json. Reset Statistics starts over."
        }
        refreshUsage()
    }

    /// Counts a dictation that was just pasted or copied, and only once.
    private func countDelivered(_ dictation: HeldDictation) {
        uncounted.delivered(dictation.id)
        countDictation(dictation.text, seconds: dictation.seconds)
    }

    /// Counts a dictation whose text was just pasted or copied. Only the
    /// numbers are kept, and a failure never gets in the way of dictating.
    private func countDictation(_ text: String, seconds: Double) {
        guard !isUsageLocked else { return }
        var counted = usage
        guard counted.record(text: text, seconds: seconds) else { return }
        usage = counted
        do {
            try usageStore.save(counted)
        } catch {
            Log.usage.error("Couldn't save the usage statistics: \(String(describing: error), privacy: .public)")
        }
        refreshUsage()
    }

    private func resetUsage() {
        do {
            try usageStore.reset()
            usage = UsageStats()
            isUsageLocked = false
            settings.usageError = nil
            Log.usage.info("Usage statistics reset")
        } catch {
            Log.usage.error("Couldn't reset the usage statistics: \(String(describing: error), privacy: .public)")
            settings.usageError = "Couldn’t reset your statistics: \(error.localizedDescription)"
        }
        refreshUsage()
    }

    private func refreshUsage() {
        settings.usage = usage.summary()
        settings.hasUsage = !usage.isEmpty
    }

    // MARK: - Speech model and speed

    /// The model behind each speed on this Mac.
    private var speedVariants: [Speed: String] = [:]

    private func variant(for speed: Speed) -> String {
        speedVariants[speed] ?? speedVariants[.auto] ?? Transcriber.recommendedVariant
    }

    private func refreshSpeedChoices() {
        speedVariants = Transcriber.speedVariants
        settings.speed = preferences.speed
        settings.speedChoices = Speed.allCases.map { speed in
            let variant = speedVariants[speed]
            return SettingsModel.SpeedChoice(
                speed: speed,
                variant: variant,
                isDownloaded: variant.map { Transcriber.isDownloaded($0) } ?? false,
                sizeText: variant.flatMap(ModelCatalog.downloadSizeText(of:))
            )
        }
    }

    /// Loads the model for the chosen speed. At launch this is so the
    /// first dictation doesn't wait for it; on first run it downloads it.
    /// For a speed change, the current model keeps working until the new
    /// one is ready, and stays if the new one fails.
    private func loadSpeechModel() {
        guard !isLoadingModel else { return }
        let speed = preferences.speed
        let variant = variant(for: speed)
        isLoadingModel = true
        shownDownloadPercent = nil
        modelFailure = nil
        settings.modelStatus = .loading
        updateIndicator()
        Task { @MainActor in
            do {
                try await self.transcriber.prepare(variant: variant) { phase in
                    Task { @MainActor in self.show(phase) }
                }
                self.hasModel = true
                self.settings.isEnglishOnlyModel = LanguageChoice.isEnglishOnly(variant: variant)
                self.failedSpeed = nil
                self.speedBeforeChange = nil
                self.settings.modelStatus = .ready
            } catch {
                let reason: String
                if case Transcriber.TranscriberError.downloadFailed(let underlying) = error {
                    Log.transcription.error("Couldn't download the speech model: \(String(describing: underlying), privacy: .public)")
                    reason = "Couldn't download the speech model: \(underlying.localizedDescription)"
                } else {
                    Log.transcription.error("Couldn't load the speech model: \(String(describing: error), privacy: .public)")
                    reason = "Couldn't load the speech model: \(error.localizedDescription)"
                }
                self.modelFailure = reason
                self.settings.modelStatus = .failed(reason)
                if let previous = self.speedBeforeChange, self.hasModel {
                    // The old model is still in use: show its speed, and
                    // let Try Again retry the change.
                    self.failedSpeed = speed
                    self.preferences.speed = previous
                }
                self.speedBeforeChange = nil
            }
            self.isLoadingModel = false
            self.isDownloadingModel = false
            self.refreshSpeedChoices()
            self.updateIndicator()
        }
    }

    /// Shows progress in whole percents, so the window isn't redrawn for
    /// every chunk.
    private func show(_ phase: Transcriber.LoadPhase) {
        // A progress update can arrive after the load has ended; ignore it.
        guard isLoadingModel else { return }
        switch phase {
        case .downloading(let fraction):
            let percent = Int((min(max(fraction, 0), 1) * 100).rounded(.down))
            if percent != shownDownloadPercent || !isDownloadingModel {
                shownDownloadPercent = percent
                isDownloadingModel = true
                settings.modelStatus = .downloading(percent: percent)
                updateIndicator()
            }
        case .loading:
            isDownloadingModel = false
            settings.modelStatus = .loading
            updateIndicator()
        }
    }

    /// From the window's speed control. A model that isn't on disk yet
    /// asks first, showing its download size.
    private func chooseSpeed(_ speed: Speed, confirmed: Bool) {
        guard !isLoadingModel else { return }
        settings.speedNote = nil
        guard let variant = speedVariants[speed] else {
            settings.speedNote = "\(speed.title) isn't available on this Mac."
            return
        }
        if speed == preferences.speed, modelFailure == nil { return }
        if variant == redoDownload {
            settings.speedNote = "That model is already downloading for a redo."
            return
        }
        if !confirmed, !Transcriber.isDownloaded(variant) {
            settings.pendingDownload = SettingsModel.PendingDownload(
                speed: speed,
                variant: variant,
                sizeText: ModelCatalog.downloadSizeText(of: variant)
            )
            return
        }
        // After a failed change the saved speed is the one still in use.
        if hasModel {
            speedBeforeChange = preferences.speed
        }
        preferences.speed = speed
        settings.speed = speed
        loadSpeechModel()
    }

    private func tryAgain() {
        if let failedSpeed {
            chooseSpeed(failedSpeed, confirmed: true)
        } else {
            loadSpeechModel()
        }
    }

    // MARK: - Shortcut

    private func shortcutChanged() {
        let configured = shortcuts.configured
        menuBar?.setHotKeyHint(shortcuts.hint)
        settings.shortcut = configured.displayName
        settings.isFnShortcut = configured == .fn
        settings.isModifierShortcut = configured.modifierKey != nil
        settings.noteShortcut = shortcuts.noteShortcut.displayName
        settings.isDefaultNoteShortcut = shortcuts.noteShortcut.hasSameKeys(as: .controlOptionS)
        settings.noteShortcutNote = shortcuts.noteFailure
        settings.pasteShortcut = shortcuts.pasteShortcut.displayName
        settings.isDefaultPasteShortcut = shortcuts.pasteShortcut.hasSameKeys(as: .controlOptionV)
        settings.pasteShortcutNote = shortcuts.pasteFailure
        settings.redoShortcut = shortcuts.redoShortcut.displayName
        settings.isDefaultRedoShortcut = shortcuts.redoShortcut.hasSameKeys(as: .controlOptionR)
        settings.redoShortcutNote = shortcuts.redoFailure
        settings.polishShortcut = shortcuts.polishShortcut.displayName
        settings.isDefaultPolishShortcut = shortcuts.polishShortcut.hasSameKeys(as: .controlOptionP)
        settings.polishShortcutNote = shortcuts.polishFailure
        if let plan = shortcuts.plan {
            settings.activeShortcut = plan.active.displayName
            settings.shortcutNote = plan.active == plan.configured
                ? nil
                : "\(plan.configured.displayName) needs Accessibility, so \(plan.active.displayName) works for now."
        }
        if let failure = shortcuts.failure {
            settings.shortcutNote = failure
        }
        updateIndicator()
    }

    private func startRecordingShortcut(_ target: SettingsModel.ShortcutTarget) {
        // Stops any dictation in progress, so recording can't trigger one.
        shortcuts.suspend()
        settings.recordingTarget = target
        settings.recorder = .recording
        recorder.start()
    }

    private func finishRecordingShortcut(_ outcome: ShortcutRecorder.Outcome) {
        switch outcome {
        case .cancelled:
            settings.recorder = .idle
        case .rejected:
            settings.recorder = .rejected
        case .captured(let shortcut):
            let result: ShortcutController.ChangeResult
            switch settings.recordingTarget {
            case .dictation: result = shortcuts.change(to: shortcut)
            case .note: result = shortcuts.changeNoteShortcut(to: shortcut)
            case .paste: result = shortcuts.changePasteShortcut(to: shortcut)
            case .redo: result = shortcuts.changeRedoShortcut(to: shortcut)
            case .polish: result = shortcuts.changePolishShortcut(to: shortcut)
            }
            switch result {
            case .applied: settings.recorder = .idle
            case .rejected: settings.recorder = .rejected
            case .clash: settings.recorder = .clash(shortcut.displayName)
            case .taken: settings.recorder = .taken(shortcut.displayName)
            case .failed: settings.recorder = .failed(shortcut.displayName)
            }
        }
        shortcuts.resume()
        shortcutChanged()
    }

    private func cancelRecordingShortcut() {
        guard recorder.isRecording || shortcuts.isSuspended else { return }
        recorder.stop()
        settings.recorder = .idle
        shortcuts.resume()
        shortcutChanged()
    }

    private func resetShortcut(
        _ target: SettingsModel.ShortcutTarget,
        to shortcut: Shortcut,
        change: (ShortcutController, Shortcut) -> ShortcutController.ChangeResult
    ) {
        // There is one recorder: end a recording on any row first.
        cancelRecordingShortcut()
        let result = change(shortcuts, shortcut)
        settings.recordingTarget = target
        switch result {
        case .applied, .rejected: settings.recorder = .idle
        case .clash: settings.recorder = .clash(shortcut.displayName)
        case .taken: settings.recorder = .taken(shortcut.displayName)
        case .failed: settings.recorder = .failed(shortcut.displayName)
        }
        shortcutChanged()
    }

    // MARK: - Window

    private func connectSettings() {
        settingsWindow.onBecomeKey = { [weak self] in
            self?.refreshPermissions()
            self?.settings.correctionsNote = SelfCorrector.unavailableReason
            self?.settings.polishUnavailableNote = Polisher.unavailableReason
            self?.refreshUsage()
        }
        settings.onResetUsage = { [weak self] in self?.resetUsage() }
        setupGuide.onBecomeKey = { [weak self] in self?.refreshPermissions() }
        setupGuide.onPoll = { [weak self] in self?.refreshChangedPermissions() }
        setupGuide.onStepChange = { [weak self] in self?.cancelRecordingShortcut() }
        setupGuide.onClose = { [weak self] in
            self?.cancelRecordingShortcut()
            self?.preferences.setupGuide = .finished
        }
        setupGuide.onOpenWindow = { [weak self] in self?.openWindow(nil) }
        settingsWindow.onClose = { [weak self] in self?.cancelRecordingShortcut() }
        recorder.onFinish = { [weak self] outcome in self?.finishRecordingShortcut(outcome) }

        settings.isPillEnabled = preferences.isPillEnabled
        settings.mediaWhileDictating = preferences.mediaWhileDictating
        settings.onChooseMediaWhileDictating = { [weak self] choice in
            guard let self else { return }
            self.preferences.mediaWhileDictating = choice
            self.settings.mediaWhileDictating = choice
        }
        settings.isHandsFreeEnabled = preferences.isHandsFreeEnabled
        settings.areProductivityCommandsEnabled = preferences.areProductivityCommandsEnabled
        settings.onSetHandsFreeEnabled = { [weak self] enabled in
            guard let self else { return }
            self.preferences.isHandsFreeEnabled = enabled
            self.settings.isHandsFreeEnabled = enabled
            self.refreshAppSettings()
        }
        settings.onAddAppOverride = { [weak self] app in
            guard let self else { return }
            if self.appOverrides.override(for: app.bundleID) == nil {
                self.appOverrides.set(AppOverride(displayName: app.name), for: app.bundleID)
            }
            self.appOverrideChanged()
        }
        settings.onSetAppOverride = { [weak self] bundleID, override in
            self?.appOverrides.set(override, for: bundleID)
            self?.appOverrideChanged()
        }
        settings.onResetAppOverride = { [weak self] bundleID in
            self?.appOverrides.reset(bundleID)
            self?.appOverrideChanged()
        }
        settings.onResetAllAppOverrides = { [weak self] in
            self?.appOverrides.resetAll()
            self?.appOverrideChanged()
        }
        refreshAppRows()
        settings.onSetProductivityCommandsEnabled = { [weak self] enabled in
            guard let self else { return }
            self.preferences.areProductivityCommandsEnabled = enabled
            self.settings.areProductivityCommandsEnabled = enabled
        }
        settings.cleanup = preferences.cleanup
        settings.correctionsNote = SelfCorrector.unavailableReason
        settings.polishUnavailableNote = Polisher.unavailableReason
        settings.onRecordShortcut = { [weak self] target in self?.startRecordingShortcut(target) }
        settings.onResetNoteShortcut = { [weak self] in
            self?.resetShortcut(.note, to: .controlOptionS) { $0.changeNoteShortcut(to: $1) }
        }
        settings.onResetPasteShortcut = { [weak self] in
            self?.resetShortcut(.paste, to: .controlOptionV) { $0.changePasteShortcut(to: $1) }
        }
        settings.onResetRedoShortcut = { [weak self] in
            self?.resetShortcut(.redo, to: .controlOptionR) { $0.changeRedoShortcut(to: $1) }
        }
        settings.onResetPolishShortcut = { [weak self] in
            self?.resetShortcut(.polish, to: .controlOptionP) { $0.changePolishShortcut(to: $1) }
        }
        settings.keepsLastAudio = preferences.keepsLastAudio
        settings.onSetKeepsLastAudio = { [weak self] isOn in self?.setKeepsLastAudio(isOn) }
        settings.isHistoryEnabled = preferences.isHistoryEnabled
        settings.onSetHistoryEnabled = { [weak self] enabled in
            guard let self else { return }
            self.preferences.isHistoryEnabled = enabled
            self.settings.isHistoryEnabled = enabled
        }
        settings.savesEveryDictationAsNote = preferences.savesEveryDictationAsNote
        settings.onSetSavesEveryDictationAsNote = { [weak self] enabled in
            guard let self else { return }
            self.preferences.savesEveryDictationAsNote = enabled
            self.settings.savesEveryDictationAsNote = enabled
        }
        settings.onCancelRecording = { [weak self] in self?.cancelRecordingShortcut() }
        settings.onResetShortcut = { [weak self] in
            guard let self else { return }
            // There is one recorder: end a recording on either row first.
            self.cancelRecordingShortcut()
            let result = self.shortcuts.change(to: .fn)
            self.settings.recordingTarget = .dictation
            self.settings.recorder = result == .clash ? .clash(Shortcut.fn.displayName) : .idle
            self.shortcutChanged()
        }
        settings.onChooseSpeed = { [weak self] speed in self?.chooseSpeed(speed, confirmed: false) }
        settings.onConfirmDownload = { [weak self] speed in self?.chooseSpeed(speed, confirmed: true) }
        settings.onTryAgain = { [weak self] in self?.tryAgain() }
        settings.languageOptions = Transcriber.languageOptions()
        settings.languages = preferences.languages
        settings.onSetLanguages = { [weak self] codes in
            guard let self else { return }
            // The transcriber reads them for each dictation.
            self.preferences.languages = codes
            self.settings.languages = self.preferences.languages
        }
        settings.onChooseCleanup = { [weak self] level in
            guard let self else { return }
            self.preferences.cleanup = level
            self.settings.cleanup = level
        }
        settings.onSetPillEnabled = { [weak self] enabled in
            guard let self else { return }
            self.preferences.isPillEnabled = enabled
            self.settings.isPillEnabled = enabled
            self.pill.isEnabled = enabled
        }
        settings.onSetOpenAtLogin = { [weak self] enabled in
            guard let self else { return }
            do {
                try LoginItem.set(enabled)
                self.settings.loginItemError = nil
            } catch {
                Log.permissions.error("Couldn't change Open at login: \(String(describing: error), privacy: .public)")
                self.settings.loginItemError = "Couldn't change this: \(error.localizedDescription)"
            }
            self.refreshLoginItem()
        }
        settings.onOpenLoginItems = { LoginItem.openSettings() }
        settings.onAllow = { [weak self] permission in
            Task { @MainActor in
                await PermissionRequester.request(permission)
                self?.refreshPermissions()
            }
        }
        settings.onAddWord = { [weak self] word in
            self?.editDictionary { _ = try $0.add(word) }
        }
        settings.onRenameWord = { [weak self] id, word in
            self?.editDictionary { try $0.rename(id, to: word) }
        }
        settings.onSetWordEnabled = { [weak self] id, isEnabled in
            _ = self?.editDictionary { $0.setEnabled(id, isEnabled) }
        }
        settings.onRemoveWord = { [weak self] id in
            _ = self?.editDictionary { $0.remove(id) }
        }
        settings.fixesNearMisses = preferences.fixesNearMisses
        settings.asksAboutSoundAlikes = preferences.asksAboutSoundAlikes
        settings.givesWhisperHints = preferences.givesWhisperHints
        settings.onSetFixesNearMisses = { [weak self] isOn in
            guard let self else { return }
            self.preferences.fixesNearMisses = isOn
            self.settings.fixesNearMisses = isOn
        }
        settings.onSetAsksAboutSoundAlikes = { [weak self] isOn in
            guard let self else { return }
            self.preferences.asksAboutSoundAlikes = isOn
            self.settings.asksAboutSoundAlikes = isOn
        }
        settings.onSetGivesWhisperHints = { [weak self] isOn in
            guard let self else { return }
            self.preferences.givesWhisperHints = isOn
            self.settings.givesWhisperHints = isOn
            self.updateWhisperPrompt()
        }
        settings.onOpenKeyboardSettings = {
            if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    private func refreshLoginItem() {
        settings.loginItem = LoginItem.state
    }

    /// Checks permissions again. Called at launch, when the menu opens,
    /// when Sunbaba or its window comes forward and after a permission is
    /// asked for, so the window updates as soon as the user turns one on
    /// in System Settings.
    private func refreshPermissions() {
        // Accessibility decides which shortcut can be listened for.
        shortcuts.refresh()
        missingPermissions = Permission.missing
        settings.microphone = Permission.microphone.status
        settings.accessibility = Permission.accessibility.status
        if !missingPermissions.isEmpty {
            let names = missingPermissions.map { $0.name }.joined(separator: ", ")
            Log.permissions.debug("Missing permissions: \(names, privacy: .public)")
        }
        updateIndicator()
    }

    /// Refreshes only if a permission was turned on or off since the last
    /// look. The guide asks about once a second, because Sunbaba isn't
    /// told while System Settings is in front.
    private func refreshChangedPermissions() {
        guard settings.microphone != Permission.microphone.status
            || settings.accessibility != Permission.accessibility.status
        else { return }
        refreshPermissions()
    }

    /// The pill shows listening and transcribing; the red dot, the
    /// "Open Sunbaba…" icon and the window's top line show downloads and
    /// anything that needs attention. Called after every change, including
    /// errors, so all of them clear.
    private func updateIndicator() {
        pill.update(
            isListening: audioCapture.isCapturing,
            pendingTranscriptions: dictationsInFlight.count,
            handsFree: handsFreeStatus,
            isPolishing: isPolishing
        )
        let health = AppHealth(
            microphoneMissing: missingPermissions.contains(.microphone),
            accessibilityMissing: missingPermissions.contains(.accessibility),
            modelFailed: modelFailure != nil,
            shortcutFailed: shortcuts.failure != nil,
            isDownloading: isDownloadingModel,
            downloadPercent: shownDownloadPercent,
            hasModel: hasModel
        )
        if settings.health != health {
            settings.health = health
        }
        menuBar?.setHealth(health)
    }
}
