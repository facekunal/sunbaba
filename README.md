# sunbaba
Local-first voice dictation and notes for Mac

## Build and run

Requirements: macOS 14 (Sonoma) or later and Xcode 15.3 or later (or the matching Swift 5.10+ command line tools). Apple Silicon is recommended, since on-device transcription is much faster there; Intel Macs build and run but transcribe more slowly.

```sh
git clone https://github.com/facekunal/sunbaba
cd sunbaba
scripts/build-app.sh          # builds build/Sunbaba.app
open build/Sunbaba.app
```

A waveform icon appears in the menu bar. Its menu has a Quit item. The app has no Dock icon or window.

Hold **fn** (the 🌐 key) to talk, in any app. Until Accessibility is allowed, hold **Control-Option-Space** (⌃⌥Space) instead. While it's held, Sunbaba records from the microphone into memory only (nothing is written to disk) and releases the microphone when you let go. The first time, macOS asks for microphone access. When you let go, the speech is transcribed on this Mac with [WhisperKit](https://github.com/argmaxinc/WhisperKit) and pasted at the cursor in the active app. Whatever was on your clipboard is put back afterwards, unless you copied something else in the meantime. Logs record lengths and timings only, never the text.

### The on-screen pill

A small pill at the bottom centre of the screen the mouse is on shows how a dictation is going:

- **Listening:** a red dot and bars that follow your voice level. With Reduce Motion on, just the dot.
- **Transcribing:** while the text is being worked out.
- **Pasted:** for under a second once the text is sent to the cursor.
- **A problem:** for example "Copied. Press ⌘V" when Accessibility is off, or "Microphone is off".

It appears over full-screen apps and on every Space, never takes focus and lets clicks through, so the text still goes where your cursor was. It waits a moment before appearing, so `fn`-Delete and `fn`-arrow don't flash it. The menu bar icon stays a waveform while you dictate; macOS shows its own microphone dot. The voice level is only used to draw the bars and is never logged or stored.

### Permissions

Sunbaba needs two permissions, both under System Settings > Privacy & Security:

- **Microphone:** to hear you while you hold the shortcut. macOS asks the first time you dictate.
- **Accessibility:** to notice `fn` while you're in another app, and to paste at your cursor by sending Command-V. Until it's allowed, ⌃⌥Space is the shortcut and the text is left on the clipboard for you to paste.

While either is missing, the menu lists it as an "Allow …" item. Choosing it asks macOS for the permission, or opens the right System Settings pane if it was turned down before. The item goes away once the permission is on. If you hold the shortcut while microphone access is off, a dialog explains why nothing is recording and offers to open System Settings.

### The shortcut

macOS may also act on `fn`, for example by opening the emoji picker, and Sunbaba can't block that. Set System Settings > Keyboard > "Press 🌐 key to" to **Do Nothing**.

Pressing another key while holding `fn` (`fn`-Delete, `fn`-arrow) throws the recording away. Sunbaba only notices that a key was pressed; it doesn't read or log which one.

Some external keyboards never send `fn`. Until there's a settings window, you can use a right-hand modifier instead (54 is Right ⌘, 61 Right ⌥, 62 Right ⌃, 60 Right ⇧), then relaunch:

```sh
defaults write com.facekunal.sunbaba shortcut.holdToTalk -dict keyCode -int 54 modifiers -int 0
defaults delete com.facekunal.sunbaba shortcut.holdToTalk   # back to fn
```

To watch the log:

```sh
log stream --predicate 'subsystem == "com.facekunal.sunbaba"'
```

Each dictation logs one timing line under the `latency` category, from releasing the shortcut to the text arriving:

```
Dictation 3 (4.21 s of audio): stop 4 ms, transcribe 812 ms, paste 9 ms, total 825 ms
```

- **stop:** stopping the microphone and collecting the audio.
- **transcribe:** speech to text, including any wait behind an earlier dictation still transcribing.
- **paste:** putting the text on the clipboard and sending Command-V (or only copying it, without Accessibility).

A separate line times the microphone starting after the shortcut is pressed. To see only timings:

```sh
log stream --predicate 'subsystem == "com.facekunal.sunbaba" && category == "latency"'
```

Logs record lengths and timings only, never audio or transcript text.

### Speech model

On first launch Sunbaba downloads the speech model WhisperKit recommends for your Mac's chip (several hundred MB to over 1 GB) into `~/Library/Application Support/Sunbaba/Models`, and loads it into memory, where it stays between dictations. While it downloads, the menu bar icon is a down arrow and the menu shows "Downloading speech model…" with a percentage, then "Loading speech model…" until it's ready. A dictation made during the download is dropped, with a note in the menu.

If the download fails or is interrupted, the menu says so and offers **Try Again**, which picks up from the files already fetched. Quitting mid-download is fine too: the next launch carries on. Later launches load the model from disk, so they work with Wi-Fi off.

To try a different Whisper model, set it and relaunch (the new model downloads on first use):

```sh
defaults write com.facekunal.sunbaba transcription.modelVariant openai_whisper-small
defaults delete com.facekunal.sunbaba transcription.modelVariant   # back to the recommended model
```

Run the tests with `scripts/test.sh`. They need Swift 6 (Xcode 16 or its command line tools).

To check a build end to end before calling V0 done, follow [the acceptance check](docs/acceptance-check.md).

For quick iteration you can also run `swift run`, or open `Package.swift` in Xcode. Use the `.app` from `scripts/build-app.sh` when testing anything that needs a permission (microphone, accessibility), because macOS grants those to the app bundle.
