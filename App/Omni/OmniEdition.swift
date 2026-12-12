// [omni] Omni's build editions and the fork's own links. Omni is a modified version of Hermes HQ by Charles McDowell
// (GPL-3.0), modified by AI Enterprise Solutions LLC (NOTICE).
//
// `OMNI_CLIENT_EDITION` is set by project.yml (OMNI_EDITION = client, the default): the build Omni gives its clients.
// It hides the Terminal and the gateway restart / Update Hermes actions on Status & Maintenance, so a client can't run
// shell commands on, restart or update the Hermes computer Omni manages. `xcodebuild ... OMNI_EDITION=full` builds the
// operator edition with everything on.

import Foundation

nonisolated enum OmniEdition {
    #if OMNI_CLIENT_EDITION
    static let isClient = true
    #else
    static let isClient = false
    #endif

    /// The Terminal page, Bot Info's Terminal row and "Run in Terminal" fix actions.
    static var allowsTerminal: Bool { !isClient }
    /// Status & Maintenance's Restart Gateway and Update Hermes.
    static var allowsGatewayMaintenance: Bool { !isClient }
    /// Add Gateway's and the gateway menu's "Nous Portal…" (an agent Nous hosts and bills): Omni runs its clients'
    /// agents, so the client edition doesn't offer another company's hosting. A gateway Nous already hosts keeps its page.
    static var allowsNousCloud: Bool { !isClient }
    /// Nous account services: Connectors' managed apps (Gmail, Slack… through a Nous account) and Settings › Billing (the
    /// gateway's Nous Portal plan). Omni connects its clients' apps and bills them itself, so the client edition hides both.
    static var allowsNousServices: Bool { !isClient }
    /// Sign in with Nous (a gateway's Nous Portal login, and "Use Another Account" for it): the client edition signs in
    /// with Omni, or a gateway's own login page, or a password. Sign in with Omni and saved Omni sessions are separate
    /// (OmniSignIn) and unaffected.
    static var allowsNousSignIn: Bool { !isClient }
    /// Bot Info › Browser's "Hosted Browser" (the cloud browser a Nous Portal agent comes with): bots use their own
    /// browser or Browser Use Cloud.
    static var allowsNousBrowser: Bool { !isClient }
    /// Browser Use Cloud (a third-party cloud browser on the client's own Browser Use account). Jon 2026-12-11: every
    /// Omni agent has its own computer, and its browser is Chrome there, the one and only browser in the client edition
    /// (watched and taken over through the browser add-on like any local Chrome).
    static var allowsCloudBrowser: Bool { !isClient }
    /// The Marketplace's official-skills shelf and its links to Nous's developer guide and Marketplace website.
    static var allowsNousMarketplace: Bool { !isClient }
    /// Every Nous entry point, for the tests: all off in the client edition.
    static var nousEntryPoints: [String: Bool] {
        ["cloud": allowsNousCloud, "services": allowsNousServices, "signIn": allowsNousSignIn, "browser": allowsNousBrowser, "cloudBrowser": allowsCloudBrowser,
         "marketplace": allowsNousMarketplace]
    }

    static var editionName: String { isClient ? "Client Edition" : "Full Edition" }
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
