// [one-view] Jon (2026-12-14): Watch Browser is the one live view when the agent's browser is the Chrome on its Screen
// desktop. The agent's answer is read strictly (a wrong shape keeps what was known), an agent without the route keeps
// both views, the answer survives a relaunch per account, and the buttons' words are Omni's.

import Foundation
import Testing
@testable import HermesHQNative

@MainActor @Suite(.serialized) struct OmniOneViewTests {
    private func data(_ object: [String: Any]) -> Data { try! JSONSerialization.data(withJSONObject: object) }

    @Test func theAgentsAnswerNamesTheBotsWhoseBrowserIsOnTheirDesktop() {
        #expect(OneView.profiles(from: data(["one_view": true, "profiles": ["default", " ivy ", ""]])) == ["default", "ivy"])
        #expect(OneView.profiles(from: data(["one_view": false, "profiles": ["default"]])) == [], "off: no bot")
        #expect(OneView.profiles(from: data(["one_view": false])) == [])
        #expect(OneView.profiles(from: data(["profiles": ["default"]])) == nil, "no flag: not an answer")
        #expect(OneView.profiles(from: data(["one_view": true])) == nil, "on without a list: not an answer")
        #expect(OneView.profiles(from: data(["one_view": true, "profiles": "default"])) == nil)
        #expect(OneView.profiles(from: Data("<html>".utf8)) == nil)
        #expect(OneView.profiles(from: data(["one_view": true, "profiles": [1, "otto"] as [Any]])) == ["otto"])
    }

    @Test func anAgentWithoutTheRouteKeepsBothViewsAndAFailedReadKeepsWhatWasKnown() {
        #expect(OneView.profilesAfterFailure(status: 404) == [])
        #expect(OneView.profilesAfterFailure(status: 405) == [])
        #expect(OneView.profilesAfterFailure(status: 500) == nil)
        #expect(OneView.profilesAfterFailure(status: 401) == nil)
        #expect(OneView.profilesAfterFailure(status: nil) == nil, "offline or slow")
    }

    @Test func aChatsEmptyProfileIsTheMainBot() {
        #expect(OneView.key("") == "default")
        #expect(OneView.key("ivy") == "ivy")
    }

    @Test func theAnswerIsKeptPerAccountAcrossLaunches() {
        let suite = "OmniOneViewTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = OneViewStore(defaults: defaults)
        #expect(!store.isOn(account: "a", profile: "default"), "nothing known: both views")
        store.set(["default"], account: "a")
        #expect(store.isOn(account: "a", profile: "default"))
        #expect(store.isOn(account: "a", profile: ""), "the main bot's chat")
        #expect(!store.isOn(account: "a", profile: "ivy"))
        #expect(!store.isOn(account: "b", profile: "default"), "another agent")
        #expect(!store.isOn(account: nil, profile: "default"))
        let relaunched = OneViewStore(defaults: defaults)
        #expect(relaunched.isOn(account: "a", profile: "default"))
        relaunched.set([], account: "a")
        #expect(!OneViewStore(defaults: defaults).isOn(account: "a", profile: "default"), "turned off sticks too")
    }

    @Test func theButtonsSayOmnisWords() {
        for title in [OneView.desktopTitle, OneView.browserTitle] {
            #expect(!title.isEmpty)
            #expect(title.range(of: #"\b(?:Hermes|HQ|Nous)\b"#, options: .regularExpression) == nil)
        }
        #expect(OneView.path.hasPrefix(OmniBotBackend.base), "the Omni backend's own route")
    }
}
