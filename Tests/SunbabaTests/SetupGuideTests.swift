import Foundation
import Testing
@testable import Sunbaba

struct SetupGuideTests {
    private let defaults: UserDefaults
    private let preferences: Preferences
    private let models: ModelFolderStore

    init() {
        let suite = "SetupGuideTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        preferences = Preferences(defaults: defaults)
        models = ModelFolderStore(defaults: defaults)
    }

    private var opens: Bool {
        SetupGuide.opensAtLaunch(preferences, models: models)
    }

    @Test func aNewInstallOpensTheGuide() {
        #expect(opens)
        #expect(preferences.setupGuide == .pending)
    }

    @Test func anInstallWithAModelIsLeftAlone() {
        models.remember("/models/base", for: "base")
        #expect(!opens)
        #expect(preferences.setupGuide == .finished)
    }

    @Test func anInstallFromBeforeSpeedsIsLeftAlone() {
        defaults.set("base", forKey: ModelFolderStore.legacyVariantKey)
        defaults.set("/models/base", forKey: ModelFolderStore.legacyFolderKey)
        #expect(!opens)
    }

    @Test func anUnclosedGuideComesBackAfterARestart() {
        #expect(opens)
        // The model downloaded before the restart.
        models.remember("/models/base", for: "base")
        #expect(opens)
    }

    @Test func aClosedGuideStaysClosed() {
        preferences.setupGuide = .finished
        #expect(!opens)
    }

    @Test func stepsRunFromWelcomeToMore() {
        var steps: [SetupGuide.Step] = []
        var step: SetupGuide.Step? = .welcome
        while let current = step {
            steps.append(current)
            step = current.next
        }
        #expect(steps == [.welcome, .permissions, .shortcut, .model, .tryIt, .more])
        #expect(SetupGuide.Step.welcome.previous == nil)
        #expect(SetupGuide.Step.more.previous == .tryIt)
    }

    @Test func theTryItBoxTakesItsOwnDictation() {
        #expect(SetupGuide.takesDictation(step: .tryIt, isWindowKey: true, targetProcess: 7, ownProcess: 7))
    }

    @Test(arguments: [
        (SetupGuide.Step.model, true, pid_t(7)),
        (.tryIt, false, 7),
        (.tryIt, true, 8),
        (.tryIt, true, nil),
    ] as [(SetupGuide.Step, Bool, pid_t?)])
    func otherDictationsArePastedAsUsual(step: SetupGuide.Step, isWindowKey: Bool, target: pid_t?) {
        #expect(!SetupGuide.takesDictation(step: step, isWindowKey: isWindowKey, targetProcess: target, ownProcess: 7))
    }
}
