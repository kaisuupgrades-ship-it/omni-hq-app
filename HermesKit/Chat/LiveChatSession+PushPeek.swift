// [push-peek] The chat's side of PushReplyPeek: the tapped alert's reply drawn under the saved copy (the open's cached
// paint, or a chat already alive when the alert is tapped), and gone again once the gateway's rows are on screen.

import Foundation

extension LiveChatSession {
    /// The tapped alert's reply for this chat as a row to draw under `shown`; nil when there is none or `shown` has it.
    func pushPeekRow(over shown: [ChatMessage], meta: [String: MessageMeta]) -> ChatMessage? {
        guard let stored = storedSessionId, let peek = PushReplyPeek.shared.peek(session: stored) else { return nil }
        // [delivered-peeks] Rows read from the gateway after the alert came are the truth: they hold its reply, or the
        // chat moved on since.
        if let synced = lastSyncAt, synced >= peek.at { return nil }
        guard let row = PushReplyPeek.placeholder(peek, over: shown, meta: meta, aliased: Set(aliases.values)) else { return nil }
        AppLog.trace("chat", "push peek for \(AppLog.tag(stored)): the alert's reply (\(peek.text.count) chars, row \(peek.row.map(String.init) ?? "-")) drawn until the chat's rows are read")
        TapTimeline.shared.mark("painted", chat: stored, detail: "alert reply drawn")   // [tap-ready]
        return row
    }

    func listenForPushPeeks() {
        guard pushPeekObserver == nil else { return }
        pushPeekObserver = NotificationCenter.default.addObserver(forName: PushReplyPeek.arrived, object: nil, queue: .main) { [weak self] note in
            let session = note.userInfo?["session"] as? String
            MainActor.assumeIsolated { self?.pushPeekArrived(session: session) }
        }
    }

    /// An alert for this chat was tapped while the chat is alive (on screen when the app left, or kept warm).
    func pushPeekArrived(session: String?) {
        guard let session, let stored = storedSessionId, session == stored || session == resolvedStoredId || session == pageSessionId,
              let row = pushPeekRow(over: messages, meta: metaById) else { return }
        appendMessage(row)
        changes.markState()
        scheduleFlush()
    }

    /// The peek rows on screen not yet matched to a stored row.
    var unmatchedPushPeeks: [String] {
        let aliased = Set(aliases.values)
        return messages.filter { PushReplyPeek.isPeek($0.id) && !aliased.contains($0.id) }.map(\.id)
    }

    /// The gateway's rows are on screen and hold nothing for the peek: it goes. `reach` ([newest-stays]): how far the
    /// rows read reach; a peek they don't reach (its row is newer than any of them) stays until rows that do.
    func dropPushPeeks(_ why: String, reach: TranscriptMerge.Reach? = nil) {
        let unmatched = unmatchedPushPeeks
        let ids = reach.map { r in unmatched.filter { id in indexById[id].map { r.reaches(messages[$0]) } ?? true } } ?? unmatched
        if ids.count < unmatched.count {
            AppLog.trace("chat", "push peek \(logIds): \(unmatched.count - ids.count) kept, the rows read (through row \(reach?.row.map(String.init) ?? "-")) don't reach it")
        }
        guard !ids.isEmpty else { return }
        for id in ids { removeMessage(id) }
        if ids.count == unmatched.count, let stored = storedSessionId { PushReplyPeek.shared.clear(session: stored) }
        AppLog.trace("chat", "push peek \(logIds): \(ids.count) dropped, \(why)")
        changes.markState()
        scheduleFlush()
    }
}

extension LiveChatSession {
    /// [return-read] Back in the app with this chat on screen: its newest rows are read now over REST (a 1-row probe,
    /// 24 rows when it moved), beside the socket's dial, not after `gateway.ready` (build 128: ticket p50 1.1 s, p90
    /// 8 s; on a busy computer up to 20 s before the chat read anything). The reconnect still runs when the socket is
    /// back; its own read then finds the rows already shown.
    func readTailOnReturn() {
        guard observing, openSettled, !chatGone else { return }
        AppLog.trace("history", "return read \(logIds): tail read started before the socket is back")
        OutageGate.$userAsked.withValue(true) { startRefresh(force: !unmatchedPushPeeks.isEmpty) }
    }
}
