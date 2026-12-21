# Releasing Sunbaba

Sunbaba is distributed two ways, both from the same zip:

- **Homebrew cask** (recommended): `brew install --cask facekunal/sunbaba/sunbaba`
  The cask lives in the tap repo
  [facekunal/homebrew-sunbaba](https://github.com/facekunal/homebrew-sunbaba)
  (`Casks/sunbaba.rb`) and points at the GitHub Release zip in this repo.
- **Direct download**: the zip attached to the GitHub Release.

Sunbaba is unsigned (ad-hoc) for now — no Apple Developer account yet, so it
cannot be notarized. The cask clears the quarantine attribute on install; for
a direct zip download, use right-click → Open (or `xattr -cr Sunbaba.app`) if
Gatekeeper blocks the first launch. Because the app is ad-hoc signed, macOS
may ask you to re-grant Microphone and Accessibility permissions after an
update.

## Cutting a new release

Run this on a Mac with `gh` installed and authenticated
(`brew install gh && gh auth login`). You need local clones of both repos,
e.g. `~/sunbaba` and `~/homebrew-sunbaba`.

### 1. Bump the version

Edit `CFBundleShortVersionString` in `Resources/Info.plist`
(e.g. `0.1.0` → `0.2.0`), commit, and push to `main`. That file is the single
source of truth for the version; everything below reads it.

### 2. Build the release zip and update the cask

```bash
cd ~/sunbaba
git checkout main && git pull
SUNBABA_TAP_DIR=~/homebrew-sunbaba scripts/release.sh
```

This builds `build/Sunbaba-<version>.zip`, prints its sha256, and updates
`version` + `sha256` in `~/homebrew-sunbaba/Casks/sunbaba.rb` in place
(without committing or pushing). It also prints the exact commands for the
next two steps.

### 3. Publish the GitHub Release

```bash
gh release create v<version> build/Sunbaba-<version>.zip \
  --title "Sunbaba <version>" \
  --notes "Sunbaba <version> (unsigned/ad-hoc; see README for install notes)."
```

This creates the `v<version>` tag if it does not exist yet.

### 4. Push the tap update

```bash
cd ~/homebrew-sunbaba
git commit -am "sunbaba <version>"
git push
```

**Order matters:** publish the GitHub Release (step 3) *before* pushing the
tap (step 4). If the tap goes first, `brew install` points at a zip that
doesn't exist yet and fails.

### 5. Test the install

```bash
brew update
brew install --cask facekunal/sunbaba/sunbaba   # first install
# or, if already installed:
brew upgrade --cask sunbaba
```

Launch Sunbaba and grant Microphone + Accessibility if macOS asks again.

## Notes

- Never hand-edit the cask's `sha256` to a guessed value. If a release isn't
  published yet, leave the placeholder in place so installs fail checksum
  verification instead of downloading something unverified.
- `scripts/release.sh` never uploads, commits, or pushes anything by itself;
  steps 3 and 4 are always manual.
- If you later get an Apple Developer account, sign + notarize in
  `scripts/build-app.sh`, then remove the quarantine-clearing `postflight`
  from the cask and the unsigned notes from the README and this file.
