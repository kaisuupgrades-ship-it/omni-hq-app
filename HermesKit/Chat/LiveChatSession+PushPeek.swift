// [push-peek] The chat's side of PushReplyPeek: the tapped alert's reply drawn under the saved copy (the open's cached
// paint, or a chat already alive when the alert is tapped), and gone again once the gateway's rows are on screen.

import Foundation

extension LiveChatSession {
    /// The tapped alert's reply for this chat as a row to draw under `shown`; nil when there is none or `shown` has it.
    func pushPeekRow(over shown: [ChatMessage], meta: [String: MessageMeta]) -> ChatMessage? {
        guard let stored = storedSessionId, let peek = PushReplyPeek.shared.peek(session: stored),
              let row = PushReplyPeek.placeholder(peek, over: shown, meta: meta) else { return nil }
        AppLog.trace("chat", "push peek for \(AppLog.tag(stored)): the alert's reply (\(peek.text.count) chars, row \(peek.row.map(String.init) ?? "-")) drawn until the chat's rows are read")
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

    /// The gateway's rows are on screen and hold nothing for the peek: it goes.
    func dropPushPeeks(_ why: String) {
        let ids = unmatchedPushPeeks
        guard !ids.isEmpty else { return }
        for id in ids { removeMessage(id) }
        if let stored = storedSessionId { PushReplyPeek.shared.clear(session: stored) }
        AppLog.trace("chat", "push peek \(logIds): \(ids.count) dropped, \(why)")
        changes.markState()
        scheduleFlush()
    }
}
