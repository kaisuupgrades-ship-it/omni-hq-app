// [warm-chats] Chats left a moment ago stay warm: going Back and in again reuses the same chat (its rows, its runtime
// binding), so it appears at once with no stored-id lookup, no resume and no first page, and the bot's row never says
// "Waking up…". Only a few, and only for a while: the oldest goes first, and everything goes on a memory warning,
// sign-out or an account switch (AppModel).

import Foundation

/// The last few chats left, newest last. Generic so the rules are testable without a gateway.
struct WarmChats<Chat: AnyObject> {
    /// How many chats stay warm, and for how long after leaving.
    static var capacity: Int { 4 }
    static var lifetime: TimeInterval { 600 }

    private(set) var kept: [(chat: Chat, leftAt: Date)] = []

    var count: Int { kept.count }

    /// `chat` was left now: kept (moved to newest if already kept). Returns the chats pushed out (oldest first).
    @discardableResult
    mutating func keep(_ chat: Chat, now: Date = Date()) -> [Chat] {
        kept.removeAll { $0.chat === chat }
        var out = prune(now: now)
        kept.append((chat, now))
        while kept.count > Self.capacity { out.append(kept.removeFirst().chat) }
        return out
    }

    /// The warm chat `matches` picks, taken out (it is on screen again); nil when none, or it has gone cold.
    mutating func take(now: Date = Date(), where matches: (Chat) -> Bool) -> Chat? {
        prune(now: now)
        guard let index = kept.lastIndex(where: { matches($0.chat) }) else { return nil }
        return kept.remove(at: index).chat
    }

    /// Drops one chat (it is gone, or opened another way).
    mutating func remove(_ chat: Chat) { kept.removeAll { $0.chat === chat } }

    /// Drops chats left longer ago than `lifetime`; returns them.
    @discardableResult
    mutating func prune(now: Date = Date()) -> [Chat] {
        let cold = kept.filter { now.timeIntervalSince($0.leftAt) >= Self.lifetime }.map(\.chat)
        if !cold.isEmpty { kept.removeAll { now.timeIntervalSince($0.leftAt) >= Self.lifetime } }
        return cold
    }

    /// Everything goes (memory warning, sign-out, account switch); returns what went.
    @discardableResult
    mutating func removeAll() -> [Chat] {
        defer { kept = [] }
        return kept.map(\.chat)
    }
}
