// The facade the sign-in screen and the app model use (spec 01 §4, §5, §6, §17). Every failure it throws is a
// `GatewayFailure` whose `message` is ready to show (empty for a cancelled Nous sheet).

import Foundation
import UIKit

@MainActor final class SignInService {
    enum RestoreState: Equatable {
        /// A saved session: show the app from cache at once; `client(for:)` checks the session as it connects.
        case signedIn(GatewayAccount)
        /// No usable session. `prefill` is the address (and username) of an account whose session ended.
        case signedOut(prefill: Prefill?)
        /// Keychain couldn't be read (locked before first unlock, unreadable…): say so and retry.
        case unavailable(GatewayFailure)

        /// For the diagnostic log (no address or name).
        var logLabel: String {
            switch self {
            case .signedIn(let account): "signed in (\(account.kind))"
            case .signedOut(let prefill): prefill == nil ? "signed out" : "session ended"
            case .unavailable(let failure): "keychain unavailable: \(failure.message)"
            }
        }
    }

    struct Prefill: Equatable, Sendable { var address: String; var username: String? }

    let store: AccountStore
    private var activeClient: (any GatewayClient)?
    private var signingIn = false

    /// [ssh] The tunnels and this device's SSH key (tests bring their own).
    private let tunnels: SSHTunnels
    private let identity: SSHIdentity

    init(store: AccountStore = AccountStore(), tunnels: SSHTunnels = .shared, identity: SSHIdentity = .app) {
        self.store = store
        self.tunnels = tunnels
        self.identity = identity
    }

    var savedAccounts: [GatewayAccount] { store.accounts }
    var currentAccount: GatewayAccount? { store.current }

    // MARK: Probe

    /// Which sign-in buttons to show for the typed address (spec 01 §4.1). Never sends credentials.
    /// [cf-access] `access`: the address's Cloudflare Access token, when the form holds one.
    func probe(_ address: String, access: CloudflareAccess? = nil) async -> ProbeResult {
        await SignInFlows.probe(address, access: access)
    }

    /// [cf-access] The Cloudflare Access token saved with a gateway at this address, for the form to start from
    /// (an ended session's form, "Sign In Again", another account on the same Hermes).
    func savedAccess(for address: String) -> CloudflareAccess? {
        guard let base = try? GatewayAddress.validated(GatewayAddress.normalizeTyped(address)) else { return nil }
        return store.accounts.lazy.compactMap { self.store.stored($0) }
            .first { $0.access != nil && URL(string: $0.url)?.absoluteString == base.absoluteString }?.access
    }

    /// [cf-access] Sets or clears a saved gateway's token (Settings › Gateway). The gateway in use connects again
    /// with it: its client is ended here and the caller asks `client(for:)` for the new one.
    func setAccess(_ access: CloudflareAccess?, for account: GatewayAccount) throws -> Bool {
        guard try store.setAccess(access, for: account) else { return false }
        if let activeClient, activeClient.account.id == account.id {
            activeClient.shutdown()
            self.activeClient = nil
        }
        return true
    }

    // MARK: Sign in

    /// Typed password sign-in: one attempt per call (never retried). Saves the account and makes it current.
    func signInWithPassword(address: String, username: String, password: String, label: String? = nil,
                            access: CloudflareAccess? = nil) async throws -> GatewayAccount {
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !user.isEmpty, !password.isEmpty else {
            throw GatewayFailure.missingFields
        }
        let base = try GatewayAddress.validated(GatewayAddress.normalizeTyped(address))
        guard GatewayAddress.reachable(base) else { throw GatewayFailure.tailscaleOff }
        try beginSignIn()
        defer { signingIn = false }
        let transport = HTTPTransport(headers: access?.headers ?? [:])
        do {
            let (provider, cookies) = try await SignInFlows.passwordSignIn(base: base, username: user, password: password, transport: transport)
            let stored = StoredAccount(url: base.absoluteString, username: user, cookies: cookies, provider: provider,
                                       label: Self.accountLabel(label), access: access)   // [onboarding] the optional Name, kept on this phone only
            try await store.saveOffMain(stored)
            return adopt(store.storedCurrent ?? stored, transport: transport, verified: true)
        } catch {
            transport.invalidate()
            throw GatewayFailure.from(error)
        }
    }

    /// Sign In with Browser in the system sheet, presented over `anchor`.
    func signInWithNous(address: String, anchor: UIWindow?, label: String? = nil, access: CloudflareAccess? = nil) async throws -> GatewayAccount {
        // [cf-access] A saved service token opens the access web view, which sends it on every visit to the gateway.
        try await signInWithNous(address: address,
                                 browser: WebAuthBrowser(anchor: anchor, isPrivate: NousSheetLogin.isPrivate, headers: access?.headers ?? [:]),
                                 label: label, access: access)
    }

    /// Sign In with Browser with any browser (tests drive the fixture's pages with URLSession).
    func signInWithNous(address: String, browser: NousBrowser, relay: LoopbackRelay = .shared, label: String? = nil,
                        access: CloudflareAccess? = nil) async throws -> GatewayAccount {
        guard !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw GatewayFailure.missingFields }
        let base = try GatewayAddress.validated(GatewayAddress.normalizeTyped(address))
        guard GatewayAddress.reachable(base) else { throw GatewayFailure.tailscaleOff }
        try beginSignIn()
        defer { signingIn = false }
        let transport = HTTPTransport(cookies: false, headers: access?.headers ?? [:])
        do {
            // [own-login] "nous", or the gateway's own login provider (self-hosted OIDC) when it has no Nous one.
            let provider = try await SignInFlows.nousStatus(base: base, transport: transport)
            let outcome = try await NousSignIn.run(gateway: base, provider: provider, browser: browser, relay: relay)
            let tokens = try await SignInFlows.redeemNous(base: base, code: outcome.code, verifier: outcome.verifier,
                                                          provider: provider, transport: transport)
            let candidate = StoredAccount(url: base.absoluteString, username: StoredAccount.nousUsername(userId: tokens.userId),
                                          label: Self.accountLabel(label), nous: tokens, access: access)   // [onboarding] the optional Name
            // Check the bearer (renewing first if it is already due), then save the pair the gateway now honours.
            // `persisted: false` and an isolated `NousRenewals`: a throw-away check never shares flights with or wipes a
            // saved session of the same Nous account.
            let check = GatewayAuth(stored: candidate, base: base, transport: transport, vault: store.vault, verified: false,
                                    persisted: false, renewals: NousRenewals())
            do { try await check.verify(budget: nil) }
            catch let failure as GatewayFailure where failure.isRejection { throw GatewayFailure.nousFailed }
            await check.close()
            let saved = await check.stored
            try await store.saveOffMain(saved)
            await NousRenewals.shared.forgetSignedIn(candidate.key, tokens: saved.nous)
            NousSheetLogin.finished()
            return adopt(store.storedCurrent ?? candidate, transport: transport, verified: true)
        } catch {
            transport.invalidate()
            throw GatewayFailure.from(error)
        }
    }

    // MARK: [omni-sign-in] Sign in with Omni

    /// Sign in with Omni in the system sheet: every agent the Omni login may use is saved, the first made current.
    func signInWithOmni(anchor: UIWindow?) async throws -> GatewayAccount {
        try await signInWithOmni(browser: WebAuthBrowser(anchor: anchor, isPrivate: NousSheetLogin.isPrivate))
    }

    /// Sign in with Omni with any browser and website client (tests drive fixtures). Each agent's pair is checked on
    /// its gateway before it is saved, as Sign In with Browser does; an agent whose gateway refuses is skipped, and the
    /// sign-in fails only when none can be used.
    func signInWithOmni(browser: NousBrowser, relay: LoopbackRelay = .shared,
                        client: OmniAccountClient? = nil) async throws -> GatewayAccount {
        try beginSignIn()
        defer { signingIn = false }
        let website = client ?? OmniAccountClient(transport: HTTPTransport(cookies: false))
        do {
            // [omni-staff] Staff connect their own agents and the ones already on this phone; the rest wait in the switcher.
            let savedHosts = Set(store.accounts.compactMap { $0.baseURL.host?.lowercased() })
            let (granted, listed) = try await OmniSignIn.runListing(browser: browser, relay: relay, client: website, savedHosts: savedHosts)
            var saved: [(stored: StoredAccount, transport: HTTPTransport)] = []
            for (agent, tokens) in granted {
                if let checked = await saveOmniAgent(agent, tokens: tokens) { saved.append(checked) }
            }
            guard let first = saved.first else { throw GatewayFailure.omniNoAgents }
            for other in saved.dropFirst() { other.transport.invalidate() }
            // The first agent the website listed is the one the app opens on (each save made its own current).
            if let account = store.accounts.first(where: { store.stored($0)?.key == first.stored.key }) {
                _ = try? store.select(account)
            }
            // [omni-staff] A saved Omni agent this login is no longer listed (e.g. the reviewer's demo agent) is dropped,
            // so the phone never opens on it again.
            await dropUnlistedOmniAgents(listed: listed)
            NousSheetLogin.finished()
            return adopt(store.storedCurrent ?? first.stored, transport: first.transport, verified: true)
        } catch let failure as OmniProtocol.Failure {
            throw Self.omniFailure(failure)
        } catch {
            throw GatewayFailure.from(error)
        }
    }

    /// As Sign In with Browser: an agent's pair is checked on its gateway (an isolated renewal ledger, nothing
    /// persisted) and only what the gateway honours is saved (it becomes current). nil when the gateway refuses it.
    private func saveOmniAgent(_ agent: OmniProtocol.Agent, tokens: OmniProtocol.AppTokens) async
        -> (stored: StoredAccount, transport: HTTPTransport)? {
        guard GatewayAddress.reachable(agent.gateway) else { return nil }
        let transport = HTTPTransport(cookies: false)
        let candidate = StoredAccount(url: agent.gateway.absoluteString,
                                      username: StoredAccount.nousUsername(userId: tokens.userId), provider: OmniProtocol.provider,
                                      label: Self.accountLabel(agent.name), nous: OmniProtocol.nousTokens(tokens))
        let check = GatewayAuth(stored: candidate, base: agent.gateway, transport: transport, vault: store.vault,
                                verified: false, persisted: false, renewals: NousRenewals())
        do {
            try await check.verify(budget: nil)
            await check.close()
            let checked = await check.stored
            try await store.saveOffMain(checked)
            await NousRenewals.shared.forgetSignedIn(candidate.key, tokens: checked.nous)
            return (checked, transport)
        } catch {
            await check.close()
            transport.invalidate()
            AppLog.note("auth", "omni: an agent's gateway did not take its session: \(GatewayFailure.from(error).code)")
            return nil
        }
    }

    /// [omni-staff] Forgets every saved Sign in with Omni agent the website no longer lists for this login, except the
    /// current one (it can't be removed while in use). True when the current agent is itself unlisted: the caller opens
    /// a listed one, then calls this again.
    @discardableResult func dropUnlistedOmniAgents(listed: [OmniProtocol.Agent]) async -> Bool {
        let saved = store.accounts.compactMap { store.stored($0) }
        let stale = Set(OmniProtocol.unlisted(saved, listed: listed))
        guard !stale.isEmpty else { return false }
        var currentUnlisted = false
        for account in store.accounts {
            guard let key = store.stored(account)?.key, stale.contains(key) else { continue }
            if account.id == store.current?.id { currentUnlisted = true; continue }
            do {
                try await remove(account)
                AppLog.note("auth", "omni: dropped an agent this login is no longer listed")
            } catch {
                AppLog.note("auth", "omni: an unlisted agent could not be dropped: \(GatewayFailure.from(error).code)")
            }
        }
        return currentUnlisted
    }

    /// [omni-staff] Staff's agent switcher: opens one more agent with the kept Omni sign-in (the website checks the
    /// audience and audits the exchange), checks it on its gateway, saves it and makes it current, as Add Gateway does;
    /// the caller then adopts the account (`adoptSignedInAccount`).
    func connectOmniAgent(_ agent: OmniProtocol.Agent, session: OmniStaffSession? = nil) async throws -> GatewayAccount {
        try beginSignIn()
        defer { signingIn = false }
        do {
            guard GatewayAddress.reachable(agent.gateway) else { throw GatewayFailure.omniFailed }
            let tokens = try await (session ?? OmniStaffSession.shared).agentTokens(slug: agent.slug)
            guard let saved = await saveOmniAgent(agent, tokens: tokens) else { throw GatewayFailure.omniFailed }
            return adopt(store.storedCurrent ?? saved.stored, transport: saved.transport, verified: true)
        } catch let failure as OmniProtocol.Failure {
            throw Self.omniFailure(failure)
        } catch {
            throw GatewayFailure.from(error)
        }
    }

    nonisolated static func omniFailure(_ failure: OmniProtocol.Failure) -> GatewayFailure {
        switch failure {
        case .noAgents: .omniNoAgents
        case .refused, .unavailable: .omniFailed
        }
    }

    // MARK: [ssh] Over SSH

    /// What the computer at an SSH address shows as its identity, for the person to confirm before anything else is
    /// sent there. `known`: a gateway saved on this device already trusts exactly this key at this address.
    func sshHostKey(_ target: SSHTarget) async throws -> (key: String, known: Bool) {
        do {
            let key = try await tunnels.hostKey(host: target.host, port: target.port)
            let known = savedTunnels.contains { $0.host.lowercased() == target.host.lowercased() && $0.port == target.port && $0.hostKey == key }
            return (key, known)
        } catch {
            throw GatewayFailure.from(error)
        }
    }

    /// This device's SSH key as the line for `~/.ssh/authorized_keys` on the computer running Hermes. nil when the
    /// Keychain can't be used right now.
    var sshPublicKey: String? { identity.key().flatMap { SSHKey.publicLine(privateKey: $0) } }

    private var savedTunnels: [SSHTunnel] { store.accounts.compactMap { self.store.stored($0)?.ssh } }

    /// Signs in to a Hermes through an SSH tunnel: the tunnel comes up (this device's key, or `password` once, which
    /// adds the key), then the Hermes at its end is asked who it is. `hostKey` is the identity the person confirmed.
    /// One attempt per call. Saves the gateway and makes it current.
    func signInOverSSH(_ target: SSHTarget, hostKey: String, password: String?, label: String? = nil) async throws -> GatewayAccount {
        try beginSignIn()
        defer { signingIn = false }
        let saved = savedTunnels
        // The same computer, user and Hermes port again: the same local port, so the same saved gateway.
        let wanted = SSHTunnel(host: target.host, port: target.port, user: target.user, remotePort: target.remotePort,
                               localPort: 0, privateKey: Data(), hostKey: hostKey)
        let prior = saved.first { $0.sameTarget(wanted) }
        guard let key = prior?.privateKey ?? identity.key() else { throw GatewayFailure.keychainUnavailable }
        guard let localPort = prior?.localPort ?? tunnels.freeLocalPort(avoiding: Set(saved.map(\.localPort))) else {
            throw GatewayFailure.ssh(.portBusy)
        }
        var tunnel = wanted
        tunnel.localPort = localPort
        tunnel.privateKey = key
        let transport = HTTPTransport(cookies: false)
        var isSaved = false
        defer { tunnels.settle(tunnel, saved: isSaved, keep: prior == tunnel) }
        do {
            try await tunnels.open(tunnel, password: password)
            let base = try GatewayAddress.validated(tunnel.address)
            let (code, body) = try await SignInFlows.control(base, "/api/status", transport: transport)
            guard code == 200, let status = try? JSONValue.parseFast(body), let gated = status["auth_required"] else {
                if code == 400, String(decoding: body.prefix(512), as: UTF8.self).contains("Invalid Host header") { throw GatewayFailure.hostRejected }
                throw GatewayFailure.notHermes
            }
            // A gate that is on wants cookies it marks for https or a browser sign-in at its public address: neither
            // works at this loopback. Its own address is the way in to that Hermes.
            guard gated.bool != true, let token = try await LoopbackSession.read(base: base, transport: transport) else {
                throw GatewayFailure.sshGated
            }
            let known = store.accounts.lazy.compactMap { self.store.stored($0) }.first { $0.ssh?.localPort == localPort }
            let candidate = StoredAccount(url: base.absoluteString, username: StoredAccount.nousUsername(userId: LoopbackSession.userId),
                                          label: Self.accountLabel(label) ?? (known?.label == nil ? target.host : nil),
                                          nous: LoopbackSession.tokens(token), ssh: tunnel)
            let check = GatewayAuth(stored: candidate, base: base, transport: transport, vault: store.vault, verified: false,
                                    persisted: false, renewals: NousRenewals())
            do { try await check.verify(budget: nil) }
            catch let failure as GatewayFailure where failure.isRejection { throw GatewayFailure.notHermes }
            await check.close()
            try await store.saveOffMain(candidate)
            isSaved = true
            AppLog.note("auth", "signed in over SSH to a gateway without a sign-in gate")
            return adopt(store.storedCurrent ?? candidate, transport: transport, verified: true)
        } catch {
            transport.invalidate()
            throw GatewayFailure.from(error)
        }
    }

    /// [onboarding] The form's optional Name as an account label (`W:ios/App/App/HermesNative.swift:2011,2023`): trimmed,
    /// its first 60 characters; nil when blank, which keeps a label this phone already has for the account.
    nonisolated static func accountLabel(_ name: String?) -> String? {
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return String(name.prefix(60)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func beginSignIn() throws {
        // One tap, one attempt: a second sign-in while one runs is refused, never queued.
        guard !signingIn else { throw GatewayFailure.gatewayError("sign-in already in progress") }
        signingIn = true
    }

    /// OpenClaw gateway sign-in: verifies WebSocket `connect.challenge` + signed `connect` handshake once before
    /// persisting credentials to Keychain. Reuses any existing device keypair for the same URL (or `existingKey`)
    /// so retrying after approving device pairing keeps the same device id.
    func signInWithOpenClaw(address: String, token: String?, bootstrapToken: String? = nil, password: String?,
                            label: String? = nil, access: CloudflareAccess? = nil, existingKey: Data? = nil) async throws -> GatewayAccount {
        let trimmedAddress = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAddress.isEmpty else { throw GatewayFailure.missingFields }
        let base = try GatewayAddress.validated(GatewayAddress.normalizeOpenClawTyped(trimmedAddress))
        guard GatewayAddress.reachable(base) else { throw GatewayFailure.tailscaleOff }
        try beginSignIn()
        defer { signingIn = false }

        let priorKey = existingKey ?? store.accounts.lazy
            .compactMap { self.store.stored($0) }
            .first { $0.isOpenClaw && URL(string: $0.url)?.absoluteString == base.absoluteString }?
            .openclaw?.devicePrivateKey
        let privateKey = priorKey ?? OpenClawDeviceIdentity.generatePrivateKey()
        let trimmedToken = token?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBootstrapToken = bootstrapToken?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPassword = password?.trimmingCharacters(in: .whitespacesAndNewlines)

        var credentials = OpenClawCredentials(
            token: trimmedToken?.isEmpty == false ? trimmedToken : nil,
            bootstrapToken: trimmedBootstrapToken?.isEmpty == false ? trimmedBootstrapToken : nil,
            password: trimmedPassword?.isEmpty == false ? trimmedPassword : nil,
            deviceToken: nil,
            devicePrivateKey: privateKey,
            clientId: OpenClawDeviceIdentity.defaultClientId()
        )
        do {
            let hello = try await OpenClawConnection.verifyHandshake(
                base: base,
                credentials: credentials,
                headers: access?.headers ?? [:]
            )
            if let deviceToken = hello.deviceToken, !deviceToken.isEmpty {
                credentials.deviceToken = deviceToken
                // Single-use bootstrap token has been redeemed for a permanent device token.
                credentials.bootstrapToken = nil
            }
            let stored = StoredAccount(
                url: base.absoluteString,
                username: StoredAccount.openClawUsername,
                label: Self.accountLabel(label),
                access: access,
                engine: .openclaw,
                openclaw: credentials
            )
            try await store.saveOffMain(stored)
            return adoptOpenClaw(store.storedCurrent ?? stored)
        } catch {
            throw GatewayFailure.from(error)
        }
    }

    /// The new account's client replaces the previous one (whose session stays saved).
    private func adopt(_ stored: StoredAccount, transport: HTTPTransport, verified: Bool) -> GatewayAccount {
        activeClient?.shutdown()
        let client = LiveGatewayClient(stored: stored, transport: transport, vault: store.vault, verified: verified)
        activeClient = client
        return client.account
    }

    private func adoptOpenClaw(_ stored: StoredAccount) -> GatewayAccount {
        activeClient?.shutdown()
        let client = OpenClawGatewayClient(stored: stored, vault: store.vault)
        activeClient = client
        return client.account
    }

    // MARK: Launch

    /// The current saved account with a session, read from Keychain off the main thread (no network; spec 01 §5.2).
    /// nil → show sign-in.
    func restore() async -> GatewayAccount? {
        if case .signedIn(let account) = await restoreState() { return account }
        return nil
    }

    /// Launch: what to show first. The Keychain read runs off the main thread (spec 01 §5.2).
    func restoreState() async -> RestoreState {
        do throws(GatewayFailure) {
            try await store.reloadOffMain()
        } catch {
            return .unavailable(error)
        }
        return currentRestoreState()
    }

    /// `restore()` reading Keychain on the calling (main) thread: tests and places that cannot wait.
    func restoreNow() -> GatewayAccount? {
        if case .signedIn(let account) = restoreStateNow() { return account }
        return nil
    }

    /// `restoreState()` reading Keychain on the calling (main) thread.
    func restoreStateNow() -> RestoreState {
        do throws(GatewayFailure) {
            try store.reload()
        } catch {
            return .unavailable(error)
        }
        return currentRestoreState()
    }

    private func currentRestoreState() -> RestoreState {
        guard let stored = store.storedCurrent, stored.hasSession, let account = stored.gatewayAccount else {
            return .signedOut(prefill: store.prefill().map { Prefill(address: $0.address, username: $0.username) })
        }
        return .signedIn(account)
    }

    /// The client for a saved account (made once; a restored one verifies its session as it first connects).
    func client(for account: GatewayAccount) -> any GatewayClient {
        if let activeClient, activeClient.account.id == account.id, !activeClient.isShutDown { return activeClient }
        activeClient?.shutdown()
        let stored = store.stored(account)
            ?? StoredAccount(url: account.baseURL.absoluteString, username: account.username ?? "", label: account.label,
                             engine: account.engine)
        let client: any GatewayClient
        if stored.isOpenClaw || account.isOpenClaw {
            client = OpenClawGatewayClient(stored: stored, vault: store.vault)
        } else {
            client = LiveGatewayClient(stored: stored, transport: HTTPTransport(cookies: !stored.isNous, headers: stored.accessHeaders),
                                       vault: store.vault, verified: false)
        }
        activeClient = client
        return client
    }

    /// After a typed sign-in only: is this Hermes new enough (spec 01 §4.3)? `.unknown` never blocks.
    /// [onboarding] A read only: it asks the active client when that is this account's, and never makes or ends a
    /// client (Check Again under a locked sheet must not end another gateway's live client; D35).
    func compatibility(for account: GatewayAccount) async -> GatewayCompatibility {
        guard let activeClient, activeClient.account.id == account.id, !activeClient.isShutDown else { return .unknown }
        return await activeClient.compatibility()
    }

    /// The account the active client belongs to (tests).
    var activeAccountID: String? { activeClient.flatMap { $0.isShutDown ? nil : $0.account.id } }

    /// True when `client` is still this service's current live client for `account` (never instantiates one).
    func isActiveClient(_ client: any GatewayClient, for account: GatewayAccount) -> Bool {
        guard let activeClient, !activeClient.isShutDown, !client.isShutDown else { return false }
        return (activeClient as AnyObject) === (client as AnyObject) && activeClient.account.id == account.id
    }

    // MARK: Sign out, switch, remove (spec 01 §17)

    /// Signs out of the current account at once: socket closed, Keychain entry gone (the next most recent account
    /// becomes current and is returned). A password session is also ended on the gateway in the background (≤ 6 s,
    /// best effort); a Nous session ends on the phone (Portal has no revocation).
    @discardableResult func signOut() -> GatewayAccount? {
        let leaving = store.current
        let stored = store.storedCurrent
        let client = activeClient
        activeClient = nil
        if let live = client as? LiveGatewayClient {
            live.endClient()
        } else {
            client?.shutdown()
        }
        let next = try? store.signOutCurrent()
        if let key = stored?.key { Task { await NousRenewals.shared.forgetUnsaved(key) } }
        if let leaving, let stored, leaving.kind == .password {
            let transport: HTTPTransport
            if let live = client as? LiveGatewayClient { transport = live.httpTransport } else {
                transport = HTTPTransport(headers: stored.accessHeaders)
                transport.installCookies(stored.cookies ?? [])
            }
            let base = leaving.baseURL
            Task.detached {
                _ = await withSignOutBudget { await SignInFlows.logout(base: base, transport: transport) }
                transport.invalidate()
            }
        } else {
            (client as? LiveGatewayClient)?.httpTransport.invalidate()
        }
        return next
    }

    /// Makes another saved account current; the caller then asks `client(for:)`. Its session stays as it was.
    func switchTo(_ account: GatewayAccount) throws -> Bool {
        guard try store.select(account) else { return false }
        if let activeClient, activeClient.account.id != account.id {
            activeClient.shutdown()
            self.activeClient = nil
        }
        return true
    }

    /// Forgets another saved account (not the current one); removes it from the store before ending its password
    /// session on its gateway so a concurrent switch can never promote it while logout is in flight.
    func remove(_ account: GatewayAccount) async throws {
        guard account.id != store.current?.id else { throw GatewayFailure.accountCurrent }
        guard let stored = store.stored(account) else { throw GatewayFailure.accountMissing }
        try store.remove(account)
        await NousRenewals.shared.forgetUnsaved(stored.key)
        if account.kind == .password, let cookies = stored.cookies, !cookies.isEmpty {
            let transport = HTTPTransport(headers: stored.accessHeaders)
            transport.installCookies(cookies)
            _ = await withSignOutBudget { await SignInFlows.logout(base: account.baseURL, transport: transport) }
            transport.invalidate()
        }
    }

    #if DEBUG && (targetEnvironment(simulator) || targetEnvironment(macCatalyst))
    /// Simulator (and [mac] Debug Mac builds) only: sign in from `HQN_SIGNIN_URL` / `HQN_SIGNIN_USERNAME` /
    /// `HQN_SIGNIN_PASSWORD` in the process environment (pass them as SIMCTL_CHILD_HQN_SIGNIN_* to `simctl launch`, or
    /// to the Mac app's executable). Never arguments or files.
    func debugSignInFromEnvironment() async throws -> GatewayAccount? {
        let env = ProcessInfo.processInfo.environment
        // [openclaw] `HQN_SIGNIN_URL` + `HQN_SIGNIN_OPENCLAW_TOKEN`: an OpenClaw gateway (screenshots, the stand-in).
        if let url = env["HQN_SIGNIN_URL"], let token = env["HQN_SIGNIN_OPENCLAW_TOKEN"], !token.isEmpty {
            return try await signInWithOpenClaw(address: url, token: token, password: nil, label: env["HQN_SIGNIN_LABEL"])
        }
        guard let url = env["HQN_SIGNIN_URL"], let user = env["HQN_SIGNIN_USERNAME"], let password = env["HQN_SIGNIN_PASSWORD"] else { return nil }
        return try await signInWithPassword(address: url, username: user, password: password)
    }
    #endif
}

/// Sign-out cleanup waits at most 6 s (spec 01 §17); whatever is still in flight is abandoned.
nonisolated func withSignOutBudget<T: Sendable>(_ work: @escaping @Sendable () async -> T) async -> T? {
    await withChildTasks(of: T?.self) { group in
        group.addTask { await work() }
        group.addTask { try? await Task.sleep(for: .seconds(6)); return nil }
        let first = await group.next() ?? nil
        group.cancelAll()
        return first
    }
}
