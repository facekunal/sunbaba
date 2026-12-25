import ApplicationServices
import Foundation

// Redoing the last dictation with the More accurate model.

/// The audio of the most recent dictation, with what's needed to redo it.
/// Held in memory only: it's never written to disk, and it goes when the
/// next dictation replaces it, the setting is turned off or Sunbaba quits.
struct LastAudio {
    struct Kept {
        /// The dictation's number, to tell it from later ones.
        let number: Int
        let audio: CapturedAudio
        /// The settings it was dictated with, for its app.
        let settings: DictationSettings
        /// The app it was meant for.
        let target: PasteTarget?
        /// The History entry and text it turned into, if it did.
        var entryID: UUID?
        var text: String?
        /// Where the text was pasted, if that could be read.
        var anchor: PasteAnchor?
    }

    private(set) var kept: Kept?

    /// Off drops the audio and keeps no more.
    var isEnabled = true {
        didSet { if !isEnabled { kept = nil } }
    }

    /// Replaces the kept audio. A clip too short to be speech (an accidental
    /// tap) leaves the earlier one.
    mutating func keep(_ audio: CapturedAudio, number: Int, settings: DictationSettings, target: PasteTarget?) {
        guard isEnabled, audio.duration >= Transcriber.minimumDuration else { return }
        kept = Kept(number: number, audio: audio, settings: settings, target: target)
    }

    /// Whether the audio held is still the one from this dictation.
    func holds(_ number: Int) -> Bool {
        kept?.number == number
    }

    /// The text dictation `number` turned into. Ignored for an older one.
    mutating func produced(number: Int, id: UUID, text: String) {
        guard holds(number) else { return }
        kept?.entryID = id
        kept?.text = text
    }

    /// Where that text now is in the app.
    mutating func anchored(number: Int, at anchor: PasteAnchor?) {
        guard holds(number) else { return }
        kept?.anchor = anchor
    }

    /// A voice edit pasted something, possibly over the dictated text, so a
    /// later redo shows its text to copy instead of replacing anything. The
    /// audio and History entry stay the dictation's.
    mutating func editPasted() {
        kept?.anchor = nil
    }

    /// Forgets the audio, or does nothing if `number` isn't the one held.
    mutating func drop(number: Int? = nil) {
        if let number, !holds(number) { return }
        kept = nil
    }

    /// The History entry the audio belongs to.
    var redoableID: UUID? { kept?.entryID }
}

/// Whether a redo can start, and with which model. The Speed setting plays
/// no part: a redo always uses the More accurate model.
enum RedoAvailability: Equatable {
    case turnedOff
    case nothingKept
    /// A dictation, or a model load, is still going on.
    case busy
    /// This Mac has no model more accurate than Auto's.
    case noModel
    case needsDownload(String)
    case ready(String)

    static func check(
        isEnabled: Bool,
        hasAudio: Bool,
        isBusy: Bool,
        isEditing: Bool = false,
        variants: [Speed: String],
        isDownloaded: (String) -> Bool
    ) -> RedoAvailability {
        guard isEnabled else { return .turnedOff }
        guard hasAudio else { return .nothingKept }
        guard !isBusy, !isEditing else { return .busy }
        guard let variant = variants[.moreAccurate] else { return .noModel }
        return isDownloaded(variant) ? .ready(variant) : .needsDownload(variant)
    }
}

/// Text pasted into a field, by position. Offsets are UTF-16, as
/// Accessibility counts them.
struct PastedRange: Equatable {
    let location: Int
    let text: String

    var range: NSRange {
        NSRange(location: location, length: (text as NSString).length)
    }

    /// Whether the field still has this text there, with the cursor right
    /// after it and nothing selected.
    func isUntouched(value: String, selection: NSRange) -> Bool {
        let range = range
        let value = value as NSString
        guard location >= 0, range.length > 0, NSMaxRange(range) <= value.length,
              selection.length == 0, selection.location == NSMaxRange(range)
        else { return false }
        return value.substring(with: range) == text
    }
}

/// The field a dictation was pasted into, and where. A redo replaces the
/// text only if it can see that it's still there.
///
/// The field's text is read to check that, compared, and thrown away: it's
/// never kept or logged.
struct PasteAnchor {
    let element: AXUIElement
    let processID: pid_t
    let pasted: PastedRange

    /// Called right before Command-V: the text will start where the cursor,
    /// or the selection it replaces, starts now. Nil if the app doesn't say.
    static func capture(processID: pid_t, text: String) -> PasteAnchor? {
        guard let element = focusedElement(of: processID), let selection = selection(of: element) else { return nil }
        return PasteAnchor(element: element, processID: processID, pasted: PastedRange(location: selection.location, text: text))
    }

    /// The same place, holding `text` instead.
    func replaced(with text: String) -> PasteAnchor {
        PasteAnchor(element: element, processID: processID, pasted: PastedRange(location: pasted.location, text: text))
    }

    /// Selects the pasted text, so that pasting replaces it. False, with the
    /// cursor left where it was, if the field or cursor has changed or the
    /// app won't take the selection.
    func select() -> Bool {
        guard let focused = Self.focusedElement(of: processID), CFEqual(focused, element),
              let value = Self.string(of: element, kAXValueAttribute),
              let cursor = Self.selection(of: element),
              pasted.isUntouched(value: value, selection: cursor)
        else { return false }
        // Some apps say they set the selection and don't, so read it back.
        if Self.setSelection(pasted.range, of: element),
           Self.selection(of: element) == pasted.range,
           Self.string(of: element, kAXSelectedTextAttribute) == pasted.text {
            return true
        }
        _ = Self.setSelection(cursor, of: element)
        return false
    }

    // MARK: - Accessibility

    private static let timeout: Float = 0.25

    private static func focusedElement(of processID: pid_t) -> AXUIElement? {
        let application = AXUIElementCreateApplication(processID)
        AXUIElementSetMessagingTimeout(application, timeout)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, timeout)
        return element
    }

    private static func string(of element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func selection(of element: AXUIElement) -> NSRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
        return NSRange(location: range.location, length: range.length)
    }

    private static func setSelection(_ selection: NSRange, of element: AXUIElement) -> Bool {
        var range = CFRange(location: selection.location, length: selection.length)
        guard let value = AXValueCreate(.cfRange, &range) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) == .success
    }
}

extension UncountedDictation {
    /// Moves a dictation still waiting to be counted over to its redone
    /// text, so the two count as one. Nil if `old` was already counted.
    mutating func redone(_ old: UUID, as new: UUID, text: String) -> HeldDictation? {
        guard let waiting = waiting(old) else { return nil }
        let redone = HeldDictation(id: new, text: text, seconds: waiting.seconds)
        hold(redone)
        return redone
    }
}
