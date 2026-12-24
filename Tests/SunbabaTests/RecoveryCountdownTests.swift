import Testing
@testable import Sunbaba

struct RecoveryCountdownTests {
    @Test func expiresAfterTenSeconds() {
        var countdown = RecoveryCountdown()
        countdown.tick(9.5, isPaused: false)
        #expect(!countdown.isExpired)
        countdown.tick(0.5, isPaused: false)
        #expect(countdown.isExpired)
    }

    @Test func staysWhileHoveredAndStartsAgainAfter() {
        var countdown = RecoveryCountdown()
        countdown.tick(8, isPaused: false)
        countdown.hover(true)
        countdown.tick(60, isPaused: false)
        #expect(!countdown.isExpired)
        countdown.hover(false)
        #expect(countdown.remaining == 10)
    }

    @Test func waitsWhilePaused() {
        var countdown = RecoveryCountdown()
        countdown.tick(60, isPaused: true)
        #expect(countdown.remaining == 10)
    }

    @Test func closesSoonAfterCopyEvenWhileHovered() {
        var countdown = RecoveryCountdown()
        countdown.hover(true)
        countdown.copied()
        countdown.tick(1.5, isPaused: false)
        #expect(countdown.isExpired)
    }
}
