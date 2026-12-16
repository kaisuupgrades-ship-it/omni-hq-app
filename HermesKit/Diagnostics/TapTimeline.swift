// [tap-ready] How long a tapped alert's chat takes to come back, step by step, in the phone's log (`note.tap`): the
// return or launch starts the clock; the tap names the chat; each step logs once, in milliseconds since that start:
//
//   tap #a1b2c3 (return): 31 ms after the return, alert 412 s old
//   painted #a1b2c3: 35 ms after the return, push peek
//   token: 1712 ms after the return, renewed in 1690 ms (reads waited)
//   ticket: 2301 ms after the return, minted in 588 ms
//   socket: 2690 ms after the return
//   rows #a1b2c3: 2950 ms after the return, tail read
//   sync: 3020 ms after the return, 2 message(s), 2990 ms
//   settled #a1b2c3: 3100 ms after the return
//
// App-wide steps (token, ticket, socket, sync) log on every return, tapped or not (most returns are plain app
// switches); a chat's own steps (painted, rows, settled) only for the tapped chat. Steps for that chat that land
// before the tap names it (a peek drawn as the app comes forward) wait and log with the tap. Content-free: ids are
// tagged, no words. `~/.hermes/work/tapperf/taps.py` reads these lines.

import Foundation
import Synchronization

nonisolated final class TapTimeline: Sendable {
    static let shared = TapTimeline()

    /// Steps of one open are logged for this long after its return or launch; later ones belong to no tap.
    static let window: Duration = .seconds(60)
    /// A tap this long after the last return or launch was made with the app in front: it starts its own clock.
    static let tapJoinsReturn: Duration = .seconds(5)

    nonisolated struct Pending: Sendable, Equatable {
        let step: String
        let chat: String
        let ms: Int
        let detail: String
    }

    nonisolated struct State: Sendable {
        var why = ""
        var anchor: ContinuousClock.Instant?
        var chat: String?
        var logged: Set<String> = []
        var pending: [Pending] = []
    }

    private let state = Mutex(State())
    private let write: @Sendable (String) -> Void

    init(write: @escaping @Sendable (String) -> Void = { AppLog.note("tap", $0) }) {
        self.write = write
    }

    /// The app came forward (`"return"`) or was launched (`"launch"`): this open's clock starts now. A launch's scene
    /// comes forward too, a moment later: that is still the launch.
    func began(_ why: String, at now: ContinuousClock.Instant = .now) {
        state.withLock { s in
            if why == "return", s.why == "launch", let anchor = s.anchor, anchor.duration(to: now) < Self.tapJoinsReturn { return }
            s = State(why: why, anchor: now)
        }
    }

    /// An alert for `chat` (its stored id) was tapped. `alertAge`: seconds since the alert was delivered.
    func tapped(chat: String, alertAge: TimeInterval? = nil, at now: ContinuousClock.Instant = .now) {
        let lines: [String] = state.withLock { s in
            if s.anchor.map({ $0.duration(to: now) > Self.tapJoinsReturn }) ?? true {
                s = State(why: "tap", anchor: now)                 // the app was in front: a banner or Notification Center
            }
            guard let anchor = s.anchor else { return [] }
            s.chat = chat
            var out = ["tap \(AppLog.tag(chat)) (\(s.why)): \(Self.ms(anchor, now)) ms after the \(s.why)"
                       + (alertAge.map { $0.isFinite && $0 >= 0 ? ", alert \(Int($0.rounded())) s old" : "" } ?? "")]
            let mine = s.pending.filter { $0.chat == chat }
            s.pending = []
            for p in mine where !s.logged.contains(p.step + "#") {
                s.logged.insert(p.step + "#")
                out.append(Self.line(p.step, chat: chat, ms: p.ms, why: s.why, detail: p.detail))
            }
            return out
        }
        lines.forEach(write)
    }

    /// `step` landed. `chat`: the chat it is for (logged only for the tapped chat); nil: the whole app's (logged on
    /// every return). Each step once per open.
    func mark(_ step: String, chat: String? = nil, detail: String = "", at now: ContinuousClock.Instant = .now) {
        let line: String? = state.withLock { s in
            guard let anchor = s.anchor, anchor.duration(to: now) < Self.window else { return nil }
            let ms = Self.ms(anchor, now)
            guard let chat else {
                guard !s.logged.contains(step) else { return nil }
                s.logged.insert(step)
                return Self.line(step, chat: nil, ms: ms, why: s.why, detail: detail)
            }
            let key = step + "#"
            guard !s.logged.contains(key) else { return nil }
            guard let tapped = s.chat else {
                // Not named yet: kept for the tap (the first of each step per chat; a few chats at most).
                if s.pending.count < 16, !s.pending.contains(where: { $0.step == step && $0.chat == chat }) {
                    s.pending.append(Pending(step: step, chat: chat, ms: ms, detail: detail))
                }
                return nil
            }
            guard tapped == chat else { return nil }
            s.logged.insert(key)
            return Self.line(step, chat: chat, ms: ms, why: s.why, detail: detail)
        }
        if let line { write(line) }
    }

    /// The chat this open was tapped for (nil: none yet, or a plain return).
    var tappedChat: String? { state.withLock { $0.chat } }

    static func ms(_ from: ContinuousClock.Instant, _ to: ContinuousClock.Instant) -> Int {
        let d = from.duration(to: to)
        return max(0, Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000))
    }

    static func line(_ step: String, chat: String?, ms: Int, why: String, detail: String) -> String {
        "\(step)\(chat.map { " " + AppLog.tag($0) } ?? ""): \(ms) ms after the \(why)" + (detail.isEmpty ? "" : ", " + detail)
    }
}
