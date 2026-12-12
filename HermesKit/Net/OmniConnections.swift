// [omni-connect] Connect Apps through Sign in with Omni: the website half (www.omniaiagency.co /api/app/connections).
//
// The client edition never holds a Composio key. The bearer is the selected agent's own Sign in with Omni access
// token (audience `agent:<slug>`, the pair the gateway account already keeps and renews); the website resolves it to
// that agent's workspace, re-checks the grant, and does every read and write with the portal's own code. The agent's
// computer creates the provider sign-in with its own project; the sign-in ends on omni://connect/callback.

import Foundation

nonisolated enum OmniConnections {
    static let callbackScheme = "omni"
    static let callbackHost = "connect"

    // MARK: Wire

    struct Connection: Decodable, Sendable, Equatable, Identifiable {
        var id: String
        var app: String
        var account: String
        var agentName: String
        var logoUrl: String?
        /// connected | connecting | needs_attention | not_verified | disconnected
        var status: String
        var health: String?
        var signInUrl: String?
        var actionToken: String?
        var canDisconnect: Bool
    }

    struct Reported: Decodable, Sendable, Equatable {
        var app: String
        var account: String?
        var logoUrl: String?
        var verified: Bool
        var agentName: String
    }

    struct Profile: Decodable, Sendable, Equatable, Identifiable {
        var id: String
        var name: String
        var catalogToken: String?
        var unavailable: String?
    }

    struct AgentRef: Decodable, Sendable, Equatable { var slug: String; var name: String }

    struct List: Decodable, Sendable, Equatable {
        var agent: AgentRef
        var workspace: String
        var canManage: Bool
        var agents: [Profile]
        var connections: [Connection]
        var reported: [Reported]
        var coverage: String
    }

    struct CatalogApp: Decodable, Sendable, Equatable, Identifiable {
        var id: String
        var name: String
        var description: String
        var logoUrl: String?
        var signInReady: Bool
        var setupRequested: Bool
        var assignmentToken: String?
    }

    struct Catalog: Decodable, Sendable, Equatable { var items: [CatalogApp]; var nextCursor: String? }

    struct Started: Decodable, Sendable, Equatable { var ok: Bool; var requested: Bool; var connectionId: String?; var signInToken: String? }

    struct Progress: Decodable, Sendable, Equatable { var status: String; var signInUrl: String?; var failed: Bool }

    enum Failure: Error, Equatable, Sendable {
        /// The Omni sign-in for this agent is missing or no longer accepted: sign in with Omni again.
        case signIn
        /// The website refused, with its own sentence.
        case refused(String)
        case unavailable
    }

    // MARK: Pure helpers (tested)

    /// The website's sentence for a refusal (its OAuth-style `error_description`), else a plain one.
    static func failure(status: Int, body: Data) -> Failure {
        if status == 401 { return .signIn }
        let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        if let text = object?["error_description"] as? String, !text.isEmpty, status >= 400, status < 500 {
            return .refused(String(text.prefix(200)))
        }
        return .unavailable
    }

    /// A logo the website serves (same-origin path) or an https address; nothing else is loaded.
    static func logoURL(_ value: String?, issuer: URL = OmniProtocol.issuer) -> URL? {
        guard let value, !value.isEmpty else { return nil }
        if value.hasPrefix("/api/connector-logo/") { return URL(string: value, relativeTo: issuer)?.absoluteURL }
        guard let url = URL(string: value), url.scheme == "https" else { return nil }
        return url
    }

    /// The provider sign-in page: https only, opened once in the system sheet.
    static func signInURL(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value), url.scheme == "https", url.host?.isEmpty == false else { return nil }
        return url
    }

    /// Whether the website's return (omni://connect/callback?returned=1|pending) is ours, and whether it finished.
    static func returned(_ url: URL?) -> Bool? {
        guard let url, url.scheme == callbackScheme, url.host == callbackHost,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        return parts.queryItems?.first { $0.name == "returned" }?.value == "1"
    }

    /// The connection worker's lifecycle, as the person reads it.
    enum Stage: Equatable, Sendable { case waitingForLink, signIn, finishing, connected, failed, gone }

    static func stage(_ progress: Progress) -> Stage {
        if progress.failed { return .failed }
        switch progress.status {
        case "authorization_pending", "authorizing": return progress.signInUrl == nil ? .waitingForLink : .signIn
        case "connected_activating": return .finishing
        case "ready": return .connected
        case "needs_attention": return .failed
        default: return .gone
        }
    }

    /// The label a connection's status shows.
    static func statusText(_ connection: Connection) -> String {
        switch connection.status {
        case "connected": return connection.health == "stopped_working" ? "Not Working" : "Connected"
        case "connecting": return connection.signInUrl != nil ? "Finish Signing In" : "Connecting…"
        case "needs_attention": return "Needs Attention"
        case "not_verified": return "Not Verified"
        case "disconnected": return "Disconnected"
        default: return connection.status.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}

/// The website calls, with a bearer the caller supplies fresh for each request (the gateway account renews it).
nonisolated struct OmniConnectionsClient: Sendable {
    var issuer: URL = OmniProtocol.issuer
    var transport: HTTPTransport = HTTPTransport(cookies: false)
    var bearer: @Sendable () async throws -> String

    private func call<T: Decodable>(_ method: String, _ path: String, query: [URLQueryItem] = [], body: [String: String]? = nil) async throws -> T {
        guard var parts = URLComponents(url: issuer.appendingPathComponent(path), resolvingAgainstBaseURL: false) else { throw OmniConnections.Failure.unavailable }
        if !query.isEmpty { parts.queryItems = query }
        guard let url = parts.url else { throw OmniConnections.Failure.unavailable }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let token: String
        do { token = try await bearer() } catch { throw OmniConnections.Failure.signIn }
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await transport.data(for: request, pool: .control, ceiling: 2 << 20)
        guard (200..<300).contains(response.statusCode) else { throw OmniConnections.failure(status: response.statusCode, body: data) }
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw OmniConnections.Failure.unavailable }
    }

    func list() async throws -> OmniConnections.List { try await call("GET", "api/app/connections") }

    func catalog(agentToken: String, search: String, cursor: String? = nil) async throws -> OmniConnections.Catalog {
        var query = [URLQueryItem(name: "agentToken", value: agentToken), URLQueryItem(name: "limit", value: "36")]
        let trimmed = String(search.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        if !trimmed.isEmpty { query.append(URLQueryItem(name: "search", value: trimmed)) }
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await call("GET", "api/app/connections/catalog", query: query)
    }

    func connect(assignmentToken: String, accountLabel: String? = nil) async throws -> OmniConnections.Started {
        var body = ["assignmentToken": assignmentToken]
        if let accountLabel, !accountLabel.isEmpty { body["accountLabel"] = accountLabel }
        return try await call("POST", "api/app/connections", body: body)
    }

    func progress(signInToken: String) async throws -> OmniConnections.Progress {
        try await call("GET", "api/app/connections", query: [URLQueryItem(name: "signInToken", value: signInToken)])
    }

    func disconnect(actionToken: String) async throws {
        struct Done: Decodable { var ok: Bool }
        let _: Done = try await call("DELETE", "api/app/connections", body: ["actionToken": actionToken])
    }
}
