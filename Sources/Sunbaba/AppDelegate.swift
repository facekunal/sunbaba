import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?
    private let shortcuts = ShortcutController()
    private let audioCapture = AudioCapture()
    private let transcriber = Transcriber()
    private let corrector = SelfCorrector()
    private let textInserter = TextInserter()
    private let pill = PillController()
    private let preferences = Preferences()
    private let settings = SettingsModel()
    private lazy var settingsWindow = SettingsWindowController(model: settings)
    private let recorder = ShortcutRecorderController()
    private let dictionaryStore = PersonalDictionaryStore()
    private var dictionary = PersonalDictionary()
    private var dictionaryCorrector = DictionaryCorrector(words: [])
    private var nearMissMatcher = NearMissMatcher(words: [])
    /// The dictionary file is there but couldn't be read, so it's neither
    /// used nor saved over.
    private var isDictionaryLocked = false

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

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make()

        let menuBar = MenuBarController()
        self.menuBar = menuBar
        menuBar.onMenuWillOpen = { [weak self] in self?.refreshPermissions() }
        menuBar.onOpenWindow = { [weak self] in self?.openWindow(nil) }

        shortcuts.onPress = { [weak self] in self?.startDictation() }
        shortcuts.onRelease = { [weak self] in self?.stopDictation() }
        shortcuts.onDiscard = { [weak self] in self?.discardDictation() }
        shortcuts.onChange = { [weak self] in self?.shortcutChanged() }

        pill.level = { [weak self] in self?.audioCapture.voiceLevel ?? 0 }
        pill.isEnabled = preferences.isPillEnabled

        loadDictionary()
        connectSettings()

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
        loadSpeechModel()
    }

    func applicationWillTerminate(_ notification: Notification) {
        recorder.stop()
        shortcuts.stop()
        _ = audioCapture.stop()
    }

    /// Brings the window forward, or opens it.
    @objc func openWindow(_ sender: Any?) {
        refreshPermissions()
        refreshLoginItem()
        settingsWindow.show()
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
                }
                if self.preferences.cleanup == .fillersAndCorrections {
                    // Load the language model while the user speaks.
                    let corrector = self.corrector
                    Task { await corrector.prewarm() }
                }
                if self.preferences.asksAboutSoundAlikes, !self.nearMissMatcher.isEmpty {
                    let corrector = self.corrector
                    Task { await corrector.prewarmSoundAlikes() }
                }
                self.updateIndicator()
            } catch AudioCapture.CaptureError.microphoneAccessDenied {
                Log.audio.error("Microphone access is denied")
                self.pill.show(.problem(.microphoneOff))
            } catch {
                Log.audio.error("Couldn't start microphone capture: \(String(describing: error), privacy: .public)")
                self.pill.show(.problem(.microphoneFailed))
            }
            self.updateIndicator()
        }
    }

    private func stopDictation() {
        Log.hotKey.info("Hold-to-talk released")
        var timings = DictationTimings(released: .now)
        guard let audio = audioCapture.stop() else {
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
        transcribe(audio, timings: timings)
    }

    /// Stops the microphone and throws the audio away, when another key was
    /// pressed during the hold (fn-Delete, for example), or the shortcut
    /// was suspended mid-hold.
    private func discardDictation() {
        Log.hotKey.info("Recording discarded")
        _ = audioCapture.stop()
        updateIndicator()
    }

    private func transcribe(_ audio: CapturedAudio, timings: DictationTimings) {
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
                let transcript = try await self.transcriber.transcribe(audio)
                timings.transcribed = .now
                // Only lengths are logged, never the text.
                Log.transcription.info("Transcribed \(audio.duration, format: .fixed(precision: 2), privacy: .public) s of audio into \(transcript.text.count, privacy: .public) characters")
                let cleaned = await self.cleanUp(transcript)
                let text = await self.applyDictionary(cleaned, language: transcript.language)
                timings.cleaned = .now
                if !text.isEmpty {
                    timings.placed = await self.insert(text, dictation: number)
                }
            } catch Transcriber.TranscriberError.notReady {
                Log.transcription.error("Dictation dropped: the speech model isn't ready")
                self.pill.show(.problem(self.isDownloadingModel ? .modelDownloading : .modelNotReady))
            } catch {
                Log.transcription.error("Transcription failed: \(String(describing: error), privacy: .public)")
                self.pill.show(.problem(.transcriptionFailed))
            }
            // `audio` goes out of scope here; it was never written to disk.
        }
    }

    /// Takes fillers and stumbles out, turns spoken punctuation ("comma")
    /// into marks, and drops words the speaker took back, as far as the
    /// window's setting asks.
    private func cleanUp(_ transcript: Transcriber.Transcript) async -> String {
        let level = preferences.cleanup
        guard level != .off else { return transcript.text }
        let cleaned = TranscriptCleaner.clean(transcript.text, language: transcript.language)
        // Fillers come out first, so "um, comma" leaves just the comma.
        let punctuated = SpokenPunctuation.apply(cleaned.text, language: transcript.language)
        // Only counts, times and the language are logged, never the words.
        Log.transcription.info("Cleanup (\(transcript.language ?? "no language", privacy: .public)): removed \(cleaned.removedFillers, privacy: .public) fillers and \(cleaned.removedRepeats, privacy: .public) repeated words, turned \(punctuated.replaced, privacy: .public) spoken commands into punctuation")
        let text = punctuated.text
        guard level == .fillersAndCorrections, !text.isEmpty else { return text }

        let started = ContinuousClock.now
        let outcome = await corrector.correct(text, language: transcript.language)
        let elapsed = DictationTimings.milliseconds(ContinuousClock.now - started)
        switch outcome {
        case .corrected(let corrected, let dropped):
            Log.transcription.info("Correction pass removed \(dropped, privacy: .public) words in \(elapsed, privacy: .public) ms")
            return corrected
        case .nothingToCorrect:
            Log.transcription.info("Correction pass found nothing to remove in \(elapsed, privacy: .public) ms")
        case .skipped:
            break
        case .timedOut:
            Log.transcription.info("Correction pass gave up after \(elapsed, privacy: .public) ms; pasting without it")
        case .rejected:
            Log.transcription.info("Correction pass answer ignored: it would have removed too much")
        case .unavailable(let reason):
            Log.transcription.info("Correction pass unavailable: \(reason, privacy: .public)")
        }
        return text
    }

    /// Writes the words in the personal dictionary the way the user writes
    /// them, and, where turned on, fixes words that sound like them. Runs
    /// last, whatever Clean up speech is set to, so the user's form is
    /// what's pasted.
    private func applyDictionary(_ text: String, language: String?) async -> String {
        guard !dictionaryCorrector.isEmpty, !text.isEmpty else { return text }
        let exact = dictionaryCorrector.apply(text)
        // Only counts are logged, never the words.
        Log.transcription.info("Dictionary changed \(exact.replaced, privacy: .public) words or phrases")

        let fixesNearMisses = preferences.fixesNearMisses
        let asksModel = preferences.asksAboutSoundAlikes
        guard fixesNearMisses || asksModel, !nearMissMatcher.isEmpty else { return exact.text }
        let candidates = nearMissMatcher.candidates(in: exact.text) { word in
            SpellCheck.isKnownWord(word, language: language)
        }
        guard !candidates.isEmpty else { return exact.text }

        var chosen = fixesNearMisses ? candidates.filter(\.isClose) : []
        let unsure = candidates.filter { !chosen.contains($0) }
        if asksModel, !unsure.isEmpty {
            let started = ContinuousClock.now
            let outcome = await corrector.chooseSoundAlikes(in: exact.text, candidates: unsure, language: language)
            let elapsed = DictationTimings.milliseconds(ContinuousClock.now - started)
            switch outcome {
            case .chosen(let picked):
                chosen += unsure.indices.filter { picked.contains($0) }.map { unsure[$0] }
                Log.transcription.info("Sound-alike check picked \(picked.count, privacy: .public) of \(unsure.count, privacy: .public) in \(elapsed, privacy: .public) ms")
            case .timedOut:
                Log.transcription.info("Sound-alike check gave up after \(elapsed, privacy: .public) ms")
            case .unavailable(let reason):
                Log.transcription.info("Sound-alike check unavailable: \(reason, privacy: .public)")
            }
        }
        Log.transcription.info("Dictionary fixed \(chosen.count, privacy: .public) near misses of \(candidates.count, privacy: .public) found")
        return NearMissMatcher.apply(chosen, to: exact.text)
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
        dictionaryCorrector = DictionaryCorrector(words: words)
        nearMissMatcher = NearMissMatcher(words: words)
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
    /// or the clipboard, for the latency log.
    private func insert(_ text: String, dictation number: Int) async -> ContinuousClock.Instant {
        let outcome = await textInserter.insert(text) { [weak self] in
            // Command-V just went out: say so now, not after the clipboard
            // restore wait.
            self?.pill.show(.done)
            self?.finishDictation(number)
        }
        switch outcome {
        case .pasted(let sentAt):
            Log.transcription.info("Pasted \(text.count, privacy: .public) characters at the cursor")
            return sentAt
        case .copiedOnly:
            let copiedAt = ContinuousClock.now
            Log.transcription.error("Accessibility isn't allowed; copied the text instead of pasting")
            pill.show(.problem(.copiedOnly))
            refreshPermissions()
            return copiedAt
        }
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
                isDownloaded: variant.map(Transcriber.isDownloaded) ?? false,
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

    private func startRecordingShortcut() {
        // Stops any dictation in progress, so recording can't trigger one.
        shortcuts.suspend()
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
            switch shortcuts.change(to: shortcut) {
            case .applied: settings.recorder = .idle
            case .rejected: settings.recorder = .rejected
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

    // MARK: - Window

    private func connectSettings() {
        settingsWindow.onBecomeKey = { [weak self] in
            self?.refreshPermissions()
            self?.settings.correctionsNote = SelfCorrector.unavailableReason
        }
        settingsWindow.onClose = { [weak self] in self?.cancelRecordingShortcut() }
        recorder.onFinish = { [weak self] outcome in self?.finishRecordingShortcut(outcome) }

        settings.isPillEnabled = preferences.isPillEnabled
        settings.cleanup = preferences.cleanup
        settings.correctionsNote = SelfCorrector.unavailableReason
        settings.onRecordShortcut = { [weak self] in self?.startRecordingShortcut() }
        settings.onCancelRecording = { [weak self] in self?.cancelRecordingShortcut() }
        settings.onResetShortcut = { [weak self] in
            guard let self else { return }
            _ = self.shortcuts.change(to: .fn)
            self.settings.recorder = .idle
            self.shortcutChanged()
        }
        settings.onChooseSpeed = { [weak self] speed in self?.chooseSpeed(speed, confirmed: false) }
        settings.onConfirmDownload = { [weak self] speed in self?.chooseSpeed(speed, confirmed: true) }
        settings.onTryAgain = { [weak self] in self?.tryAgain() }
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

    /// The pill shows listening and transcribing; the red dot, the
    /// "Open Sunbaba…" icon and the window's top line show downloads and
    /// anything that needs attention. Called after every change, including
    /// errors, so all of them clear.
    private func updateIndicator() {
        pill.update(
            isListening: audioCapture.isCapturing,
            pendingTranscriptions: dictationsInFlight.count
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
