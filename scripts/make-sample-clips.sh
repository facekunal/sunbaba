#!/usr/bin/env bash
# Makes the sample clips in Evals/audio/samples.tsv with macOS's own voice,
# so the audio eval can be tried before recording real clips.
# Usage: scripts/make-sample-clips.sh [folder]   (default Evals/audio/clips/samples)
#
# They're synthetic speech: good for checking the eval runs and for the
# boost and dictionary columns, not for a baseline. Record your own for that.
set -euo pipefail

cd "$(dirname "$0")/.."
OUT="${1:-Evals/audio/clips/samples}"
mkdir -p "$OUT"
cp Evals/text/dictionary.txt "$OUT/dictionary.txt"

count=0
while IFS=$'\t' read -r category name volume spoken expected; do
    [[ -z "$category" || "$category" == \#* || "$category" == category ]] && continue
    mkdir -p "$OUT/$category"
    # say's own volume command makes the quiet ones; 1 is full volume.
    say -o "$OUT/$category/$name.wav" --file-format=WAVE --data-format=LEI16@16000 \
        "[[volm $volume]] $spoken"
    # %b turns a written \n into a line break.
    printf '%b\n' "$expected" > "$OUT/$category/$name.txt"
    count=$((count + 1))
done < Evals/audio/samples.tsv
echo "Made $count clips in $OUT. Run: scripts/eval.sh $OUT"
