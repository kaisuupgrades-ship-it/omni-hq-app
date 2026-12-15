// [push-peek] A reply's alert, tapped, shows that reply in the chat at once. The chat used to open on its saved copy and
// wait for the gateway (a fresh ticket, the socket, `session.resume`, the first page) before the new reply appeared:
// often several seconds, while the alert just read was already on screen. The alert carries the reply: its
// whole text and stored row when the hermes-hq-push add-on sends them (`dispatch.text`, `dispatch.row`, sealed alerts
// only), else the alert's own preview line. The chat draws it as a local row under the saved copy until the gateway's
// rows land: a row it names is matched to its stored copy (TranscriptMerge.graft keeps the row's identity), one that
// matched nothing goes, and a live end of the same turn writes into it instead of drawing the reply twice.
// [delivered-peeks] Not only a tapped alert: every reply alert still in Notification Center is read when the app comes
// forward (opened from its icon, a Live Activity or a link, not the alert), when a chat comes on screen (just before its
// alerts are withdrawn), and when one arrives with the app in front. Each chat keeps its newest; the chat draws it the
// same way. Build 128's own log: most opens weren't alert taps, and the gateway's first page took a median 2.1 s (up to
// 22 s on a busy computer) while the reply sat in Notification Center.
// Pure, except the shared hand-off: unit-tested.

import Foundation
import Synchronization

nonisolated struct PushPeek: Sendable, Equatable {
    var session: String
    var profile: String?
    var text: String
    var row: Int?
    var at: Date
}

nonisolated final class PushReplyPeek: Sendable {
    static let shared = PushReplyPeek(inbox: true)

    /// Every peek row's id starts with this (a local row: never saved, never sent).
    static let idPrefix = "local-push-"
    /// A peek older than this is not drawn (the chat has long been read since, or the alert sat unread). An hour: a chat
    /// that holds the reply already draws nothing for it (`placeholder`), so an older alert only costs a check.
    static let lifetime: TimeInterval = 60 * 60
    /// [reply-inbox] How long `peek` is drawn: a peek that names its stored row lasts as long as the reply inbox keeps it
    /// (a day: a chat holding that row, or any newer one, draws nothing for it, so an old one only costs a check); one
    /// without a row, matched by its words alone, the hour above.
    static func lifetime(of peek: PushPeek) -> TimeInterval { peek.row == nil ? lifetime : PushReplyInbox.lifetime }
    /// Posted (main thread) when a tapped alert left a peek; `userInfo["session"]` is the chat's stored id.
    static let arrived = Notification.Name("hqn.pushReplyPeek.arrived")

    private let peeks = Mutex<[String: PushPeek]>([:])
    /// [reply-inbox] Whether spending a chat's peek also forgets the reply the extension kept for it (the app's shared
    /// store only; tests' own stores leave the Keychain alone).
    private let inbox: Bool

    init(inbox: Bool = false) { self.inbox = inbox }

    /// What a tapped reply alert's payload (opened: `PushSeal.opened`) says about its reply; nil for any other alert, a
    /// card's alert, or an alert with previews off (it names only the bot).
    /// `shown` ([delivered-peeks]): the title and body the alert was shown with (a delivered alert's content, which the
    /// notification extension opened); else the payload's own `aps.alert`.
    static func from(info: [AnyHashable: Any], shown: (title: String, body: String)? = nil, now: Date = Date()) -> PushPeek? {
        guard let dispatch = info["dispatch"] as? [String: Any], dispatch["kind"] as? String == "turnDone",
              let session = dispatch["session"] as? String, !session.isEmpty, dispatch["card"] == nil else { return nil }
        var text = dispatch["text"] as? String ?? ""
        if ChatText.trimmed(text).isEmpty {
            // The alert's own line, with previews on only: then the alert has a title (the bot's name) and its body is
            // the reply's start; off, the body only says who replied.
            if let shown {
                // What the alert showed; previews off it has no title and its body names only the bot.
                guard !ChatText.trimmed(shown.title).isEmpty else { return nil }
                text = shown.body
            } else {
                guard let aps = info["aps"] as? [String: Any], let alert = aps["alert"] as? [String: Any],
                      alert["title"] is String, let body = alert["body"] as? String else { return nil }
                text = body
            }
        }
        let trimmed = ChatText.trimmed(text)
        guard !trimmed.isEmpty, trimmed != "New reply" else { return nil }
        let row = (dispatch["row"] as? Int) ?? (dispatch["row"] as? NSNumber)?.intValue
        return PushPeek(session: session, profile: dispatch["profile"] as? String, text: trimmed,
                        row: row.flatMap { $0 > 0 ? $0 : nil }, at: now)
    }

    /// Keeps `peek` for its chat and tells a chat already alive (posted on the main thread when called there).
    func put(_ peek: PushPeek) {
        peeks.withLock { all in
            all = all.filter { Date().timeIntervalSince($0.value.at) < Self.lifetime(of: $0.value) }
            all[peek.session] = peek
        }
        NotificationCenter.default.post(name: Self.arrived, object: nil, userInfo: ["session": peek.session])
    }

    /// [delivered-peeks] Keeps `peek` unless its chat already has a newer one (or it is too old to draw); true when kept.
    /// Tells a chat already alive, as `put` does.
    @discardableResult
    func offer(_ peek: PushPeek, now: Date = Date()) -> Bool {
        guard now.timeIntervalSince(peek.at) < Self.lifetime(of: peek) else { return false }
        let kept: Bool = peeks.withLock { all in
            if let had = all[peek.session], had.at >= peek.at { return false }
            all[peek.session] = peek
            return true
        }
        if kept { NotificationCenter.default.post(name: Self.arrived, object: nil, userInfo: ["session": peek.session]) }
        return kept
    }

    /// [delivered-peeks] The newest reply alert per chat among `alerts` (each: its opened payload, what it showed, when it
    /// was delivered).
    static func newestPerChat(_ alerts: [(info: [AnyHashable: Any], shown: (title: String, body: String)?, at: Date)]) -> [PushPeek] {
        var newest: [String: PushPeek] = [:]
        for alert in alerts {
            guard let peek = from(info: alert.info, shown: alert.shown, now: alert.at) else { continue }
            if let had = newest[peek.session], had.at >= peek.at { continue }
            newest[peek.session] = peek
        }
        return newest.values.sorted { $0.at < $1.at }
    }

    /// The peek kept for `session` and still fresh.
    func peek(session: String, now: Date = Date()) -> PushPeek? {
        peeks.withLock { all in
            guard let p = all[session] else { return nil }
            guard now.timeIntervalSince(p.at) < Self.lifetime(of: p) else { all[session] = nil; return nil }
            return p
        }
    }

    /// The chat read its rows: the peek is spent (and the reply the notification extension kept for it, PushReplyInbox).
    func clear(session: String) {
        peeks.withLock { $0[session] = nil }
        if inbox { PushReplyInbox.shared.remove(session) }
    }

    func clearAll() { peeks.withLock { $0 = [:] } }

    /// [reply-inbox] The replies the notification extension kept (one per chat, newest first), as peeks.
    static func fromInbox(_ entries: [PushReplyInbox.Entry]) -> [PushPeek] {
        entries.map { PushPeek(session: $0.session, profile: $0.profile, text: $0.text, row: $0.row, at: Date(timeIntervalSince1970: $0.at)) }
    }

    // MARK: Pure

    static func isPeek(_ id: String) -> Bool { id.hasPrefix(idPrefix) }

    /// The row to draw for `peek` under `shown`; nil when one is drawn already or `shown` holds the reply: its row (or a
    /// newer one), or, with no row named, the newest reply's words.
    /// `aliased` ([newest-stays]): shown rows already matched to their stored copy. An earlier alert's reply matched to
    /// its row is a stored message now: it neither blocks this one nor counts as unstored.
    static func placeholder(_ peek: PushPeek, over shown: [ChatMessage], meta: [String: MessageMeta],
                            aliased: Set<String> = []) -> ChatMessage? {
        guard !shown.contains(where: { isPeek($0.id) && !aliased.contains($0.id) }) else { return nil }
        if let row = peek.row {
            if shown.contains(where: { TranscriptMerge.holds($0, meta[$0.id], row: row) }) { return nil }
            let newest = shown.lazy.filter { !$0.isLocal || aliased.contains($0.id) }
                .compactMap { m in [m.rowId, meta[m.id]?.firstRowId, meta[m.id]?.lastRowId].compactMap { $0 }.max() }.max()
            if let newest, newest >= row { return nil }
        } else if let last = shown.last(where: { $0.role == .assistant }), sameWords(peek.text, last.plainText) {
            return nil
        }
        let id = idPrefix + (peek.row.map(String.init) ?? String(UInt64(peek.at.timeIntervalSince1970 * 1000)))
        guard !shown.contains(where: { $0.id == id }) else { return nil }
        return ChatMessage(id: id, role: .assistant, parts: [.text(peek.text)], timestamp: peek.at, rowId: peek.row)
    }

    /// The alert's words are the reply's (its preview is the reply's start as plain text, maybe cut with "…").
    static func sameWords(_ alert: String, _ reply: String) -> Bool {
        let a = letters(alert), r = letters(reply)
        guard !a.isEmpty, !r.isEmpty else { return false }
        return r.contains(String(a.prefix(48)))
    }

    /// Letters and digits only, lowercased: markdown, punctuation, the preview's "…" and spacing don't count.
    static func letters(_ text: String) -> String {
        String(String.UnicodeScalarView(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }
}
