// [omni-staff] Omni staff's agent switcher, the website half: one Sign in with Omni, then every client's agent.
//
// The website (`GET /api/app/agents`) lists every registered agent for a staff login (Omni's team: the platform owner
// or an active staff-list row), each with its workspace, a status and `admin` (reached only through staff access). A
// client's list is only their own workspace's agents, and the website refuses (403) an exchange for any other.
//
// Staff keep the app's own Omni pair (a clients' is given back after sign-in) in its own Keychain item, so the
// switcher can list every agent and open one later: the app token is exchanged (RFC 8693) for that agent's pair only
// when it is picked. The website audits every such token (who, when, which agent) and can revoke it; a login that
// stops being staff loses the switcher at its next list read.

import Foundation
import Security

/// The kept app refresh token: its own Keychain item beside the gateways' (`AccountVault`), this device only.
nonisolated struct OmniStaffVault: Sendable {
    let service: String
    let account: String

    static let app = OmniStaffVault(service: AppIdentity.current.keychainService + ".omni-staff", account: "app")

    private var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    func read() -> String? {
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let text = String(data: data, encoding: .utf8), !text.isEmpty, text.count <= 4096 else { return nil }
        return text
    }

    @discardableResult func write(_ token: String) -> Bool {
        guard !token.isEmpty, token.count <= 4096 else { return false }
        let fields: [String: Any] = [kSecValueData as String: Data(token.utf8),
                                     kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status = SecItemUpdate(base as CFDictionary, fields as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var add = base
        add.merge(fields) { $1 }
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    func clear() {
        _ = SecItemDelete(base as CFDictionary)
    }
}

/// Staff's kept Omni sign-in: the app token (renewed when due, rotation saved), the agent list, an agent's own pair.
@MainActor final class OmniStaffSession {
    static let shared = OmniStaffSession()

    var vault: OmniStaffVault
    var client: OmniAccountClient
    /// The agents the last list read gave (the switcher opens on them, then reads again).
    private(set) var agents: [OmniProtocol.Agent] = []
    private var access: (token: String, expiresAt: Double)?
    private var refreshing: Task<String, Error>?
    private var keptCache: Bool?

    init(vault: OmniStaffVault = .app, client: OmniAccountClient = OmniAccountClient(transport: HTTPTransport(cookies: false))) {
        self.vault = vault
        self.client = client
    }

    /// A staff sign-in is kept on this phone (the switcher can list and open agents without the browser).
    var hasKeptSignIn: Bool {
        if let keptCache { return keptCache }
        let kept = vault.read() != nil
        keptCache = kept
        return kept
    }

    /// Keeps a staff sign-in's app pair (a pair kept before is given back). False when Keychain refused it: the caller
    /// gives the pair back itself and the switcher asks for Sign in with Omni again.
    func keep(_ app: OmniProtocol.AppTokens, agents: [OmniProtocol.Agent]) -> Bool {
        guard !app.refreshToken.isEmpty else { return false }
        let old = vault.read()
        guard vault.write(app.refreshToken) else { AppLog.note("auth", "omni staff: the sign-in could not be kept"); return false }
        keptCache = true
        access = (app.accessToken, app.expiresAt)
        self.agents = agents
        if let old, old != app.refreshToken { Task { [client] in await client.revoke(old) } }
        return true
    }

    /// Forgets (and gives back) a kept staff sign-in: a client signed in, or the website ended it.
    func forget(revoke: Bool = true) {
        let old = revoke ? vault.read() : nil
        vault.clear()
        keptCache = false
        access = nil
        agents = []
        if let old { Task { [client] in await client.revoke(old) } }
    }

    /// An app access token with a minute left: the one held, else one refresh (one at a time; the rotated refresh token
    /// is saved before the new access token is used). A refusal (revoked, expired, no longer allowed) forgets the sign-in.
    func accessToken() async throws -> String {
        if let access, access.expiresAt > Date().timeIntervalSince1970 + 60 { return access.token }
        if let refreshing { return try await refreshing.value }
        let task = Task { () throws -> String in
            guard let refresh = self.vault.read() else { throw OmniProtocol.Failure.refused("signed_out") }
            do {
                let tokens = try await self.client.refresh(refreshToken: refresh)
                guard self.vault.write(tokens.refreshToken) else { throw OmniProtocol.Failure.unavailable(0) }
                self.access = (tokens.accessToken, tokens.expiresAt)
                return tokens.accessToken
            } catch OmniProtocol.Failure.refused(let why) {
                self.forget(revoke: false)
                throw OmniProtocol.Failure.refused(why)
            }
        }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    /// Every agent this login may use, read fresh. A login that is no longer staff loses the kept sign-in at once.
    func refreshList() async throws -> [OmniProtocol.Agent] {
        var token = try await accessToken()
        let answer: (agents: [OmniProtocol.Agent], role: OmniAppRole)
        do {
            answer = try await client.agentList(accessToken: token)
        } catch OmniProtocol.Failure.refused(_) {
            // The held access token was refused (a clock that drifted, a key that turned over): renew once.
            access = nil
            token = try await accessToken()
            answer = try await client.agentList(accessToken: token)
        }
        OmniAppRole.current = answer.role
        guard answer.role == .staff else {
            forget()
            throw OmniProtocol.Failure.refused("not_staff")
        }
        agents = answer.agents
        return answer.agents
    }

    /// One agent's own pair (the website checks the audience and audits a staff exchange).
    func agentTokens(slug: String) async throws -> OmniProtocol.AppTokens {
        try await client.agentTokens(appAccessToken: try await accessToken(), slug: slug)
    }
}

/// The switcher's groups: one section per client workspace, the login's own workspace first, then by name.
nonisolated enum OmniAgentDirectory {
    struct Section: Sendable, Equatable, Identifiable {
        var id: String
        var title: String
        var agents: [OmniProtocol.Agent]
    }

    static let otherTitle = "Other Agents"

    static func sections(_ agents: [OmniProtocol.Agent], query: String = "") -> [Section] {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = words.isEmpty ? agents : agents.filter { matches($0, words) }
        var order: [String] = []
        var groups: [String: Section] = [:]
        for agent in shown {
            let key = agent.workspaceId ?? agent.workspaceName.map { "name:" + $0 } ?? "none"
            if groups[key] == nil {
                order.append(key)
                groups[key] = Section(id: key, title: agent.workspaceName ?? otherTitle, agents: [])
            }
            groups[key]?.agents.append(agent)
        }
        let built = order.compactMap { groups[$0] }.map { section -> Section in
            var section = section
            section.agents.sort { a, b in
                let byName = a.name.localizedStandardCompare(b.name)
                return byName == .orderedSame ? a.slug < b.slug : byName == .orderedAscending
            }
            return section
        }
        return built.sorted { a, b in
            let aOwn = a.agents.contains { !$0.admin }
            let bOwn = b.agents.contains { !$0.admin }
            if aOwn != bOwn { return aOwn }
            let byTitle = a.title.localizedStandardCompare(b.title)
            return byTitle == .orderedSame ? a.id < b.id : byTitle == .orderedAscending
        }
    }

    /// The search matches an agent's name, its slug or its client's name (case and accents ignored).
    static func matches(_ agent: OmniProtocol.Agent, _ words: String) -> Bool {
        [agent.name, agent.slug, agent.workspaceName ?? ""].contains {
            $0.range(of: words, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    /// The dot's words (VoiceOver and the row's second line).
    static func statusWord(_ status: OmniProtocol.AgentStatus) -> String {
        switch status {
        case .online: "Online"
        case .offline: "Offline"
        case .unknown: "Not Checked In"
        }
    }
}
