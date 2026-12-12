import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?
    private let shortcuts = ShortcutController()
    private let audioCapture = AudioCapture()
    private let transcriber = Transcriber()
    private let textInserter = TextInserter()
    private let pill = PillController()

    /// Numbers of the dictations recorded but not yet pasted. More than one
    /// can be in flight if the key is pressed again while the last is
    /// transcribing.
    private var dictationsInFlight: Set<Int> = []
    /// True from the start of loading the speech model until it's ready
    /// or has failed.
    private var isLoadingModel = false
    /// True while the speech model downloads on first run.
    private var isDownloadingModel = false
    /// The download percent last shown, to update the menu only when it changes.
    private var shownDownloadPercent: Int?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menuBar = MenuBarController()
        self.menuBar = menuBar

        menuBar.onMenuWillOpen = { [weak self] in self?.refreshPermissions() }
        menuBar.onPermissionChosen = { [weak self] permission in
            Task { @MainActor in
                await PermissionRequester.request(permission)
                self?.refreshPermissions()
            }
        }
        menuBar.onTryAgain = { [weak self] in self?.loadSpeechModel() }
        shortcuts.onPress = { [weak self] in self?.startDictation() }
        shortcuts.onRelease = { [weak self] in self?.stopDictation() }
        shortcuts.onDiscard = { [weak self] in self?.discardDictation() }
        shortcuts.onHint = { [weak menuBar] hint in menuBar?.setHotKeyHint(hint) }
        pill.level = { [weak self] in self?.audioCapture.voiceLevel ?? 0 }
        // Also starts listening for the shortcut.
        refreshPermissions()

        loadSpeechModel()
    }

    func applicationWillTerminate(_ notification: Notification) {
        shortcuts.stop()
        _ = audioCapture.stop()
    }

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
    /// pressed during the hold (fn-Delete, for example).
    private func discardDictation() {
        Log.hotKey.info("Recording discarded: another key was pressed")
        _ = audioCapture.stop()
        updateIndicator()
    }

    /// Loads the model at launch so the first dictation doesn't wait for
    /// it. On first run this downloads it, with progress in the menu. Also
    /// called by Try Again after a failure.
    private func loadSpeechModel() {
        guard !isLoadingModel else { return }
        isLoadingModel = true
        shownDownloadPercent = nil
        menuBar?.setTryAgainVisible(false)
        menuBar?.setStatus("Loading speech model…")
        Task { @MainActor in
            do {
                try await self.transcriber.prepare { phase in
                    Task { @MainActor in self.show(phase) }
                }
                self.menuBar?.setStatus(nil)
            } catch Transcriber.TranscriberError.downloadFailed(let error) {
                Log.transcription.error("Couldn't download the speech model: \(String(describing: error), privacy: .public)")
                self.menuBar?.setStatus("Couldn't download the speech model")
                self.menuBar?.setTryAgainVisible(true)
            } catch {
                Log.transcription.error("Couldn't load the speech model: \(String(describing: error), privacy: .public)")
                self.menuBar?.setStatus("Couldn't load the speech model")
                self.menuBar?.setTryAgainVisible(true)
            }
            self.isLoadingModel = false
            self.isDownloadingModel = false
            self.updateIndicator()
        }
    }

    /// Shows download progress in whole percents, so the menu isn't
    /// redrawn for every chunk.
    private func show(_ phase: Transcriber.LoadPhase) {
        // A progress update can arrive after the load has ended; ignore it.
        guard isLoadingModel else { return }
        switch phase {
        case .downloading(let fraction):
            let percent = Int((min(max(fraction, 0), 1) * 100).rounded(.down))
            if percent != shownDownloadPercent {
                shownDownloadPercent = percent
                menuBar?.setStatus("Downloading speech model… \(percent)%")
            }
            if !isDownloadingModel {
                isDownloadingModel = true
                updateIndicator()
            }
        case .loading:
            menuBar?.setStatus("Loading speech model…")
            isDownloadingModel = false
            updateIndicator()
        }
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
                let text = try await self.transcriber.transcribe(audio)
                timings.transcribed = .now
                // Only lengths are logged, never the text.
                Log.transcription.info("Transcribed \(audio.duration, format: .fixed(precision: 2), privacy: .public) s of audio into \(text.count, privacy: .public) characters")
                if !text.isEmpty {
                    timings.placed = await self.insert(text, dictation: number)
                }
            } catch Transcriber.TranscriberError.notReady {
                Log.transcription.error("Dictation dropped: the speech model isn't ready")
                self.menuBar?.setStatus(self.isDownloadingModel
                    ? "Speech model is still downloading. Try again when it's done"
                    : "Speech model isn't ready. Choose Try Again in the menu")
                self.pill.show(.problem(self.isDownloadingModel ? .modelDownloading : .modelNotReady))
            } catch {
                Log.transcription.error("Transcription failed: \(String(describing: error), privacy: .public)")
                self.pill.show(.problem(.transcriptionFailed))
            }
            // `audio` goes out of scope here; it was never written to disk.
        }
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
            menuBar?.setStatus(nil)
            return sentAt
        case .copiedOnly:
            let copiedAt = ContinuousClock.now
            Log.transcription.error("Accessibility isn't allowed; copied the text instead of pasting")
            menuBar?.setStatus("Copied. Allow Accessibility to paste automatically")
            pill.show(.problem(.copiedOnly))
            refreshPermissions()
            return copiedAt
        }
    }

    /// Lists any missing permissions in the menu. Called at launch, each
    /// time the menu opens and after a permission is asked for, so the list
    /// clears as soon as the user turns a permission on in System Settings.
    private func refreshPermissions() {
        // Accessibility decides which shortcut can be listened for.
        shortcuts.refresh()
        let missing = Permission.missing
        menuBar?.setMissingPermissions(missing)
        if !missing.isEmpty {
            let names = missing.map { $0.name }.joined(separator: ", ")
            Log.permissions.debug("Missing permissions: \(names, privacy: .public)")
        }
    }

    /// The pill shows listening and transcribing; the menu bar icon only
    /// changes for a download. Called after every change, including
    /// errors, so both always clear.
    private func updateIndicator() {
        pill.update(
            isListening: audioCapture.isCapturing,
            pendingTranscriptions: dictationsInFlight.count
        )
        menuBar?.setIndicator(isDownloadingModel ? .downloading : .idle)
    }
}
