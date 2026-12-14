// [warm-chats] Leaving a chat and going straight back in redid the whole open (stored id, session.resume, first page)
// and the bot's row said "Waking up…" meanwhile. The last few chats left stay warm for ten minutes instead: going in
// again returns the same chat, drawn at once from what it holds, and its reopen catches up in the background (the
// runtime's activate and the rows after the last one it has, LiveChatSession.start → reconnect "reopen").

import UIKit

extension AppModel {
    /// A chat that left the screen: kept warm when it opened well and is an app chat (not a thread, a group's, a test's).
    func keepWarm(_ chat: LiveChatSession) {
        guard chat.keepsQueue, !chat.observing, !chat.drainingAway, chat.openSettled, chat.openError == nil, !chat.chatGone,
              chat.storedSessionId != nil, !chat.menus.isThread, client != nil else { return }
        watchMemoryForWarmChats()
        let out = warmChats.keep(chat)
        AppLog.trace("chat", "warm: kept \(chat.logIds) (\(warmChats.count) warm\(out.isEmpty ? "" : ", \(out.count) let go"))")
    }

    /// The warm chat `matches` picks, ready to go on screen again; nil when none.
    func takeWarm(where matches: (LiveChatSession) -> Bool) -> LiveChatSession? {
        guard let chat = warmChats.take(where: { matches($0) && !$0.observing }) else { return nil }
        chat.reopenedWarm = true
        AppLog.note("chat", "warm reopen \(chat.logIds): same chat, no resume")
        return chat
    }

    /// A chat back on screen is not warm any more (a second open of its chat builds its own).
    func chatNoLongerWarm(_ chat: LiveChatSession) { warmChats.remove(chat) }

    func dropWarmChats(_ why: String) {
        let gone = warmChats.removeAll()
        if !gone.isEmpty { AppLog.note("chat", "warm: \(gone.count) let go (\(why))") }
    }

    private func watchMemoryForWarmChats() {
        guard warmMemoryObserver == nil else { return }
        warmMemoryObserver = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                                                    object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.dropWarmChats("memory warning") }
        }
    }
}
