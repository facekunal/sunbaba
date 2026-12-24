#!/usr/bin/env bash
# Builds a release zip of Sunbaba.app and prints its sha256 plus the exact
# next steps for publishing it. Run this on a Mac; it does not upload or
# push anything by itself.
#
# Usage: scripts/release.sh
# Optional: SUNBABA_TAP_DIR=/path/to/homebrew-sunbaba scripts/release.sh
#   also updates version + sha256 in $SUNBABA_TAP_DIR/Casks/sunbaba.rb
#   in place (no commit or push; review and push it yourself).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
if [[ -z "$VERSION" ]]; then
  echo "Could not read CFBundleShortVersionString from Resources/Info.plist" >&2
  exit 1
fi

scripts/build-app.sh release

APP="build/Sunbaba.app"
ZIP="build/Sunbaba-${VERSION}.zip"
if [[ ! -d "$APP" ]]; then
  echo "Expected $APP after build, but it does not exist" >&2
  exit 1
fi

rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

SHA256="$(shasum -a 256 "$ZIP" | awk '{print $1}')"

echo
echo "Built $ZIP"
echo "Version: $VERSION"
echo "sha256:  $SHA256"

if [[ -n "${SUNBABA_TAP_DIR:-}" ]]; then
  CASK="${SUNBABA_TAP_DIR}/Casks/sunbaba.rb"
  if [[ ! -f "$CASK" ]]; then
    echo "SUNBABA_TAP_DIR is set but $CASK does not exist" >&2
    exit 1
  fi
  # macOS (BSD) sed in-place edit; only the version and sha256 lines.
  sed -i '' -E "s/^([[:space:]]*version )\"[^\"]*\"/\1\"${VERSION}\"/" "$CASK"
  sed -i '' -E "s/^([[:space:]]*sha256 )\"[^\"]*\"/\1\"${SHA256}\"/" "$CASK"
  echo "Updated version and sha256 in $CASK (not committed or pushed)."
fi

cat <<EOF

Next steps:
  1. Publish the GitHub Release (creates tag v${VERSION} if it does not exist):
       gh release create v${VERSION} "${ZIP}" --title "Sunbaba ${VERSION}" --notes "Sunbaba ${VERSION} (unsigned/ad-hoc; see README for install notes)."
  2. Update the Homebrew tap cask (Casks/sunbaba.rb in facekunal/homebrew-sunbaba):
       version "${VERSION}"
       sha256 "${SHA256}"
     (Or rerun with SUNBABA_TAP_DIR=/path/to/homebrew-sunbaba to edit it in place,
      then review, commit and push the tap yourself.)
  3. Test the install:
       brew install --cask facekunal/sunbaba/sunbaba
EOF
