<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Resources/Brand/sunbaba-lockup-dark.svg">
    <img src="Resources/Brand/sunbaba-lockup.svg" alt="sunbaba" width="420">
  </picture>
</p>

# sunbaba
Local-first voice dictation and notes for Mac

## Install with Homebrew

> The first release and tap are being set up (see issue #62); this command will work once the `v0.1.0` GitHub Release and the `facekunal/homebrew-sunbaba` tap are published. Until then, build from source below.

Requires macOS 14 (Sonoma) or later.

```sh
brew install --cask facekunal/sunbaba/sunbaba
```

Sunbaba is currently unsigned (ad-hoc signed only) because there is no Apple Developer account yet, so it is not notarized. The Homebrew cask clears the quarantine flag on the installed app, so Gatekeeper does not block it.

If you download the release zip directly instead, macOS will block the unsigned app on first launch. Either right-click `Sunbaba.app` and choose **Open**, or clear quarantine yourself:

```sh
xattr -cr Sunbaba.app
```

Known limitation: because the ad-hoc signature changes with every build, macOS may reset the Microphone and Accessibility permission grants after an upgrade (`brew upgrade`), so you may need to allow them again. A Developer ID signature would fix this.

## Build and run

Requirements: macOS 14 (Sonoma) or later and Xcode 15.3 or later (or the matching Swift 5.10+ command line tools). Apple Silicon is recommended, since on-device transcription is much faster there; Intel Macs build and run but transcribe more slowly.

```sh
git clone https://github.com/facekunal/sunbaba
cd sunbaba
scripts/build-app.sh          # builds build/Sunbaba.app
open build/Sunbaba.app
```

A small myna icon (a bird with voice bars at its beak) appears in the menu bar. Its menu shows the shortcut, **Open Sunbaba…** (⌘,), **Notes…** (⌘N), **Setup Guide…** and Quit. The app has no Dock icon.

### First-run setup

On a new install, a short guide opens at launch: what Sunbaba does, the Microphone and Accessibility permissions, the shortcut (with the `fn` / 🌐 key setting), the speech model download, a box to try dictating into, and pointers to hands-free, languages, cleanup and the dictionary. You can skip it at any step. It opens again from **Setup Guide…** in the menu.

The try-it box works before Accessibility is allowed; pasting into other apps needs it. The guide doesn't open by itself again once you close it, and it doesn't open on a Mac that already has a speech model downloaded.

### The window

**Open Sunbaba…** brings up a one-page window:

- **Top line:** whether Sunbaba is ready to dictate, and the shortcut to hold.
- **Shortcut (hold to talk):** click it and press the new shortcut. It can be `fn`, a right-hand modifier on its own (Right ⌘, ⌥, ⌃ or ⇧), or a key with ⌘ or ⌃. A plain key is refused, and a shortcut another app already has leaves the old one working. Esc cancels, and Reset goes back to `fn`. macOS doesn't report every clash with its own shortcuts. A new shortcut works at once and is kept after a relaunch.
- **Hands-free:** on by default. Double-tap the shortcut to talk without holding it. See [Hands-free](#hands-free).
- **Edit selected text by voice:** off by default. See [Editing by voice](#editing-by-voice).
- **Music and videos:** Off (the default) or Lower volume. See [Lowering other audio](#lowering-other-audio).
- **Speed:** Faster, Auto or More accurate. This switches the speech model. Auto is the model WhisperKit recommends for this Mac; Faster and More accurate are picked from the multilingual models WhisperKit lists as supported on it. A model that isn't downloaded yet shows its size first and asks. Dictation keeps working with the current model while the new one downloads and loads; if that fails, the current model stays and **Try Again** retries. Each downloaded model is remembered, so switching back works with Wi-Fi off.
- **Languages:** Auto, or the languages you dictate in. See [Languages](#languages).
- **Clean up speech:** Remove fillers (the default), Fillers and corrections, or Off. See [Cleaning up speech](#cleaning-up-speech).
- **Dictionary:** words and phrases pasted the way you write them. See [Personal dictionary](#personal-dictionary).
- **On-screen indicator:** turns the pill off. With it off, nothing shows that text is still being transcribed.
- **Redo with More accurate:** its shortcut (⌃⌥R), and **Keep the last dictation's audio for a redo** (on by default). See [Redo with the More accurate model](#redo-with-the-more-accurate-model).
- **Notes:** **Keep History** (on by default), **Save every dictation as a note** (off), the shortcut that saves the last dictation as a note (⌃⌥S) and the one that pastes it again (⌃⌥V). See [Notes and History](#notes-and-history).
- **Usage:** words, time and dictations for today, the last 7 days and all time, with **Reset Statistics…**. See [Usage statistics](#usage-statistics).
- **Open at login.**
- **Permissions:** Microphone and Accessibility, with an **Allow…** button for whichever is missing. They update when you come back from System Settings.

A small red dot on the menu bar icon means a model is downloading or something needs attention (a missing permission, a failed download, or a shortcut that couldn't be set up). "Open Sunbaba…" then shows a warning or a download arrow.

Hold **fn** (the 🌐 key) to talk, in any app. Until Accessibility is allowed, hold **Control-Option-Space** (⌃⌥Space) instead. While it's held, Sunbaba records from the microphone into memory only (nothing is written to disk) and releases the microphone when you let go. The first time, macOS asks for microphone access. When you let go, the speech is transcribed on this Mac with [WhisperKit](https://github.com/argmaxinc/WhisperKit) and pasted at the cursor in the active app. Whatever was on your clipboard is put back afterwards, unless you copied something else in the meantime. Logs record lengths and timings only, never the text.

### If the text couldn't be pasted

A small popup above the bottom of the screen shows the text with a **Copy** button when the app in front changed after you let go (or stopped hands-free), or when there is clearly no text field: the desktop or a Finder window, or a focused button or similar control. It closes after 10 seconds, waits while the pointer is over it, and never takes keyboard focus. The clipboard is left alone until you click Copy.

Many apps (VS Code and Telegram among them) don't tell macOS whether a text field is focused, so Sunbaba pastes there as usual. **⌃⌥V** pastes your last dictation again, wherever the cursor is now, even with History off (change it under **Notes** in the window). Until you quit, the last one is kept in memory.

### Redo with the More accurate model

When a dictation comes out wrong, press **⌃⌥R** (change it under **Dictation** in the window), or use **Redo with More accurate** on the newest History entry. Sunbaba transcribes the same audio again with the More accurate model, whatever **Speed** is set to, using the languages and app settings of the original, then cleans it up as usual.

The new text replaces the old only when Sunbaba can see that the old text is still where it pasted it, in the same field, with the cursor right after it. Otherwise, and in apps that don't report their text (and always from the History button), a popup shows the new text with **Copy**. Nothing is pasted twice. The redone text is added to History as a new entry.

The model is loaded for each redo and freed afterwards, unless **Speed** already uses it, so a redo takes longer than a dictation. If it isn't downloaded, Sunbaba asks first; your Speed setting doesn't change.

To make this possible the audio of your latest dictation is held in memory, never on disk, until the next dictation or until you quit. Turn off **Keep the last dictation's audio for a redo** to hold none.

### Notes and History

**Notes…** (⌘N) opens a window with two lists, newest first. Each keeps what was heard, the text that was pasted, and the app it went into.

**History** is automatic: it holds your last 30 dictations and drops older ones. **Copy** puts one on the clipboard, **Save as Note** keeps it, and **Clear History…** removes them all after asking. Turn **Keep History** off in the window to stop adding to it.

**Notes** are only what you ask to keep:

- say "save as note" at the end of a dictation (with voice productivity commands on; "save as a note" works too, and "append to last note" or "append to the last note" adds to the newest note, never to History),
- press **⌃⌥S** to save the last dictation (change it under **Notes** in the Sunbaba window),
- press **New Note** and type, or
- save one from History.

**Edit** changes a note's text; what was said stays as it was. **Search** matches words in a note's text, ignoring case, and the date menu narrows the list to today, the last 7 days or the last 30 days. **Delete** asks first, then removes the note for good. **Export…** writes every note (not History) to one JSON file, and **Import…** adds the notes in such a file, skipping the ones already there.

**Save every dictation as a note** is off unless you turn it on.

Both lists live in a SQLite database at `~/Library/Application Support/Sunbaba/Notes.sqlite`. Only text is written there, never audio, and the text is never logged.

### Hands-free

For long dictation, double-tap the shortcut (for example `fn` `fn`) and talk with your hands free. Tap it once to stop: the speech is transcribed, cleaned up and pasted at the cursor as usual. Esc throws the dictation away and pastes nothing. Holding the shortcut works as before, and a single short tap on its own does nothing.

While it's on, the pill shows the bars, "Tap fn to stop" and the time so far. A dictation can be up to 10 minutes long: from 9 minutes the pill shows when it will stop, and at 10 minutes it stops and pastes what was said. The text goes where the cursor is when it stops, and the pill names the app if that isn't the one that was in front at the start. While hands-free is on, Esc goes only to Sunbaba. As with holding, the audio stays in memory, the microphone is released when it stops, and logs record lengths and timings only.

A tap is shorter than 0.3 seconds, and a double-tap is a second press within 0.4 seconds of the first tap. If pressing the shortcut twice also starts macOS Dictation, change Dictation's shortcut in System Settings > Keyboard. Hands-free can be turned off in the window; every release then pastes, as before.

### Editing by voice

Turn **Edit selected text by voice** on in the window. Then select some text in any app, hold **⌃⌥E**, say what to change ("make it shorter", "fix the grammar", "make this more formal") and let go. The selection is replaced with the rewrite, and one ⌘Z in the app undoes it. The shortcut can be changed to another key with ⌘ or ⌃.

- It uses Apple's on-device model, so it needs macOS 26 or later with Apple Intelligence on and a build made with Xcode 26 or its command line tools. Otherwise the window says why.
- The selection is read through Accessibility. Where an app doesn't offer that, Sunbaba copies it with ⌘C and puts your clipboard back. A clipboard manager may record that copy.
- With nothing selected, nothing is changed. Password fields are left alone, and so is a selection over 4,000 characters. The model gets 15 seconds.
- Nothing is pasted into a terminal, including the terminal panel of editors that say what it is. A rewrite with line breaks or tabs is pasted only into a field that Accessibility confirms is editable and holds your selection; otherwise it is shown in the popup with **Copy**. A one-line rewrite is pasted either way, so an unrecognised terminal could receive it at the prompt, though without the line break that would run it.
- If you switch apps, change the selection, or a panel such as a launcher takes the keyboard while it works, nothing is pasted; the rewrite is shown in a popup with **Copy**.
- The rewrite is pasted as plain text, so formatting in the selection is lost.
- A redo and an edit don't run at once. After an edit pastes, a redo of the last dictation shows its text with **Copy** instead of replacing anything, so the edit is never overwritten. The spoken instruction is never kept for redo.
- **Copy Text Before Last Edit** in the menu brings back what the last edit replaced. It is kept in memory only, until the next edit or quitting. Edits don't go into History or the usage statistics.

### Lowering other audio

With **Lower volume** chosen, the Mac's output volume drops to a quarter of where it was while the microphone is on, holding or hands-free, and goes back when it closes, including after Esc or another cancel. Everything playing through that output is quieter, calls included. If you change the volume during a dictation, your level is kept. If Sunbaba quits or crashes mid-dictation, the volume is put back the next time it opens. An output with no volume control (many HDMI displays) is left alone. The microphone opens on every press of the shortcut, so `fn`+arrow or a single tap dips the volume for a moment. Logs record only that audio was lowered or restored.

### The on-screen pill

A small pill at the bottom centre of the screen the mouse is on shows how a dictation is going:

- **Listening:** a red dot and bars that follow your voice level. With Reduce Motion on, just the dot. In hands-free, also how to stop and the time so far.
- **Transcribing:** while the text is being worked out.
- **Pasted:** for under a second once the text is sent to the cursor.
- **A problem:** for example "Copied. Press ⌘V" when Accessibility is off, or "Microphone is off".

It appears over full-screen apps and on every Space, never takes focus and lets clicks through, so the text still goes where your cursor was. It waits a moment before appearing, so `fn`-Delete and `fn`-arrow don't flash it. The menu bar icon stays the same while you dictate; macOS shows its own microphone dot. The voice level is only used to draw the bars and is never logged or stored.

### Cleaning up speech

With **Clean up speech** set to Remove fillers, Sunbaba tidies the text on this Mac before pasting it:

- **Fillers** such as "um", "uh", "er" and "hmm" are taken out, along with the commas around them: "Can you, uh, send it?" becomes "Can you send it?". One written in capitals is left as an abbreviation, so "the ER" stays.
- **Restarts** where a word is said again after a dash or a pause are taken out: "We- we should go" and "send the... the report" become "We should go" and "send the report". Short words like "I" and "the" are also collapsed when simply doubled ("I I think"). A phrase of up to four words said again straight away goes too: "Can you send- can you send it" and "we should we should go" become "Can you send it" and "we should go". Phrases people repeat on purpose, like "thank you, thank you", stay.
- **Spoken punctuation** (English and Hindi) becomes the mark: "full stop", "comma", "question mark", "exclamation mark", "colon", "semicolon", "new line" and "new paragraph". "He said quote I'm late unquote" becomes `He said "I'm late"`, and "a quote unquote expert" quotes just the next word. "Open bracket" and "close bracket" (or "parenthesis") put the words between in brackets. What you say replaces Whisper's own guess at punctuation there. These words stay as words after "a", "the" and the like, also with a describing word between ("put a comma here", "an Oxford comma", "a complete full stop", "get a quote"). A "quote" with no "unquote" after it stays a word, and so does an "open bracket" with no "close bracket". "Period" and "colon" only count after a pause ("I'm done, period"), so "the trial period" and "colon cancer" are left alone, and "new line" needs a pause before or after it, so "new line items" is too. An abbreviation keeps its full stop: "5 p.m. comma then" becomes "5 p.m., then". In Hindi the English words work too, written either way ("comma" or "कॉमा"), along with "अल्पविराम", "पूर्ण विराम" and "नई लाइन"; a full stop said in Devanagari becomes the danda "।", and these stay words after "एक" ("यहाँ एक कॉमा लगाओ").

**Fillers and corrections** also drops words you take back, using Apple's on-device language model: "Let's meet at 3, no wait, 4 pm" becomes "Let's meet at 4 pm", and "Send it to John, sorry, Jane" becomes "Send it to Jane". It needs macOS 26 or later with Apple Intelligence turned on, and a build made with Xcode 26 or its command line tools; otherwise the window says why and only fillers are removed. The model is only asked when the text has a phrase like "no wait", "sorry", "I mean" or "scratch that", and it loads while you're still speaking. It answers with the numbers of words to delete, never with text of its own, and an answer that would delete more than half the words is ignored. If it takes longer than 400 ms, the text is pasted without its help (`defaults write com.facekunal.sunbaba cleanup.correctionBudgetMilliseconds 600` allows longer). A correction that swaps a word without a clear take-back ("Tuesday, actually make that Wednesday") may stay as spoken.

Apart from spoken punctuation, both levels only ever remove words, never add or change them. Words that can carry meaning ("like", "so", "you know") stay, as do repeats people say on purpose ("no, no", "very very", "that that"). It works in English, French, German, Spanish and Hindi, going by the language the dictation was transcribed in; other languages are pasted as heard. Hindi covers Devanagari ("उम्म", "हम्म") and mixed Hindi and English that Whisper writes in Latin letters ("Kal meeting hai, um, 4 baje" becomes "Kal meeting hai 4 baje"); words like "हम" ("we") stay. The log records how many words were removed and how many spoken commands became punctuation, never which.

### Languages

By default (**Auto**) Whisper works out the language of each dictation. A short or quiet clip can come back in the wrong language, so the **Languages** row lets you pin the ones you speak, in order:

- **One language:** every dictation is transcribed in it, with no detection step.
- **Several:** Whisper picks the most likely of them for each dictation and never another language. If that fails, the first one is used, so put the one you use most at the top.
- **Auto:** remove them all.

The pick is also the language Clean up speech, spoken punctuation and spell checking go by. Picking among several takes one more pass of the speech model over the first 30 seconds, so it adds some time; one pinned language adds none. If the speech model only knows English (an `.en` or distilled model set as the Auto model), dictation is in English and the row says so. The log records the language code and how it was picked (pinned, detected, fallback), never the words. The list is saved under `transcription.languages` as Whisper's codes:

```sh
defaults write com.facekunal.sunbaba transcription.languages -array en hi
defaults delete com.facekunal.sunbaba transcription.languages   # back to Auto
```

### Personal dictionary

Under **Dictionary** in the window, **Edit Words…** keeps a list of words and phrases written the way you want them pasted, such as `git`, `GitHub`, `iPhone` or a colleague's name. After everything else, just before pasting, Sunbaba writes each one exactly as listed, whatever case Whisper heard: with `git` listed, "Git fetch origin" is pasted as "git fetch origin", even at the start of a sentence. It only changes whole words, so `git` leaves "digit", "GitHub", "git-flow" and "github.com" alone; a longer entry wins over a shorter one inside it (`Node.js` over `Node`); and a plural or possessive after an entry stays ("PRs", "Kunal's"). Each word has a switch to turn it off without removing it. It applies whatever Clean up speech is set to.

On its own, that fixes how a word is written, not words Whisper mishears. Three switches under the list go further. Each starts off:

- **Fix near misses** also changes words spelt almost like an entry and sounding like it: "Kunel" becomes Kunal, and "get hub" or "Sun Baba" said as separate words become GitHub and Sunbaba. Only one letter may differ (two for entries of nine letters or more, none for four-letter ones). A single heard word that macOS's spelling dictionary knows, such as "rest" or "slick", is never changed this way, and entries under four letters (`git`, `PR`) are left out, since too many ordinary words sound like them.
- **Ask Apple's model about sound-alikes** shows Apple's on-device model the words that sound like an entry but are spelt further off, such as "Cooper Netties" for Kubernetes or "rest" for Rust, and lets it pick which ones you meant. It answers with numbers from that list only and never writes text. It needs the same macOS 26 and Apple Intelligence as Fillers and corrections, is only asked when there's such a word, and gives up after 400 ms, pasting the text without it.
- **Give your words to Whisper** passes your words, as one line such as "Sunbaba, Kubernetes, GitHub.", to Whisper as a prompt before each dictation, so it's more likely to hear and spell them right. Words past about 100 tokens are left out, starting from the bottom of the list. This hasn't been measured yet: it may slow transcription a little, and Whisper can sometimes write prompt words into a very short or silent clip.

The list is kept in `~/Library/Application Support/Sunbaba/Dictionary.json` on this Mac, and the log records only how many words were changed or checked, never which.

### Usage statistics

Under **Usage** in the window, Sunbaba shows how many words you've dictated, for how long and in how many dictations, for today, the last 7 days (today and the six days before it) and all time. A new day starts at local midnight.

A dictation counts once its text is pasted, or copied when Accessibility isn't allowed, whether you held the shortcut or used hands-free. One thrown away (Esc, another key, or "discard that"), one with nothing to paste, one that failed, and one saved as a note by voice don't count. Words are counted in the final text, after cleanup and the dictionary, so "don't" and "e-mail" are one word each and punctuation, including the Hindi danda (।), isn't a word. This works the same for English, Hindi in Devanagari and the two mixed. The time is how long each recording was. A dictation held back in the recovery popup counts once, when you copy it there or paste it with ⌃⌥V.

Only the date and three numbers for each day are kept, in `~/Library/Application Support/Sunbaba/Usage.json` on this Mac: no text, audio or app names, and nothing is sent anywhere. **Reset Statistics…** asks first, then deletes that file so every count is zero. If the file can't be read, nothing is counted or written over it until you reset.

### Permissions

Sunbaba needs two permissions, both under System Settings > Privacy & Security:

- **Microphone:** to hear you while you hold the shortcut. macOS asks the first time you dictate.
- **Accessibility:** to notice `fn` while you're in another app, and to paste at your cursor by sending Command-V. Until it's allowed, ⌃⌥Space is the shortcut and the text is left on the clipboard for you to paste.

While either is missing, the menu bar icon has a red dot and the window lists it with an **Allow…** button. That asks macOS for the permission, or opens the right System Settings pane if it was turned down before. The row says Allowed once the permission is on. If you hold the shortcut while microphone access is off, a dialog explains why nothing is recording and offers to open System Settings.

### The shortcut

macOS may also act on `fn`, for example by opening the emoji picker, and Sunbaba can't block that. Set System Settings > Keyboard > "Press 🌐 key to" to **Do Nothing**. The window's **Keyboard Settings…** button opens that pane.

Pressing another key while holding `fn` (`fn`-Delete, `fn`-arrow) throws the recording away. Sunbaba only notices that a key was pressed; it doesn't read or log which one.

Some external keyboards never send `fn`. Choose another shortcut in the window then.

To watch the log:

```sh
log stream --predicate 'subsystem == "com.facekunal.sunbaba"'
```

Each dictation logs one timing line under the `latency` category, from releasing the shortcut to the text arriving:

```
Dictation 3 (4.21 s of audio): stop 4 ms, transcribe 812 ms, clean 1 ms, paste 9 ms, total 826 ms
```

- **stop:** stopping the microphone and collecting the audio.
- **transcribe:** speech to text, including any wait behind an earlier dictation still transcribing.
- **clean:** taking out fillers and restarts, and the correction pass when it's on.
- **paste:** putting the text on the clipboard and sending Command-V (or only copying it, without Accessibility).

A separate line times the microphone starting after the shortcut is pressed. To see only timings:

```sh
log stream --predicate 'subsystem == "com.facekunal.sunbaba" && category == "latency"'
```

Logs record lengths, timings and how much a quiet dictation was turned up, never audio or transcript text.

### Speech model

On first launch Sunbaba downloads the speech model WhisperKit recommends for your Mac's chip (several hundred MB to over 1 GB) into `~/Library/Application Support/Sunbaba/Models`, and loads it into memory, where it stays between dictations. While it downloads, the menu bar icon has a red dot and the window shows "Downloading speech model…" with a percentage, then "Loading speech model…" until it's ready. A dictation made during the download is dropped, and the pill says why.

If the download fails or is interrupted, the window says why and offers **Try Again**, which picks up from the files already fetched. Quitting mid-download is fine too: the next launch carries on. Later launches load the model from disk, so they work with Wi-Fi off.

To try a Whisper model the Speed control doesn't offer, set it as the Auto model and relaunch (it downloads on first use):

```sh
defaults write com.facekunal.sunbaba transcription.modelVariant openai_whisper-small
defaults delete com.facekunal.sunbaba transcription.modelVariant   # back to the recommended model
```

### Quiet speech

Whispering, or speaking far from the microphone, can come in too quietly for the speech model to make out. Before transcribing, Sunbaba measures how loud the speech in a dictation is, apart from the pauses, and if it's well below a normal speaking voice it turns the whole dictation up (by at most 30 dB) so the speech sits at a normal level. Dictations at a normal volume are left exactly as they are, and so are ones with no clear speech in them, because turning up room noise makes the model invent words. This happens in memory, after you let go of the shortcut; the log notes how much a dictation was turned up:

```
Quiet speech turned up by 21.4 dB
```

To compare with and without it:

```sh
defaults write com.facekunal.sunbaba transcription.boostQuietSpeech -bool false   # turn it off
defaults delete com.facekunal.sunbaba transcription.boostQuietSpeech              # back on
```

Run the tests with `scripts/test.sh`. They need Swift 6 (Xcode 16 or its command line tools).

To measure whether a change makes dictation better or worse, see [the evals](Evals/README.md). The text eval runs with the tests and prints how many cleanup, punctuation and dictionary cases come out right. The audio eval (`scripts/eval.sh`) runs your own recorded clips on a Mac and prints the word error rate and how long each step took.

To check a build end to end before calling V0 done, follow [the acceptance check](docs/acceptance-check.md).

For quick iteration you can also run `swift run`, or open `Package.swift` in Xcode. Use the `.app` from `scripts/build-app.sh` when testing anything that needs a permission (microphone, accessibility), because macOS grants those to the app bundle.

## Logo

The logo is the Speaking myna: an Indian myna, the bird known for repeating what people say, with voice bars coming from its beak. *Sun* means listen in Hindi and *baba* means buddy, so Sunbaba is a buddy who listens.

The SVG sources are in `Resources/Brand`: the app icon (and a simpler drawing for 16 and 32 px), the 18 pt menu bar template, the README lockup and the social preview. After changing one, run `scripts/make-icons.py` (needs `python3 -m pip install cairosvg`) to rebuild `Resources/AppIcon.icns`, `Resources/MenuBarIconTemplate.pdf` and the social preview PNG, and commit them together.
