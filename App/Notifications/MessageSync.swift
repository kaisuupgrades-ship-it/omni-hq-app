// [local-first] One cheap call brings the phone up to date, like a messaging app. Coming back to the app, at launch and
// when a quiet message push wakes it, the app asks the hermes-hq-push add-on (localFirst, 0.9.103+) for every message
// written since its cursor, across every bot and chat (POST /sync: rows after a per-account cursor, batched). Each
// chat's newest message goes where an alert's reply goes (the reply inbox and PushReplyPeek): an open chat draws it at
// once and its stored row takes its place by row id when the chat reads its rows, with no flash and no second copy.
// The Sessions list's rows for those chats move up with their new time (and unread) straight away, before its own read.
// Nothing here waits in front of a chat: chats always paint from the phone first.
// Never logs words: counts and timings only.

import Foundation

nonisolated struct SyncedMessage: Equatable, Sendable {
    var profile: String
    var session: String
    var row: Int
    var text: String
    var at: Double?
    var final: Bool
}

nonisolated struct SyncedChat: Equatable, Sendable {
    var profile: String
    var session: String
    var row: Int
    var title: String?
    var lastActive: Double?
    var unread: Bool
}

nonisolated struct SyncPage: Equatable, Sendable {
    var cursor: String
    var fresh: Bool
    var more: Bool
    var messages: [SyncedMessage]
    var chats: [SyncedChat]

    /// The add-on's answer; nil for one without a cursor.
    static func parse(_ body: [String: Any]?) -> SyncPage? {
        guard let body, let cursor = body["cursor"] as? String, !cursor.isEmpty, cursor.count <= 4096 else { return nil }
        func int(_ v: Any?) -> Int { (v as? Int) ?? (v as? NSNumber)?.intValue ?? 0 }
        func double(_ v: Any?) -> Double? { ((v as? NSNumber)?.doubleValue).flatMap { $0.isFinite ? $0 : nil } }
        func text(_ v: Any?) -> String? { (v as? String).flatMap { $0.isEmpty ? nil : $0 } }
        let messages: [SyncedMessage] = (body["messages"] as? [[String: Any]] ?? []).compactMap { m in
            guard let profile = text(m["profile"]), let session = text(m["session"]), PushReplyInbox.validSession(session),
                  int(m["row"]) > 0, let words = m["text"] as? String, !ChatTextLite.blank(words) else { return nil }
            return SyncedMessage(profile: profile, session: session, row: int(m["row"]), text: words, at: double(m["at"]),
                                 final: (m["final"] as? Bool) ?? true)
        }
        let chats: [SyncedChat] = (body["sessions"] as? [[String: Any]] ?? []).compactMap { c in
            guard let profile = text(c["profile"]), let session = text(c["session"]), PushReplyInbox.validSession(session) else { return nil }
            return SyncedChat(profile: profile, session: session, row: int(c["row"]), title: text(c["title"]),
                              lastActive: double(c["last_active"]), unread: (c["unread"] as? Bool) ?? false)
        }
        return SyncPage(cursor: cursor, fresh: (body["fresh"] as? Bool) ?? false, more: (body["more"] as? Bool) ?? false,
                        messages: messages, chats: chats)
    }

    /// Each chat's newest message, as the reply inbox keeps them (oldest first). `skip`: the chat on screen (its socket
    /// draws its own rows).
    static func newestPerChat(_ messages: [SyncedMessage], account: String?, skip: String? = nil, now: Date = Date()) -> [PushReplyInbox.Entry] {
        var newest: [String: SyncedMessage] = [:]
        for m in messages where m.session != skip {
            if let had = newest[m.session], had.row >= m.row { continue }
            newest[m.session] = m
        }
        return newest.values.sorted { $0.row < $1.row }.compactMap { m in
            let text = m.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.count <= PushReplyInbox.textLimit else { return nil }
            // When it was written (the gateway's clock), never later than now: a peek's age decides how long it is drawn.
            let at = min(m.at ?? now.timeIntervalSince1970, now.timeIntervalSince1970)
            return PushReplyInbox.Entry(session: m.session, profile: m.profile, account: account, text: text, row: m.row, at: at)
        }
    }
}

@MainActor final class MessageSync {
    static let shared = MessageSync()
    /// The most pages one pass reads (200 messages each) before leaving the rest to the chats' own reads.
    static let pagesPerPass = 5
    static let route = "/sync"

    typealias Call = PushRegistrar.Call

    /// The signed-in account's plugin calls (PushRegistrar's), nil while nobody is signed in.
    var call: Call?
    private(set) var owner: String?
    /// The chat on screen (its stored id): its own socket draws its messages.
    var onScreen: () -> String? = { nil }
    /// The Sessions list takes the chats' new times (AppModel wires it to SessionStore.applySynced).
    var applyChats: (([SyncedChat]) -> Void)?
    /// [tap-ready] The signed-in client's `prepareForReturn` (AppModel wires it): the sign-in renewed if the return would
    /// find it due, and a fresh standby ticket, while a quiet push has the app awake.
    var prepareReturn: (@Sendable () async -> Void)?

    private let defaults: UserDefaults
    private var pass: Task<Void, Never>?
    private var again: String?
    private var epoch = 0

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private static func cursorKey(_ owner: String) -> String { "omni.sync.cursor." + owner }
    private static func offeredKey(_ owner: String) -> String { "omni.sync.offered." + owner }

    /// The add-on says it serves /sync (status `localFirst`), remembered per account so a launch syncs at once.
    func setOffered(_ offered: Bool, owner: String) {
        guard defaults.bool(forKey: Self.offeredKey(owner)) != offered else { return }
        defaults.set(offered, forKey: Self.offeredKey(owner))
        if offered, owner == self.owner { run(why: "offered") }
    }

    func offered(_ owner: String) -> Bool { defaults.bool(forKey: Self.offeredKey(owner)) }

    func activate(owner: String, call: Call?) {
        if owner != self.owner { epoch += 1; pass?.cancel(); pass = nil; again = nil }
        self.owner = owner
        self.call = call
    }

    /// Signed out or switched away: nothing more is asked; `forget` drops that account's cursor too.
    func deactivate(forget: String? = nil) {
        epoch += 1
        pass?.cancel(); pass = nil; again = nil
        call = nil; owner = nil
        prepareReturn = nil
        if let forget {
            defaults.removeObject(forKey: Self.cursorKey(forget))
            defaults.removeObject(forKey: Self.offeredKey(forget))
        }
    }

    /// One pass soon (coalesced: asked again while one reads, one more runs after it).
    func run(why: String) {
        guard pass == nil else { again = why; return }
        guard let owner, offered(owner), call != nil else { return }
        let admitted = epoch
        pass = Task { @MainActor [weak self] in
            await self?.read(why: why, owner: owner, epoch: admitted)
            guard let self, self.epoch == admitted else { return }
            self.pass = nil
            if let next = self.again { self.again = nil; self.run(why: next) }
        }
    }

    /// A pass, finished before this returns (a background wake-up: iOS may suspend the app right after).
    func runNow(why: String) async {
        if let pass { await pass.value; return }
        run(why: why)
        await pass?.value
    }

    private func read(why: String, owner: String, epoch admitted: Int) async {
        let started = ContinuousClock.now
        var cursor = defaults.string(forKey: Self.cursorKey(owner)) ?? ""
        var messages = 0, kept = 0, chats: [SyncedChat] = [], pages = 0, more = true, fresh = false
        while more, pages < Self.pagesPerPass, !Task.isCancelled {
            guard let call, epoch == admitted else { return }
            let answer = await call(PushPolicy.route + Self.route, "POST", ["cursor": cursor, "limit": 200])
            guard epoch == admitted, self.owner == owner else { return }
            guard answer.status == 200, let page = SyncPage.parse(answer.body) else {
                if answer.status == 404 || answer.status == 403 { defaults.set(false, forKey: Self.offeredKey(owner)) }
                AppLog.note("sync", "delta (\(why)) not read: \(answer.status), \(started.duration(to: .now).syncMs) ms")
                return
            }
            pages += 1
            fresh = fresh || page.fresh
            cursor = page.cursor
            more = page.more
            defaults.set(cursor, forKey: Self.cursorKey(owner))
            messages += page.messages.count
            let entries = SyncPage.newestPerChat(page.messages, account: owner, skip: onScreen())
            for entry in entries where PushReplyInbox.shared.keep(entry) {
                if PushReplyPeek.shared.offer(PushPeek(session: entry.session, profile: entry.profile, text: entry.text, row: entry.row,
                                                       at: Date(timeIntervalSince1970: entry.at))) { kept += 1 }
            }
            chats += page.chats
        }
        if !chats.isEmpty { applyChats?(chats) }
        AppLog.note("sync", "delta (\(why)): \(messages) message(s) in \(Set(chats.map(\.session)).count) chat(s), "
                    + "\(kept) drawn, \(pages) page(s)\(fresh ? ", fresh cursor" : "")\(more ? ", more" : ""), "
                    + "\(started.duration(to: .now).syncMs) ms")
        TapTimeline.shared.mark("sync", detail: "\(messages) message(s), \(started.duration(to: .now).syncMs) ms")   // [tap-ready]
    }

    /// [local-first] A quiet message push (kind "sync") or a reply alert the app saw: its reply is kept for its chat
    /// (read whole with its pass when it didn't fit), then the rest since the cursor.
    func received(_ opened: [AnyHashable: Any], why: String) async {
        let started = ContinuousClock.now
        var how = "kept"
        if !PushReplyInbox.shared.keep(opened) {
            if let plan = PushFetch.plan(opened) {
                how = "fetched " + (await PushFetch.run(plan, keys: PushSealKeys.all())).rawValue
            } else {
                how = "no words"
            }
        }
        if let dispatch = opened["dispatch"] as? [String: Any], let session = dispatch["session"] as? String,
           let entry = PushReplyInbox.shared.read(session), session != onScreen() {
            PushReplyPeek.shared.offer(PushPeek(session: entry.session, profile: entry.profile, text: entry.text, row: entry.row,
                                                at: Date(timeIntervalSince1970: entry.at)))
            AppLog.note("sync", "message push (\(why)) \(AppLog.tag(session)): \(how), \(entry.text.count) chars, "
                        + "\(started.duration(to: .now).syncMs) ms")
        } else {
            AppLog.note("sync", "message push (\(why)): \(how)")
        }
        await runNow(why: why)
    }

    /// [tap-ready] A quiet push woke the app: make the next tap's return cheap (no renewal and no ticket request in front
    /// of its dial and its first read), within `limit` of the ~30 s iOS gives a wake-up. What isn't done by then goes
    /// on and lands if the app stays awake.
    func prepareForTap(limit: Duration = .seconds(15)) async {
        guard let prepare = prepareReturn else { return }
        let started = ContinuousClock.now
        let done = (try? await untilDeadline(ContinuousClock.now + limit, late: { GatewayFailure.timeout }) { await prepare() }) != nil
        AppLog.note("sync", "ready for a tap: \(done ? "done" : "still running"), \(started.duration(to: .now).syncMs) ms")
    }
}

extension Duration {
    /// Whole milliseconds, for log lines.
    nonisolated var syncMs: Int { Int(components.seconds * 1000 + components.attoseconds / 1_000_000_000_000_000) }
}
