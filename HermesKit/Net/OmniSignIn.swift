// [omni-sign-in] Sign in with Omni: one browser sign-in on the Omni website connects every agent that login may use.
//
// 1. The browser half is Sign In with Browser's (`NousSignIn.run`): PKCE S256 + state, a 127.0.0.1 loopback listener
//    started before the sheet opens, the website's own login page in ASWebAuthenticationSession (Safari's cookies, so
//    a phone already signed in to the website isn't asked again).
// 2. The code becomes the app's own token pair (`client_id` omni-hq-app); `GET /api/app/agents` lists the agents the
//    login may use, each with its gateway's https address.
// 3. For each agent the app token is exchanged (RFC 8693) for that agent's own pair (audience `agent:<slug>`), which
//    its gateway's "omni" login accepts as a native bearer session — the same shape as a Nous pair, renewed through the
//    gateway's `/auth/native/refresh` with provider "omni". No address to type, no second sheet.
//
// The website is the authority on who may use which agent; the gateway checks it again on every session.

import Foundation

nonisolated enum OmniProtocol {
    /// The Omni website (the authorization server). Overridable for tests only.
    static let issuer = URL(string: "https://www.omniaiagency.co")!
    static let clientId = "omni-hq-app"
    static let provider = "omni"
    static let scope = "agents"
    static let tokenExchange = "urn:ietf:params:oauth:grant-type:token-exchange"
    static let accessTokenType = "urn:ietf:params:oauth:token-type:access_token"
    /// More than this many agents in one answer is not believed (the site caps its list at 500: staff see every
    /// client's agents).
    static let maxAgents = 500

    struct AppTokens: Sendable, Equatable {
        var accessToken: String
        var refreshToken: String
        var expiresAt: Double
        var userId: String
    }

    struct Agent: Sendable, Equatable {
        var slug: String
        var name: String
        var gateway: URL
        /// [omni-staff] The client workspace the agent belongs to, as the website names it (the switcher's groups).
        var workspaceId: String? = nil
        var workspaceName: String? = nil
        /// When the agent's computer last checked in with Omni (the switcher's dot).
        var status: AgentStatus = .unknown
        /// Reached only through Omni staff access (another client's agent): the website audits every token for it.
        var admin: Bool = false
        /// The login's own agent (its workspace's, or for staff Omni's own): what a sign-in opens on. The website says
        /// so (`own`); an older website that doesn't is read as "not reached through staff access".
        var own: Bool = false

        /// Its gateway's host, lowercased (how a saved account on this phone is matched to it).
        var host: String { gateway.host?.lowercased() ?? "" }
    }

    /// [omni-staff] The website's `status` of an agent: checked in within 15 minutes, longer ago, or never.
    enum AgentStatus: String, Sendable, Equatable {
        case online, offline, unknown
    }

    enum Failure: Error, Equatable, Sendable {
        /// The website refused (an expired code, a login with no agents, a removed membership).
        case refused(String)
        /// The website answered with something that isn't its contract, or not at all.
        case unavailable(Int)
        /// Signed in, but this login may use no agent yet.
        case noAgents
    }

    /// OIDC `prompt` on every Sign in with Omni: the sheet shares Safari's cookies, so a browser already signed in to
    /// the website (another login, e.g. a demo account) must be asked "Continue as <email>" or "Use a different
    /// account" instead of silently choosing. The website answers it on its chooser page (`/oauth/account`).
    static let prompt = "select_account"

    static func authorizeURL(issuer: URL = issuer, redirect: String, challenge: String, state: String) -> URL? {
        guard var parts = URLComponents(url: issuer.appendingPathComponent("oauth/authorize"), resolvingAgainstBaseURL: false)
        else { return nil }
        parts.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "scope", value: scope),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "prompt", value: prompt),
        ]
        return parts.url
    }

    /// `application/x-www-form-urlencoded` body (RFC 6749 §4.1.3): every reserved character escaped.
    static func form(_ fields: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let body = fields.map { key, value in
            "\(key.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }.joined(separator: "&")
        return Data(body.utf8)
    }

    static func codeGrant(code: String, verifier: String, redirect: String) -> Data {
        form([("grant_type", "authorization_code"), ("code", code), ("code_verifier", verifier),
              ("redirect_uri", redirect), ("client_id", clientId)])
    }

    /// [omni-staff] Staff keep the app's own pair to list and open agents later; it rotates on every use.
    static func refreshGrant(refreshToken: String) -> Data {
        form([("grant_type", "refresh_token"), ("refresh_token", refreshToken), ("client_id", clientId)])
    }

    static func exchangeGrant(appAccessToken: String, slug: String) -> Data {
        form([("grant_type", tokenExchange), ("client_id", clientId), ("subject_token", appAccessToken),
              ("subject_token_type", accessTokenType), ("audience", "agent:\(slug)")])
    }

    /// A token endpoint answer: the pair, or why not. Never echoes a token into an error.
    static func tokens(status: Int, body: Data) -> Result<AppTokens, Failure> {
        let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        if status == 400 || status == 401 || status == 403 {
            return .failure(.refused((object?["error"] as? String).map { String($0.prefix(40)) } ?? "refused"))
        }
        guard status == 200, let object,
              let access = object["access_token"] as? String, !access.isEmpty, access.count <= 8192,
              let userId = object["user_id"] as? String, !userId.isEmpty, userId.count <= 128
        else { return .failure(.unavailable(status)) }
        if let type = object["token_type"] as? String, type.lowercased() != "bearer" { return .failure(.unavailable(status)) }
        let refresh = (object["refresh_token"] as? String) ?? ""
        let expires = (object["expires_at"] as? NSNumber)?.doubleValue ?? 0
        return .success(AppTokens(accessToken: access, refreshToken: refresh.count <= 4096 ? refresh : "",
                                  expiresAt: expires.isFinite ? expires : 0, userId: userId))
    }

    /// `GET /api/app/agents`: only well-formed rows with an https gateway (no credentials, no path, no query).
    static func agents(status: Int, body: Data) -> Result<[Agent], Failure> {
        if status == 401 || status == 403 { return .failure(.refused("invalid_token")) }
        guard status == 200, let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let rows = object["agents"] as? [[String: Any]] else { return .failure(.unavailable(status)) }
        var seen = Set<String>()
        var out: [Agent] = []
        for row in rows.prefix(maxAgents) {
            guard let slug = row["slug"] as? String, isSlug(slug), !seen.contains(slug),
                  let raw = row["gateway_url"] as? String, let gateway = gatewayURL(raw) else { continue }
            let name = ((row["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            seen.insert(slug)
            var agent = Agent(slug: slug, name: name.isEmpty ? slug : String(name.prefix(60)), gateway: gateway)
            // [omni-staff] The switcher's facts; anything odd reads as none.
            if let workspace = row["workspace"] as? [String: Any] {
                agent.workspaceId = (workspace["id"] as? String).flatMap { $0.isEmpty || $0.count > 64 ? nil : $0 }
                agent.workspaceName = (workspace["name"] as? String)
                    .map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)) }.flatMap { $0.isEmpty ? nil : $0 }
            }
            agent.status = (row["status"] as? String).flatMap(AgentStatus.init(rawValue:)) ?? .unknown
            agent.admin = (row["admin"] as? Bool) == true
            agent.own = (row["own"] as? Bool) ?? !agent.admin
            out.append(agent)
        }
        return .success(out)
    }

    /// [omni-staff] Which listed agents a sign-in connects at once, the one it opens on first. A client: every one (only
    /// their own workspace's are ever listed). Staff: their own agents (first) and the ones already on this phone, else
    /// the first listed; every other client's agent waits in the switcher until it is picked, so no token is issued (and
    /// audited) for an agent nobody opened. An agent already on this phone never decides where staff land: a saved agent
    /// that isn't theirs (e.g. the App Store reviewer's demo) comes after their own.
    static func connectAtSignIn(_ agents: [Agent], role: OmniAppRole, savedHosts: Set<String>) -> [Agent] {
        let ordered = agents.filter(\.own) + agents.filter { !$0.own }
        guard role == .staff else { return ordered }
        let picked = ordered.filter { $0.own || !$0.admin || savedHosts.contains($0.host) }
        return picked.isEmpty ? Array(ordered.prefix(1)) : picked
    }

    /// [omni-staff] The saved Omni agents the website no longer lists for this login (an agent it took away, or the
    /// reviewer's demo agent left by another login): their keys, so the app drops them instead of opening on one.
    /// Only Sign in with Omni accounts are ever named (an `omni` pair, or a browser sign-in to an Omni-hosted agent
    /// whose session already ended, which keeps no pair); a gateway added any other way stays.
    static func unlisted(_ saved: [StoredAccount], listed: [Agent]) -> [String] {
        let hosts = Set(listed.map(\.host))
        return saved.filter { stored in
            guard stored.isNous, stored.ssh == nil, let host = URL(string: stored.url)?.host?.lowercased() else { return false }
            let omni = stored.nous?.provider == provider || stored.provider == provider
                || (stored.nous == nil && host.hasSuffix(".omniaiagency.co"))
            return omni && !hosts.contains(host)
        }.map(\.key)
    }

    static func isSlug(_ value: String) -> Bool {
        value.count <= 64 && value.range(of: "^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$", options: .regularExpression) != nil
    }

    static func gatewayURL(_ raw: String) -> URL? {
        guard raw.count <= 200, let parts = URLComponents(string: raw), parts.scheme == "https",
              let host = parts.host, !host.isEmpty, host.contains("."), parts.user == nil, parts.password == nil,
              parts.path.isEmpty || parts.path == "/", parts.query == nil, parts.fragment == nil else { return nil }
        var clean = URLComponents()
        clean.scheme = "https"
        clean.host = host.lowercased()
        clean.port = parts.port
        return clean.url
    }

    /// An agent's pair as the gateway session the app keeps (the gateway's "omni" login renews it).
    static func nousTokens(_ tokens: AppTokens, obtainedAt: Double = Date().timeIntervalSince1970) -> NousTokens {
        NousTokens(accessToken: tokens.accessToken, refreshToken: tokens.refreshToken, expiresAt: tokens.expiresAt,
                   userId: tokens.userId, obtainedAt: obtainedAt, provider: provider)
    }
}

/// [omni-role] Which edition of the app this phone shows: `staff` (Omni's own team: the host-admin tools too) or
/// `client`. The website decides it on every agent-list read (`GET /api/app/agents` answers `role`, from its staff list)
/// and the app keeps the last answer here. It only chooses screens: it grants nothing, and every website and agent call
/// still checks its own authority. Unknown, missing or odd answers are `client`, and so is a phone that has never
/// signed in with Omni. Kept in the standard defaults, so a UI test can pass `-omni.appRole staff`.
nonisolated enum OmniAppRole: String, Sendable, Equatable, CaseIterable {
    case staff
    case client

    static let defaultsKey = "omni.appRole"
    /// Posted on the main queue when a sign-in changes the role (screens built before it redraw their rows).
    static let changed = Notification.Name("omni.appRole.changed")

    /// The `role` of an agent-list answer; anything but exactly `"staff"` is a client.
    static func parse(_ body: Data) -> OmniAppRole {
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let raw = object["role"] as? String else { return .client }
        return raw == OmniAppRole.staff.rawValue ? .staff : .client
    }

    /// Tests set a role for the code they run (`OmniAppRole.$testing.withValue(.staff) { ... }`) without touching the
    /// phone's saved role or racing other suites.
    @TaskLocal static var testing: OmniAppRole?

    /// The role the last Sign in with Omni answered (client until one has).
    static var current: OmniAppRole {
        get {
            if let testing { return testing }
            return UserDefaults.standard.string(forKey: defaultsKey) == OmniAppRole.staff.rawValue ? .staff : .client
        }
        set {
            let old = current
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
            guard old != newValue else { return }
            DispatchQueue.main.async { NotificationCenter.default.post(name: changed, object: nil) }
        }
    }
}

/// The website calls of Sign in with Omni (everything but the browser sheet), over one cookieless transport.
nonisolated struct OmniAccountClient: Sendable {
    var issuer: URL = OmniProtocol.issuer
    var transport: HTTPTransport

    private func post(_ path: String, body: Data) async throws -> (Int, Data) {
        var request = URLRequest(url: issuer.appendingPathComponent(path), timeoutInterval: 30)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await transport.data(for: request, pool: .control, ceiling: 1 << 20)
        return (response.statusCode, data)
    }

    func redeem(code: String, verifier: String, redirect: String) async throws -> OmniProtocol.AppTokens {
        let (status, data) = try await post("api/oauth/token", body: OmniProtocol.codeGrant(code: code, verifier: verifier, redirect: redirect))
        return try OmniProtocol.tokens(status: status, body: data).get()
    }

    func agents(accessToken: String) async throws -> [OmniProtocol.Agent] {
        try await agentList(accessToken: accessToken).agents
    }

    /// [omni-role] The agent list and the role the website gives this login (`OmniAppRole`).
    func agentList(accessToken: String) async throws -> (agents: [OmniProtocol.Agent], role: OmniAppRole) {
        var request = URLRequest(url: issuer.appendingPathComponent("api/app/agents"), timeoutInterval: 30)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await transport.data(for: request, pool: .control, ceiling: 1 << 20)
        let agents = try OmniProtocol.agents(status: response.statusCode, body: data).get()
        return (agents, OmniAppRole.parse(data))
    }

    /// [omni-staff] A rotated app pair (staff's kept sign-in).
    func refresh(refreshToken: String) async throws -> OmniProtocol.AppTokens {
        let (status, data) = try await post("api/oauth/token", body: OmniProtocol.refreshGrant(refreshToken: refreshToken))
        return try OmniProtocol.tokens(status: status, body: data).get()
    }

    func agentTokens(appAccessToken: String, slug: String) async throws -> OmniProtocol.AppTokens {
        let (status, data) = try await post("api/oauth/token", body: OmniProtocol.exchangeGrant(appAccessToken: appAccessToken, slug: slug))
        return try OmniProtocol.tokens(status: status, body: data).get()
    }

    /// RFC 7009, best effort: the app's own pair is used once, then given back.
    func revoke(_ token: String) async {
        guard !token.isEmpty else { return }
        _ = try? await post("api/oauth/revoke", body: OmniProtocol.form([("token", token), ("client_id", OmniProtocol.clientId)]))
    }
}

@MainActor enum OmniSignIn {
    /// The browser half and the website calls: the agents this login may use, each with its own token pair.
    /// [omni-staff] `savedHosts`: the gateways already on this phone (staff connect those again, not every client's).
    static func run(browser: NousBrowser, relay: LoopbackRelay = .shared, client: OmniAccountClient, savedHosts: Set<String> = [])
        async throws -> [(agent: OmniProtocol.Agent, tokens: OmniProtocol.AppTokens)] {
        try await runListing(browser: browser, relay: relay, client: client, savedHosts: savedHosts).granted
    }

    /// `run`, plus every agent the website listed (the phone drops saved Omni agents it no longer lists).
    static func runListing(browser: NousBrowser, relay: LoopbackRelay = .shared, client: OmniAccountClient, savedHosts: Set<String> = [])
        async throws -> (granted: [(agent: OmniProtocol.Agent, tokens: OmniProtocol.AppTokens)], listed: [OmniProtocol.Agent]) {
        let (outcome, redirect) = try await NousSignIn.run(browser: browser, relay: relay) { redirect, challenge, state in
            OmniProtocol.authorizeURL(issuer: client.issuer, redirect: redirect, challenge: challenge, state: state)
        }
        let app = try await client.redeem(code: outcome.code, verifier: outcome.verifier, redirect: redirect)
        // A client's app pair is used once, then given back; staff keep theirs for the agent switcher (OmniStaffSession).
        var kept = false
        defer { if !kept { Task { await client.revoke(app.refreshToken) } } }
        let (agents, role) = try await client.agentList(accessToken: app.accessToken)
        guard !agents.isEmpty else { throw OmniProtocol.Failure.noAgents }
        var out: [(agent: OmniProtocol.Agent, tokens: OmniProtocol.AppTokens)] = []
        for agent in OmniProtocol.connectAtSignIn(agents, role: role, savedHosts: savedHosts) {
            do {
                out.append((agent, try await client.agentTokens(appAccessToken: app.accessToken, slug: agent.slug)))
            } catch OmniProtocol.Failure.refused(_) {
                AppLog.note("auth", "omni: an agent was refused at exchange; skipped")
            }
        }
        guard !out.isEmpty else { throw OmniProtocol.Failure.noAgents }
        OmniAppRole.current = role   // [omni-role] the website's answer for this login, every sign-in
        if role == .staff {
            kept = OmniStaffSession.shared.keep(app, agents: agents)
        } else {
            OmniStaffSession.shared.forget()   // a client never keeps a staff sign-in (or its switcher)
        }
        AppLog.note("auth", "omni signed in: \(out.count) of \(agents.count) agent(s), role \(role.rawValue)")
        return (out, agents)
    }
}
