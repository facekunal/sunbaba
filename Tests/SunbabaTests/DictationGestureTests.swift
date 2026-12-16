import Testing
@testable import Sunbaba

struct DictationGestureTests {
    private let start = ContinuousClock.now

    private func at(_ milliseconds: Int) -> ContinuousClock.Instant {
        start + .milliseconds(milliseconds)
    }

    /// Taps once, at 0 ms, released at 100 ms.
    private func tapped() -> DictationGesture {
        var gesture = DictationGesture()
        _ = gesture.press(at: at(0))
        _ = gesture.release(at: at(100))
        return gesture
    }

    /// Double-tapped, with the second press released, so hands-free is on.
    private func handsFree() -> DictationGesture {
        var gesture = tapped()
        _ = gesture.press(at: at(250))
        _ = gesture.release(at: at(330))
        return gesture
    }

    // MARK: Hold

    @Test func holdingRecordsAndReleasingPastes() {
        var gesture = DictationGesture()
        #expect(gesture.press(at: at(0)) == [.start])
        #expect(gesture.release(at: at(2_000)) == [.stop])
        #expect(gesture.state == .idle)
        #expect(!gesture.isHandsFree)
    }

    @Test func aHoldJustLongerThanATapStillPastes() {
        var gesture = DictationGesture()
        _ = gesture.press(at: at(0))
        #expect(gesture.release(at: at(300)) == [.stop])
    }

    @Test func repeatsWhileHeldAreIgnored() {
        var gesture = DictationGesture()
        _ = gesture.press(at: at(0))
        #expect(gesture.press(at: at(50)).isEmpty)
        #expect(gesture.release(at: at(1_000)) == [.stop])
    }

    @Test func anotherKeyDuringAHoldDiscards() {
        var gesture = DictationGesture()
        _ = gesture.press(at: at(0))
        #expect(gesture.otherKeyPressed() == [.discard])
        #expect(gesture.state == .idle)
        // The next press is a new dictation.
        #expect(gesture.press(at: at(500)) == [.start])
    }

    @Test func escDoesNothingToAHold() {
        var gesture = DictationGesture()
        _ = gesture.press(at: at(0))
        #expect(gesture.cancel().isEmpty)
        #expect(gesture.release(at: at(1_000)) == [.stop])
    }

    // MARK: Tap

    @Test func aTapKeepsRecordingWhileItWaitsForASecond() {
        var gesture = DictationGesture()
        #expect(gesture.press(at: at(0)) == [.start])
        #expect(gesture.release(at: at(100)).isEmpty)
        #expect(gesture.doubleTapDeadline == at(100) + DictationGesture.doubleTapWindow)
        #expect(gesture.isBusy)
    }

    @Test func aTapOnItsOwnIsThrownAway() {
        var gesture = tapped()
        #expect(gesture.doubleTapWindowEnded() == [.discard])
        #expect(gesture.state == .idle)
        #expect(gesture.doubleTapDeadline == nil)
    }

    @Test func aPressAfterTheWindowIsANewDictation() {
        var gesture = tapped()
        // The timer hasn't come round yet.
        #expect(gesture.press(at: at(100 + 401)) == [.discard, .start])
        #expect(gesture.release(at: at(2_000)) == [.stop])
    }

    @Test func withHandsFreeOffATapPastesAsBefore() {
        var gesture = DictationGesture(isHandsFreeEnabled: false)
        _ = gesture.press(at: at(0))
        #expect(gesture.release(at: at(100)) == [.stop])
        #expect(gesture.state == .idle)
    }

    // MARK: Double-tap

    @Test func aDoubleTapStartsHandsFreeOnTheSameRecording() {
        var gesture = tapped()
        #expect(gesture.press(at: at(250)).isEmpty)
        #expect(gesture.isHandsFree)
        #expect(gesture.release(at: at(330)).isEmpty)
        #expect(gesture.isHandsFree)
        #expect(gesture.doubleTapDeadline == nil)
        #expect(gesture.doubleTapWindowEnded().isEmpty)
    }

    @Test func aSecondPressHeldLongStillStartsHandsFree() {
        var gesture = tapped()
        _ = gesture.press(at: at(250))
        #expect(gesture.release(at: at(5_000)).isEmpty)
        #expect(gesture.isHandsFree)
    }

    @Test func aSecondPressRightAtTheEndOfTheWindowCounts() {
        var gesture = tapped()
        #expect(gesture.press(at: at(100 + 400)).isEmpty)
        #expect(gesture.isHandsFree)
    }

    @Test func oneTapStopsHandsFreeAndPastes() {
        var gesture = handsFree()
        #expect(gesture.press(at: at(60_000)) == [.stop])
        #expect(!gesture.isHandsFree)
        // Its release starts nothing.
        #expect(gesture.release(at: at(60_100)).isEmpty)
        #expect(gesture.state == .idle)
        #expect(gesture.press(at: at(61_000)) == [.start])
    }

    @Test func anotherKeyDuringTheSecondPressLeavesHandsFreeOn() {
        var gesture = tapped()
        _ = gesture.press(at: at(250))
        #expect(gesture.otherKeyPressed().isEmpty)
        #expect(gesture.state == .handsFree(keyDown: false))
        #expect(gesture.press(at: at(10_000)) == [.stop])
    }

    // MARK: Cancel and limit

    @Test func escCancelsHandsFree() {
        var gesture = handsFree()
        #expect(gesture.cancel() == [.discard])
        #expect(gesture.state == .idle)
    }

    @Test func escWithTheKeyStillDownIgnoresItsRelease() {
        var gesture = tapped()
        _ = gesture.press(at: at(250))
        #expect(gesture.cancel() == [.discard])
        #expect(gesture.release(at: at(400)).isEmpty)
        #expect(gesture.state == .idle)
    }

    @Test func cancelDropsATapWaitingForASecond() {
        var gesture = tapped()
        #expect(gesture.cancel() == [.discard])
        #expect(gesture.doubleTapWindowEnded().isEmpty)
    }

    @Test func theLimitStopsHandsFreeAndPastes() {
        var gesture = handsFree()
        #expect(gesture.reachedLimit() == [.stop])
        #expect(gesture.state == .idle)
    }

    @Test func theLimitDoesNothingToAHold() {
        var gesture = DictationGesture()
        _ = gesture.press(at: at(0))
        #expect(gesture.reachedLimit().isEmpty)
    }

    @Test(arguments: [false, true])
    func resetThrowsAwayWhateverIsRecording(handsFreeOn: Bool) {
        var gesture = handsFreeOn ? handsFree() : tapped()
        #expect(gesture.reset() == [.discard])
        #expect(gesture.state == .idle)
        var idle = DictationGesture()
        #expect(idle.reset().isEmpty)
    }
}
