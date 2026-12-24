# Recover failed dictations Implementation Plan

**Goal:** #66. **Spec:** docs/superpowers/specs/2026-12-23-recover-dictation-design.md
**Execution:** native, in this session. Test with scripts/test.sh.

**Review Focus:** app switched after release (no clipboard write); apps that hide their fields (must still
paste); notes database unavailable (paste-last still works); paste-last pressed twice quickly (clipboard
survives); three shortcuts colliding.

### Task 1: decide whether to paste
- `PasteCheck.swift`: `FocusedField{editable,notEditable,unknown}.classify(role:isValueSettable:bundleID:)`,
  `PasteHold{appChanged(from:to:),noTextField}`, `PasteHold.reason(target:front:field:)`; `FocusedFieldReader` (AX, 0.25 s timeout).
- `TextInserter.insert(_:into:onSent:)` returns `.held(PasteHold)` before touching the clipboard; `isBusy`.
- Test: `PasteCheckTests.swift`.

### Task 2: popup
- `RecoveryPanel.swift`: non-activating, non-key panel above the pill; `RecoveryCountdown` (10 s, pause, reset on hover exit).
- AppDelegate: capture target at release, show popup on `.held`, History gets the target app.
- Test: `RecoveryCountdownTests`.

### Task 3: paste-last shortcut
- `DictationKeeper.remember(_:)`, `lastDictation(in: NotesStore?, keepsHistory:)`.
- `Shortcut.controlOptionV`, `canAct(besides:)`, `ShortcutStore.pasteLast()`, three-way clash rules in ShortcutController.
- Settings row and clash messages; README.
- Tests: `HistoryTests` additions.
