import AppKit
import SwiftUI

/// The small pill at the bottom of the screen that shows a dictation's
/// progress: listening (with live voice level), transcribing, then pasted
/// or a problem.
///
/// The pill must never take focus or catch a click, or the paste would go
/// to the wrong place. Its panel is non-activating, can't become key,
/// ignores the mouse and is shown without activating Sunbaba.
@MainActor
final class PillController {
    /// How long a press has to last before the pill appears, so `fn` used
    /// with another key (`fn`-Delete, `fn`-arrow) doesn't flash it.
    static let showDelay: Duration = .milliseconds(150)
    /// How often the voice level is read while listening.
    static let levelInterval: TimeInterval = 1.0 / 30

    /// Off hides the pill entirely.
    var isEnabled = true {
        didSet { refresh() }
    }
    /// The microphone's current loudness, from 0 to 1. Only read for
    /// drawing; never logged or stored.
    var level: () -> Double = { 0 }

    private let model = PillModel()
    private var panel: PillPanel?
    private var isVisible = false

    private var isListening = false
    private var pendingTranscriptions = 0
    private var handsFree: HandsFreeStatus?
    private var isRewriting = false
    private var result: PillResult?

    private var showTask: Task<Void, Never>?
    private var hideTask: Task<Void, Never>?
    private var resultTask: Task<Void, Never>?
    private var levelTimer: Timer?
    private var smoothedLevel = 0.0

    /// Called after every change in the microphone or in the number of
    /// dictations still being transcribed, and every half second during a
    /// hands-free dictation for its clock.
    func update(isListening: Bool, pendingTranscriptions: Int, handsFree: HandsFreeStatus? = nil, isRewriting: Bool = false) {
        if isListening, !self.isListening {
            // A new dictation: an earlier result is no longer news.
            clearResult()
        }
        self.isListening = isListening
        self.pendingTranscriptions = pendingTranscriptions
        self.handsFree = handsFree
        self.isRewriting = isRewriting
        refresh()
    }

    /// Shows how a dictation ended, for a moment, once nothing else is
    /// going on.
    func show(_ result: PillResult) {
        resultTask?.cancel()
        self.result = result
        resultTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: result.duration)
            guard !Task.isCancelled, let self else { return }
            self.result = nil
            self.resultTask = nil
            self.refresh()
        }
        refresh()
    }

    private func clearResult() {
        resultTask?.cancel()
        resultTask = nil
        result = nil
    }

    private var currentState: PillState? {
        guard isEnabled else { return nil }
        return PillState.current(
            isListening: isListening,
            pendingTranscriptions: pendingTranscriptions,
            result: result,
            handsFree: handsFree,
            isRewriting: isRewriting
        )
    }

    private func refresh() {
        guard let state = currentState else {
            showTask?.cancel()
            showTask = nil
            hide()
            return
        }
        if isVisible {
            apply(state)
            return
        }
        // Wait a moment before appearing, then show whatever is current.
        guard showTask == nil else { return }
        showTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.showDelay)
            guard !Task.isCancelled, let self else { return }
            self.showTask = nil
            if let state = self.currentState {
                self.present(state)
            }
        }
    }

    private func apply(_ state: PillState) {
        if model.state != state {
            model.state = state
        }
        if state.showsVoiceLevel, !model.reduceMotion {
            startLevelTimer()
        } else {
            stopLevelTimer()
        }
    }

    private func present(_ state: PillState) {
        let panel = self.panel ?? makePanel()
        hideTask?.cancel()
        hideTask = nil
        model.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        smoothedLevel = 0
        model.barHeights = VoiceLevel.barHeights(level: 0)
        apply(state)
        position(panel)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            panel.animator().alphaValue = 1
        }
        // Shown without activating Sunbaba, so focus stays where it was.
        panel.orderFrontRegardless()
        isVisible = true
    }

    private func hide() {
        stopLevelTimer()
        guard isVisible, let panel else { return }
        isVisible = false
        if model.reduceMotion {
            panel.orderOut(nil)
            model.state = nil
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            panel.animator().alphaValue = 0
        }
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, !self.isVisible else { return }
            self.panel?.orderOut(nil)
            self.model.state = nil
            self.hideTask = nil
        }
    }

    /// Bottom centre of the screen the mouse is on, above the Dock.
    private func position(_ panel: PillPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(
            x: (area.midX - size.width / 2).rounded(),
            y: area.minY + 24
        ))
    }

    private func makePanel() -> PillPanel {
        let panel = PillPanel(size: NSSize(width: 320, height: 48))
        let hosting = NSHostingView(rootView: PillView(model: model))
        hosting.frame = NSRect(origin: .zero, size: panel.frame.size)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        self.panel = panel
        return panel
    }

    // MARK: - Voice level

    private func startLevelTimer() {
        guard levelTimer == nil else { return }
        let timer = Timer(timeInterval: Self.levelInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.readLevel() }
        }
        RunLoop.main.add(timer, forMode: .common)
        levelTimer = timer
    }

    private func stopLevelTimer() {
        levelTimer?.invalidate()
        levelTimer = nil
    }

    private func readLevel() {
        // Rise at once, fall gently, so the bars don't flicker.
        smoothedLevel = max(level(), smoothedLevel * 0.82)
        model.barHeights = VoiceLevel.barHeights(level: smoothedLevel)
    }
}

/// What the pill view draws.
@MainActor
private final class PillModel: ObservableObject {
    @Published var state: PillState?
    @Published var barHeights: [Double] = VoiceLevel.barHeights(level: 0)
    /// With Reduce Motion on, a still dot replaces the bars.
    @Published var reduceMotion = false
}

/// A borderless panel that never becomes key or main and lets clicks
/// through, visible on every Space and over full-screen apps.
private final class PillPanel: NSPanel {
    init(size: NSSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        ignoresMouseEvents = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        alphaValue = 0
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private struct PillView: View {
    @ObservedObject var model: PillModel

    var body: some View {
        Group {
            if let state = model.state {
                content(for: state)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(Capsule().fill(Color.black.opacity(0.78)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.12)))
                    .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                    .fixedSize()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func content(for state: PillState) -> some View {
        switch state {
        case .listening:
            listening
                .accessibilityLabel("Listening")
        case .handsFree(let status):
            HStack(spacing: 8) {
                listening
                Text(state.text ?? "")
                    .monospacedDigit()
                    .foregroundStyle(status.isNearLimit ? Color.orange : Color.white)
            }
            .accessibilityLabel("Listening hands-free. \(state.text ?? "")")
        case .transcribing, .rewriting:
            HStack(spacing: 6) {
                Image(systemName: "ellipsis")
                Text(state.text ?? "")
            }
        case .done, .pastedInto, .productivity:
            HStack(spacing: 6) {
                Image(systemName: "checkmark")
                Text(state.text ?? "")
            }
        case .problem:
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(Color.orange)
                Text(state.text ?? "")
            }
        }
    }

    /// The red dot, and the bars that follow the voice.
    private var listening: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Color.red)
                .frame(width: 8, height: 8)
            if !model.reduceMotion {
                HStack(spacing: 3) {
                    ForEach(model.barHeights.indices, id: \.self) { index in
                        Capsule()
                            .fill(Color.white)
                            .frame(width: 3, height: 3 + 15 * model.barHeights[index])
                    }
                }
                .frame(height: 18)
                .animation(.linear(duration: 1.0 / 30), value: model.barHeights)
            }
        }
    }
}
