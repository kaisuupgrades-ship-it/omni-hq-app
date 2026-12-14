// [delivered-peeks] [open-reads] [reopen] [return-read] Coming back to the app shows what is new without waiting for the
// socket: the replies waiting in Notification Center are drawn in their chats, the opened chat's own read is never held
// by the outage gate (nor is the gate started by reads that timed out while the app was suspended), and a chat closed
// and opened again joins the read the first open made.

import Foundation
import Synchronization
import Testing
@testable import HermesHQNative

@MainActor @Suite(.serialized) struct OmniReturnReadsTests {
    // MARK: Delivered alerts

    private func alert(_ dispatch: [String: Any], title: String = "Otto", body: String = "The venue confirmed Friday at noon.",
                       at: Date) -> (info: [AnyHashable: Any], shown: (title: String, body: String)?, at: Date) {
        // As the notification extension leaves it: the payload opened, its own `aps.alert` still the sealed stand-in.
        (info: ["aps": ["alert": ["title": "Omni", "body": "New notification"]], "dispatch": dispatch],
         shown: (title: title, body: body), at: at)
    }

    @Test func eachChatKeepsItsNewestDeliveredReply() throws {
        let now = Date()
        let peeks = PushReplyPeek.newestPerChat([
            alert(["kind": "turnDone", "session": "s1", "text": "First reply", "row": 10], at: now.addingTimeInterval(-120)),
            alert(["kind": "turnDone", "session": "s1", "text": "Second reply", "row": 14], at: now.addingTimeInterval(-30)),
            alert(["kind": "turnDone", "session": "s2"], at: now.addingTimeInterval(-60)),
            alert(["kind": "approval", "session": "s3"], at: now),
            alert(["kind": "turnDone", "session": "s4", "card": 1], at: now),
        ])
        #expect(peeks.map(\.session) == ["s2", "s1"], "oldest first, one per chat, replies only")
        let s1 = try #require(peeks.last)
        #expect(s1.text == "Second reply" && s1.row == 14)
        #expect(s1.at == now.addingTimeInterval(-30), "dated when it was delivered")
        // No whole text in the payload: the words the alert was shown with, not the sealed stand-in.
        #expect(peeks.first?.text == "The venue confirmed Friday at noon.")
        // Previews off: the alert showed no reply words, so there is nothing to draw.
        #expect(PushReplyPeek.newestPerChat([alert(["kind": "turnDone", "session": "s5"], title: "", body: "New reply", at: now)])
            .isEmpty)
    }

    @Test func anOfferNeverReplacesANewerPeek() {
        let store = PushReplyPeek()
        defer { store.clearAll() }
        let now = Date()
        #expect(store.offer(PushPeek(session: "s1", profile: nil, text: "Tapped", row: 20, at: now)))
        #expect(!store.offer(PushPeek(session: "s1", profile: nil, text: "Delivered earlier", row: 18, at: now.addingTimeInterval(-40))))
        #expect(store.peek(session: "s1")?.text == "Tapped")
        #expect(store.offer(PushPeek(session: "s1", profile: nil, text: "Later", row: 22, at: now.addingTimeInterval(5))))
        #expect(store.peek(session: "s1")?.row == 22)
        #expect(!store.offer(PushPeek(session: "s2", profile: nil, text: "Old", row: nil, at: now.addingTimeInterval(-PushReplyPeek.lifetime - 1))))
        #expect(store.peek(session: "s2") == nil)
    }

    private func row(_ id: Int, _ role: ChatMessage.Role, _ text: String) -> ChatMessage {
        ChatMessage(id: "stored-row-\(id)-\(role.rawValue)", role: role, parts: [.text(text)], timestamp: nil, rowId: id)
    }

    @Test func rowsReadAfterTheAlertCameAreTheTruth() throws {
        let h = try ChatHarness(stored: "20261213_230000_peek0003")
        defer { PushReplyPeek.shared.clear(session: h.stored) }
        let s = h.make()
        s.applyCachedPaint(TranscriptEntry(messages: [row(1, .user, "Book the venue")], meta: [:], savedAt: Date()))
        s.lastSyncAt = Date()
        PushReplyPeek.shared.offer(PushPeek(session: h.stored, profile: nil, text: "Delivered before the read", row: nil,
                                            at: Date().addingTimeInterval(-90)))
        s.pushPeekArrived(session: h.stored)
        #expect(!s.messages.contains { PushReplyPeek.isPeek($0.id) }, "the chat read its rows after that alert")
        PushReplyPeek.shared.offer(PushPeek(session: h.stored, profile: nil, text: "Delivered after the read", row: nil,
                                            at: Date().addingTimeInterval(1)))
        s.pushPeekArrived(session: h.stored)
        #expect(s.messages.last?.plainText == "Delivered after the read")
    }

    // MARK: Outage gate

    nonisolated private final class Clock: Sendable {
        let now = Mutex<TimeInterval>(1_000)
        func advance(_ seconds: TimeInterval) { now.withLock { $0 += seconds } }
    }

    @Test func aReadThatTimedOutWhileTheAppWasAwayStartsNoOutage() {
        let clock = Clock()
        let gate = OutageGate(now: { clock.now.withLock { $0 } })
        let began = gate.generation
        clock.advance(90)
        gate.wake()                                   // back in the app; the read sent before it fails now
        gate.note(failure: .timeout, began: began)
        #expect(!gate.state.down, "it ran out its time while iOS had the app suspended")
        #expect(gate.admit())
        // A return wakes the gate twice (coming forward, then active): a read begun between the two still counts.
        let during = gate.generation
        clock.advance(0.8)
        gate.wake()
        gate.note(failure: .timeout, began: during)
        #expect(gate.state.down)
        // The next return starts a new count.
        clock.advance(60)
        gate.wake()
        #expect(gate.generation == during + 1)
    }

    @Test func theOpenedChatsReadIsNeverHeld() async throws {
        let vault = Fixtures.testVault("return-reads-gate")
        vault.removeAll()
        defer { vault.removeAll() }
        let stored = StoredAccount(url: "http://127.0.0.1:1", username: "fleet",
                                   cookies: [SavedCookie(name: "hermes_session_rt", value: "keep-me", domain: "127.0.0.1")])
        try vault.save(stored)
        let client = LiveGatewayClient(stored: stored, transport: HTTPTransport(), vault: vault, verified: false, watchNetwork: false)
        defer { client.shutdown() }
        func read() async -> GatewayFailure? {
            do {
                _ = try await client.get("/api/status", [])
                return nil
            } catch {
                return (error as? GatewayFailure) ?? GatewayFailure.from(error)
            }
        }
        var held = false
        for _ in 0..<4 where !held { held = await read()?.isHeld == true }
        #expect(held, "nothing answers there: reads are held")
        for _ in 0..<3 {
            let asked = await OutageGate.$userAsked.withValue(true) { await read() }
            #expect(asked != nil && asked?.isHeld == false, "the person's own read goes to the network: \(String(describing: asked))")
        }
    }

    // MARK: Reopen

    @Test func aChatOpenedAgainJoinsTheFirstOpensRead() {
        let flights = HistoryFlights()
        let key = HistoryFlights.Key(account: "a", profile: "default", storedId: "s1")
        let read = Task<HistoryFlights.Answer, any Error> {
            try await Task.sleep(for: .seconds(30))
            throw CancellationError()
        }
        defer { read.cancel() }
        flights.share(key, read)
        #expect(flights.has(key))
        #expect(flights.take(key) == read, "the second open takes the read that is still out")
        #expect(flights.take(key) == nil, "once")
        let other = Task<HistoryFlights.Answer, any Error> { throw CancellationError() }
        flights.share(key, read)
        flights.share(key, other)
        #expect(flights.take(key) == read, "a read already out is not replaced")
    }
}
