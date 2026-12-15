// [local-first] The Sessions list moves with the messages the one sync call brought (App/Notifications/MessageSync.swift):
// a chat that got a message moves up with its new time, takes a title the gateway gave it, and reads unread when the
// gateway says nobody has read it since (never the chat on screen), all before the list's own read lands. Only rows
// already listed change: a chat the list doesn't hold yet comes with that read.

import Foundation

extension SessionStore {
    /// The change one synced chat makes to its listed row; nil when it changes nothing.
    nonisolated static func synced(_ row: SidebarSessionRow, with chat: SyncedChat, onScreen: Bool) -> SidebarSessionRow? {
        var next = row
        if let active = chat.lastActive, active > (row.lastActive ?? 0) { next.lastActive = active }
        if let title = chat.title, !title.isEmpty, row.title?.isEmpty ?? true { next.title = title }
        if chat.unread, !onScreen, row.unread != true, (chat.lastActive ?? 0) > (row.lastReadAt ?? 0) { next.unread = true }
        return next == row ? nil : next
    }

    func applySynced(_ chats: [SyncedChat]) {
        var newest: [String: SyncedChat] = [:]
        for chat in chats {
            let key = chat.profile + "\u{0}" + chat.session
            if let had = newest[key], (had.lastActive ?? 0) >= (chat.lastActive ?? 0), had.row >= chat.row { continue }
            newest[key] = chat
        }
        var moved = 0
        for chat in newest.values.prefix(64) {
            let onScreen = chat.session == seenSessionId
            guard let row = listedRow(id: chat.session, profile: chat.profile),
                  Self.synced(row, with: chat, onScreen: onScreen) != nil else { continue }
            updateRow(id: chat.session, profile: chat.profile, forgetsRead: false) { listed in
                if let next = Self.synced(listed, with: chat, onScreen: onScreen) { listed = next }
            }
            moved += 1
        }
        if moved > 0 { AppLog.note("sessions", "synced: \(moved) row(s) moved before the list's read") }
    }
}
