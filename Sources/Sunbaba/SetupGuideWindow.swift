import AppKit
import SwiftUI

/// Where the guide is, and what its try-it box holds.
@MainActor
final class SetupGuideModel: ObservableObject {
    enum TryResult: Equatable {
        case worked
        case nothingHeard
        case problem(String)
    }

    @Published var step = SetupGuide.Step.welcome
    @Published var tryText = ""
    @Published var tryResult: TryResult?

    func restart() {
        step = .welcome
        tryText = ""
        tryResult = nil
    }
}

/// The first-run guide's window. It shows the same `SettingsModel` as the
/// Sunbaba window, so its buttons do what that window's do.
@MainActor
final class SetupGuideWindowController: NSObject, NSWindowDelegate {
    private let settings: SettingsModel
    private let guide = SetupGuideModel()
    private var window: NSWindow?
    private var pollTimer: Timer?

    var onBecomeKey: (() -> Void)?
    /// About once a second while the guide is open.
    var onPoll: (() -> Void)?
    var onStepChange: (() -> Void)?
    /// Closed, whether it was finished or skipped.
    var onClose: (() -> Void)?
    var onOpenWindow: (() -> Void)?

    init(settings: SettingsModel) {
        self.settings = settings
        super.init()
    }

    func show() {
        if window?.isVisible != true, window?.isMiniaturized != true {
            guide.restart()
        }
        let window = self.window ?? makeWindow()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        startPolling()
    }

    /// Whether a dictation meant for `target` goes into the try-it box.
    func takesDictation(for target: PasteTarget?) -> Bool {
        SetupGuide.takesDictation(
            step: guide.step,
            isWindowKey: window?.isKeyWindow == true,
            targetProcess: target?.processID,
            ownProcess: ProcessInfo.processInfo.processIdentifier
        )
    }

    func receive(_ text: String) {
        if !guide.tryText.isEmpty, !guide.tryText.hasSuffix("\n") {
            guide.tryText += " "
        }
        guide.tryText += text
        guide.tryResult = .worked
    }

    /// Says on the try-it step why nothing appeared. Ignored elsewhere.
    func report(_ result: SetupGuideModel.TryResult) {
        guard window?.isKeyWindow == true, guide.step == .tryIt else { return }
        guide.tryResult = result
    }

    private func makeWindow() -> NSWindow {
        let view = SetupGuideView(
            guide: guide,
            model: settings,
            onStepChange: { [weak self] in self?.onStepChange?() },
            onOpenWindow: { [weak self] in self?.onOpenWindow?() },
            onDone: { [weak self] in self?.window?.close() }
        )
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "Sunbaba Setup"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window
        return window
    }

    private func startPolling() {
        guard pollTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.onPoll?() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    func windowDidBecomeKey(_ notification: Notification) {
        onBecomeKey?()
    }

    func windowWillClose(_ notification: Notification) {
        pollTimer?.invalidate()
        pollTimer = nil
        onClose?()
    }
}

// MARK: - Views

private struct SetupGuideView: View {
    @ObservedObject var guide: SetupGuideModel
    @ObservedObject var model: SettingsModel
    let onStepChange: () -> Void
    let onOpenWindow: () -> Void
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Step \(guide.step.rawValue + 1) of \(SetupGuide.Step.allCases.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(guide.step.title)
                    .font(.title2.bold())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding([.horizontal, .top], 20)

            Form {
                Section { content }
            }
            .formStyle(.grouped)

            HStack {
                if guide.step.next != nil {
                    Button("Skip Setup", action: onDone)
                }
                Spacer()
                if let previous = guide.step.previous {
                    Button("Back") { go(to: previous) }
                }
                if let next = guide.step.next {
                    Button("Continue") { go(to: next) }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("Done", action: onDone)
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(20)
        }
        .frame(width: 520, height: 460)
    }

    private func go(to step: SetupGuide.Step) {
        onStepChange()
        guide.tryResult = nil
        guide.step = step
    }

    @ViewBuilder private var content: some View {
        switch guide.step {
        case .welcome: welcome
        case .permissions: permissions
        case .shortcut: shortcut
        case .model: speechModel
        case .tryIt: TryItStep(guide: guide, model: model)
        case .more: more
        }
    }

    @ViewBuilder private var welcome: some View {
        Text("Hold a key, talk, and let go. What you said is typed where your cursor is.")
        Text("Your speech is turned into text on this Mac. Audio is never saved or sent anywhere.")
        caption("Sunbaba lives in the menu bar. You can skip this guide and come back from its menu.")
    }

    @ViewBuilder private var permissions: some View {
        PermissionRow(permission: .microphone, status: model.microphone) {
            model.onAllow?(.microphone)
        }
        PermissionRow(permission: .accessibility, status: model.accessibility) {
            model.onAllow?(.accessibility)
        }
        caption("Turn Sunbaba on in System Settings, then come back. Each row changes to Allowed on its own.")
    }

    @ViewBuilder private var shortcut: some View {
        ShortcutRow(model: model)
        if model.isFnShortcut {
            Text("fn is also the 🌐 key, which may open the emoji picker. In Keyboard Settings, set “Press 🌐 key to” to Do Nothing, or choose another shortcut above.")
                .fixedSize(horizontal: false, vertical: true)
            Button("Keyboard Settings…") { model.onOpenKeyboardSettings?() }
        }
    }

    @ViewBuilder private var speechModel: some View {
        Text("Sunbaba needs a speech model. It downloads once, and dictation then works offline.")
        if model.modelStatus == .ready {
            Label("The speech model is ready.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        } else {
            ModelStatusRow(model: model)
            caption("You can continue while it downloads.")
        }
    }

    @ViewBuilder private var more: some View {
        tip("Hands-free", "Double-tap \(model.activeShortcut) to talk without holding it, and tap once to stop.")
        tip("Languages", "Sunbaba detects the language. Pin the ones you speak, such as English and Hindi, so short clips don't come out in the wrong one.")
        tip("Cleanup", "Fillers like “um” are removed. You can also drop words you take back, or turn cleanup off.")
        tip("Dictionary", "Add names and terms to have them written your way.")
        Button("Open Sunbaba…", action: onOpenWindow)
    }

    private func tip(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            caption(text)
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct TryItStep: View {
    @ObservedObject var guide: SetupGuideModel
    @ObservedObject var model: SettingsModel
    @FocusState private var isFocused: Bool

    var body: some View {
        Text("Hold \(model.activeShortcut), say a sentence, then let go.")
        if !model.health.hasModel {
            ModelStatusRow(model: model)
        }
        TextEditor(text: $guide.tryText)
            .font(.body)
            .frame(height: 90)
            .focused($isFocused)
            .onAppear { isFocused = true }
        status
        if model.accessibility != .granted {
            Text("This box works without Accessibility, but pasting into other apps needs it.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var status: some View {
        switch guide.tryResult {
        case .worked:
            Label("Dictation works.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .nothingHeard:
            Text("Didn't hear anything. Try again.")
                .foregroundStyle(.red)
        case .problem(let message):
            Text(message)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        case nil:
            // Such as a missing permission or a taken shortcut.
            if model.health.microphoneMissing {
                Text("Microphone access is off")
                    .foregroundStyle(.red)
            } else if model.health.shortcutFailed, let note = model.shortcutNote {
                Text(note)
                    .foregroundStyle(.red)
            }
        }
    }
}
