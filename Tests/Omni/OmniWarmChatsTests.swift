// [warm-chats] Back and straight in again: the same chat, no resume, no "Waking up…".
// [ticket-hedge] A slow ticket is waited for, not cancelled and asked again (and, since step 4, not raced).
// [return-burst] The list's reconnect read waits behind the chat on screen.

import Foundation
import Synchronization
import Testing
@testable import HermesHQNative

@MainActor @Suite(.serialized) struct OmniWarmChatsTests {
    final class Box { let name: String; init(_ name: String) { self.name = name } }

    @Test func theLastFewChatsLeftStayWarmNewestLast() {
        var warm = WarmChats<Box>()
        let now = Date(timeIntervalSince1970: 1_000_000)
        let chats = (0..<(WarmChats<Box>.capacity + 2)).map { Box("c\($0)") }
        var pushedOut: [Box] = []
        for (i, chat) in chats.enumerated() { pushedOut += warm.keep(chat, now: now.addingTimeInterval(Double(i))) }
        #expect(warm.count == WarmChats<Box>.capacity)
        #expect(pushedOut.map(\.name) == ["c0", "c1"], "the oldest go first")
        // Left again: moved to newest, not kept twice.
        warm.keep(chats[2], now: now.addingTimeInterval(10))
        #expect(warm.count == WarmChats<Box>.capacity)
        #expect(warm.keep(Box("x"), now: now.addingTimeInterval(11)).map(\.name) == ["c3"])
    }

    @Test func aWarmChatIsTakenOnceAndGoesColdAfterItsLifetime() {
        var warm = WarmChats<Box>()
        let now = Date(timeIntervalSince1970: 1_000_000)
        let otto = Box("otto"), ivy = Box("ivy")
        warm.keep(otto, now: now)
        warm.keep(ivy, now: now.addingTimeInterval(5))
        #expect(warm.take(now: now.addingTimeInterval(60)) { $0.name == "otto" } === otto)
        #expect(warm.take(now: now.addingTimeInterval(61)) { $0.name == "otto" } == nil, "taken: on screen again")
        #expect(warm.take(now: now.addingTimeInterval(WarmChats<Box>.lifetime + 6)) { $0.name == "ivy" } == nil, "gone cold")
        #expect(warm.count == 0)
        warm.keep(otto, now: now)
        warm.keep(ivy, now: now)
        #expect(warm.removeAll().count == 2 && warm.count == 0)
        warm.keep(otto, now: now)
        warm.remove(otto)
        #expect(warm.count == 0)
    }

    /// The same chat object opened again: drawn at once from its rows, caught up by an activate (no resume, no
    /// first-page read), and its open settles again so the bot list counts it as seen.
    @Test func reopeningAWarmChatNeedsNoResume() async throws {
        let h = try ChatHarness()
        try h.setPage("24", "perf-page-latest-24.json")
        let s = h.make()
        #expect(await h.open())
        let rows = s.messages.count
        #expect(rows > 0)
        let resumes = h.client.calls("session.resume").count
        #expect(resumes == 1)
        var settled = 0
        s.onOpenSettled = { _ in settled += 1 }
        s.stopObserving()
        s.reopenedWarm = true
        s.start()
        s.flushChanges()
        #expect(s.messages.count == rows, "drawn at once from what it holds")
        #expect(await waitUntil { settled == 1 })
        #expect(h.client.calls("session.resume").count == resumes, "no second resume")
        #expect(!s.reopenedWarm)
    }
}

@Suite(.serialized) struct OmniTicketRaceTests {
    nonisolated final class Counter: Sendable {
        let n = Mutex(0)
        func next() -> Int { n.withLock { $0 += 1; return $0 } }
        var value: Int { n.withLock { $0 } }
    }

    /// [step4] A slow first request is waited for: no second request races it.
    @Test func aSlowFirstRequestIsWaitedForNotRaced() async throws {
        let asked = Counter()
        let mints = TicketMints()
        let ticket = try await ticketAfterCarried(carried: [], mints: mints, start: {
            let n = asked.next()
            return TicketMint {
                try await Task.sleep(for: .milliseconds(300))
                return "t-\(n)"
            }
        })
        #expect(ticket == "t-1")
        try await Task.sleep(for: .milliseconds(100))
        #expect(asked.value == 1 && mints.started.count == 1, "one request only")
    }

    @Test func aRequestCarriedFromTheLastStepAnswersThisOne() async throws {
        let carried = TicketMint {
            try await Task.sleep(for: .milliseconds(100))
            return "t-carried"
        }
        let asked = Counter()
        let mints = TicketMints()
        let ticket = try await ticketAfterCarried(carried: [carried], mints: mints, start: {
            _ = asked.next()
            return TicketMint { "t-new" }
        })
        #expect(ticket == "t-carried")
        #expect(asked.value == 0 && mints.started.isEmpty, "no new request beside the one still out")
    }

    @Test func aCarriedRequestThatAlreadyAnsweredIsUsed() async throws {
        let carried = TicketMint { "t-carried" }
        _ = try await carried.value(fresh: .seconds(60))
        let asked = Counter()
        let mints = TicketMints()
        let ticket = try await ticketAfterCarried(carried: [carried], mints: mints, start: {
            _ = asked.next()
            return TicketMint { "t-new" }
        })
        #expect(ticket == "t-carried" && asked.value == 0)
    }

    @Test func aNewRequestGoesOnlyAfterTheCarriedOnesFailed() async throws {
        let failed = TicketMint { throw GatewayFailure.unreachable }
        let stale = TicketMint { "t-stale" }
        _ = try? await stale.value(fresh: .seconds(60))
        try await Task.sleep(for: .milliseconds(150))
        let asked = Counter()
        let mints = TicketMints()
        let ticket = try await ticketAfterCarried(carried: [failed, stale], fresh: .milliseconds(100),
                                                  mints: mints, start: {
            _ = asked.next()
            return TicketMint { "t-new" }
        })
        #expect(ticket == "t-new")
        #expect(asked.value == 1)
    }

    @Test func thisStepsOwnRefusalIsThrownAtOnce() async {
        let mints = TicketMints()
        await #expect(throws: GatewayFailure.self) {
            _ = try await ticketAfterCarried(carried: [], mints: mints, start: {
                TicketMint { throw GatewayFailure.sessionEnded }
            })
        }
        #expect(mints.started.count == 1, "no second request after a refusal")
    }
}

@MainActor @Suite(.serialized) struct OmniReturnBurstTests {
    nonisolated private static func sidebar() -> Data {
        let row: JSONValue = ["id": "a", "profile": "ivy", "title": "Chat", "preview": "hi", "last_active": 1_791_000_000,
                              "started_at": 1_790_999_940, "message_count": 2, "source": "desktop", "pinned": false,
                              "unread": false, "hidden": false, "is_active": false]
        let root: JSONValue = ["recents": ["sessions": [row]], "cron": ["sessions": []], "messaging": ["sessions": []]]
        return try! root.encoded()
    }

    @Test func aReconnectWithAChatOnScreenReadsTheListAMomentLater() async throws {
        let calls = BotsTestBox(0)
        let client = BotsFakeGatewayClient()
        client.onREST { _, _, _, _ in
            calls.mutate { $0 += 1 }
            return Self.sidebar()
        }
        var timing = SessionStoreTiming.fast
        timing.reconnectReadDeferral = .milliseconds(600)
        let store = SessionStore(client: client, account: .botsTestAccount, cacheDirectory: BotsTest.tempDirectory(), timing: timing)
        defer { store.stop() }
        #expect(await BotsTest.waitUntil { store.loadState == .ready && !store.isRefreshing })
        let before = calls.value
        store.setChatFocused(true)
        client.emit("gateway.ready", payload: ["change_events": true])
        try await Task.sleep(for: .milliseconds(250))
        #expect(calls.value == before, "the list read waits behind the chat")
        #expect(await BotsTest.waitUntil(.seconds(2)) { calls.value > before })
        // Past the 3 s reconnect share: the list coming on screen reads at once.
        try await Task.sleep(for: .seconds(3.2))
        #expect(await BotsTest.waitUntil { !store.isRefreshing })
        let again = calls.value
        client.emit("gateway.ready", payload: ["change_events": true])
        try await Task.sleep(for: .milliseconds(100))
        #expect(calls.value == again)
        store.setListVisible(true)
        #expect(await BotsTest.waitUntil(.milliseconds(400)) { calls.value > again })
    }
}
