import Testing
@testable import Sunbaba

struct PillStateTests {
    @Test func nothingGoingOnHidesThePill() {
        #expect(PillState.current(isListening: false, pendingTranscriptions: 0, result: nil) == nil)
    }

    @Test func listeningShowsWhileTheMicrophoneIsOpen() {
        #expect(PillState.current(isListening: true, pendingTranscriptions: 0, result: nil) == .listening)
    }

    @Test func listeningWinsOverAnEarlierDictationStillTranscribing() {
        #expect(PillState.current(isListening: true, pendingTranscriptions: 2, result: nil) == .listening)
    }

    @Test func transcribingShowsWhileAnyDictationIsInFlight() {
        #expect(PillState.current(isListening: false, pendingTranscriptions: 1, result: nil) == .transcribing)
    }

    @Test func transcribingWinsOverTheResultOfAnEarlierDictation() {
        #expect(PillState.current(isListening: false, pendingTranscriptions: 1, result: .done) == .transcribing)
        #expect(PillState.current(isListening: false, pendingTranscriptions: 1, result: .problem(.copiedOnly)) == .transcribing)
    }

    @Test func listeningWinsOverAProblem() {
        #expect(PillState.current(isListening: true, pendingTranscriptions: 0, result: .problem(.modelNotReady)) == .listening)
    }

    @Test func doneShowsOnceNothingElseIsGoingOn() {
        #expect(PillState.current(isListening: false, pendingTranscriptions: 0, result: .done) == .done)
    }

    @Test(arguments: [
        PillProblem.copiedOnly, .microphoneOff, .microphoneFailed,
        .modelDownloading, .modelNotReady, .transcriptionFailed,
    ])
    func problemShowsOnceNothingElseIsGoingOn(problem: PillProblem) {
        let state = PillState.current(isListening: false, pendingTranscriptions: 0, result: .problem(problem))
        #expect(state == .problem(problem))
        #expect(state?.text == problem.text)
    }

    @Test func copiedOnlyTellsTheUserToPaste() {
        #expect(PillProblem.copiedOnly.text == "Copied. Press ⌘V")
    }

    @Test func listeningShowsBarsAndNoWords() {
        #expect(PillState.listening.text == nil)
    }

    @Test func handsFreeShowsHowToStopAndTheTime() {
        let status = HandsFreeStatus(keyName: "fn", elapsedSeconds: 65)
        let state = PillState.current(isListening: true, pendingTranscriptions: 1, result: .done, handsFree: status)
        #expect(state == .handsFree(status))
        #expect(state?.text == "Tap fn to stop · 1:05")
        #expect(state?.showsVoiceLevel == true)
    }

    @Test func handsFreeWarnsInTheLastMinute() {
        let before = HandsFreeStatus(keyName: "fn", elapsedSeconds: 539)
        #expect(!before.isNearLimit)
        let warning = HandsFreeStatus(keyName: "fn", elapsedSeconds: 540)
        #expect(warning.isNearLimit)
        #expect(warning.text == "Pastes at 10:00 · 9:00")
    }

    @Test func handsFreeOnlyShowsWhileTheMicrophoneIsOpen() {
        let status = HandsFreeStatus(keyName: "fn", elapsedSeconds: 3)
        #expect(PillState.current(isListening: false, pendingTranscriptions: 1, result: nil, handsFree: status) == .transcribing)
    }

    @Test func pastedIntoAnotherAppNamesIt() {
        let state = PillState.current(isListening: false, pendingTranscriptions: 0, result: .pastedInto("Notes"))
        #expect(state == .pastedInto("Notes"))
        #expect(state?.text == "Pasted in Notes")
        #expect(PillResult.pastedInto("Notes").duration > PillResult.done.duration)
    }

    @Test func clockPadsSeconds() {
        #expect(HandsFreeStatus.clock(0) == "0:00")
        #expect(HandsFreeStatus.clock(9) == "0:09")
        #expect(HandsFreeStatus.clock(600) == "10:00")
    }

    @Test func aProblemStaysUpLongerThanDone() {
        #expect(PillResult.problem(.microphoneOff).duration > PillResult.done.duration)
        #expect(PillResult.done.duration < .seconds(1))
    }
}

struct VoiceLevelTests {
    @Test func silenceIsZero() {
        #expect(VoiceLevel.normalized(rms: 0) == 0)
        #expect(VoiceLevel.normalized(rms: 0.001) == 0) // -60 dB
    }

    @Test func fullScaleIsOne() {
        #expect(VoiceLevel.normalized(rms: 1) == 1)
        #expect(VoiceLevel.normalized(rms: 2) == 1)
    }

    @Test func louderIsHigher() {
        #expect(VoiceLevel.normalized(rms: 0.1) > VoiceLevel.normalized(rms: 0.01))
    }

    @Test func notANumberIsZero() {
        #expect(VoiceLevel.normalized(rms: .nan) == 0)
    }

    @Test func rootMeanSquareOfASteadySignal() {
        let samples: [Float] = [0.5, -0.5, 0.5, -0.5]
        let rms = samples.withUnsafeBufferPointer(VoiceLevel.rms)
        #expect(abs(rms - 0.5) < 0.0001)
    }

    @Test func barsNeverVanishAndPeakInTheMiddle() {
        let quiet = VoiceLevel.barHeights(level: 0)
        #expect(quiet.allSatisfy { $0 == VoiceLevel.minimumBarHeight })
        let loud = VoiceLevel.barHeights(level: 1)
        #expect(loud.max() == loud[loud.count / 2])
        #expect(loud.allSatisfy { $0 <= 1 })
    }
}
