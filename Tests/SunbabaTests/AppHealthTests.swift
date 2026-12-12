import Testing
@testable import Sunbaba

struct AppHealthTests {
    private let ready = AppHealth(hasModel: true)

    @Test func allWellShowsNoDotAndNoIcon() {
        #expect(!ready.showsDot)
        #expect(ready.openItemIcon == nil)
        #expect(ready.headline == .ready)
    }

    @Test func downloadShowsDotAndDownloadIcon() {
        var health = ready
        health.isDownloading = true
        #expect(health.showsDot)
        #expect(health.openItemIcon == .download)
        // A speed change downloads while the old model still works.
        #expect(health.headline == .ready)
    }

    @Test(arguments: [\AppHealth.microphoneMissing, \.accessibilityMissing, \.modelFailed, \.shortcutFailed])
    func anythingNeedingAttentionShowsDotAndWarning(problem: WritableKeyPath<AppHealth, Bool>) {
        var health = ready
        health[keyPath: problem] = true
        #expect(health.showsDot)
        #expect(health.openItemIcon == .warning)
        if case .attention = health.headline {} else {
            Issue.record("Expected an attention headline, got \(health.headline)")
        }
    }

    @Test func warningWinsOverDownload() {
        var health = ready
        health.isDownloading = true
        health.accessibilityMissing = true
        #expect(health.openItemIcon == .warning)
    }

    @Test func firstDownloadShowsProgressInTheHeadline() {
        let health = AppHealth(isDownloading: true, downloadPercent: 62)
        #expect(health.headline == .preparing("Downloading speech model… 62%"))
    }

    @Test func loadingBeforeAnyModelIsPreparing() {
        #expect(AppHealth().headline == .preparing("Loading speech model…"))
        #expect(!AppHealth().showsDot)
    }

    @Test func microphoneComesFirst() {
        let health = AppHealth(microphoneMissing: true, modelFailed: true)
        #expect(health.headline == .attention("Microphone access is off"))
    }

    @Test func failedFirstLoadSaysTheModelIsNotReady() {
        #expect(AppHealth(modelFailed: true).headline == .attention("Speech model isn't ready"))
    }

    @Test func failedSpeedChangeKeepsWorkingButNeedsAttention() {
        let health = AppHealth(modelFailed: true, hasModel: true)
        #expect(health.headline == .attention("Couldn't change speed"))
        #expect(health.showsDot)
    }
}
