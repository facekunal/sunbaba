# V0 acceptance check

Step-by-step checks for [issue #11](https://github.com/facekunal/sunbaba/issues/11). Run them on a real Mac, in order, and paste the results table at the end into the issue.

None of the V0 code had been compiled before this check, so part 1 may turn up build errors.

## 1. Build

1. Check the tools: `xcodebuild -version` should show Xcode 15.3 or later, and `sw_vers` macOS 14 or later. If `xcodebuild` points at the Command Line Tools instead of Xcode, run `sudo xcode-select -s /Applications/Xcode.app`.
2. Get the latest code: `git clone https://github.com/facekunal/sunbaba && cd sunbaba` (or `git pull` in an existing clone).
3. Fetch dependencies: `swift package resolve`. This downloads WhisperKit from GitHub.
4. Build: `scripts/build-app.sh`. It should end with `Built …/build/Sunbaba.app`.
5. If the build fails, open `Package.swift` in Xcode (`open Package.swift`) and build there (⌘B): its error list is easier to read than the terminal. The areas most likely to need a fix on a first build:
   - Swift concurrency errors (`Sendable`, `@MainActor`, actor isolation), mostly in `AppDelegate.swift`, `Transcriber.swift` and `AudioCapture.swift`.
   - WhisperKit API mismatches (argument labels on `DecodingOptions`, `WhisperKitConfig` or `WhisperKit.download`) in `Transcriber.swift`. The package pins WhisperKit 1.1.x.
   - AppKit protocol conformance (`NSMenuDelegate`) in `MenuBarController.swift`.

   Copy the full error text (file, line and message) into a new issue or a message to Claude, and fix before going on.

## 2. Start from a clean first run

So the check covers first launch, clear what earlier runs left behind:

```sh
tccutil reset Microphone com.facekunal.sunbaba
tccutil reset Accessibility com.facekunal.sunbaba
rm -rf ~/Library/Application\ Support/Sunbaba/Models
defaults delete com.facekunal.sunbaba 2>/dev/null || true
```

Keep a Terminal window open with the log while you test:

```sh
log stream --predicate 'subsystem == "com.facekunal.sunbaba"'
```

The build is signed ad hoc, so macOS can treat each rebuild as a new app. If pasting stops working after a rebuild, remove Sunbaba from System Settings > Privacy & Security > Accessibility and allow it again.

## 3. First launch

1. `open build/Sunbaba.app`. In Finder, `build/Sunbaba.app` should show the myna app icon (a bird on a mint rounded square), not the generic app icon. If Finder still shows the old one, run `touch build/Sunbaba.app`.
   The **Sunbaba Setup** window opens by itself at step 1 of 6. Check, then close it and carry on:
   - On the permissions step, each row changes to Allowed within a second or two of turning it on in System Settings, without a restart.
   - On the try-it step, hold the shortcut and speak: the text appears in the box and "Dictation works." shows, with or without Accessibility.
   - After closing it and relaunching, it doesn't open again. **Setup Guide…** in the menu opens it at step 1.
   - To go through the steps below from a clean state afterwards, repeat part 2.
2. The menu bar icon should be the myna (a small bird with voice bars) with a small red dot just above the bars, not covering them, and "Open Sunbaba…" in its menu should have a warning icon (permissions are missing). Choose it: the window comes to the front and shows "Downloading speech model…" with a rising percentage, then "Loading speech model…". Note how long the download took (the log line "Model downloaded in … s").
3. The window's Permissions should show Microphone and Accessibility with Allow… buttons. Click Allow… for Microphone only and allow it in macOS's prompt. The row should say Allowed.
4. Click Keyboard Settings… in the window and set "Press 🌐 key to" to "Do Nothing".
5. Without Accessibility, the menu should say "Hold ⌃⌥Space to talk (fn needs Accessibility)", and holding ⌃⌥Space should record. If it says the shortcut is used by another app, note which app and stop here.
6. Click Allow… for Accessibility and turn Sunbaba on in the pane that opens. Within a few seconds, without relaunching, the menu should say "Hold fn to talk". Back in the window, both rows should say Allowed, and the red dot and the warning icon should be gone.
7. Under Privacy & Security > Input Monitoring, Sunbaba should be off or not listed, and holding `fn` in another app should still record.

## 4. Works in a browser, a code editor and a chat app

In each app, click into a text field, copy something to the clipboard first (any word), then hold `fn`, say a sentence, and let go.

- [ ] **Browser** (Safari or Chrome, for example a search box or a Google Doc): the sentence appears at the cursor.
- [ ] **Code editor** (VS Code, Xcode or similar): the sentence appears at the cursor.
- [ ] **Chat app** (Slack, Messages or similar): the sentence appears in the message box and is not sent.
- [ ] After each one, ⌘V pastes the word you copied before, so the clipboard was put back.
- [ ] `fn`+Delete and `fn`+an arrow key paste nothing.
- [ ] While holding the shortcut the pill at the bottom of the screen shows a red dot with bars that move with your voice, then "Transcribing", then "Pasted" for under a second. The menu bar icon stays the myna.
- [ ] Clicking where the pill is, while it shows, clicks the window behind it, and the text still pastes into the app that had focus.
- [ ] With an app in full screen (green button), the pill appears over it.
- [ ] Quickly pressing `fn`-Delete doesn't flash the pill.
- [ ] With Accessibility turned off, the pill says "Copied. Press ⌘V".
- [ ] With System Settings > Accessibility > Display > Reduce motion on, the pill shows a still red dot without bars.
- [ ] The log line "Microphone started … ms after the shortcut was pressed" is about the same as before this change.

## 4b. Speech cleanup

With **Clean up speech** on Remove fillers (the default), dictate each line into a text field and compare what's pasted:

- [ ] "Um, can you, uh, send it today?" pastes as "Can you send it today?" (Whisper sometimes drops the fillers itself; that's fine).
- [ ] "We- we should go" (say "we", stop, then start again) pastes without the first "we".
- [ ] "I like it, you know, so I bought it" pastes unchanged.
- [ ] "No, no, that's fine" keeps both "no"s.
- [ ] With Clean up speech set to Off, "Um, can you, uh, send it today?" pastes whatever Whisper heard, fillers included if it kept them.
- [ ] "Hello comma how are you question mark" pastes as "Hello, how are you?".
- [ ] "See you soon full stop" pastes as "See you soon.".
- [ ] "He said quote I'm late unquote" pastes as `He said "I'm late"`.
- [ ] "Dear Sam comma new line thanks" pastes "Dear Sam," and "thanks" on the next line.
- [ ] "Can you get a quote for the roof" and "the trial period ends Friday" paste as spoken.
- [ ] "Take him to the ER", "I had colon cancer screening", "Add an Oxford comma here" and "We sell two new line items" paste as spoken.
- [ ] "Meet me at 5 p.m. comma then we leave" pastes as "Meet me at 5 p.m., then we leave".
- [ ] The log has a line like "Cleanup (en): removed 2 fillers and 0 repeated words, turned 1 spoken commands into punctuation", with no words from the dictation.

Corrections, on macOS 26 or later with Apple Intelligence on, and **Clean up speech** set to Fillers and corrections:

- [ ] The caption under Clean up speech doesn't say corrections are unavailable. (On an older Mac, or with Apple Intelligence off, it should say why, and dictation still removes fillers.)
- [ ] "Let's meet at 3, no wait, 4 pm" pastes as "Let's meet at 4 pm".
- [ ] "Send it to John, sorry, Jane" pastes as "Send it to Jane".
- [ ] "Call Mom tomorrow, no wait, Tuesday" pastes as "Call Mom Tuesday", even if Whisper puts a full stop after "tomorrow".
- [ ] "Dear Sam comma new line meet at 3 no wait 4" keeps the line break: "Dear Sam," then "meet at 4" on the next line.
- [ ] "What's the weather like tomorrow?" pastes as spoken, not answered.
- [ ] The log shows "Correction pass removed … words in … ms". Note the times; if many say "gave up after", try `defaults write com.facekunal.sunbaba cleanup.correctionBudgetMilliseconds 800` and note whether corrections then work.
- [ ] The latency line's `clean` step for a correction is about: <ms>.

## 4c. Personal dictionary

Open the window, click **Edit Words…** under Dictionary, and add `git`, `GitHub`, `macOS` and `Kunal` (or a name of your own that Whisper capitalises differently).

- [ ] Adding `github` after `GitHub` says it's already there. Adding a blank line or only punctuation is refused.
- [ ] Dictate "Git fetch origin then push to GitHub": it pastes as "git fetch origin then push to GitHub".
- [ ] Dictate "My digit is on macOS": "digit" is unchanged and "macOS" has your casing.
- [ ] Switch `git` off: "Git fetch origin" pastes with Whisper's "Git" again. Switch it back on.
- [ ] Rename `Kunal` to `KUNAL` in the list, press Return, and dictate the name: it pastes in capitals. Rename it back.
- [ ] With Clean up speech set to Off, `git` still applies.
- [ ] Quit and reopen Sunbaba: the words and their switches are still there, in `~/Library/Application Support/Sunbaba/Dictionary.json`.
- [ ] The log shows "Dictionary changed … words or phrases", with no words from the dictation or the list.
- [ ] Delete a word with its trash button; search finds words whatever their case.

Add `Kubernetes` and `Sunbaba` to the list. The three switches under it start off.

- [ ] With all three off, "Ask Kunel about it" pastes as heard.
- [ ] Turn on **Fix near misses**. "Ask Kunel about it" pastes as "Ask Kunal about it", and "push to get hub" as "push to GitHub". "Take a rest" and "that was slick" stay as they are, even with `Rust` and `Slack` added. The log shows "Dictionary fixed … near misses of … found".
- [ ] Turn on **Ask Apple's model about sound-alikes** (macOS 26 with Apple Intelligence). Dictate "deploy it on Cooper Netties" (or however Whisper mishears Kubernetes for you): it pastes "Kubernetes". "I need to take a rest" still pastes "rest" with `Rust` listed. The log shows "Sound-alike check picked … of … in … ms". Note the times; they should stay under about 400 ms. On a Mac without Apple Intelligence, the switch's caption says why and dictation still works.
- [ ] Turn on **Give your words to Whisper**. Each dictation logs "Prompted Whisper with … tokens of dictionary words". Dictate a sentence with a hard word from your list a few times, with the switch on and off, and note whether it's heard right more often.
- [ ] With Whisper hints on, tap the shortcut without speaking, and record two seconds of silence: no dictionary words should be pasted. Note how often they are, if at all.
- [ ] With Whisper hints on, run section 5's 10-second latency check and compare the transcribe step with hints off.

## 4d. Recovering a dictation that wasn't pasted

- [ ] Click the empty desktop, dictate: a popup shows the text. The app in front keeps the focus, and the clipboard is unchanged until **Copy** is clicked. The first click on Copy works.
- [ ] The popup closes after about 10 seconds, and stays while the pointer is over it.
- [ ] Dictate into one app and switch to another before the text is ready: nothing is pasted, and the popup names both apps.
- [ ] Hands-free: switching apps while talking still pastes, with "Pasted in …".
- [ ] Click into a text field and press **⌃⌥V**: the last dictation is pasted, also with Keep History off. The clipboard is put back.
- [ ] Press ⌃⌥V with Spotlight open: it pastes into Spotlight, with no popup.
- [ ] Renaming a file in Finder, dictate: it pastes.
- [ ] A normal paste shows no popup, including into VS Code, a browser and a chat app.
- [ ] With the Sunbaba note editor in front, dictation pastes into it.

## 4e. Usage statistics

Open the window and find **Usage**. On a first run every count is 0 and **Reset Statistics…** is greyed out.

- [ ] Hold the shortcut and say "Send the report by Friday". Today's Words goes up by 5, Dictations by 1, and Time by about how long you spoke. Last 7 days and All time go up by the same.
- [ ] Double-tap for hands-free, say a sentence and tap to stop: it's counted too.
- [ ] Dictate something and press Esc (or another key) before letting go, tap the shortcut without speaking, and say "discard that": none of them change the counts.
- [ ] With Hindi among your languages, dictate "मैं कल दफ़्तर जाऊँगा": 4 words. A mixed sentence such as "मुझे meeting के लिए report चाहिए" is 6.
- [ ] Quit and reopen Sunbaba: the counts are the same.
- [ ] Open `~/Library/Application Support/Sunbaba/Usage.json`: it holds only dates and numbers, none of the words you said.
- [ ] Click **Reset Statistics…** and Cancel: nothing changes. Click it again and Reset: every count is 0 and the file is gone.
- [ ] Leave the window open past midnight, or set the Mac's clock forward a day: Today goes back to 0 and Last 7 days keeps yesterday.
- [ ] Click the empty desktop and dictate, so the popup shows: the counts don't change until you click **Copy** or paste it with ⌃⌥V, then go up once. Doing both, or pasting again, adds nothing more.

## 5. Latency on a 10-second clip

1. In Terminal, show only timings: `log stream --predicate 'subsystem == "com.facekunal.sunbaba" && category == "latency"'`.
2. In any text field, hold the shortcut and speak for about 10 seconds, then let go. Do this three times.
3. Each dictation logs a line like `Dictation 3 (10.12 s of audio): stop 4 ms, transcribe 812 ms, clean 1 ms, paste 9 ms, total 826 ms`. The target is a total of about 1000 ms or less.
4. Record the test Mac: chip and memory (Apple menu > About This Mac), the macOS version, and the model in use (the log line "Using downloaded model …" at launch, or "Downloading model …" on first run).

If the total is well over 1 second, the transcribe step is almost always the cause. A smaller model can be tried with `defaults write com.facekunal.sunbaba transcription.modelVariant openai_whisper-small`, then relaunch (it downloads once).

## 6. Works with Wi-Fi off

1. Quit Sunbaba from its menu.
2. Turn Wi-Fi off (and unplug Ethernet if any).
3. `open build/Sunbaba.app`. The window should go from "Loading speech model…" to "Ready to dictate", with no download, no error and no red dot.
4. Dictate a sentence into any text field: it should appear.
5. Turn Wi-Fi back on.

## 7. The window

1. Choose "Open Sunbaba…" from the menu: the window comes to the front. Press ⌘W: it closes. Press ⌘, while it's in front to bring it back.
2. With the window in front, hold `fn` and speak: it records, and the pill shows as usual.
3. Click the shortcut and press ⌘⇧D: it should change at once, and holding ⌘⇧D (not `fn`) should record. Quit and reopen Sunbaba: ⌘⇧D should still be the shortcut. Click Reset to go back to `fn`.
4. Click the shortcut and press a plain letter: it should say the shortcut isn't allowed, and `fn` should still work. Click it again and press Esc: nothing changes.
5. Click the shortcut and press a combination another app already uses, if you know one. It should say so, and the old shortcut should still work.
6. Click Faster. It should show the model and its download size and ask first. Download it: the window shows progress and "Current model still works", and dictating during the download still pastes text. The menu bar icon has a red dot and "Open Sunbaba…" a download arrow until it finishes. Note the models the speed choices use (the caption under Speed) for each of Faster, Auto and More accurate.
7. Turn Wi-Fi off, switch back to Auto, then to Faster again: both should switch without downloading. Turn Wi-Fi back on.
8. Turn off On-screen indicator: dictating shows no pill. Turn it back on.
9. Turn on Open at login, restart the Mac, and check Sunbaba starts. (If it asks, allow it in System Settings > General > Login Items.)

## 8. No audio is written to disk

1. Mark the time: `touch /tmp/sunbaba-marker`.
2. Dictate two or three times.
3. Look for any audio file created since the marker:

   ```sh
   find ~/Library "$TMPDIR" /tmp -newer /tmp/sunbaba-marker -type f \
     \( -iname '*.wav' -o -iname '*.caf' -o -iname '*.m4a' -o -iname '*.aif*' -o -iname '*.mp3' -o -iname '*.pcm' \) 2>/dev/null
   ```

   It should print nothing.
4. For a stricter check, watch every file Sunbaba writes while you dictate: `sudo fs_usage -w -f filesys Sunbaba`. Only clipboard and preference activity should appear, no audio files.
5. Check the log holds no transcript text: dictate a distinctive word (for example "pineapple"), then run `log show --last 5m --predicate 'subsystem == "com.facekunal.sunbaba"' | grep -i pineapple`. It should print nothing.

## Results

Paste this into issue #11 with your results:

```
Test Mac: <chip>, <memory>, macOS <version>
Model: <variant>, first download took <n> s

- [ ] Builds (fixes needed: <none or list>)
- [ ] Works in a browser: <app>
- [ ] Works in a code editor: <app>
- [ ] Works in a chat app: <app>
- [ ] Clipboard put back after paste
- [ ] `fn` works with Input Monitoring off
- [ ] ⌃⌥Space works without Accessibility; `fn` works after allowing it, with no relaunch
- [ ] `fn`+Delete and `fn`+arrow paste nothing
- [ ] Speech cleanup removes fillers and restarts, leaves "you know" and "no, no", and Off pastes as heard
- [ ] Corrections (macOS 26 with Apple Intelligence): "3, no wait, 4" works; correction pass times: <ms>, <ms>, <ms>
- [ ] Pill shows listening with moving bars, transcribing and pasted; clicks pass through; shows over full screen; still dot with Reduce Motion
- [ ] Window opens in front, ⌘W closes it, `fn` records while it's focused
- [ ] New shortcut works at once and after a relaunch; a refused or taken one leaves the old one working
- [ ] Speed change shows progress, dictation works meanwhile, switching back works with Wi-Fi off. Models: Faster <variant>, Auto <variant>, More accurate <variant>
- [ ] Myna app icon in Finder and System Settings; myna menu bar icon in light and dark mode, red dot clear of the voice bars
- [ ] Red dot and menu icon for a download and a missing permission, gone afterwards
- [ ] Permission rows update after System Settings; Open at login survives a restart
- [ ] 10-second clip totals: <ms>, <ms>, <ms> (target about 1000 ms)
- [ ] Works with Wi-Fi off
- [ ] No audio files written, no transcript text in logs
```
