// [local-first] Every message reaches the phone as it is written and every chat paints from the phone: a reply too
// long for its alert is read whole by the notification extension with the pass the alert carries, and one cheap call
// brings every message since the phone's cursor across every bot and chat (App/Notifications/MessageSync.swift).

import CryptoKit
import Foundation
import Testing
@testable import HermesHQNative

@MainActor @Suite(.serialized) struct OmniLocalFirstTests {
    private func host() -> PushFetchHosts.Host { .init(url: "https://otto.example.com/", route: PushPolicy.route) }

    private func longAlert(_ extra: [String: Any] = [:]) -> [AnyHashable: Any] {
        var dispatch: [String: Any] = ["kind": "turnDone", "session": "20261215_101500_abcdef", "profile": "otto",
                                       "account": "acct", "row": 812, "long": 9000, "fetch": "hqpf1.device-0001.1797400000.abcDEF-123"]
        for (k, v) in extra { dispatch[k] = v }
        return ["dispatch": dispatch]
    }

    // MARK: The extension's fetch

    @Test func aLongReplysAlertPlansOneReadOfItsOwnRow() throws {
        let plan = try #require(PushFetch.plan(longAlert(), host: { _ in self.host() }))
        #expect(plan.row == 812 && plan.session == "20261215_101500_abcdef" && plan.profile == "otto")
        let url = plan.url.absoluteString
        #expect(url.hasPrefix("https://otto.example.com/api/plugins/hermes-hq-push/fetch?"))
        #expect(url.contains("row=812") && url.contains("profile=otto") && url.contains("session=20261215_101500_abcdef"))
        let request = PushFetch.request(plan)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer hqpf1.device-0001.1797400000.abcDEF-123")
        #expect(request.timeoutInterval <= 15, "inside the extension's ~30 s, with room to show the alert")
    }

    @Test func nothingIsReadWithoutALongReplyAPassARowOrAnAddress() {
        let any: (String) -> PushFetchHosts.Host? = { _ in self.host() }
        #expect(PushFetch.plan(longAlert(["text": "All of it."]), host: any) == nil, "the alert carried it whole")
        #expect(PushFetch.plan(longAlert(["fetch": "Bearer x\r\nHost: evil"]), host: any) == nil)
        #expect(PushFetch.plan(longAlert(["row": 0]), host: any) == nil)
        #expect(PushFetch.plan(longAlert(["kind": "approval"]), host: any) == nil)
        #expect(PushFetch.plan(longAlert(["card": ["id": "c"]]), host: any) == nil)
        #expect(PushFetch.plan(longAlert(), host: { _ in nil }) == nil, "no address kept for that account")
        var noLong = longAlert()
        var dispatch = noLong["dispatch"] as! [String: Any]
        dispatch["long"] = nil
        noLong["dispatch"] = dispatch
        #expect(PushFetch.plan(noLong, host: any) == nil, "previews off: no length, no pass")
        #expect(PushFetch.plan(longAlert(["kind": "sync"]), host: any) != nil, "a quiet message push reads the same way")
        #expect(PushFetch.url(.init(url: "ftp://x", route: "/r"), session: "s", profile: nil, row: 1) == nil)
    }

    @Test func onlyTheRowAskedForInTheChatAskedForIsKept() throws {
        let plan = try #require(PushFetch.plan(longAlert(), host: { _ in self.host() }))
        let key = Data((0..<32).map { UInt8($0) })
        func sealed(_ rows: [[String: Any]]) throws -> Data {
            let inner = try JSONSerialization.data(withJSONObject: ["rows": rows])
            let box = try #require(try AES.GCM.seal(inner, using: SymmetricKey(data: key), authenticating: PushSeal.aad).combined)
            let outer: [String: Any] = ["seal": ["v": 1, "kid": PushSeal.kid(key), "box": box.base64EncodedString()]]
            return try JSONSerialization.data(withJSONObject: outer)
        }
        let whole = String(repeating: "A long answer. ", count: 300)
        #expect(PushFetch.text(from: try sealed([["row": 812, "session": plan.session, "text": whole]]), plan: plan, keys: [key])
                == whole.trimmingCharacters(in: .whitespaces))
        #expect(PushFetch.text(from: try sealed([["row": 813, "session": plan.session, "text": "x"]]), plan: plan, keys: [key]) == nil)
        #expect(PushFetch.text(from: try sealed([["row": 812, "session": "other", "text": "x"]]), plan: plan, keys: [key]) == nil)
        #expect(PushFetch.text(from: try sealed([["row": 812, "session": plan.session, "text": "x"]]), plan: plan,
                               keys: [Data(repeating: 9, count: 32)]) == nil, "another phone's key opens nothing")
        #expect(PushFetch.text(from: Data("{\"rows\":[{\"row\":812}]}".utf8), plan: plan, keys: [key]) == nil, "never unsealed")
        let entry = PushFetch.entry(plan, text: "Whole.", now: Date(timeIntervalSince1970: 100))
        #expect(entry.row == 812 && entry.account == "acct" && entry.at == 100)
    }

    // MARK: The one sync call

    @Test func aSyncPageParsesAndKeepsOnlyEachChatsNewestMessage() throws {
        let page = try #require(SyncPage.parse([
            "cursor": "c2", "more": false, "fresh": false,
            "messages": [
                ["profile": "otto", "session": "s1", "row": 10, "text": "Checking.", "at": 100.0, "final": false],
                ["profile": "otto", "session": "s1", "row": 12, "text": "Booked.", "at": 102.0, "final": true],
                ["profile": "ivy", "session": "s2", "row": 11, "text": "Sent.", "at": 101.0],
                ["profile": "ivy", "session": "s3", "row": 13, "text": "   "],
                ["profile": "ivy", "session": "../x", "row": 14, "text": "no"]],
            "sessions": [["profile": "otto", "session": "s1", "row": 12, "title": "Venue", "last_active": 102.0, "unread": true]]]))
        #expect(page.cursor == "c2" && page.messages.count == 3 && page.chats.count == 1)
        let kept = SyncPage.newestPerChat(page.messages, account: "acct", now: Date(timeIntervalSince1970: 200))
        #expect(kept.map(\.row) == [11, 12], "one per chat, oldest first, by row id: no second copy")
        #expect(kept.last?.text == "Booked." && kept.last?.at == 102)
        #expect(SyncPage.newestPerChat(page.messages, account: nil, skip: "s1").map(\.session) == ["s2"],
                "the chat on screen draws its own rows")
        #expect(SyncPage.parse(["messages": []]) == nil, "no cursor, no page")
        #expect(SyncPage.newestPerChat([SyncedMessage(profile: "p", session: "s", row: 1, text: "x", at: 9e12, final: true)],
                                       account: nil, now: Date(timeIntervalSince1970: 50)).first?.at == 50, "never from the future")
    }

    @Test func aSyncedChatMovesItsListedRowUpOnlyForward() {
        let row = SidebarSessionRow(id: "s1", profile: "otto", title: nil, source: "desktop")
        var listed = row
        listed.lastActive = 100
        listed.lastReadAt = 90
        let chat = SyncedChat(profile: "otto", session: "s1", row: 12, title: "Venue", lastActive: 120, unread: true)
        let next = SessionStore.synced(listed, with: chat, onScreen: false)
        #expect(next?.lastActive == 120 && next?.title == "Venue" && next?.unread == true)
        #expect(SessionStore.synced(listed, with: chat, onScreen: true)?.unread != true, "never unread on screen")
        var newer = listed
        newer.lastActive = 200
        newer.title = "Kept"
        newer.unread = true
        #expect(SessionStore.synced(newer, with: chat, onScreen: false) == nil, "an older answer never moves a row back")
    }

    @Test func theAddOnSaysWhenItServesLocalFirst() {
        #expect(PushPolicy.localFirst(["localFirst": true]))
        #expect(!PushPolicy.localFirst(["localFirst": false]) && !PushPolicy.localFirst([:]) && !PushPolicy.localFirst(nil))
    }

    @Test func syncIsAskedOnlyOfAnAddOnThatOffersItAndForgetsOnSignOut() async {
        let defaults = UserDefaults(suiteName: "omni.localfirst.\(UUID().uuidString)")!
        let sync = MessageSync(defaults: defaults)
        var asked: [String] = []
        let call: MessageSync.Call = { path, method, body in
            asked.append(method + " " + path)
            return (200, ["cursor": "c1", "messages": [], "sessions": [], "more": false])
        }
        sync.activate(owner: "acct", call: call)
        await sync.runNow(why: "test")
        #expect(asked.isEmpty, "an add-on that never said localFirst is never asked")
        sync.setOffered(true, owner: "acct")
        await sync.runNow(why: "test")
        #expect(asked.last == "POST /api/plugins/hermes-hq-push/sync")
        #expect(defaults.string(forKey: "omni.sync.cursor.acct") == "c1")
        sync.deactivate(forget: "acct")
        #expect(defaults.string(forKey: "omni.sync.cursor.acct") == nil && !sync.offered("acct"))
    }
}
