import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?
    private let hotKey = HoldToTalkHotKey()
    private let audioCapture = AudioCapture()
    private let transcriber = Transcriber()
    private let textInserter = TextInserter()

    /// Dictations recorded but not yet pasted. More than one can be in
    /// flight if the key is pressed again while the last is transcribing.
    private var pendingTranscriptions = 0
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
        refreshPermissions()

        hotKey.onPress = { [weak self] in self?.startDictation() }
        hotKey.onRelease = { [weak self] in self?.stopDictation() }

        loadSpeechModel()

        let shortcut = HoldToTalkHotKey.Shortcut.controlOptionSpace
        do {
            try hotKey.register(shortcut)
            menuBar.setHotKeyHint("Hold \(shortcut.displayName) to talk")
            Log.hotKey.info("Registered hold-to-talk shortcut \(shortcut.displayName, privacy: .public)")
        } catch HoldToTalkHotKey.RegistrationError.shortcutInUse {
            menuBar.setHotKeyHint("\(shortcut.displayName) is used by another app")
            Log.hotKey.error("Shortcut \(shortcut.displayName, privacy: .public) is already in use")
        } catch {
            menuBar.setHotKeyHint("Couldn't set up \(shortcut.displayName)")
            Log.hotKey.error("Failed to register shortcut: \(String(describing: error), privacy: .public)")
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKey.unregister()
        _ = audioCapture.stop()
    }

    private func startDictation() {
        Log.hotKey.info("Hold-to-talk pressed")
        let pressed = ContinuousClock.now
        Task { @MainActor in
            do {
                try await self.audioCapture.start()
                if self.audioCapture.isCapturing {
                    let elapsed = DictationTimings.milliseconds(ContinuousClock.now - pressed)
                    Log.latency.info("Microphone started \(elapsed, privacy: .public) ms after the shortcut was pressed")
                }
                self.updateIndicator()
            } catch AudioCapture.CaptureError.microphoneAccessDenied {
                Log.audio.error("Microphone access is denied")
                self.updateIndicator()
                // The key is still held, but nothing is recording, so say why.
                await PermissionRequester.explain(.microphone)
                self.refreshPermissions()
            } catch {
                Log.audio.error("Couldn't start microphone capture: \(String(describing: error), privacy: .public)")
            }
            self.updateIndicator()
        }
    }

    private func stopDictation() {
        Log.hotKey.info("Hold-to-talk released")
        var timings = DictationTimings(released: .now)
        guard let audio = audioCapture.stop() else {
            updateIndicator()
            return
        }
        timings.micStopped = .now
        // Only the length is logged, never the audio itself.
        Log.audio.info("Microphone released after \(audio.duration, format: .fixed(precision: 2), privacy: .public) s (\(audio.samples.count, privacy: .public) samples)")
        transcribe(audio, timings: timings)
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
        pendingTranscriptions += 1
        updateIndicator()
        Task { @MainActor in
            var timings = timings
            defer {
                self.pendingTranscriptions -= 1
                self.updateIndicator()
                // Only times are logged, never the audio or the text.
                Log.latency.info("Dictation \(timings.number, privacy: .public) (\(audio.duration, format: .fixed(precision: 2), privacy: .public) s of audio): \(timings.summary, privacy: .public)")
            }
            do {
                let text = try await self.transcriber.transcribe(audio)
                timings.transcribed = .now
                // Only lengths are logged, never the text.
                Log.transcription.info("Transcribed \(audio.duration, format: .fixed(precision: 2), privacy: .public) s of audio into \(text.count, privacy: .public) characters")
                if !text.isEmpty {
                    timings.placed = await self.insert(text)
                }
            } catch Transcriber.TranscriberError.notReady {
                Log.transcription.error("Dictation dropped: the speech model isn't ready")
                self.menuBar?.setStatus(self.isDownloadingModel
                    ? "Speech model is still downloading. Try again when it's done"
                    : "Speech model isn't ready. Choose Try Again in the menu")
            } catch {
                Log.transcription.error("Transcription failed: \(String(describing: error), privacy: .public)")
            }
            // `audio` goes out of scope here; it was never written to disk.
        }
    }

    /// Pastes or copies the text, and returns when it reached the cursor
    /// or the clipboard, for the latency log.
    private func insert(_ text: String) async -> ContinuousClock.Instant {
        switch await textInserter.insert(text) {
        case .pasted(let sentAt):
            Log.transcription.info("Pasted \(text.count, privacy: .public) characters at the cursor")
            menuBar?.setStatus(nil)
            return sentAt
        case .copiedOnly:
            let copiedAt = ContinuousClock.now
            Log.transcription.error("Accessibility isn't allowed; copied the text instead of pasting")
            menuBar?.setStatus("Copied. Allow Accessibility to paste automatically")
            refreshPermissions()
            return copiedAt
        }
    }

    /// Lists any missing permissions in the menu. Called at launch, each
    /// time the menu opens and after a permission is asked for, so the list
    /// clears as soon as the user turns a permission on in System Settings.
    private func refreshPermissions() {
        let missing = Permission.missing
        menuBar?.setMissingPermissions(missing)
        if !missing.isEmpty {
            let names = missing.map { $0.name }.joined(separator: ", ")
            Log.permissions.debug("Missing permissions: \(names, privacy: .public)")
        }
    }

    /// Listening while the microphone is open, processing while any
    /// dictation is still being transcribed or pasted, otherwise idle.
    /// Called after every change, including errors, so it always clears.
    private func updateIndicator() {
        let indicator: MenuBarController.Indicator
        if audioCapture.isCapturing {
            indicator = .listening
        } else if pendingTranscriptions > 0 {
            indicator = .processing
        } else if isDownloadingModel {
            indicator = .downloading
        } else {
            indicator = .idle
        }
        menuBar?.setIndicator(indicator)
    }
}
