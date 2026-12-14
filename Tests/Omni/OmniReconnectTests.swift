// [standby-ticket] [reply-inbox] Reconnecting like a messaging app: the socket's return dial uses a ticket minted as the
// app went away (no ticket request and no sign-in renewal in front of it), and every finished reply's alert leaves its
// reply on the phone as it arrives, so its chat shows it with no network whether or not the alert was tapped.

import Foundation
import Synchronization
import Testing
@testable import HermesHQNative

@MainActor @Suite(.serialized) struct OmniReconnectTests {
    // MARK: Standby tickets

    @Test func aStandbyLivesAsLongAsTheGatewayAndTheTokenAllowLessTheMargin() throws {
        let now = ContinuousClock.now
        let full = try #require(StandbyTicket.make("t1", granted: 600, tokenLeft: nil, now: now))
        #expect(full.usableUntil == now + .seconds(580))
        let capped = try #require(StandbyTicket.make("t2", granted: 600, tokenLeft: 300, now: now))
        #expect(capped.usableUntil == now + .seconds(280), "never past the access token that minted it")
        #expect(capped.usable(at: now + .seconds(279)))
        #expect(!capped.usable(at: now + .seconds(281)))
        #expect(capped.left(at: now + .seconds(400)) == .zero)
    }

    @Test func aShortGrantIsNotKept() {
        let now = ContinuousClock.now
        #expect(StandbyTicket.make("t", granted: nil, tokenLeft: nil, now: now) == nil, "an older gateway's 30 s ticket")
        #expect(StandbyTicket.make("t", granted: 30, tokenLeft: 600, now: now) == nil)
        #expect(StandbyTicket.make("t", granted: 600, tokenLeft: 50, now: now) == nil, "a token about to expire")
        #expect(StandbyTicket.make("t", granted: 600, tokenLeft: -5, now: now) == nil)
        #expect(StandbyTicket.make("", granted: 600, tokenLeft: nil, now: now) == nil)
        #expect(StandbyTicket.make("t", granted: 600, tokenLeft: Double.nan, now: now) != nil, "an unknown token life is no cap")
    }

    @Test func aTripAwayMintsOnlyWhenTheKeptOneIsRunningOut() throws {
        let now = ContinuousClock.now
        #expect(StandbyTicket.shouldMint(kept: nil, renewed: false, now: now))
        let kept = try #require(StandbyTicket.make("t", granted: 600, tokenLeft: nil, now: now))
        #expect(!StandbyTicket.shouldMint(kept: kept, renewed: false, now: now + .seconds(60)))
        #expect(StandbyTicket.shouldMint(kept: kept, renewed: true, now: now + .seconds(60)), "a renewed token lets it live longer")
        #expect(StandbyTicket.shouldMint(kept: kept, renewed: false, now: now + .seconds(400)))
    }

    // MARK: Reply inbox (pure)

    private func payload(_ dispatch: [String: Any]) -> [AnyHashable: Any] {
        ["aps": ["alert": ["title": "Otto", "body": "The venue confirmed…"]], "dispatch": dispatch]
    }

    @Test func aFinishedReplysWholeTextAndRowAreKept() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let entry = try #require(PushReplyInbox.entry(from: payload(["kind": "turnDone", "session": "20261213_120000_ab12cd",
                                                                     "profile": "otto", "account": "acct-1",
                                                                     "text": "  The venue confirmed Friday at noon.  ", "row": 42]),
                                                      now: now))
        #expect(entry.session == "20261213_120000_ab12cd" && entry.profile == "otto" && entry.account == "acct-1")
        #expect(entry.text == "The venue confirmed Friday at noon.")
        #expect(entry.row == 42 && entry.at == now.timeIntervalSince1970)
        #expect(PushReplyInbox.entry(from: payload(["kind": "turnDone", "session": "s1", "text": "Hi", "row": NSNumber(value: 7)]))?.row == 7)
    }

    @Test func nothingIsKeptWithoutTheReplysWordsAndRow() {
        // Show Previews off: the add-on sends neither the text nor the row.
        #expect(PushReplyInbox.entry(from: payload(["kind": "turnDone", "session": "s1"])) == nil)
        #expect(PushReplyInbox.entry(from: payload(["kind": "turnDone", "session": "s1", "text": "Hi"])) == nil, "no row to match")
        #expect(PushReplyInbox.entry(from: payload(["kind": "turnDone", "session": "s1", "text": "  ", "row": 3])) == nil)
        #expect(PushReplyInbox.entry(from: payload(["kind": "turnDone", "session": "s1", "text": "Hi", "row": 3, "card": 1])) == nil)
        #expect(PushReplyInbox.entry(from: payload(["kind": "approval", "session": "s1", "text": "make clean", "row": 3])) == nil)
        #expect(PushReplyInbox.entry(from: payload(["kind": "turnDone", "session": "../x", "text": "Hi", "row": 3])) == nil)
        #expect(PushReplyInbox.entry(from: payload(["kind": "turnDone", "session": "", "text": "Hi", "row": 3])) == nil)
        #expect(PushReplyInbox.entry(from: ["aps": [String: Any]()]) == nil)
    }

    @Test func aLaterRowReplacesTheKeptOneAndOldOnesGo() {
        func e(_ s: String, row: Int, at: Double) -> PushReplyInbox.Entry {
            PushReplyInbox.Entry(session: s, profile: nil, account: nil, text: "x", row: row, at: at)
        }
        #expect(PushReplyInbox.replaces(e("s", row: 5, at: 1), nil))
        #expect(PushReplyInbox.replaces(e("s", row: 6, at: 1), e("s", row: 5, at: 2)))
        #expect(PushReplyInbox.replaces(e("s", row: 5, at: 3), e("s", row: 5, at: 2)))
        #expect(!PushReplyInbox.replaces(e("s", row: 4, at: 3), e("s", row: 5, at: 2)), "an alert delivered late never hides a newer reply")
        let now = Date(timeIntervalSince1970: 1_000_000)
        let fresh = e("a", row: 1, at: now.timeIntervalSince1970 - 60)
        let stale = e("b", row: 1, at: now.timeIntervalSince1970 - PushReplyInbox.lifetime - 1)
        let (kept, dropped) = PushReplyInbox.live([stale, fresh], now: now)
        #expect(kept == [fresh] && dropped == [stale])
        let many = (0..<(PushReplyInbox.maxChats + 3)).map { e("c\($0)", row: 1, at: now.timeIntervalSince1970 - Double($0)) }
        let capped = PushReplyInbox.live(many, now: now)
        #expect(capped.kept.count == PushReplyInbox.maxChats)
        #expect(capped.dropped.map(\.session) == ["c48", "c49", "c50"])
    }

    // MARK: Reply inbox (Keychain)

    @Test func theInboxKeepsOneReplyPerChatInTheKeychain() throws {
        let inbox = PushReplyInbox(service: "ai.hermes.hq.reply-inbox.tests")
        inbox.removeAll()
        defer { inbox.removeAll() }
        let now = Date()
        #expect(inbox.keep(payload(["kind": "turnDone", "session": "s1", "text": "First", "row": 10]), now: now))
        #expect(inbox.keep(payload(["kind": "turnDone", "session": "s2", "text": "Other chat", "row": 3]), now: now))
        #expect(!inbox.keep(payload(["kind": "turnDone", "session": "s1", "text": "Late, older", "row": 9]), now: now))
        #expect(inbox.keep(payload(["kind": "turnDone", "session": "s1", "text": "Second", "row": 12]), now: now))
        #expect(!inbox.keep(payload(["kind": "turnDone", "session": "s3"]), now: now), "previews off")
        #expect(inbox.read("s1")?.text == "Second")
        #expect(Set(inbox.all(now: now).map(\.session)) == ["s1", "s2"])
        inbox.remove("s1")
        #expect(inbox.read("s1") == nil)
        #expect(inbox.all(now: now).map(\.session) == ["s2"])
        // A day later it is dropped as it is found.
        #expect(inbox.all(now: now.addingTimeInterval(PushReplyInbox.lifetime + 1)).isEmpty)
        #expect(inbox.sessions().isEmpty)
    }

    // MARK: Drawn in the chat

    @Test func anInboxReplyIsDrawnUntilItsChatHoldsTheRow() throws {
        let at = Date().addingTimeInterval(-3 * 3600)
        let peeks = PushReplyPeek.fromInbox([PushReplyInbox.Entry(session: "s1", profile: "otto", account: nil,
                                                                  text: "The venue confirmed Friday at noon.", row: 42,
                                                                  at: at.timeIntervalSince1970)])
        let peek = try #require(peeks.first)
        #expect(peek.row == 42 && peek.profile == "otto" && abs(peek.at.timeIntervalSince(at)) < 0.001)
        // Three hours old: a peek that names its row lasts as long as the inbox keeps it; one without, an hour.
        let store = PushReplyPeek()
        defer { store.clearAll() }
        #expect(store.offer(peek))
        #expect(store.peek(session: "s1")?.text == "The venue confirmed Friday at noon.")
        #expect(PushReplyPeek.lifetime(of: peek) == PushReplyInbox.lifetime)
        var wordsOnly = peek
        wordsOnly.row = nil
        #expect(PushReplyPeek.lifetime(of: wordsOnly) == PushReplyPeek.lifetime)
        // The chat's saved copy has no row 42 yet: drawn. Once it holds row 42 (or anything newer): not.
        let older = ChatMessage(id: "stored-40", role: .assistant, parts: [.text("Earlier")], timestamp: nil, rowId: 40)
        let row = try #require(PushReplyPeek.placeholder(peek, over: [older], meta: [:]))
        #expect(row.rowId == 42 && PushReplyPeek.isPeek(row.id))
        let held = ChatMessage(id: "stored-42", role: .assistant, parts: [.text("The venue confirmed Friday at noon.")],
                               timestamp: nil, rowId: 42)
        #expect(PushReplyPeek.placeholder(peek, over: [older, held], meta: [:]) == nil)
        let newer = ChatMessage(id: "stored-45", role: .user, parts: [.text("Thanks")], timestamp: nil, rowId: 45)
        #expect(PushReplyPeek.placeholder(peek, over: [older, newer], meta: [:]) == nil)
    }
}

// [standby-ticket] End to end against a loopback gateway: going away mints a standby (asking for its longer life), and
// the return's dial upgrades with it before any ticket request; its socket failing (here: no socket route at all, as a
// restarted gateway that forgot the ticket would refuse it) dials again at once with a fresh ticket.
@Suite(.serialized) struct OmniStandbyDialTests {
    nonisolated private static func isTicket(_ r: LoopbackHTTP.Request) -> Bool { r.path == "/api/auth/ws-ticket" }
    nonisolated private static func isSocket(_ r: LoopbackHTTP.Request) -> Bool { r.path.hasPrefix("/api/ws") }

    @Test func theReturnDialsWithTheStandbyTicketFirst() async throws {
        let minted = Mutex(0)
        let server = try LoopbackHTTP { request in
            switch (request.method, request.path) {
            case ("POST", "/api/auth/ws-ticket"):
                let n = minted.withLock { n in n += 1; return n }
                let standby = String(decoding: request.body, as: UTF8.self).contains("ttl_seconds")
                return (200, Data("{\"ticket\":\"t-\(n)\",\"ttl_seconds\":\(standby ? 600 : 30)}".utf8))
            default: return (404, Data(#"{"detail":"Not Found"}"#.utf8))
            }
        }
        let port = try await server.start()
        defer { server.stop() }
        let vault = Fixtures.testVault("standby-ticket-return")
        let client = LiveGatewayClient(stored: StoredAccount(url: "http://127.0.0.1:\(port)", username: "tester"),
                                       transport: HTTPTransport(), vault: vault, verified: false, watchNetwork: false)
        defer { client.shutdown(); vault.removeAll() }
        try await eventually(within: 5, "the first dial's upgrade") { server.requests.contains { Self.isSocket($0) } }

        await client.debugConnection.handle(.enteredBackground(granted: true))
        try await eventually(within: 5, "the standby mint") { server.requests.filter { Self.isTicket($0) }.count == 2 }
        let asked = try #require(server.requests.filter { Self.isTicket($0) }.last)
        #expect(String(decoding: asked.body, as: UTF8.self).contains("\"ttl_seconds\":600"))
        await client.debugConnection.handle(.backgroundExpired)
        try await eventually(within: 3, "paused") { client.state == .offline(reason: GatewayFailure.paused.code) }

        let mark = server.requests.count
        client.appDidBecomeActive()
        try await eventually(within: 5, "the return's upgrade") { server.requests.dropFirst(mark).contains { Self.isSocket($0) } }
        let after = server.requests.dropFirst(mark).filter { Self.isTicket($0) || Self.isSocket($0) }
        #expect(after.first.map { Self.isSocket($0) } == true, "the return upgraded before asking for any ticket")
        // The standby's socket failed before ready: a fresh ticket at once, not after the retry ladder's 3 s.
        let failed = ContinuousClock.now
        try await eventually(within: 2.5, "a fresh ticket") { server.requests.filter { Self.isTicket($0) }.count >= 3 }
        #expect(failed.duration(to: .now) < .seconds(2.5))
    }
}
