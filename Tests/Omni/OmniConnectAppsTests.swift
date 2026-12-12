// [omni-connect] Connect Apps through Sign in with Omni: the website contract the client edition relies on, and that
// the client edition shows no Composio key anywhere.

import Foundation
import Testing
@testable import HermesHQNative

@MainActor struct OmniConnectAppsTests {
    private func data(_ text: String) -> Data { Data(text.utf8) }

    @Test func clientEditionUsesOmniNotAKey() {
        #if OMNI_CLIENT_EDITION
        #expect(OmniConnectApps.isOn)
        #expect(ComposioRow.title == "Connect Apps")
        #expect(!ComposioSection.title(keySaved: false).localizedCaseInsensitiveContains("key"))
        #expect(!ComposioSection.detail(keySaved: true).localizedCaseInsensitiveContains("composio"))
        #expect(!CapabilitiesHubView.composioFooter.localizedCaseInsensitiveContains("key"))
        #expect(ConnectAppsScreens.makeRoot(services: FakeAppServices()) is OmniConnectAppsController)
        #else
        #expect(!OmniConnectApps.isOn)
        #expect(ComposioRow.title == "Composio")
        #endif
    }

    @Test func decodesTheWebsitesList() throws {
        let body = data("""
        {"agent":{"slug":"ramped-demo","name":"Main Agent"},"workspace":"Ramped Demo","canManage":true,
         "agents":[{"id":"a1","name":"MainBot","catalogToken":"cat","unavailable":null}],
         "connections":[{"id":"c1","app":"Gmail","account":"Work","agentName":"MainBot","logoUrl":"/api/connector-logo/abc",
           "status":"connecting","health":"finishing_sign_in","signInUrl":"https://connect.composio.dev/link/x",
           "actionToken":"t","canDisconnect":false}],
         "reported":[{"app":"Slack","account":null,"logoUrl":null,"verified":true,"agentName":"MainBot"}],
         "coverage":"partial"}
        """)
        let list = try JSONDecoder().decode(OmniConnections.List.self, from: body)
        #expect(list.agent.slug == "ramped-demo" && list.canManage)
        #expect(list.connections.first?.signInUrl == "https://connect.composio.dev/link/x")
        #expect(OmniConnections.statusText(list.connections[0]) == "Finish Signing In")
        #expect(list.reported.first?.verified == true)
    }

    @Test func refusalsReadTheWebsitesSentence() {
        #expect(OmniConnections.failure(status: 401, body: Data()) == .signIn)
        #expect(OmniConnections.failure(status: 403, body: data(#"{"error":"access_denied","error_description":"This Omni login may not use that agent."}"#))
                == .refused("This Omni login may not use that agent."))
        #expect(OmniConnections.failure(status: 502, body: data("<html>")) == .unavailable)
    }

    @Test func onlyTheWebsitesLogosAndHTTPSSignIns() {
        #expect(OmniConnections.logoURL("/api/connector-logo/abc")?.absoluteString == "https://www.omniaiagency.co/api/connector-logo/abc")
        #expect(OmniConnections.logoURL("http://evil.example/x.png") == nil)
        #expect(OmniConnections.logoURL("/elsewhere") == nil)
        #expect(OmniConnections.signInURL("https://connect.composio.dev/link/x") != nil)
        #expect(OmniConnections.signInURL("javascript:alert(1)") == nil)
        #expect(OmniConnections.signInURL("http://connect.composio.dev/link/x") == nil)
    }

    @Test func theWebsitesReturnIsRecognised() {
        #expect(OmniConnections.returned(URL(string: "omni://connect/callback?returned=1")) == true)
        #expect(OmniConnections.returned(URL(string: "omni://connect/callback?returned=pending")) == false)
        #expect(OmniConnections.returned(URL(string: "omni://composio/callback?returned=1")) == nil)
        #expect(OmniConnections.returned(nil) == nil)
    }

    @Test func stagesFollowTheConnectionWorker() {
        func p(_ s: String, _ url: String? = nil, failed: Bool = false) -> OmniConnections.Progress { .init(status: s, signInUrl: url, failed: failed) }
        #expect(OmniConnections.stage(p("authorization_pending")) == .waitingForLink)
        #expect(OmniConnections.stage(p("authorizing", "https://x.example")) == .signIn)
        #expect(OmniConnections.stage(p("connected_activating")) == .finishing)
        #expect(OmniConnections.stage(p("ready")) == .connected)
        #expect(OmniConnections.stage(p("needs_attention", failed: true)) == .failed)
        #expect(OmniConnections.stage(p("disconnected")) == .gone)
    }
}
