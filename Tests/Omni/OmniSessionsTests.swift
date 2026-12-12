// [omni-one-history] Jon's Sessions list of 2026-12-12: his Telegram conversations were missing (the recents left every
// messaging platform out, behind Filter › Show › Outside Chats), 45 "Benchmark ping from Omni ops" probes filled it,
// and a bot opened on its Bot Chat even when the conversation that moved last was in Telegram.

import Foundation
import Testing
@testable import HermesHQNative

@MainActor struct OmniSessionsTests {
    private func bot(_ id: String = "default", botChatHoursAgo: Double?) -> Bot {
        Bot(id: id, name: "Main Agent", role: nil, preview: nil,
            lastActive: botChatHoursAgo.map { Date().addingTimeInterval(-$0 * 3600) }, isWorking: false, unread: false,
            pinned: false, pinOrder: nil, sectionName: nil, hidden: false, canonicalSessionId: "botchat", head: nil)
    }

    private func chat(_ id: String, _ profile: String = "default", source: String, hoursAgo: Double,
                      archived: Bool = false) -> SessionSummary {
        var session = SessionSummary(id: id, profile: profile, title: id, preview: nil,
                                     lastActive: Date().addingTimeInterval(-hoursAgo * 3600), source: source,
                                     unread: false, isRunning: false)
        session.archived = archived
        return session
    }

    @Test func theRecentsListMessagingPlatformsAndLeaveAutomationOut() {
        let excluded = SessionStore.recentsExcluded
        for platform in ["telegram", "discord", "slack", "whatsapp", "signal", "email", "sms"] {
            #expect(!excluded.contains(platform), "\(platform) chats belong in the list")
        }
        for run in ["cron", "subagent", "oneshot", "kanban", "acp"] { #expect(excluded.contains(run)) }
    }

    @Test func aTelegramChatThatMovedLastOpensFirst() {
        let sessions = [chat("tg", source: "telegram", hoursAgo: 0.1), chat("desk", source: "desktop", hoursAgo: 20),
                        chat("other", "research", source: "telegram", hoursAgo: 0.01),
                        chat("old-archived", source: "desktop", hoursAgo: 0.001, archived: true)]
        #expect(BotOpenRules.latestConversation(for: bot(botChatHoursAgo: 17), in: sessions)?.id == "tg")
        #expect(BotOpenRules.latestConversation(for: bot(botChatHoursAgo: nil), in: sessions)?.id == "tg")
        // The Bot Chat moved last: it opens (nil keeps it).
        #expect(BotOpenRules.latestConversation(for: bot(botChatHoursAgo: 0.05), in: sessions) == nil)
        // A bot with no chat of its own listed keeps its Bot Chat.
        #expect(BotOpenRules.latestConversation(for: bot("ivy", botChatHoursAgo: 3), in: sessions) == nil)
    }

    @Test func opsProbesAreHiddenLikeRuns() {
        let ping = SidebarSessionRow(id: "p", profile: "default", title: "Benchmark ping from Omni ops. Reply with the… #3",
                                     preview: "Benchmark ping from Omni ops. Reply with the word OK", source: "cli",
                                     messageCount: 2)
        #expect(SessionRules.isBackgroundRun(ping))
        var tmp = SidebarSessionRow(id: "t", profile: "default", title: "Quick check", preview: "hello", source: "cli",
                                    messageCount: 2)
        tmp.cwd = "/tmp/"
        #expect(SessionRules.isProbe(tmp))
        tmp.cwd = "/home/user/project"
        #expect(!SessionRules.isProbe(tmp))
        // A person typed it: a Telegram or app chat is never a probe, whatever it says.
        let telegram = SidebarSessionRow(id: "g", profile: "default", title: "Benchmark ping from Omni ops",
                                         preview: "Benchmark ping from Omni ops", source: "telegram", messageCount: 2)
        #expect(!SessionRules.isProbe(telegram))
        let desktop = SidebarSessionRow(id: "d", profile: "default", title: "Hi", preview: "Hi", source: "desktop", messageCount: 2)
        #expect(!SessionRules.isBackgroundRun(desktop))
    }
}
