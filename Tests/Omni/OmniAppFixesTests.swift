// [omni-app-fixes] Jon's TestFlight notes of 2026-12-12: New Bot through the agent's Omni backend (steps, a deadline,
// refusals under the Name field), Connectors as the agent's connected apps, and the Capabilities footer with one bot.

import Foundation
import Testing
@testable import HermesHQNative

@MainActor private func makeOmniStore(_ gateway: MetaGateway) async -> BotStore {
    let store = BotStore(client: gateway.client, account: .botsTestAccount, cacheDirectory: BotsTest.tempDirectory(), timing: .fast)
    await BotsTest.waitUntil { store.phase == .full }
    return store
}

@MainActor @Suite(.serialized) struct OmniAppFixesTests {
    /// [omni-newbot] An agent with the Omni backend makes the bot as a job New Bot polls; the gateway's
    /// `profiles.create` is not asked, and a refusal shows under the Name field.
    @Test func anOmniAgentMakesTheBotAsAJob() async throws {
        let gateway = MetaGateway(["ivy": [:]])
        gateway.client.on("setup.runtime_check") { _ in ["ok": true] }
        gateway.client.on("session.list") { _ in ["sessions": []] }
        gateway.client.on("session.create") { _ in ["session_id": "abcd1234", "stored_session_id": "20261010_z"] }
        gateway.client.on("session.title") { _ in ["ok": true] }
        gateway.client.onREST { [unowned gateway] method, path, _, _ in
            if method == "POST", path == "/api/plugins/omni_app_backend/bots" {
                return Data(#"{"id":"j1","name":"inbox-triage","state":"running","step":"Making the bot"}"#.utf8)
            }
            if path == "/api/plugins/omni_app_backend/bots/jobs/j1" {
                gateway.withLock { gateway.meta["inbox-triage"] = [:] }
                return Data(#"{"id":"j1","name":"inbox-triage","state":"done","step":"Ready"}"#.utf8)
            }
            return Data("{}".utf8)
        }
        let store = await makeOmniStore(gateway)
        let result = try await store.createBot(name: "Inbox Triage", title: "", description: "Sorts my email")
        #expect(result.bot.id == "inbox-triage")
        #expect(gateway.client.calls("profiles.create").isEmpty)
        #expect(gateway.client.calls("session.create").count == 1)

        gateway.client.onREST { _, path, _, _ in
            if path == "/api/plugins/omni_app_backend/bots" {
                throw HTTPError(status: 403, body: #"{"detail":"This agent already has 3 extra bots (the limit is 3)."}"#)
            }
            return Data("{}".utf8)
        }
        await #expect(throws: NewBotError.inline("This agent already has 3 extra bots (the limit is 3).")) {
            _ = try await store.createBot(name: "Second", title: "", description: "")
        }
    }

    /// [omni-newbot] Delete on an Omni agent archives the bot (restorable); without the backend, the gateway's delete.
    @Test func deleteArchivesOnAnOmniAgent() async throws {
        let gateway = MetaGateway(["ivy": [:], "research": [:]])
        gateway.client.onREST { _, path, _, _ in
            if path == "/api/plugins/omni_app_backend/bots/research/archive" { return Data(#"{"ok":true,"name":"research","archived_as":"research-20261212"}"#.utf8) }
            throw HTTPError(status: 404, body: #"{"detail":"Not Found"}"#)
        }
        let store = await makeOmniStore(gateway)
        try await store.deleteBot(name: "research", display: "Research")
        #expect(!gateway.client.restCalls.contains { $0.method == "DELETE" })
        gateway.client.onREST { method, path, _, _ in
            if method == "DELETE" { return Data(#"{"ok":true}"#.utf8) }
            throw HTTPError(status: 404, body: #"{"detail":"Not Found"}"#)
        }
        try await store.deleteBot(name: "ivy", display: "Ivy")
        #expect(gateway.client.restCalls.contains { $0.method == "DELETE" && $0.path == "/api/profiles/ivy" })
    }

    @Test func connectorsIsTheAgentsConnectedApps() {
        let page = CapabilitiesPages.page(.connectors, services: FakeAppServices())
        #expect(page is OmniConnectAppsController)
        #expect(page.title == CapabilitiesTab.connectors.title)
    }

    @Test func theFooterNamesTheOnlyBot() {
        #expect(CapabilitiesHubView.footer(bots: 1, current: "MainBot").contains("MainBot"))
        #expect(!CapabilitiesHubView.footer(bots: 1, current: "MainBot").contains("Choose"))
        #expect(CapabilitiesHubView.footer(bots: 3, current: nil).contains("Bot row"))
    }

    @Test func theBotPolicyDecodes() throws {
        let policy = try JSONDecoder().decode(OmniBotPolicy.self, from: Data(#"{"staff":false,"count":3,"limit":3,"remaining":0,"can_create":false,"archive":true,"running":[]}"#.utf8))
        #expect(policy == OmniBotPolicy(staff: false, count: 3, limit: 3, remaining: 0, canCreate: false, archive: true))
    }
}
