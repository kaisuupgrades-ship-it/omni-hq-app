// [omni] Omni's two editions and the fork's own links. Omni is a modified version of Hermes HQ by Charles McDowell
// (GPL-3.0), modified by AI Enterprise Solutions LLC (NOTICE).
//
// [omni-role] One app, two editions chosen at run time by who signed in (owner 2026-12-11): the Omni website answers
// each Sign in with Omni with the login's role (`OmniAppRole`: `staff` for Omni's team, else `client`). The client
// edition is the default (also before any Omni sign-in). It leaves out the host-admin tools: the Terminal, restarting
// or updating the agent, Diagnostics and debug logs, the agent's configuration pages, and the fallback ways to connect
// (an address, SSH, the setup guides). OpenClaw is gone from both editions. These only choose screens; the website and
// each agent still check their own authority on every call.

import Foundation

nonisolated enum OmniEdition {
    /// The role the last Sign in with Omni answered.
    static var role: OmniAppRole { OmniAppRole.current }
    /// Omni staff: every tool on show.
    static var isAdmin: Bool { role == .staff }
    /// Everyone else (and a phone that hasn't signed in with Omni yet).
    static var isClient: Bool { !isAdmin }

    /// The Terminal page, Bot Info's Terminal row and "Run in Terminal" fix actions.
    static var allowsTerminal: Bool { isAdmin }
    /// Status & Maintenance's Restart Gateway and Update Agent.
    static var allowsGatewayMaintenance: Bool { isAdmin }
    /// About › Troubleshooting (Diagnostics, logs sent to the agent, Detailed Logging) and the debug pages.
    static var allowsDiagnostics: Bool { isAdmin }
    /// The agent's own configuration pages beyond its model and chat behavior (workspace, safety, browser, memory,
    /// advanced) and its raw API-key provider pages.
    static var allowsAgentConfig: Bool { isAdmin }
    /// Settings › Other Ways to Connect, the welcome's long press and the sign-in form's Other Ways to Connect: an
    /// address, SSH, a gateway's own login, the setup guides. Kept for staff so a broken website can't lock them out.
    static var allowsOtherWaysToConnect: Bool { isAdmin }
    /// Model providers by pasted API key (Settings › Providers' full page, Add Provider). Clients sign in to a provider
    /// with its own login instead (`ProviderSignIn`).
    static var allowsProviderAPIKeys: Bool { isAdmin }
    /// OpenClaw gateways: not in Omni, for anyone (owner 2026-12-11). Nothing can add one or switch the form to it.
    static let allowsOpenClaw = false
    /// [omni-role] Nous features are not part of Omni for anyone (owner 2026-12-11), clients or staff; the flags stay
    /// so the brand sweep's gates keep one switch each.
    /// Add Gateway's and the gateway menu's "Nous Portal…" (an agent Nous hosts and bills): Omni runs its clients' agents.
    static let allowsNousCloud = false
    /// Nous account services: Connectors' managed apps through a Nous account and Settings › Billing (the gateway's Nous
    /// Portal plan). Omni connects its clients' apps and bills them itself.
    static let allowsNousServices = false
    /// Sign in with Nous (a gateway's Nous Portal login, and "Use Another Account" for it). Sign in with Omni and saved
    /// Omni sessions are separate (OmniSignIn) and unaffected.
    static let allowsNousSignIn = false
    /// Bot Info › Browser's "Hosted Browser" (the cloud browser a Nous Portal agent comes with).
    static let allowsNousBrowser = false
    /// Browser Use Cloud. Jon 2026-12-11: every Omni agent has its own computer, and its browser is Chrome there.
    static let allowsCloudBrowser = false
    /// The Marketplace's official-skills shelf and its links to Nous's developer guide and Marketplace website. (The
    /// skills and plugin store itself stays for everyone, owner 2026-12-11.)
    static let allowsNousMarketplace = false
    /// Every Nous entry point, for the tests: all off.
    static var nousEntryPoints: [String: Bool] {
        ["cloud": allowsNousCloud, "services": allowsNousServices, "signIn": allowsNousSignIn, "browser": allowsNousBrowser, "cloudBrowser": allowsCloudBrowser,
         "marketplace": allowsNousMarketplace]
    }

    /// The agent configuration sections a client sees (Settings › Omni Agent): its model and how chats behave.
    static let clientConfigSections: Set<String> = ["model", "chat", "voice"]
    static func showsConfigSection(_ id: String) -> Bool { allowsAgentConfig || clientConfigSections.contains(id) }

    /// More pages only staff see.
    static let adminMorePages: Set<String> = ["terminal"]
    static func showsMorePage(_ id: String) -> Bool { isAdmin || !adminMorePages.contains(id) }

    static var editionName: String { isClient ? "Client Edition" : "Staff Edition" }
}

/// Omni's public links: the app's support page and its own privacy policy (also App Store Connect's two URLs).
nonisolated enum OmniLinks {
    static let website = URL(string: "https://www.omniaiagency.co")!
    static let support = URL(string: "https://www.omniaiagency.co/support")!
    static let privacy = URL(string: "https://www.omniaiagency.co/privacy/omni-app")!
    /// The complete corresponding source of this app (GPL-3.0 §6).
    static let source = URL(string: "https://github.com/kaisuupgrades-ship-it/omni-hq-app")!
    /// The project Omni is based on.
    static let upstream = URL(string: "https://github.com/mrcharlesiv/hermes-hq-app")!

    static let notice = "Omni is based on Hermes HQ by Charles McDowell, modified by AI Enterprise Solutions LLC, licensed under the GNU General Public License v3.0. Omni is not affiliated with or endorsed by the Hermes HQ project or Nous Research."
}
