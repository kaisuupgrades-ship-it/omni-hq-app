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
