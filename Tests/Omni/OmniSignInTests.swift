// [omni-sign-in] Sign in with Omni: the website contract the app relies on, and the sign-in form's first way in.

import Foundation
import Testing
@testable import HermesHQNative

@MainActor final class OmniDriver: SignInDriving {
    var omniCalls = 0
    var failure: Error?
    func probe(_ address: String) async -> SignInOptions { SignInOptions(reachable: true, offersNous: false, offersPassword: true) }
    func signInWithPassword(address: String, username: String, password: String) async throws {}
    func signInWithNous(address: String) async throws {}
    func signInWithOmni() async throws {
        omniCalls += 1
        if let failure { throw failure }
    }
}

@MainActor struct OmniSignInTests {
    private func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }

    @Test func authorizeURLIsTheWebsitesWithPKCE() throws {
        let url = try #require(OmniProtocol.authorizeURL(redirect: "http://127.0.0.1:53682/callback", challenge: "abc", state: "st"))
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(parts.scheme == "https" && parts.host == "www.omniaiagency.co" && parts.path == "/oauth/authorize")
        let q = Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(q["client_id"] == "omni-hq-app" && q["response_type"] == "code")
        #expect(q["code_challenge"] == "abc" && q["code_challenge_method"] == "S256" && q["state"] == "st")
        #expect(q["redirect_uri"] == "http://127.0.0.1:53682/callback")
        #expect(q["scope"] == "agents")
    }

    /// Safari's shared cookies must never pick the account: every Sign in with Omni asks the website for its chooser.
    @Test func authorizeURLAsksTheWebsiteToLetThePersonChooseTheAccount() throws {
        let url = try #require(OmniProtocol.authorizeURL(redirect: "http://127.0.0.1:53682/callback", challenge: "abc", state: "st"))
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.filter { $0.name == "prompt" }.map(\.value) == ["select_account"])
        #expect(url.absoluteString.contains("prompt=select_account"))
        let other = try #require(OmniProtocol.authorizeURL(issuer: URL(string: "https://staging.omniaiagency.co")!,
                                                            redirect: "http://127.0.0.1:1/callback", challenge: "c", state: "s"))
        #expect(other.host == "staging.omniaiagency.co" && other.absoluteString.contains("prompt=select_account"))
    }

    @Test func formBodiesEscapeEverythingReserved() {
        let body = String(decoding: OmniProtocol.form([("a", "x+y=z&w /?")]), as: UTF8.self)
        #expect(body == "a=x%2By%3Dz%26w%20%2F%3F")
        let exchange = String(decoding: OmniProtocol.exchangeGrant(appAccessToken: "T", slug: "ramped-demo"), as: UTF8.self)
        #expect(exchange.contains("audience=agent%3Aramped-demo"))
        #expect(exchange.contains("grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Atoken-exchange"))
        let code = String(decoding: OmniProtocol.codeGrant(code: "c", verifier: "v", redirect: "http://127.0.0.1:1/callback"), as: UTF8.self)
        #expect(code.contains("client_id=omni-hq-app") && code.contains("code_verifier=v"))
    }

    @Test func tokenAnswers() throws {
        let ok = OmniProtocol.tokens(status: 200, body: json(["access_token": "A", "refresh_token": "R", "token_type": "Bearer",
                                                               "expires_at": 1_900_000_000, "user_id": "u1"]))
        let tokens = try ok.get()
        #expect(tokens.accessToken == "A" && tokens.refreshToken == "R" && tokens.userId == "u1" && tokens.expiresAt == 1_900_000_000)
        let saved = OmniProtocol.nousTokens(tokens, obtainedAt: 1)
        #expect(saved.provider == "omni" && saved.canRenew && saved.userId == "u1")
        #expect(OmniProtocol.tokens(status: 400, body: json(["error": "invalid_grant"])) == .failure(.refused("invalid_grant")))
        #expect(OmniProtocol.tokens(status: 403, body: Data()) == .failure(.refused("refused")))
        #expect(OmniProtocol.tokens(status: 500, body: Data()) == .failure(.unavailable(500)))
        #expect(OmniProtocol.tokens(status: 200, body: json(["access_token": "A"])) == .failure(.unavailable(200)), "no user")
        #expect(OmniProtocol.tokens(status: 200, body: json(["access_token": "A", "user_id": "u", "token_type": "mac"]))
            == .failure(.unavailable(200)))
    }

    @Test func agentListKeepsOnlyWellFormedHTTPSGateways() throws {
        let body = json(["agents": [
            ["slug": "ramped-demo", "name": "Jon's agent", "gateway_url": "https://Jon-Agent.omniaiagency.co"],
            ["slug": "ramped-demo", "name": "dup", "gateway_url": "https://dup.example.com"],
            ["slug": "plain", "gateway_url": "http://insecure.example.com"],
            ["slug": "creds", "gateway_url": "https://u:p@x.example.com"],
            ["slug": "path", "gateway_url": "https://x.example.com/evil?y=1"],
            ["slug": "Bad Slug", "gateway_url": "https://x.example.com"],
            ["slug": "noname", "gateway_url": "https://noname.example.com/"],
        ]])
        let agents = try OmniProtocol.agents(status: 200, body: body).get()
        #expect(agents.map(\.slug) == ["ramped-demo", "noname"])
        #expect(agents[0].gateway.absoluteString == "https://jon-agent.omniaiagency.co" && agents[0].name == "Jon's agent")
        #expect(agents[1].name == "noname", "a missing name shows the slug")
        #expect(OmniProtocol.agents(status: 401, body: Data()) == .failure(.refused("invalid_token")))
        #expect(OmniProtocol.agents(status: 200, body: json(["nope": 1])) == .failure(.unavailable(200)))
    }

    @Test func failuresSayOmniNotNous() {
        #expect(SignInService.omniFailure(.noAgents) == .omniNoAgents)
        #expect(SignInService.omniFailure(.refused("x")) == .omniFailed)
        #expect(SignInService.omniFailure(.unavailable(500)) == .omniFailed)
        #expect(GatewayFailure.omniNoAgents.message.contains("Omni") && !GatewayFailure.omniFailed.message.contains("Nous"))
        #expect(GatewayFailure.forCode("omni-no-agents") == .omniNoAgents)
    }

    @Test func omniIsTheFirstWayInAndTheFormIsUnderOtherWays() async {
        // [omni-role] Other Ways to Connect is staff's (OmniEditionTests covers a client's form).
        await OmniAppRole.$testing.withValue(.staff) { await omniFirstThenOtherWays() }
    }

    private func omniFirstThenOtherWays() async {
        let driver = OmniDriver()
        var outcomes: [SignInOutcome] = []
        let model = SignInModel(driver: driver, onOutcome: { outcomes.append($0) })
        model.successHaptic = {}
        #expect(model.offersOmni && !model.otherWaysOpen && !model.showsAddressForm)
        #expect(model.subtitle == "Use your Omni account to connect to your agents.", "no address wording while the form is folded")
        model.otherWaysOpen = true
        #expect(model.showsAddressForm)
        #expect(model.subtitle.contains("address"), "the address wording returns with the address form")
        model.signInWithOmni()
        await model.attemptTask?.value
        #expect(driver.omniCalls == 1 && outcomes == [.enter])
        let withAddress = SignInModel(driver: driver, address: "fleet.example.com", onSignedIn: {})
        #expect(withAddress.otherWaysOpen, "a form that comes with an address opens on it")
    }

    @Test func aFailedOmniSignInSaysWhy() async {
        let driver = OmniDriver()
        driver.failure = SignInError("omni-no-agents", detail: GatewayFailure.omniNoAgents.message)
        let model = SignInModel(driver: driver, onSignedIn: {})
        model.signInWithOmni()
        await model.attemptTask?.value
        #expect(model.busy == nil)
        #expect(model.debugError == GatewayFailure.omniNoAgents.message)
    }

    /// [omni] Jon 2026-12-11, build 117: Settings › Passwords › On This iPhone said "Gateway Sign-In: Nous Account" for his
    /// Sign in with Omni login. It names the Omni account, and the gateways list's row says the same.
    @Test func signInIsNamedOmniAccount() throws {
        let base = try #require(URL(string: "https://jon.agents.omniaiagency.co"))
        let omni = GatewayAccount(id: "nous:u1@jon", baseURL: base, kind: .nous, username: nil, label: "Ramped Demo", provider: OmniProtocol.provider)
        #expect(PasswordsLayout.signInName(omni) == "Omni Account")
        #expect(GatewayNaming.accountName(omni) == "Omni account")
        let dashboard = GatewayAccount(id: "nous:u2@jon", baseURL: base, kind: .nous, username: nil, label: "Mac")
        #expect(PasswordsLayout.signInName(dashboard) == "Browser Sign-In")
        #expect(GatewayNaming.accountName(dashboard) == "Browser sign-in")
        for name in [PasswordsLayout.signInName(omni), PasswordsLayout.signInName(dashboard), GatewayNaming.accountName(dashboard)] {
            #expect(!name.contains("Nous"), "\(name)")
        }
    }
}
