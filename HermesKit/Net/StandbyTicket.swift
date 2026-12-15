// [standby-ticket] A socket ticket minted ahead of need: as the app goes to the background (the socket still open,
// inside the UIKit background task), the connection asks the gateway for one ticket that lives up to 10 minutes, and the
// dial on the return uses it instead of minting one then. The return's dial is then the socket's upgrade alone: no ticket
// request and no blocking sign-in renewal in front of it (build 128/129 log: ticket p50 1.0 s, p90 8 s, up to 20 s on a
// busy computer, and a renewal in front of it on a quarter of the dials).
//
// The gateway grants it only up to its own ceiling and never past the access token that asked for it, and it opens one
// socket once, like any ticket. It is kept in memory only (never saved), so a relaunch mints as before. A gateway from
// before standby tickets answers with its usual 30 s: too short to outlive the grace, so nothing is kept. A ticket the
// gateway no longer knows (it restarted) fails the upgrade once; the dial right after mints a fresh one.
// Pure: unit-tested.

import Foundation

nonisolated struct StandbyTicket: Sendable, Equatable {
    let ticket: String
    let mintedAt: ContinuousClock.Instant
    /// Used only before this: the gateway's grant less `margin`.
    let usableUntil: ContinuousClock.Instant

    /// What the connection asks for (the gateway caps it at the access token's remaining life).
    static let asked = 600
    /// Kept back from the grant: the clocks, and the upgrade's own trip to the gateway.
    static let margin: Duration = .seconds(20)
    /// A grant shorter than this outlives no background grace (25 s) by enough to be worth keeping.
    static let minimumUse: Duration = .seconds(40)
    /// A standby with this much use left is kept on the next trip away rather than minted again.
    static let keepIfLeft: Duration = .seconds(240)

    /// The standby a mint answered with, or nil when it is not worth keeping.
    /// - Parameters:
    ///   - granted: the answer's `ttl_seconds` (nil: the gateway said nothing, so the old 30 s).
    ///   - tokenLeft: seconds the access token that minted it still lives (nil: unknown, e.g. a password account).
    static func make(_ ticket: String, granted: Int?, tokenLeft: Double?, now: ContinuousClock.Instant) -> StandbyTicket? {
        guard !ticket.isEmpty else { return nil }
        var seconds = Double(granted ?? 30)
        if let tokenLeft, tokenLeft.isFinite { seconds = min(seconds, tokenLeft) }
        guard seconds.isFinite, seconds > 0 else { return nil }
        let use = Duration.milliseconds(Int64(seconds * 1000)) - margin
        guard use >= minimumUse else { return nil }
        return StandbyTicket(ticket: ticket, mintedAt: now, usableUntil: now + use)
    }

    func usable(at now: ContinuousClock.Instant) -> Bool { now < usableUntil }

    /// Use left at `now` (zero once spent).
    func left(at now: ContinuousClock.Instant) -> Duration { now < usableUntil ? now.duration(to: usableUntil) : .zero }

    /// Whether the trip away starting `now` should mint a new one: none kept, too little use left, or the sign-in was
    /// just renewed (a new token lets a longer-lived standby be granted).
    static func shouldMint(kept: StandbyTicket?, renewed: Bool, now: ContinuousClock.Instant) -> Bool {
        guard let kept, !renewed else { return true }
        return kept.left(at: now) < keepIfLeft
    }
}
