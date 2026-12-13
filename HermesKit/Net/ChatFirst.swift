// [chat-first] The chat being opened gets the gateway to itself for a moment. A tap on a reply's alert (or any return to
// a chat) used to start every list's refresh at the same time as the chat's own reads: the sessions sidebar, the jobs
// and cron lists, every bot's server status, plugin pages, the bots' read state, live status and rooms, a dozen reads
// of up to 100 KB each. The gateway answers long handlers from a small pool and the phone's link is shared, so the
// chat's first page and `session.resume` waited behind them: seconds in a tester's performance log (first page p50
// 1.1 s, p90 7.3 s; resume p50 1.2 s, p90 8.3 s), where the same reads alone take ~0.1 s on the gateway.
//
// While a window is open those background refreshers wait (`wait()`); the chat's own reads never call it. A window
// closes when the chat applied fresh history (`close()`), or by itself after its cap, so a chat that never settles
// can't hold the lists back for longer than a few seconds. Pure timing, no network: unit-tested.

import Foundation
import Synchronization

nonisolated final class ChatFirst: Sendable {
    static let shared = ChatFirst()

    /// How long a window stays open at most when nothing closes it.
    static let openCap: Duration = .seconds(5)
    /// A return to a chat already on screen: its catch-up read goes first for this long.
    static let returnCap: Duration = .seconds(3)

    private let until = Mutex<ContinuousClock.Instant?>(nil)
    private let poll: Duration

    init(poll: Duration = .milliseconds(50)) { self.poll = poll }

    /// Opens (or extends) a window of at most `cap` from now.
    func open(for cap: Duration = ChatFirst.openCap, now: ContinuousClock.Instant = .now) {
        let end = now + cap
        until.withLock { current in
            if let c = current, c > end { return }
            current = end
        }
    }

    /// The chat has what it needs: whatever waits goes now.
    func close() { until.withLock { $0 = nil } }

    /// A window is open at `now`.
    func isOpen(at now: ContinuousClock.Instant = .now) -> Bool {
        until.withLock { current in
            guard let c = current else { return false }
            if now >= c { current = nil; return false }
            return true
        }
    }

    /// Background work calls this before its reads: returns at once with no window open, else when it closes (at most
    /// the window's cap). Cancellation returns at once.
    func wait() async {
        while isOpen(), !Task.isCancelled {
            try? await Task.sleep(for: poll)
        }
    }
}
