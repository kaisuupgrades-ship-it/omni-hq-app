// [step4] The Sessions list keeps its saved rows when the sidebar read fails or is slow: no error card in their place,
// and the read is asked again quietly in the background.

import Foundation
import Testing
@testable import HermesHQNative

@MainActor @Suite(.serialized) struct OmniStep4SessionsTests {
    nonisolated private static func row(_ id: String) -> JSONValue {
        ["id": .string(id), "profile": "ivy", "title": "Chat", "preview": "hi", "last_active": 1_791_000_000,
         "started_at": 1_790_999_940, "message_count": 2, "source": "desktop", "pinned": false,
         "unread": false, "hidden": false, "is_active": false]
    }

    nonisolated private static func sidebar(_ ids: [String]) -> Data {
        let root: JSONValue = ["recents": ["sessions": .array(ids.map(row))], "cron": ["sessions": []], "messaging": ["sessions": []]]
        return try! root.encoded()
    }

    /// A first run saves the list, so the next store starts with saved rows.
    private func savedList(in dir: URL) async {
        let client = BotsFakeGatewayClient()
        client.onREST { _, path, _, _ in path == "/api/profiles/sessions/sidebar" ? Self.sidebar(["a", "b"]) : Data("{\"ok\":true}".utf8) }
        let store = SessionStore(client: client, account: .botsTestAccount, cacheDirectory: dir, timing: .fast)
        _ = await BotsTest.waitUntil { store.loadState == .ready }
        store.stop()
        RosterDiskWriter.shared.flush()
    }

    @Test func theSidebarReadHasItsOwnShortTimeout() {
        #expect(SessionStore.sidebarTimeout == 8)
    }

    @Test func aFailedReadKeepsSavedRowsAndAsksAgainQuietly() async throws {
        let dir = BotsTest.tempDirectory()
        await savedList(in: dir)
        let failing = BotsTestBox(true)
        let reads = BotsTestBox(0)
        let client = BotsFakeGatewayClient()
        client.onREST { _, path, _, _ in
            guard path == "/api/profiles/sessions/sidebar" else { return Data("{\"ok\":true}".utf8) }
            reads.mutate { $0 += 1 }
            if failing.value { throw HTTPError(status: 500, body: #"{"detail":"busy"}"#) }
            return Self.sidebar(["a", "b", "c"])
        }
        let store = SessionStore(client: client, account: .botsTestAccount, cacheDirectory: dir, timing: .fast, autoStart: false)
        store.quietRetryDelay = .milliseconds(200)
        #expect(store.holdsRows, "saved rows are on hand before any read")
        store.start()
        _ = await BotsTest.waitUntil { reads.value >= 1 && !store.isRefreshing }
        try await Task.sleep(for: .milliseconds(50))
        if case .failed = store.loadState { Issue.record("a failed read put the list in its failed state over saved rows") }
        #expect(store.holdsRows)
        failing.mutate { $0 = false }
        #expect(await BotsTest.waitUntil { store.sessions.count == 3 }, "the quiet retry read the list again")
        #expect(store.loadState == .ready)
        store.stop()
    }

    @Test func aFailedReadWithNothingSavedStillSaysSo() async throws {
        let client = BotsFakeGatewayClient()
        client.onREST { _, path, _, _ in
            if path == "/api/profiles/sessions/sidebar" { throw HTTPError(status: 500, body: #"{"detail":"busy"}"#) }
            return Data("{\"ok\":true}".utf8)
        }
        let store = SessionStore(client: client, account: .botsTestAccount, cacheDirectory: BotsTest.tempDirectory(), timing: .fast)
        #expect(await BotsTest.waitUntil { if case .failed = store.loadState { return true } else { return false } })
        store.stop()
    }
}
