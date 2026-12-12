import Carbon.HIToolbox
import Testing
@testable import Sunbaba

struct HoldTrackerTests {
    private let fnKey = UInt16(kVK_Function)
    /// NSEvent.ModifierFlags.function
    private let fnDown: UInt = 0x80_0000

    @Test func holdingAndReleasingFn() {
        var tracker = HoldTracker(key: .fn)
        #expect(tracker.flagsChanged(keyCode: fnKey, flags: fnDown) == .press)
        #expect(tracker.isHeld)
        #expect(tracker.flagsChanged(keyCode: fnKey, flags: 0) == .release)
        #expect(!tracker.isHeld)
    }

    @Test func fnFlagOnAnotherKeysEventIsIgnored() {
        var tracker = HoldTracker(key: .fn)
        #expect(tracker.flagsChanged(keyCode: UInt16(kVK_Shift), flags: fnDown) == nil)
    }

    @Test func repeatedDownIsIgnored() {
        var tracker = HoldTracker(key: .fn)
        _ = tracker.flagsChanged(keyCode: fnKey, flags: fnDown)
        #expect(tracker.flagsChanged(keyCode: fnKey, flags: fnDown) == nil)
    }

    @Test func anotherKeyDiscardsAndTheReleaseThenDoesNothing() {
        var tracker = HoldTracker(key: .fn)
        _ = tracker.flagsChanged(keyCode: fnKey, flags: fnDown)
        #expect(tracker.keyDown() == .discard)
        #expect(tracker.keyDown() == nil)
        #expect(tracker.isHeld)
        #expect(tracker.flagsChanged(keyCode: fnKey, flags: 0) == nil)
        #expect(tracker.flagsChanged(keyCode: fnKey, flags: fnDown) == .press)
    }

    @Test func typingWithoutTheShortcutHeldDoesNothing() {
        var tracker = HoldTracker(key: .fn)
        #expect(tracker.keyDown() == nil)
    }

    @Test func rightCommandIsReleasedWhileLeftCommandStaysDown() {
        var tracker = HoldTracker(key: .rightCommand)
        let key = UInt16(kVK_RightCommand)
        // .command, plus the device bits for the left (0x08) and right (0x10) keys.
        #expect(tracker.flagsChanged(keyCode: key, flags: 0x10_0000 | 0x08 | 0x10) == .press)
        #expect(tracker.flagsChanged(keyCode: key, flags: 0x10_0000 | 0x08) == .release)
    }
}
