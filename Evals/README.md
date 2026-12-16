# Evals

Ways to measure whether a change makes dictation better or worse, from issue #43.

## Text eval

Checks the text steps that run after Whisper: fillers and restarts, spoken punctuation, and the personal dictionary. It needs no audio and no Mac-only frameworks, so it runs with the other tests:

```sh
scripts/test.sh --filter TextEvalTests
```

It prints a table like this (and `scripts/test.sh` on its own prints it among the other tests):

```
Text eval: 106 of 106 cases right (100%)
  category     cases  right   rate  known gaps
  fillers         16     16   100%  0
  restarts        14     14   100%  0
  ...
  hindi           16     16   100%  0
```

When some cases have a gap note, a list of them follows, such as `line 105 (hindi): no Hindi filler list yet (#41)`.

The cases are in [`text/cases.tsv`](text/cases.tsv), one per line, with tab-separated columns:

| Column | What it holds |
|---|---|
| category | Any name, such as `fillers` or `unchanged`. The table has a row for each. |
| language | Whisper's language code (`en`, `hi`, …), or `-` when Whisper gave none. |
| whisper | What Whisper returned. |
| pasted | What should be pasted. Write `\n` for a line break. |
| gap | Empty if the case should pass. Otherwise, why it fails today. |

A case with an empty `gap` that comes out wrong fails the test and shows what came out instead, so a regression is caught. A case with a gap note is counted but doesn't fail; when one starts passing, the output says its note can come out. `unchanged` holds text that must come through as it is, like the cases from #39 ("the ER", "colon cancer", "a quote").

Every case is run with the dictionary in [`text/dictionary.txt`](text/dictionary.txt), one entry per line.

The correction pass (Apple's model) and Fix near misses (macOS's spelling dictionary) aren't part of this eval, because their answers depend on the Mac. The audio eval covers them.

## Audio eval

Runs recorded clips through the same steps as a dictation (quiet speech boost, Whisper, cleanup, the dictionary) without pasting anything, and prints the word error rate and how long each step took. It needs a Mac, and uses the models the app has already downloaded.

```sh
scripts/eval.sh Evals/audio/clips/mine
```

### Clips

Put clips in a folder under `Evals/audio/clips/`. That folder and `Evals/audio/results/` are in `.gitignore`, because recordings of your voice shouldn't end up on GitHub. Keep them there or anywhere else on the Mac.

- Each clip is an audio file (`.wav`, `.m4a`, `.caf`, `.aiff`, `.mp3` or `.flac`) with a `.txt` of the same name holding what should be pasted.
- A subfolder is a category, and the results have a row for each. Useful ones: `plain`, `quiet` (spoken softly, for the boost), `fillers`, `corrections` ("Tuesday, no wait, Friday"), `dictionary` (names and words from your dictionary), `hindi`.
- A `dictionary.txt` at the top of the folder is the personal dictionary for the run, one entry per line. Without one, the dictionary is empty.

```
Evals/audio/clips/mine/
  dictionary.txt
  plain/meeting.m4a
  plain/meeting.txt
  quiet/note-1.m4a
  quiet/note-1.txt
```

QuickTime Player's New Audio Recording or Voice Memos both work. Say each clip the way you'd dictate, on the microphone you use with Sunbaba. Twenty to forty clips of a few seconds to half a minute is enough to see a difference.

To try the eval before recording, `scripts/make-sample-clips.sh` makes 13 clips with macOS's own voice in `Evals/audio/clips/samples` from [`audio/samples.tsv`](audio/samples.tsv). Synthetic speech is easier than yours, so don't use those for a baseline.

### Settings

Each option takes a comma list, and the eval runs every combination, loading each model once:

| Option | What it changes |
|---|---|
| `--speed faster,auto,accurate` | The Speed setting (default `auto`; `all` for each). |
| `--model <name>` | WhisperKit models by name instead, such as `openai_whisper-small.en`. |
| `--boost on,off` | Quiet speech boost (default `on`; `both` for each). |
| `--cleanup off,fillers,corrections` | Clean up speech: off, fillers only, or fillers and corrections with Apple's model (default `fillers`). |
| `--hints on,off` | Give the dictionary words to Whisper as hints. |
| `--near-misses on,off` | Fix near misses of dictionary words. |
| `--sound-alikes on,off` | Ask Apple's model about sound-alikes. |
| `--correction-budget <ms>` | Time allowed for Apple's model. Default: the app's, 400 ms. |
| `--transcripts` | Also print what was said, heard and pasted for each clip. |
| `--json <file>` | Save the results, for comparing later. Transcripts are only saved with `--transcripts`. |

For each setup it prints a row per clip (word error rate of what Whisper heard and of what was pasted, whether the paste was exact, boost gain, Whisper and total time), a row per category, and notes on the boost, the correction pass and the sound-alike check. With more than one setup, a comparison table comes last. The first clip is run once untimed to warm the model up.

### Questions it answers

- **Does the correction pass fit in 400 ms on this Mac?** (#39) Run with a long budget so it never gives up, and read the median, p90 and max in the correction pass note:

  ```sh
  scripts/eval.sh Evals/audio/clips/mine --cleanup corrections --correction-budget 2000
  ```

- **Does the quiet speech boost fire on normal speech?** (#39) The boost note says how many clips in each category were turned up and by how much. With `--boost both`, the comparison shows whether it helps the `quiet` clips and leaves the rest alone.
- **Which Speed is worth it?** `--speed all` puts the error rate and Whisper time of each model side by side.
- **WhisperKit or Parakeet?** (#1) Parakeet isn't in Sunbaba yet. Once it is, it can be added as a model here; until then this compares Whisper models only.

### Baseline

Before a change to transcription or cleanup, run the eval on main with `--json Evals/audio/results/main.json`, then on the branch, and compare. Note the Mac and macOS version with the numbers, since both change the times.
