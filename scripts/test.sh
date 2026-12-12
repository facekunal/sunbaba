#!/usr/bin/env bash
# Runs the tests. Needs Swift 6 (Xcode 16 or its command line tools).
# Usage: scripts/test.sh [swift test arguments]
set -euo pipefail

cd "$(dirname "$0")/.."

# With only the Command Line Tools, Swift Testing isn't on the default
# search paths, so point the compiler and the test runner at it. Its
# Foundation add-on ships without a module there, so turn that off too.
DEVELOPER="$(xcode-select -p)"
if [[ "$DEVELOPER" == *CommandLineTools* ]]; then
    FRAMEWORKS="$DEVELOPER/Library/Developer/Frameworks"
    exec swift test \
        -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays \
        -Xswiftc -F -Xswiftc "$FRAMEWORKS" \
        -Xlinker -F -Xlinker "$FRAMEWORKS" \
        -Xlinker -rpath -Xlinker "$FRAMEWORKS" \
        -Xlinker -rpath -Xlinker "$DEVELOPER/Library/Developer/usr/lib" \
        "$@"
fi
exec swift test "$@"
