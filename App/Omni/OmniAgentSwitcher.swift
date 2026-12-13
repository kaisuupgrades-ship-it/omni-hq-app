// [omni-staff] Omni staff's agent switcher: every client's agent, grouped by client, searchable, a status dot each.
// Picking one swaps the connection: an agent already on this phone is switched to as the gateway menu does; another
// is opened with the kept Omni sign-in (HermesKit/Net/OmniStaffAgents.swift) and added as Add Gateway does. Clients
// never see it: their Omni sign-in lists only their own agents, and the entry points ask `OmniAgentSwitcher.isAvailable`.

import SwiftUI
import UIKit

@MainActor enum OmniAgentSwitcher {
    static let title = "All Agents"
    static let menuTitle = "All Agents…"

    /// Staff only (the website's role for this login); a client's app never offers it.
    static var isAvailable: Bool { OmniEdition.isAdmin }

    static func present(from presenter: UIViewController?, services: any AppServices) {
        guard isAvailable, let host = FailureAlert.topmost(presenter) else { return }
        let model = OmniAgentSwitcherModel(services: services)
        let controller = OmniAgentSwitcherController(model: model)
        let nav = UINavigationController(rootViewController: controller)
        SheetStyle.apply(nav, from: host)
        nav.sheetPresentationController?.detents = [.large()]
        host.present(nav, animated: true)
    }
}

@MainActor @Observable
final class OmniAgentSwitcherModel {
    enum Phase: Equatable { case loading, ready, signIn, failed(String) }

    var phase: Phase = .loading
    var agents: [OmniProtocol.Agent] = []
    var query = ""
    /// The agent being opened (its slug), for the row's spinner.
    var working: String?
    var failure: String?

    @ObservationIgnored let services: any AppServices
    @ObservationIgnored weak var presenter: UIViewController?
    @ObservationIgnored let session: OmniStaffSession

    init(services: any AppServices, session: OmniStaffSession? = nil) {
        self.services = services
        self.session = session ?? .shared
        agents = self.session.agents
        if !agents.isEmpty { phase = .ready }
    }

    var sections: [OmniAgentDirectory.Section] { OmniAgentDirectory.sections(agents, query: query) }

    private var gatewayRows: [GatewayAccountRow] { (services as? SettingsServices)?.gateways.accounts ?? [] }

    /// The agent this phone is on now.
    func isCurrent(_ agent: OmniProtocol.Agent) -> Bool {
        services.account?.baseURL.host?.lowercased() == agent.host
    }

    /// The saved gateway (with a session) for this agent, if it is on this phone already.
    func saved(_ agent: OmniProtocol.Agent) -> GatewayAccountRow? {
        gatewayRows.first { $0.hasSession && $0.account.baseURL.host?.lowercased() == agent.host }
    }

    func subtitle(_ agent: OmniProtocol.Agent) -> String {
        [OmniAgentDirectory.statusWord(agent.status), isCurrent(agent) ? "In Use" : saved(agent) != nil ? "On This iPhone" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    func load() async {
        guard session.hasKeptSignIn else { phase = .signIn; return }
        do {
            agents = try await session.refreshList()
            phase = .ready
            failure = nil
            await dropUnlisted()
        } catch OmniProtocol.Failure.refused(let why) {
            phase = why == "not_staff" ? .failed("This Omni account no longer has staff access.") : .signIn
        } catch {
            let reason = (error as? URLError) != nil ? "Check your internet connection and try again." : "Omni couldn’t be reached. Try again in a moment."
            if agents.isEmpty { phase = .failed(reason) } else { failure = reason }
        }
    }

    /// Saved Omni agents this login is no longer listed (e.g. the App Store reviewer's demo agent) leave the phone. When
    /// the one in use is among them, the login's own agent (else the first listed) is opened instead, then it goes too.
    private func dropUnlisted() async {
        guard let app = services as? AppModel, !agents.isEmpty else { return }
        guard await app.signIn.dropUnlistedOmniAgents(listed: agents) else { return }
        guard let target = agents.first(where: \.own) ?? agents.first else { return }
        await open(target, dismiss: false)
        await app.signIn.dropUnlistedOmniAgents(listed: agents)
    }

    /// Staff who signed in before the switcher existed (or whose kept sign-in ended): Sign in with Omni once more.
    func signIn() async {
        guard working == nil, let app = services as? AppModel, let settings = services as? SettingsServices else { return }
        working = "sign-in"
        defer { working = nil }
        do {
            let account = try await app.signIn.signInWithOmni(anchor: presenter?.view.window)
            settings.adoptSignedInAccount(account)
            await load()
        } catch {
            let failure = GatewayFailure.from(error)
            if !failure.message.isEmpty { self.failure = failure.message }
        }
    }

    func pick(_ agent: OmniProtocol.Agent) {
        guard working == nil, !isCurrent(agent), let presenter else { return }
        GatewaySwitchGuard.confirm(switchingTo: agent.name, from: presenter) { [weak self] in
            Task { await self?.open(agent) }
        }
    }

    private func open(_ agent: OmniProtocol.Agent, dismiss: Bool = true) async {
        guard working == nil, let settings = services as? SettingsServices else { return }
        working = agent.slug
        failure = nil
        defer { working = nil }
        do {
            if let row = saved(agent) {
                try await settings.gateways.switchTo(row.id)
            } else {
                guard let app = services as? AppModel else { return }
                let account = try await app.signIn.connectOmniAgent(agent, session: session)
                settings.adoptSignedInAccount(account)
            }
            AppLog.note("settings", "omni staff: switched agents")
            if dismiss { presenter?.dismiss(animated: true) }
        } catch {
            let message = GatewayFailure.from(error).message
            failure = "Couldn’t open \(agent.name). " + (message.isEmpty ? "Try again." : message)
            if !session.hasKeptSignIn { phase = .signIn }
        }
    }
}

final class OmniAgentSwitcherController: UIHostingController<HQScaledRoot<OmniAgentSwitcherView>> {
    let model: OmniAgentSwitcherModel

    init(model: OmniAgentSwitcherModel) {
        self.model = model
        super.init(rootView: HQScaledRoot(OmniAgentSwitcherView(model: model)))
        title = OmniAgentSwitcher.title
        model.presenter = self
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = HQPalette.groupedPage
        let done = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        done.accessibilityIdentifier = "omni-agents.done"
        navigationItem.rightBarButtonItem = done
        Task { await model.load() }
    }
}

struct OmniAgentSwitcherView: View {
    @Bindable var model: OmniAgentSwitcherModel

    var body: some View {
        Group {
            switch model.phase {
            case .loading:
                VStack(spacing: dp(12)) { ProgressView(); Text("Loading…").foregroundStyle(Color.hqLabel2) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .signIn:
                signIn
            case .failed(let reason):
                MoreErrorState(title: "Couldn’t Load Agents", reason: reason) { Task { await model.load() } }
            case .ready:
                list
            }
        }
        .background(Color.hqGroupedPage)
    }

    private var signIn: some View {
        VStack(spacing: dp(16)) {
            Image(systemName: "person.2.circle").font(Font.hq(.largeTitle)).foregroundStyle(Color.hqLabel2).accessibilityHidden(true)
            Text("Sign in with Omni once more to see every client’s agent here.")
                .multilineTextAlignment(.center).foregroundStyle(Color.hqLabel2)
            if let failure = model.failure { Text(failure).font(Font.hq(.footnote)).foregroundStyle(Color.red).multilineTextAlignment(.center) }
            Button {
                Task { await model.signIn() }
            } label: {
                if model.working == "sign-in" { ProgressView() } else { Text("Sign In with Omni").font(Font.hq(.body, weight: .semibold)) }
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.working != nil)
            .accessibilityIdentifier("omni-agents.sign-in")
        }
        .padding(dp(24))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        List {
            if let failure = model.failure {
                Section { Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(Color.red) }
            }
            let sections = model.sections
            if sections.isEmpty {
                Section {
                    Text(model.query.trimmingCharacters(in: .whitespaces).isEmpty ? "No agents yet." : "No agents match “\(model.query)”.")
                        .foregroundStyle(Color.hqLabel2)
                }
            }
            ForEach(sections) { section in
                Section {
                    ForEach(section.agents, id: \.slug) { agent in row(agent) }
                } header: { HQSectionLabel { Text(section.title) } }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $model.query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search clients and agents")
        .refreshable { await model.load() }
        .accessibilityIdentifier("omni-agents.list")
    }

    private func row(_ agent: OmniProtocol.Agent) -> some View {
        Button { model.pick(agent) } label: {
            HStack(spacing: dp(12)) {
                Circle().fill(dotColor(agent.status)).frame(width: dp(10), height: dp(10)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: dp(2)) {
                    Text(agent.name).font(Font.hq(.body, weight: .semibold)).foregroundStyle(Color.hqLabel)
                    Text(model.subtitle(agent)).font(Font.hq(.footnote)).foregroundStyle(Color.hqLabel2)
                }
                Spacer()
                if model.working == agent.slug {
                    ProgressView()
                } else if model.isCurrent(agent) {
                    Image(systemName: "checkmark").font(Font.hq(.body, weight: .semibold)).foregroundStyle(Color.hqTint).accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.working != nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(model.isCurrent(agent) ? [.isSelected] : [])
        .accessibilityIdentifier("omni-agents.row.\(agent.slug)")
    }

    private func dotColor(_ status: OmniProtocol.AgentStatus) -> Color {
        switch status {
        case .online: .green
        case .offline: Color.hqLabel2
        case .unknown: .orange
        }
    }
}
