// [newest-stays] Build 131 (Jon, 2026-12-15): "The latest message will randomly disappear then reappear." The phone's log
// (#850fe4, 23:34): the alert's reply (row 9233) was drawn as a peek and matched to its stored row, keeping its
// `local-push-9233` id; the turn-end read for the next prompt (rows 9395…9396) counted that matched row as unstored and
// dropped it ("over 12 shown → 11"), until a later read or a reopen held row 9233 again. A shown message may only give
// way to its own stored copy: never to a page that doesn't hold it or doesn't reach it.

import Foundation
import Testing
@testable import HermesHQNative

@MainActor @Suite(.serialized) struct OmniNewestStaysTests {
    private func row(_ id: Int, _ role: ChatMessage.Role, _ text: String, at: Date? = nil) -> ChatMessage {
        ChatMessage(id: "stored-row-\(id)-\(role.rawValue)", role: role, parts: [.text(text)], timestamp: at, rowId: id)
    }

    private func peek(_ row: Int?, _ text: String = "The venue confirmed Friday at…", at: Date? = nil) -> ChatMessage {
        ChatMessage(id: "local-push-\(row.map(String.init) ?? "1765")", role: .assistant, parts: [.text(text)], timestamp: at, rowId: row)
    }

    @Test func aMatchedAlertReplyStaysWhenTheNextTurnsPageLands() {
        // The alert's reply (row 2) is already matched to its stored copy; the next prompt and its reply are live rows.
        let user = row(1, .user, "Book the venue")
        let matched = ChatMessage(id: "local-push-2", role: .assistant, parts: [.text("The venue confirmed Friday at noon.")],
                                  timestamp: nil, rowId: 2)
        let liveUser = ChatMessage(id: "local-user-1", role: .user, parts: [.text("Thanks, book it")], timestamp: nil, rowId: nil)
        let liveReply = ChatMessage(id: "local-assistant-1", role: .assistant, parts: [.text("Booked.")], timestamp: nil, rowId: 4)
        // The turn-end read: only the new turn's rows (the page is cut at its prompt).
        let fresh = [row(3, .user, "Thanks, book it"), row(4, .assistant, "Booked.")]
        let g = TranscriptMerge.graft(fresh: fresh, freshMeta: [:], onto: [user, matched, liveUser, liveReply], previousMeta: [:],
                                      aliases: ["stored-row-2-assistant": "local-push-2"], replaceAll: false)
        #expect(g.messages.map(\.id) == ["stored-row-1-user", "local-push-2", "local-user-1", "local-assistant-1"],
                "the matched reply keeps its place; the new turn's live rows take their stored rows")
        #expect(g.aliases["stored-row-2-assistant"] == "local-push-2", "still matched to its stored row")
        #expect(g.aliases["stored-row-3-user"] == "local-user-1")
        #expect(g.aliases["stored-row-4-assistant"] == "local-assistant-1")
    }

    @Test func aMatchedLiveReplyKeepsItsPlaceWhenThePageMeetsTheScreenAboveIt() {
        // A live reply matched to row 4 sits above the page's anchor (row 5): it is a stored message, kept in order.
        let shown = [row(3, .user, "One"), ChatMessage(id: "local-assistant-7", role: .assistant, parts: [.text("Done one.")], timestamp: nil, rowId: 4),
                     row(5, .user, "Two")]
        let fresh = [row(5, .user, "Two"), row(6, .assistant, "Done two.")]
        let g = TranscriptMerge.graft(fresh: fresh, freshMeta: [:], onto: shown, previousMeta: [:],
                                      aliases: ["stored-row-4-assistant": "local-assistant-7"], replaceAll: false)
        #expect(g.messages.map(\.id) == ["stored-row-3-user", "local-assistant-7", "stored-row-5-user", "stored-row-6-assistant"])
    }

    @Test func aPageThatDoesNotReachTheAlertsReplyLeavesItDrawn() {
        let shown = [row(1, .user, "Book the venue"), row(2, .assistant, "On it."), peek(9)]
        // Read before the reply was stored: through row 2.
        let stale = TranscriptMerge.graft(fresh: [row(1, .user, "Book the venue"), row(2, .assistant, "On it.")], freshMeta: [:],
                                          onto: shown, previousMeta: [:], aliases: [:], replaceAll: false)
        #expect(stale.messages.map(\.id) == ["stored-row-1-user", "stored-row-2-assistant", "local-push-9"], "the newest message stays")
        // The open's wholesale page does the same.
        let open = TranscriptMerge.graft(fresh: [row(2, .assistant, "On it.")], freshMeta: [:], onto: shown, previousMeta: [:],
                                         aliases: [:], replaceAll: true)
        #expect(open.messages.last?.id == "local-push-9")
        // A page that reaches past row 9 and doesn't hold it: the peek goes (the page is the truth).
        let past = TranscriptMerge.graft(fresh: [row(1, .user, "Book the venue"), row(2, .assistant, "On it."), row(10, .user, "Next")],
                                         freshMeta: [:], onto: shown, previousMeta: [:], aliases: [:], replaceAll: false)
        #expect(!past.messages.contains { PushReplyPeek.isPeek($0.id) })
        // The page as read, before a running turn's cut, decides: reaching row 9 there drops it too.
        let cut = TranscriptMerge.graft(fresh: [row(1, .user, "Book the venue"), row(2, .assistant, "On it.")], freshMeta: [:],
                                        onto: shown, previousMeta: [:], aliases: [:], replaceAll: false,
                                        reach: TranscriptMerge.Reach(row: 12, at: nil))
        #expect(!cut.messages.contains { PushReplyPeek.isPeek($0.id) })
    }

    @Test func aRowlessAlertReplyIsJudgedByTime() {
        let alertAt = Date(timeIntervalSince1970: 1_800_000_100)
        let shown = [row(1, .user, "Book the venue", at: alertAt.addingTimeInterval(-60)), peek(nil, at: alertAt)]
        let older = TranscriptMerge.graft(fresh: [row(1, .user, "Book the venue", at: alertAt.addingTimeInterval(-60))], freshMeta: [:],
                                          onto: shown, previousMeta: [:], aliases: [:], replaceAll: false)
        #expect(older.messages.last?.id == "local-push-1765", "every row of the page predates the alert")
        let newer = TranscriptMerge.graft(fresh: [row(1, .user, "Book the venue", at: alertAt.addingTimeInterval(-60)),
                                                  row(2, .user, "Later", at: alertAt.addingTimeInterval(30))],
                                          freshMeta: [:], onto: shown, previousMeta: [:], aliases: [:], replaceAll: false)
        #expect(!newer.messages.contains { PushReplyPeek.isPeek($0.id) })
    }

    @Test func aMatchedAlertReplyDoesNotBlockTheNextOne() throws {
        let shown = [row(1, .user, "Book the venue"), peek(2), row(3, .user, "And lunch?")]
        let next = PushPeek(session: "s1", profile: nil, text: "Lunch is booked.", row: 5, at: Date())
        #expect(PushReplyPeek.placeholder(next, over: shown, meta: [:]) == nil, "an unmatched peek on screen still blocks")
        let drawn = try #require(PushReplyPeek.placeholder(next, over: shown, meta: [:], aliased: ["local-push-2"]))
        #expect(drawn.id == "local-push-5")
        // The matched one counts as stored: a reply it already covers isn't drawn again.
        let old = PushPeek(session: "s1", profile: nil, text: "x", row: 2, at: Date())
        #expect(PushReplyPeek.placeholder(old, over: shown, meta: [:], aliased: ["local-push-2"]) == nil)
    }

    @Test func theChatKeepsItsNewestMessageAcrossTheNextTurnsRead() throws {
        let h = try ChatHarness(stored: "20261215_233400_newest01")
        defer { PushReplyPeek.shared.clear(session: h.stored) }
        PushReplyPeek.shared.put(PushPeek(session: h.stored, profile: "default", text: "The venue confirmed Friday at…", row: 2, at: Date()))
        let s = h.make()
        s.applyCachedPaint(TranscriptEntry(messages: [row(1, .user, "Book the venue")], meta: [:], savedAt: Date()))
        #expect(s.messages.map(\.id) == ["stored-row-1-user", "local-push-2"])
        // The chat's rows: the peek takes its stored row's words and keeps its place.
        s.replaceTranscript(with: HydratedPage(messages: [row(1, .user, "Book the venue"), row(2, .assistant, "The venue confirmed Friday at noon.")],
                                               meta: [:]), replaceAll: false)
        #expect(s.messages.map(\.id) == ["stored-row-1-user", "local-push-2"])
        #expect(s.unmatchedPushPeeks.isEmpty)
        // The next turn's read holds only that turn: the reply above it stays.
        s.replaceTranscript(with: HydratedPage(messages: [row(3, .user, "Thanks"), row(4, .assistant, "You're welcome.")], meta: [:]),
                            replaceAll: false)
        #expect(s.messages.map(\.id) == ["stored-row-1-user", "local-push-2", "stored-row-3-user", "stored-row-4-assistant"])
        #expect(s.messages[1].plainText == "The venue confirmed Friday at noon.")
    }

    @Test func aSavedCopyPageShortOfTheAlertKeepsItsReply() throws {
        let h = try ChatHarness(stored: "20261215_233400_newest02")
        defer { PushReplyPeek.shared.clear(session: h.stored) }
        PushReplyPeek.shared.put(PushPeek(session: h.stored, profile: nil, text: "Lunch is booked.", row: 9, at: Date()))
        let s = h.make()
        s.applyCachedPaint(TranscriptEntry(messages: [row(1, .user, "Book lunch"), row(2, .assistant, "On it.")], meta: [:], savedAt: Date()))
        #expect(s.unmatchedPushPeeks == ["local-push-9"])
        s.dropPushPeeks("test", reach: TranscriptMerge.Reach(row: 2, at: nil))
        #expect(s.messages.last?.id == "local-push-9", "rows through 2 can't say row 9 isn't there")
        #expect(PushReplyPeek.shared.peek(session: h.stored) != nil, "still owed for a reopen")
        s.dropPushPeeks("test", reach: TranscriptMerge.Reach(row: 10, at: nil))
        #expect(s.unmatchedPushPeeks.isEmpty)
        #expect(PushReplyPeek.shared.peek(session: h.stored) == nil)
    }

    @Test func theSyncCallRidesTheControlPool() {
        #expect(GatewayAddress.isControlPath("/api/plugins/hermes-hq-push/sync"))
        #expect(GatewayAddress.isControlPath(PushPolicy.route + MessageSync.route))
        #expect(!GatewayAddress.isControlPath("/api/plugins/hermes-hq-push/logs"))
        #expect(!GatewayAddress.isControlPath("/api/plugins/hermes-hq-push/sync-extra"))
    }
}
