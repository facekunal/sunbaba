# Recovering a dictation that fails to paste (#66)

**Why:** Sunbaba sends ⌘V blind and restores the clipboard 0.6 s later, so text can vanish.

**Goals:** a recovery popup (text, Copy, close, ~10 s, paused on hover, never takes focus) when there is clearly
no text field or the front app changed after release/stop; a configurable "Paste last dictation" shortcut
(default ⌃⌥V) that works with History off.
**Non-goals:** detecting the wrong field or an accidental delete (the shortcut covers these).
**Constraints:** dictated text is never logged; a held dictation never touches the clipboard until Copy.

**Approaches to field detection**
1. Paste only when a field is positively editable: popup appears in every app that hides its fields. Rejected.
2. Popup only when confident there is no field, else paste as today. **Chosen** (approved).
3. Also check whether Edit > Paste is enabled: we assume (not measured) Electron apps leave it enabled. Rejected.

**Probe (2026-12-23, focused element per running app):** Brave, Chrome, iTerm2: AXTextArea, value settable.
VS Code and Finder: AXGroup, not settable, with a selected-text range, so the range proves nothing and AXGroup
is ambiguous. Telegram: no focused element although it has text fields, so "no element" is not proof.

**Rule, in order:** unknown if keyboard focus is in another app than the front one (Spotlight and similar
panels). Not editable if the role is a plain control (button, checkbox, radio, pop-up, menu button, slider),
even when its value is settable. Editable if the role is a text role or the value is settable. Not editable if
the app is Finder (including when Finder reports no focused element). Everything else (AXGroup, AXWebArea, AXWindow, image, no element, AX error) is unknown and
pastes. So in practice the no-field popup covers Finder and focused controls only.

**Behaviour**
- Target app = front app at release (hold) or stop (hands-free). Switching while talking hands-free still
  pastes with "Pasted in X". History records the target app.
- "Paste last dictation" skips the app-changed check, waits for its modifiers to be released, and closes the popup.
  Nothing to paste / still transcribing show in the pill.
- A new dictation leaves the popup above the pill with its countdown paused; a newer failure replaces its text.
- The popup shows even with the on-screen indicator off. A lone line break gets no popup.
- Accessibility off: "Copied. Press ⌘V", as today.
