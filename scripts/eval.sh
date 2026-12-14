#!/usr/bin/env bash
# Runs the audio eval on a folder of recorded clips. Needs a Mac.
# Usage: scripts/eval.sh <folder> [options]; scripts/eval.sh --help lists them.
set -euo pipefail

cd "$(dirname "$0")/.."

# A release build, so Whisper's times match the app's. The app binary
# runs the eval when its first argument is "eval".
swift build -c release --product Sunbaba >&2
exec "$(swift build -c release --show-bin-path)/Sunbaba" eval "$@"
