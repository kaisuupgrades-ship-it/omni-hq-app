// [omni-connect] Connect Apps in Omni's client edition: the agent's apps through Sign in with Omni, as the Omni
// website's Integrations page shows them (HermesKit/Net/OmniConnections.swift). No Composio key on this iPhone, ever:
// the agent's own computer makes each provider sign-in with its workspace's project.

import SwiftUI
import UIKit

/// Which Connect Apps this build shows: Omni's, for clients and staff alike ([omni-role] owner 2026-12-11: Connect Apps
/// is through the Omni website for everyone). The key-based Composio page stays in the code, unreachable.
nonisolated enum OmniConnectApps {
    static var isOn: Bool { true }
    static let title = "Connect Apps"
}

@MainActor @Observable
final class OmniConnectModel {
    enum Phase: Equatable { case loading, ready, signIn, failed(String) }

    var phase: Phase = .loading
    var list: OmniConnections.List?
    var query = ""
    var results: [OmniConnections.CatalogApp] = []
    var searching = false
    var searchFailure: String?
    var profileId: String?
    /// The app being connected (its catalog id) and what the flow is doing, for the row's spinner.
    var working: String?
    var step: String?
    var notice: String?
    var failure: String?

    @ObservationIgnored let client: OmniConnectionsClient
    @ObservationIgnored weak var presenter: UIViewController?
    /// [omni-perf] This agent's last list, kept for the session so the page opens on it at once and refreshes behind.
    @ObservationIgnored let cacheKey: String?
    static var lastLists: [String: OmniConnections.List] = [:]
    /// [omni-connectors] Staff: the agent's raw tool servers (MCP), apart from the apps.
    @ObservationIgnored var openAdvanced: (() -> Void)?
    @ObservationIgnored private var authSession: NSObject?
    @ObservationIgnored private var provider: WebAuthAnchorProvider?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    /// Tests: stands in for the system sign-in sheet.
    static var driver: ((URL) async -> URL?)?

    init(client: OmniConnectionsClient, cacheKey: String? = nil) {
        self.client = client
        self.cacheKey = cacheKey
        if let cacheKey, let cached = Self.lastLists[cacheKey] {
            list = cached
            profileId = cached.agents.first { $0.catalogToken != nil }?.id
            phase = .ready
        }
    }

    var profiles: [OmniConnections.Profile] { list?.agents ?? [] }
    var profile: OmniConnections.Profile? { profiles.first { $0.id == profileId } ?? profiles.first { $0.catalogToken != nil } }
    var canManage: Bool { list?.canManage == true }

    func load() async {
        if list == nil { phase = .loading }
        do {
            let fresh = try await client.list()
            list = fresh
            failure = nil
            if let cacheKey { Self.lastLists[cacheKey] = fresh }
            if profileId == nil || !fresh.agents.contains(where: { $0.id == profileId }) {
                profileId = fresh.agents.first { $0.catalogToken != nil }?.id
            }
            phase = .ready
            if results.isEmpty { await search() }
        } catch OmniConnections.Failure.signIn {
            phase = .signIn
        } catch {
            if list == nil { phase = .failed(Self.message(error)) } else { failure = Self.message(error) }
        }
    }

    func queryChanged() {
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await self?.search()
        }
    }

    func search() async {
        guard let token = profile?.catalogToken else { results = []; return }
        searching = true
        defer { searching = false }
        do {
            results = try await client.catalog(agentToken: token, search: query).items
            searchFailure = nil
        } catch {
            results = []
            searchFailure = Self.message(error)
        }
    }

    /// Connect: the website starts it with the portal's own request, the agent's computer makes the sign-in link,
    /// the system sheet opens it once, and the website hands back to omni://connect/callback.
    func connect(_ app: OmniConnections.CatalogApp, window: UIWindow?) async {
        guard working == nil, let token = app.assignmentToken else { return }
        working = app.id; step = "Getting Ready…"; failure = nil; notice = nil
        defer { working = nil; step = nil }
        do {
            let started = try await client.connect(assignmentToken: token)
            if started.requested {
                notice = "Asked your workspace admin to connect \(app.name)."
                return
            }
            guard let signIn = started.signInToken else { failure = "\(app.name) couldn’t be started. Try again."; return }
            // The agent's computer makes the sign-in link (usually within a few seconds).
            var progress = try await client.progress(signInToken: signIn)
            let linkDeadline = Date().addingTimeInterval(90)
            while OmniConnections.stage(progress) == .waitingForLink, Date() < linkDeadline {
                try await Task.sleep(for: .seconds(1.5))
                progress = try await client.progress(signInToken: signIn)
            }
            guard let url = OmniConnections.signInURL(progress.signInUrl), OmniConnections.stage(progress) == .signIn else {
                failure = OmniConnections.stage(progress) == .waitingForLink
                    ? "Your agent hasn’t picked this up yet. It finishes when its computer is online; check back in a few minutes."
                    : "\(app.name) couldn’t be connected. Try again."
                await load(); return
            }
            step = "Signing In…"
            let returned = await open(url, window: window)
            step = "Checking…"
            let deadline = Date().addingTimeInterval(OmniConnections.returned(returned) == true ? 45 : 8)
            while true {
                progress = try await client.progress(signInToken: signIn)
                switch OmniConnections.stage(progress) {
                case .connected, .finishing:
                    Haptics.play(.success)
                    notice = "\(app.name) is connected. Your agent can use it in a minute or two."
                    await load(); return
                case .failed:
                    failure = "\(app.name) didn’t finish signing in. Try again."
                    await load(); return
                case .gone:
                    await load(); return
                case .waitingForLink, .signIn:
                    if Date() >= deadline {
                        if returned == nil { notice = "Not finished. Tap \(app.name) again to sign in." }
                        else { notice = "Still finishing \(app.name). It shows here as soon as your agent confirms it." }
                        await load(); return
                    }
                }
                try await Task.sleep(for: .seconds(1.5))
            }
        } catch is CancellationError {
        } catch {
            failure = Self.message(error)
        }
    }

    /// Finish a sign-in the list shows as waiting (owners and admins: the website gives the link).
    func finish(_ connection: OmniConnections.Connection, window: UIWindow?) async {
        guard working == nil, let url = OmniConnections.signInURL(connection.signInUrl) else { return }
        working = connection.id; step = "Signing In…"
        defer { working = nil; step = nil }
        _ = await open(url, window: window)
        try? await Task.sleep(for: .seconds(2))
        await load()
    }

    func disconnect(_ connection: OmniConnections.Connection) async {
        guard let token = connection.actionToken, connection.canDisconnect else { return }
        working = connection.id
        defer { working = nil }
        do {
            try await client.disconnect(actionToken: token)
            notice = "Disconnecting \(connection.app)…"
            await load()
        } catch { failure = Self.message(error) }
    }

    func cancel() {
        if let authSession { WebAuthRuntime.cancel(authSession) }
        authSession = nil
        searchTask?.cancel()
    }

    static func message(_ error: Error) -> String {
        switch error as? OmniConnections.Failure {
        case .signIn?: "Sign in with Omni again to manage this agent’s apps."
        case .refused(let text)?: text
        case .unavailable?: "Omni couldn’t be reached. Try again in a moment."
        case nil: (error as? URLError) != nil ? "Check your internet connection and try again." : "Something went wrong. Try again."
        }
    }

    /// The system sign-in sheet (never a web view): the website's return URL, or nil when the person closed it.
    private func open(_ url: URL, window: UIWindow?) async -> URL? {
        if let driver = Self.driver { return await driver(url) }
        return await withCheckedContinuation { (continuation: CheckedContinuation<URL?, Never>) in
            let once = Once(continuation)
            let handler: @convention(block) @Sendable (NSURL?, NSError?) -> Void = { url, _ in
                let value = url as URL?
                Task { @MainActor in once.resume(value) }
            }
            guard let session = WebAuthRuntime.makeSession(url: url, customScheme: OmniConnections.callbackScheme, handler: handler) else {
                once.resume(nil); return
            }
            let provider = WebAuthAnchorProvider(anchor: window)
            self.provider = provider
            session.setValue(provider, forKey: "presentationContextProvider")
            session.setValue(false, forKey: "prefersEphemeralWebBrowserSession")
            authSession = session
            if !WebAuthRuntime.start(session) { once.resume(nil) }
        }
    }

    @MainActor private final class Once {
        private var continuation: CheckedContinuation<URL?, Never>?
        init(_ continuation: CheckedContinuation<URL?, Never>) { self.continuation = continuation }
        func resume(_ value: URL?) { continuation?.resume(returning: value); continuation = nil }
    }
}

// MARK: - Screen

@MainActor enum OmniConnectAppsScreens {
    /// The bearer is the current agent's own Omni token, read fresh (and renewed when due) for every call.
    static func makeRoot(services: any AppServices, title: String = OmniConnectApps.title) -> UIViewController {
        let app = services as? AppModel
        let client = OmniConnectionsClient { @MainActor [weak app] in
            guard let live = app?.client as? LiveGatewayClient else { throw OmniConnections.Failure.signIn }
            return try await live.omniBearer()
        }
        let model = OmniConnectModel(client: client, cacheKey: services.account?.id)
        let controller = OmniConnectAppsController(model: model)
        controller.title = title
        if OmniEdition.isAdmin {   // [omni-connectors] raw MCP servers: staff only, under Advanced
            model.openAdvanced = { [weak controller] in
                let page = CapabilitiesViewController(services: services, profile: nil, tab: .connectors)
                page.title = "Tool Servers"
                controller?.navigationController?.pushViewController(page, animated: true)
            }
        }
        return controller
    }
}

final class OmniConnectAppsController: UIHostingController<HQScaledRoot<OmniConnectAppsView>> {
    let model: OmniConnectModel

    init(model: OmniConnectModel) {
        self.model = model
        super.init(rootView: HQScaledRoot(OmniConnectAppsView(model: model)))
        title = OmniConnectApps.title
        navigationItem.largeTitleDisplayMode = .never
        model.presenter = self
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = HQPalette.groupedPage
        Task { await model.load() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if model.phase == .ready { Task { await model.load() } }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent { model.cancel() }
    }
}

struct OmniConnectAppsView: View {
    @Bindable var model: OmniConnectModel

    var body: some View {
        Group {
            switch model.phase {
            case .loading:
                VStack(spacing: dp(12)) { ProgressView(); Text("Loading…").foregroundStyle(Color.hqLabel2) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .signIn:
                MoreErrorState(title: "Sign In with Omni", reason: OmniConnectModel.message(OmniConnections.Failure.signIn)) {
                    Task { await model.load() }
                }
            case .failed(let reason):
                MoreErrorState(title: "Couldn’t Load Your Apps", reason: reason) { Task { await model.load() } }
            case .ready:
                list
            }
        }
        .background(Color.hqGroupedPage)
    }

    private var window: UIWindow? { model.presenter?.view.window }

    private var list: some View {
        List {
            if let notice = model.notice {
                Section { Label(notice, systemImage: "checkmark.circle").foregroundStyle(Color.hqLabel) }
            }
            if let failure = model.failure {
                Section { Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(Color.red) }
            }
            connectedSection
            addSection
            if let openAdvanced = model.openAdvanced {
                Section {
                    Button(action: openAdvanced) {
                        HStack {
                            Label("Tool Servers (MCP)", systemImage: "server.rack").foregroundStyle(Color.hqLabel)
                            Spacer()
                            Image(systemName: "chevron.right").font(Font.hq(.footnote, weight: .semibold)).foregroundStyle(Color.hqLabel2)
                        }
                    }
                    .accessibilityIdentifier("omni-connect.advanced")
                } header: { HQSectionLabel { Text("Advanced") } } footer: { HQSectionFooter {
                    Text("Omni staff: the agent’s raw tool servers, including the one that serves the apps above.")
                } }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await model.load() }
        .accessibilityIdentifier("omni-connect.list")
    }

    @ViewBuilder private var connectedSection: some View {
        let connections = model.list?.connections.filter { $0.status != "disconnected" } ?? []
        let reported = model.list?.reported ?? []
        Section {
            if connections.isEmpty && reported.isEmpty {
                Text(model.list?.coverage == "unavailable"
                     ? "Your agent hasn’t reported its apps recently. They show here once its computer checks in."
                     : "No apps yet. Add one below.")
                    .foregroundStyle(Color.hqLabel2)
            }
            ForEach(connections) { connection in
                OmniConnectionRow(connection: connection, busy: model.working == connection.id, profiles: model.profiles.count)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if connection.signInUrl != nil { Task { await model.finish(connection, window: window) } }
                    }
                    .swipeActions {
                        if connection.canDisconnect {
                            Button("Disconnect", role: .destructive) { confirmDisconnect(connection) }
                        }
                    }
                    .contextMenu {
                        if connection.canDisconnect {
                            Button("Disconnect", systemImage: "minus.circle", role: .destructive) { confirmDisconnect(connection) }
                        }
                    }
            }
            ForEach(Array(reported.enumerated()), id: \.offset) { _, app in
                HStack(spacing: dp(12)) {
                    OmniLogo(url: OmniConnections.logoURL(app.logoUrl), name: app.app)
                    VStack(alignment: .leading, spacing: dp(2)) {
                        Text(app.app).font(Font.hq(.body, weight: .semibold))
                        Text([app.account, "Set up on \(app.agentName)"].compactMap { $0 }.joined(separator: " · "))
                            .font(Font.hq(.footnote)).foregroundStyle(Color.hqLabel2)
                    }
                    Spacer()
                    Text(app.verified ? "Connected" : "Reported").font(Font.hq(.footnote)).foregroundStyle(Color.hqLabel2)
                }
            }
        } header: { HQSectionLabel { Text(model.list.map { "\($0.agent.name)’s Apps" } ?? "Your Apps") } }
    }

    @ViewBuilder private var addSection: some View {
        Section {
            if model.profiles.count > 1 {
                Picker("Agent", selection: Binding(get: { model.profile?.id ?? "" }, set: { model.profileId = $0; Task { await model.search() } })) {
                    ForEach(model.profiles.filter { $0.catalogToken != nil }) { Text($0.name).tag($0.id) }
                }
            }
            if model.profile?.catalogToken == nil {
                Text("Your agent’s computer needs to be online to add apps. Try again in a few minutes.").foregroundStyle(Color.hqLabel2)
            } else {
                TextField("Search apps", text: $model.query)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onChange(of: model.query) { model.queryChanged() }
                    .accessibilityIdentifier("omni-connect.search")
                if model.searching && model.results.isEmpty { ProgressView() }
                if let failure = model.searchFailure { Text(failure).foregroundStyle(Color.hqLabel2) }
                ForEach(model.results) { app in
                    Button { Task { await model.connect(app, window: window) } } label: {
                        HStack(spacing: dp(12)) {
                            OmniLogo(url: OmniConnections.logoURL(app.logoUrl), name: app.name)
                            VStack(alignment: .leading, spacing: dp(2)) {
                                Text(app.name).font(Font.hq(.body, weight: .semibold)).foregroundStyle(Color.hqLabel)
                                Text(app.description).font(Font.hq(.footnote)).foregroundStyle(Color.hqLabel2).lineLimit(2)
                            }
                            Spacer()
                            if model.working == app.id {
                                HStack(spacing: dp(6)) { ProgressView(); Text(model.step ?? "").font(Font.hq(.footnote)) }
                            } else if app.assignmentToken == nil {
                                Text(app.setupRequested ? "Requested" : "Not Available").font(Font.hq(.footnote)).foregroundStyle(Color.hqLabel2)
                            } else {
                                Text(model.canManage ? "Connect" : "Ask").font(Font.hq(.footnote, weight: .semibold)).foregroundStyle(Color.hqTint)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(app.assignmentToken == nil || model.working != nil)
                }
            }
        } header: { HQSectionLabel { Text("Add an App") } } footer: { HQSectionFooter {
            Text("You sign in to each app in a secure Omni sheet. Your agent uses the apps you connect here.")
        } }
    }

    private func confirmDisconnect(_ connection: OmniConnections.Connection) {
        guard let presenter = model.presenter else { return }
        TextPrompt.confirm(title: "Disconnect \(connection.app)?",
                           message: "Your agent stops using \(connection.account). You can connect it again later.",
                           action: "Disconnect", style: .actionSheet, from: presenter) {
            Task { await model.disconnect(connection) }
        }
    }
}

struct OmniConnectionRow: View {
    let connection: OmniConnections.Connection
    let busy: Bool
    let profiles: Int

    var body: some View {
        HStack(spacing: dp(12)) {
            OmniLogo(url: OmniConnections.logoURL(connection.logoUrl), name: connection.app)
            VStack(alignment: .leading, spacing: dp(2)) {
                Text(connection.app).font(Font.hq(.body, weight: .semibold)).foregroundStyle(Color.hqLabel)
                Text(profiles > 1 ? "\(connection.account) · \(connection.agentName)" : connection.account)
                    .font(Font.hq(.footnote)).foregroundStyle(Color.hqLabel2)
            }
            Spacer()
            if busy { ProgressView() } else {
                Text(OmniConnections.statusText(connection)).font(Font.hq(.footnote))
                    .foregroundStyle(connection.status == "connected" && connection.health != "stopped_working" ? Color.green : Color.hqLabel2)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct OmniLogo: View {
    let url: URL?
    let name: String
    var size: CGFloat = 34
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().padding(size * 0.12)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: size * 0.24))
            } else {
                Text(String(name.prefix(1)).uppercased()).font(Font.hqSystem(size: size * 0.5, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(Color.hqTint, in: RoundedRectangle(cornerRadius: size * 0.24))
            }
        }
        .frame(width: size, height: size)
        .task(id: url) { image = await OmniLogoStore.shared.image(url) }
    }
}

@MainActor final class OmniLogoStore {
    static let shared = OmniLogoStore()
    private let cache = NSCache<NSURL, UIImage>()
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.httpCookieStorage = nil
        return URLSession(configuration: config)
    }()

    func image(_ url: URL?) async -> UIImage? {
        guard let url else { return nil }
        if let hit = cache.object(forKey: url as NSURL) { return hit }
        guard let (data, response) = try? await session.data(from: url), let http = response as? HTTPURLResponse,
              http.statusCode == 200, data.count <= 256 * 1024, let image = await SVGLogo.decode(data) else { return nil }
        cache.setObject(image, forKey: url as NSURL)
        return image
    }
}
