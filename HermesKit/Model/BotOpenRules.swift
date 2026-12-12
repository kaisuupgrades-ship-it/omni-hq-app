// [omni-one-history] Opening a bot from the Bots list lands on the conversation that moved last, wherever it happened
// (owner 2026-12-12: the app should feel like one continuous chat with the bot, Telegram included). The bot's own
// Bot Chat is one of those conversations; a Telegram (or Desktop, or app) chat that moved after it opens instead.
// New Chat stays one tap away (the chat header's compose button, the ⋯ menu, the bot row's menu).

import Foundation

nonisolated enum BotOpenRules {
    /// The conversation to open for `bot`: the newest listed chat of that bot when it moved after the bot's own chat
    /// (`bot.lastActive` is the Bot Chat's time); nil keeps the Bot Chat. Archived chats and the Bot Chat itself are
    /// never picked (`sessions` is the Sessions list's recents, background runs and probes already left out).
    static func latestConversation(for bot: Bot, in sessions: [SessionSummary]) -> SessionSummary? {
        let own = sessions.filter { $0.profile == bot.id && !$0.archived && $0.id != bot.canonicalSessionId
            && $0.lastActive != nil }
        guard let newest = own.max(by: { ($0.lastActive ?? .distantPast) < ($1.lastActive ?? .distantPast) }),
              let at = newest.lastActive else { return nil }
        if let botChat = bot.lastActive, botChat >= at { return nil }
        return newest
    }
}
