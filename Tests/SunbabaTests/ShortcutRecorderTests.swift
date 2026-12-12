import Carbon.HIToolbox
import Testing
@testable import Sunbaba

struct ShortcutRecorderTests {
    /// NSEvent.ModifierFlags raw values.
    private let function: UInt = 0x80_0000
    private let shift: UInt = 1 << 17
    private let control: UInt = 1 << 18
    private let option: UInt = 1 << 19
    private let command: UInt = 1 << 20

    @Test func fnPressedAndReleasedAloneIsRecorded() {
        var recorder = ShortcutRecorder()
        #expect(recorder.flagsChanged(keyCode: UInt16(kVK_Function), flags: function) == nil)
        #expect(recorder.flagsChanged(keyCode: UInt16(kVK_Function), flags: 0) == .captured(.fn))
    }

    @Test func rightCommandAloneIsRecorded() {
        var recorder = ShortcutRecorder()
        let key = UInt16(kVK_RightCommand)
        _ = recorder.flagsChanged(keyCode: key, flags: command | 0x10)
        #expect(recorder.flagsChanged(keyCode: key, flags: 0) == .captured(Shortcut(.rightCommand)))
    }

    @Test func leftCommandAloneIsNotRecorded() {
        var recorder = ShortcutRecorder()
        let key = UInt16(kVK_Command)
        #expect(recorder.flagsChanged(keyCode: key, flags: command | 0x08) == nil)
        #expect(recorder.flagsChanged(keyCode: key, flags: 0) == nil)
    }

    @Test func combinationIsRecordedWithItsName() {
        var recorder = ShortcutRecorder()
        _ = recorder.flagsChanged(keyCode: UInt16(kVK_Control), flags: control)
        let outcome = recorder.keyDown(keyCode: UInt16(kVK_Space), flags: control | option, characters: " ")
        #expect(outcome == .captured(.controlOptionSpace))
        if case .captured(let shortcut) = outcome {
            #expect(shortcut.displayName == "⌃⌥Space")
        }
    }

    @Test func letterCombinationIsNamedWithItsCapital() {
        var recorder = ShortcutRecorder()
        let outcome = recorder.keyDown(keyCode: UInt16(kVK_ANSI_D), flags: command | shift, characters: "d")
        guard case .captured(let shortcut) = outcome else {
            Issue.record("Expected a shortcut, got \(String(describing: outcome))")
            return
        }
        #expect(shortcut.displayName == "⇧⌘D")
        #expect(shortcut.modifiers == UInt32(cmdKey | shiftKey))
    }

    @Test func modifierHeldWithAKeyRecordsTheCombinationNotTheModifier() {
        var recorder = ShortcutRecorder()
        let key = UInt16(kVK_RightCommand)
        _ = recorder.flagsChanged(keyCode: key, flags: command | 0x10)
        #expect(recorder.keyDown(keyCode: UInt16(kVK_ANSI_K), flags: command, characters: "k") != nil)
        #expect(recorder.flagsChanged(keyCode: key, flags: 0) == nil)
    }

    @Test func plainKeyIsRejected() {
        var recorder = ShortcutRecorder()
        #expect(recorder.keyDown(keyCode: UInt16(kVK_ANSI_A), flags: 0, characters: "a") == .rejected)
    }

    @Test func optionOrShiftAloneWithAKeyIsRejected() {
        var recorder = ShortcutRecorder()
        #expect(recorder.keyDown(keyCode: UInt16(kVK_ANSI_A), flags: option, characters: "å") == .rejected)
        #expect(recorder.keyDown(keyCode: UInt16(kVK_ANSI_A), flags: shift, characters: "A") == .rejected)
    }

    @Test func fnWithAnArrowIsRejected() {
        var recorder = ShortcutRecorder()
        _ = recorder.flagsChanged(keyCode: UInt16(kVK_Function), flags: function)
        #expect(recorder.keyDown(keyCode: UInt16(kVK_LeftArrow), flags: function, characters: nil) == .rejected)
        #expect(recorder.flagsChanged(keyCode: UInt16(kVK_Function), flags: 0) == nil)
    }

    @Test func escapeCancels() {
        var recorder = ShortcutRecorder()
        #expect(recorder.keyDown(keyCode: UInt16(kVK_Escape), flags: 0, characters: "\u{1b}") == .cancelled)
    }

    @Test func secondModifierMakesItACombination() {
        var recorder = ShortcutRecorder()
        _ = recorder.flagsChanged(keyCode: UInt16(kVK_Function), flags: function)
        _ = recorder.flagsChanged(keyCode: UInt16(kVK_RightShift), flags: function | shift | 0x04)
        #expect(recorder.flagsChanged(keyCode: UInt16(kVK_RightShift), flags: function) == nil)
        #expect(recorder.flagsChanged(keyCode: UInt16(kVK_Function), flags: 0) == nil)
    }

    @Test func modifierMaskConversion() {
        #expect(ShortcutRecorder.carbonModifiers(flags: command | control) == UInt32(cmdKey | controlKey))
        #expect(ShortcutRecorder.carbonModifiers(flags: function) == 0)
    }
}
