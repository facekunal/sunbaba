# Evals

Ways to measure whether a change makes dictation better or worse, from issue #43.

## Text eval

Checks the text steps that run after Whisper: fillers and restarts, spoken punctuation, and the personal dictionary. It needs no audio and no Mac-only frameworks, so it runs with the other tests:

```sh
scripts/test.sh --filter TextEvalTests
```

It prints a table like this (and `scripts/test.sh` on its own prints it among the other tests):

```
Text eval: 80 of 86 cases right (93%)
  category     cases  right   rate  known gaps
  fillers         14     14   100%  0
  restarts        11      9    82%  2
  ...
Known gaps still open:
  line 31 (restarts): repeated phrases of two or more words aren't collapsed
```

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

The correction pass (Apple's model) and Fix near misses (macOS's spelling dictionary) aren't part of this eval, because their answers depend on the Mac, so they belong in the audio eval.
