// [omni-provider-sign-in] Model providers by their own sign-in: which providers are offered, and how the agent's
// answers to start and poll become what the page shows.

import Foundation
import Testing
@testable import HermesHQNative

struct ProviderSignInTests {
    private func value(_ object: [String: Any]) -> JSONValue {
        try! JSONDecoder().decode(JSONValue.self, from: JSONSerialization.data(withJSONObject: object))
    }
    private func started(_ flow: String, url: String?, code: String?) -> OAuthStartSession {
        var body: [String: Any] = ["session_id": "s1", "flow": flow]
        if let url { body["auth_url"] = url }
        if let code { body["user_code"] = code }
        return OAuthStartSession(value(body))!
    }
    private func polled(_ status: String, message: String? = nil) -> OAuthPollResult {
        var body: [String: Any] = ["status": status]
        if let message { body["error_message"] = message }
        return OAuthPollResult(value(body))
    }
    private func row(_ id: String, _ name: String, flow: String, connected: Bool = false) -> OAuthProviderRow {
        OAuthProviderRow(id: id, name: name, connected: connected, detail: nil, canSignOut: connected, flow: flow)
    }

    @Test func onlyProvidersTheAgentCanSignInToByItselfAreOffered() {
        let rows = [
            row("openai-codex", "ChatGPT or Codex Subscription", flow: "device_code"),
            row("anthropic", "Anthropic Account", flow: "external"),
            row("claude-code", "Anthropic OAuth", flow: "external"),
            row("nous", "Nous Portal", flow: "device_code"),
            row("xai-oauth", "xAI Grok OAuth (SuperGrok / Premium+)", flow: "device_code"),
            row("google-gemini-cli", "Google Gemini (OAuth)", flow: "pkce"),
            row("odd", "Something", flow: "carrier_pigeon"),
        ]
        #expect(ProviderSignIn.offered(rows).map(\.id) == ["openai-codex", "xai-oauth", "google-gemini-cli"])
        #expect(ProviderSignIn.buttonTitle(rows[0]) == "Sign in with ChatGPT")
        #expect(ProviderSignIn.buttonTitle(rows[4]) == "Sign in with Grok")
        #expect(ProviderSignIn.shortName(row("new-one", "Acme Models (OAuth)", flow: "device_code")) == "Acme Models")
    }

    @Test func aDeviceCodeStartShowsThePageAndTheCode() {
        #expect(ProviderSignIn.phase(started: started("device_code", url: "https://auth.example.com/device", code: "ABCD-1234"))
            == .waiting(url: URL(string: "https://auth.example.com/device"), code: "ABCD-1234", paste: false))
        #expect(ProviderSignIn.phase(started: started("pkce", url: "https://auth.example.com/authorize?x=1", code: nil)) == .waiting(url: URL(string: "https://auth.example.com/authorize?x=1"), code: nil, paste: true))
        if case .failed = ProviderSignIn.phase(started: started("device_code", url: "javascript:alert(1)", code: nil)) {} else { Issue.record("a page that isn't https/http is never opened") }
    }

    @Test func pollAnswers() {
        #expect(ProviderSignIn.phase(polled: polled("pending")) == nil)
        #expect(ProviderSignIn.phase(polled: polled("approved")) == .signedIn)
        #expect(ProviderSignIn.phase(polled: polled("expired")) == .failed("The code expired before sign-in finished. Start again."))
        if case .failed(let words) = ProviderSignIn.phase(polled: polled("error", message: "Token exchange failed")) {
            #expect(words == "Token exchange failed")
        } else { Issue.record("an error is a failure") }
    }

    @Test func theGatewaysDeviceCodeAnswerIsRead() throws {
        let body: [String: Any] = ["session_id": "s1", "flow": "device_code", "user_code": "WXYZ-0000",
                                   "verification_url": "https://auth.example.com/codex/device", "expires_in": 900]
        let answer = try #require(OAuthStartSession(value(body)))
        #expect(answer.authURL == "https://auth.example.com/codex/device" && answer.userCode == "WXYZ-0000")
    }
}
