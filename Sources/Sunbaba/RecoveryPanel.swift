import AppKit
import SwiftUI

/// How long the recovery popup has left. Pointing at it holds it, and
/// pointing away starts the time again.
struct RecoveryCountdown: Equatable {
    static let duration: Double = 10
    /// How long it stays once the text is copied.
    static let afterCopy: Double = 1.5

    private(set) var remaining = duration
    private var isHovered = false
    private var isCopied = false

    var isExpired: Bool { remaining <= 0 }

    /// From 1 (just shown) to 0.
    var fraction: Double { max(0, remaining / Self.duration) }

    mutating func tick(_ seconds: Double, isPaused: Bool) {
        guard isCopied || (!isHovered && !isPaused) else { return }
        remaining -= seconds
    }

    mutating func hover(_ inside: Bool) {
        guard !isCopied else { return }
        if isHovered, !inside { remaining = Self.duration }
        isHovered = inside
    }

    mutating func copied() {
        isCopied = true
        remaining = Self.afterCopy
    }
}

/// The popup that keeps a dictation that couldn't be pasted: why, the text,
/// and a Copy button, above where the pill sits. It takes clicks but never
/// keyboard focus, so the app in front keeps its cursor.
@MainActor
final class RecoveryPanelController {
    /// The countdown waits while this is true (a new dictation is going on).
    var isPaused: () -> Bool = { false }

    private let model = RecoveryModel()
    private var panel: RecoveryPanel?
    private var timer: Timer?
    private var text = ""
    private var countdown = RecoveryCountdown()

    private static let width: CGFloat = 420
    /// Above the pill, whose panel starts 24 points up and is 48 high.
    private static let bottomMargin: CGFloat = 78
    private static let tick: TimeInterval = 0.1

    /// Shows `text`, replacing whatever the popup already held.
    func show(_ text: String, reason: PasteHold, pasteShortcut: String?) {
        self.text = text
        countdown = RecoveryCountdown()
        model.title = reason.title
        model.text = text
        model.hint = pasteShortcut.map { "Or press \($0) in a text field" }
        model.isCopied = false
        model.fraction = 1

        let panel = self.panel ?? makePanel()
        panel.contentView?.layoutSubtreeIfNeeded()
        let size = panel.contentView?.fittingSize ?? NSSize(width: Self.width, height: 140)
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            panel.setFrame(NSRect(
                x: (area.midX - size.width / 2).rounded(),
                y: area.minY + Self.bottomMargin,
                width: size.width,
                height: size.height
            ), display: true)
        }
        panel.orderFrontRegardless()
        startTimer()
    }

    func close() {
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
        // The text isn't kept any longer than it's shown.
        text = ""
        model.text = ""
    }

    private func copy() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        countdown.copied()
        model.isCopied = true
    }

    private func startTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: Self.tick, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.countdown.tick(Self.tick, isPaused: self.isPaused())
                self.model.fraction = self.countdown.fraction
                if self.countdown.isExpired { self.close() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func makePanel() -> RecoveryPanel {
        let panel = RecoveryPanel()
        let view = RecoveryView(
            model: model,
            width: Self.width,
            onCopy: { [weak self] in self?.copy() },
            onClose: { [weak self] in self?.close() }
        )
        let hosting = RecoveryHostingView(rootView: view)
        hosting.onHover = { [weak self] inside in self?.countdown.hover(inside) }
        panel.contentView = hosting
        self.panel = panel
        return panel
    }
}

@MainActor
private final class RecoveryModel: ObservableObject {
    @Published var title = ""
    @Published var text = ""
    @Published var hint: String?
    @Published var isCopied = false
    @Published var fraction = 1.0
}

private final class RecoveryPanel: NSPanel {
    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Buttons work on the first click and hovering is noticed while another app
/// is active.
private final class RecoveryHostingView: NSHostingView<RecoveryView> {
    var onHover: ((Bool) -> Void)?
    private var hoverArea: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        if event.trackingArea === hoverArea { onHover?(true) }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if event.trackingArea === hoverArea { onHover?(false) }
    }
}

private struct RecoveryView: View {
    @ObservedObject var model: RecoveryModel
    let width: CGFloat
    let onCopy: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.orange)
                Text(model.title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(2)
                Spacer(minLength: 8)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            // Short text takes its own height; long text scrolls.
            ViewThatFits(in: .vertical) {
                dictation
                ScrollView { dictation }
            }
            .frame(maxHeight: 80)
            HStack(spacing: 10) {
                Button(action: onCopy) {
                    Text(model.isCopied ? "✓ Copied" : "Copy")
                        .fontWeight(.semibold)
                        .foregroundStyle(.black)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.white))
                }
                .buttonStyle(.plain)
                if let hint = model.hint {
                    Text(hint)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(.white)
        .padding(12)
        .frame(width: width, alignment: .leading)
        .background(Color.black.opacity(0.82))
        .overlay(alignment: .bottomLeading) {
            Rectangle()
                .fill(Color.white.opacity(0.45))
                .frame(width: width * model.fraction, height: 2)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.12)))
        .fixedSize(horizontal: false, vertical: true)
    }

    private var dictation: some View {
        Text(model.text)
            .foregroundStyle(.white.opacity(0.92))
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}
