// [omni-staff] Omni staff's agent switcher: the website's richer agent list, which agents a sign-in opens at once,
// the switcher's groups and search, and that only staff are offered it.

import Foundation
import Testing
@testable import HermesHQNative

@MainActor struct OmniStaffAgentsTests {
    private func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }

    private func agent(_ slug: String, _ name: String, workspace: String?, admin: Bool, status: OmniProtocol.AgentStatus = .online) -> OmniProtocol.Agent {
        OmniProtocol.Agent(slug: slug, name: name, gateway: URL(string: "https://\(slug)-agent.omniaiagency.co")!,
                           workspaceId: workspace.map { "ws-\($0.lowercased())" }, workspaceName: workspace, status: status, admin: admin)
    }

    @Test func agentListCarriesWorkspaceStatusAndAdmin() throws {
        let body = json(["role": "staff", "agents": [
            ["slug": "ramped-demo", "name": "Main Agent", "gateway_url": "https://jon-agent.omniaiagency.co",
             "workspace": ["id": "w1", "slug": "ramped-demo", "name": "Ramped Demo"], "status": "online", "admin": true],
            ["slug": "acme", "name": "Acme Agent", "gateway_url": "https://acme-agent.omniaiagency.co",
             "workspace": ["id": "w2", "slug": "acme", "name": "  Acme Co  "], "status": "offline", "admin": false],
            ["slug": "odd", "name": "Odd", "gateway_url": "https://odd-agent.omniaiagency.co", "workspace": NSNull(), "status": "exploded", "admin": "yes"],
            ["slug": "old", "name": "Older website", "gateway_url": "https://old-agent.omniaiagency.co"],
        ]])
        let agents = try OmniProtocol.agents(status: 200, body: body).get()
        #expect(agents.map(\.slug) == ["ramped-demo", "acme", "odd", "old"])
        #expect(agents[0].workspaceId == "w1" && agents[0].workspaceName == "Ramped Demo" && agents[0].status == .online && agents[0].admin)
        #expect(agents[1].workspaceName == "Acme Co" && agents[1].status == .offline && !agents[1].admin)
        #expect(agents[2].workspaceId == nil && agents[2].status == .unknown && !agents[2].admin, "odd values read as none")
        #expect(agents[3].workspaceName == nil && agents[3].status == .unknown && !agents[3].admin, "an older website's rows still work")
        #expect(agents[0].host == "jon-agent.omniaiagency.co")
        #expect(OmniAppRole.parse(body) == .staff)
    }

    @Test func refreshGrantIsTheAppsOwn() {
        let body = String(decoding: OmniProtocol.refreshGrant(refreshToken: "omrt_x+y"), as: UTF8.self)
        #expect(body == "grant_type=refresh_token&refresh_token=omrt_x%2By&client_id=omni-hq-app")
    }

    @Test func aClientSignInOpensEveryListedAgentStaffOnlyTheirOwnAndSaved() {
        let mine = agent("globex", "Globex Agent", workspace: "Globex", admin: false)
        let main = agent("ramped-demo", "Main Agent", workspace: "Ramped Demo", admin: true)
        let acme = agent("acme", "Acme Agent", workspace: "Acme Co", admin: true)
        // A client is only ever listed their own agents: every one opens.
        #expect(OmniProtocol.connectAtSignIn([mine], role: .client, savedHosts: []).map(\.slug) == ["globex"])
        // Staff: their own workspace's and the ones already on this phone; no token for any other client's.
        #expect(OmniProtocol.connectAtSignIn([mine, main, acme], role: .staff, savedHosts: []).map(\.slug) == ["globex"])
        #expect(OmniProtocol.connectAtSignIn([main, acme], role: .staff, savedHosts: ["acme-agent.omniaiagency.co"]).map(\.slug) == ["acme"])
        // Nothing of their own and nothing saved: the first listed, so the app has somewhere to open.
        #expect(OmniProtocol.connectAtSignIn([main, acme], role: .staff, savedHosts: []).map(\.slug) == ["ramped-demo"])
        #expect(OmniProtocol.connectAtSignIn([], role: .staff, savedHosts: []).isEmpty)
    }

    /// The website marks the login's own agents (`own`); a staff sign-in opens on theirs, never on a saved agent that
    /// isn't (Jon landed on the App Store reviewer's "Omni Demo" because it was listed and saved first).
    @Test func staffOpenOnTheirOwnAgentNotASavedDemo() throws {
        let body = json(["role": "staff", "agents": [
            ["slug": "ramped-demo", "name": "Ramped Demo", "gateway_url": "https://jon-agent.omniaiagency.co", "admin": true, "own": true],
            ["slug": "tom", "name": "Tom", "gateway_url": "https://tom-agent.omniaiagency.co", "admin": true, "own": false],
            ["slug": "globex", "name": "Globex", "gateway_url": "https://globex-agent.omniaiagency.co", "admin": false],
            ["slug": "odd", "name": "Odd", "gateway_url": "https://odd-agent.omniaiagency.co", "admin": true, "own": "yes"],
        ]])
        let listed = try OmniProtocol.agents(status: 200, body: body).get()
        #expect(listed.map(\.own) == [true, false, true, false], "no `own` (older website) reads as not admin; odd values as admin's")
        let ramped = listed[0], tom = listed[1]
        // Own first, even behind an agent already on this phone; others only when saved.
        #expect(OmniProtocol.connectAtSignIn([tom, ramped], role: .staff, savedHosts: ["tom-agent.omniaiagency.co"]).map(\.slug)
            == ["ramped-demo", "tom"])
        #expect(OmniProtocol.connectAtSignIn([tom, ramped], role: .staff, savedHosts: []).map(\.slug) == ["ramped-demo"])
        let demo = agent("omni-demo", "Omni Demo", workspace: "Omni Demo", admin: true)
        #expect(OmniProtocol.connectAtSignIn([demo, tom], role: .staff, savedHosts: []).map(\.slug) == ["omni-demo"],
                "nothing own and nothing saved: still the first listed")
        // A client's own list: own first too, all of it.
        var mine = agent("omni-demo", "Omni Demo", workspace: "Omni Demo", admin: false)
        mine.own = true
        #expect(OmniProtocol.connectAtSignIn([mine], role: .client, savedHosts: []).map(\.slug) == ["omni-demo"])
    }

    /// Saved Omni agents the website no longer lists (the reviewer's demo agent, for staff) are dropped; any other
    /// gateway on the phone stays.
    @Test func unlistedOmniAgentsAreNamedOthersStay() {
        let pair = NousTokens(accessToken: "a", refreshToken: "r", expiresAt: 0, userId: "u1", provider: OmniProtocol.provider)
        let demo = StoredAccount(url: "https://demo-agent.omniaiagency.co", username: "nous:u1", provider: "omni", nous: pair)
        let mineSaved = StoredAccount(url: "https://jon-agent.omniaiagency.co", username: "nous:u1", nous: pair)
        let endedDemo = StoredAccount(url: "https://demo-agent.omniaiagency.co", username: "nous:u2")   // session ended: no pair
        let nousElsewhere = StoredAccount(url: "https://agent.example.com", username: "nous:u3",
                                          nous: NousTokens(accessToken: "a", refreshToken: "r", expiresAt: 0, userId: "u3"))
        let password = StoredAccount(url: "https://demo-agent.omniaiagency.co", username: "jon")
        let listed = [agent("ramped-demo", "Ramped Demo", workspace: "Ramped Demo", admin: true)].map { a -> OmniProtocol.Agent in
            var a = a; a.gateway = URL(string: "https://jon-agent.omniaiagency.co")!; return a
        }
        #expect(OmniProtocol.unlisted([demo, mineSaved, endedDemo, nousElsewhere, password], listed: listed)
            == [demo.key, endedDemo.key])
        #expect(OmniProtocol.unlisted([mineSaved], listed: listed).isEmpty)
    }

    @Test func switcherGroupsByClientOwnFirstThenByName() {
        let agents = [
            agent("zeta", "Zeta", workspace: "Zeta Labs", admin: true, status: .offline),
            agent("acme-sales", "Sales", workspace: "Acme Co", admin: true),
            agent("acme", "Acme Agent", workspace: "Acme Co", admin: true, status: .unknown),
            agent("mine", "My Agent", workspace: "Omni", admin: false),
            OmniProtocol.Agent(slug: "loose", name: "Loose", gateway: URL(string: "https://loose-agent.omniaiagency.co")!, admin: true),
        ]
        let sections = OmniAgentDirectory.sections(agents)
        #expect(sections.map(\.title) == ["Omni", "Acme Co", OmniAgentDirectory.otherTitle, "Zeta Labs"])
        #expect(sections[1].agents.map(\.slug) == ["acme", "acme-sales"], "by name inside a client")
        // Search: an agent's name, its slug or its client's name; case and accents ignored.
        #expect(OmniAgentDirectory.sections(agents, query: "acme").flatMap { $0.agents.map(\.slug) } == ["acme", "acme-sales"])
        #expect(OmniAgentDirectory.sections(agents, query: "ZÉTA").flatMap { $0.agents.map(\.slug) } == ["zeta"])
        #expect(OmniAgentDirectory.sections(agents, query: "sales").map(\.title) == ["Acme Co"])
        #expect(OmniAgentDirectory.sections(agents, query: "  ").count == 4)
        #expect(OmniAgentDirectory.sections(agents, query: "nobody").isEmpty)
        #expect(OmniAgentDirectory.statusWord(.online) == "Online" && OmniAgentDirectory.statusWord(.offline) == "Offline")
    }

    @Test func onlyStaffAreOfferedTheSwitcher() {
        OmniAppRole.$testing.withValue(.client) { #expect(!OmniAgentSwitcher.isAvailable) }
        OmniAppRole.$testing.withValue(.staff) { #expect(OmniAgentSwitcher.isAvailable) }
    }
}
