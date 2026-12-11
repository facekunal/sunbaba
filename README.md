# sunbaba
Local-first voice dictation and notes for Mac

## Build and run

Requirements: macOS 14 (Sonoma) or later and Xcode 15 or later (or the matching Swift 5.9+ command line tools). Apple Silicon is recommended, since on-device transcription is much faster there; Intel Macs build and run but will be slower once transcription lands.

```sh
git clone https://github.com/facekunal/sunbaba
cd sunbaba
scripts/build-app.sh          # builds build/Sunbaba.app
open build/Sunbaba.app
```

A waveform icon appears in the menu bar. Its menu has a Quit item. The app has no Dock icon or window.

Hold **Control-Option-Space** (⌃⌥Space) to talk, in any app. While it's held, Sunbaba records from the microphone into memory only (nothing is written to disk) and releases the microphone when you let go. The first time, macOS asks for microphone access. For now only the recording's length is logged; transcription hooks in as the other V0 pieces land. The shortcut needs no Accessibility or Input Monitoring permission. To watch the log:

```sh
log stream --predicate 'subsystem == "com.facekunal.sunbaba"'
```

For quick iteration you can also run `swift run`, or open `Package.swift` in Xcode. Use the `.app` from `scripts/build-app.sh` when testing anything that needs a permission (microphone, accessibility), because macOS grants those to the app bundle.
