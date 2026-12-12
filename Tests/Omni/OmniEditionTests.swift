// [omni] Omni's fork-specific guarantees: the identity is Omni's, and the client edition (OMNI_CLIENT_EDITION, the
// default build) leaves out the Terminal and the gateway restart / Update Hermes actions.

import Foundation
import Testing
@testable import HermesHQNative

@MainActor struct OmniEditionTests {
    @Test func editionFlagMatchesTheBuild() {
        #if OMNI_CLIENT_EDITION
        #expect(OmniEdition.isClient)
        #expect(!OmniEdition.allowsTerminal)
        #expect(!OmniEdition.allowsGatewayMaintenance)
        #expect(!TerminalHooks.canOpen)
        #expect(TerminalHooks.page(presented: false) == nil)
        MorePages.installTerminal()
        #expect(MorePages.factories["terminal"] == nil, "no More › Terminal row in the client edition")
        #else
        #expect(!OmniEdition.isClient)
        #expect(OmniEdition.allowsTerminal && OmniEdition.allowsGatewayMaintenance)
        #endif
    }

    /// [omni] Jon 2026-12-11: the client edition has no Nous features at all: no Sign in with Nous, no Nous Portal
    /// hosting (its panel, provisioning, Manage on Nous Portal, its Desktop), no managed apps through a Nous account or
    /// Nous billing, no hosted cloud browser, no official-skills shelf or links to Nous's Marketplace website.
    @Test func clientEditionHasNoNousEntryPoints() throws {
        let status = try JSONValue.parseFast(Data(#"{"auth_required":true,"auth_providers":["nous","basic"],"auth_flows":["native_pkce"]}"#.utf8))
        let hosted = URL(string: "https://research-bot-3f2a.agents.nousresearch.com")
        #expect(NousGatewayProtocol.offersNous(status: status), "the fixture does offer Nous")
        #if OMNI_CLIENT_EDITION
        #expect(OmniEdition.nousEntryPoints.values.allSatisfy { !$0 }, "\(OmniEdition.nousEntryPoints)")
        #expect(!SignInFlows.offersNousSignIn(status: status), "a gateway's Nous sign-in isn't offered")
        #expect(!CloudGatewayFlow.isCloud(hosted), "no Nous Portal agent page, panel, provisioning or Desktop")
        #expect(!OfflineCopy.nousHosted(hosted))
        // Settings search can't open what the edition hasn't got.
        let pages = SettingsSearch.rootPages.map(\.id)
        #expect(!pages.contains("page:browser-use-cloud") && !pages.contains("page:billing"), "\(pages)")
        #else
        #expect(OmniEdition.nousEntryPoints.values.allSatisfy { $0 })
        #expect(SignInFlows.offersNousSignIn(status: status) && CloudGatewayFlow.isCloud(hosted))
        #endif
    }

    @Test func identityIsOmnis() {
        #expect(AppIdentity.native.bundleId == "co.omniaiagency.hq")
        #expect(AppIdentity.original.bundleId == "co.omniaiagency.hq")
        #expect(AppIdentity.original.appGroup == "group.co.omniaiagency.hq")
        #expect(AppIdentity.pushTopic == "co.omniaiagency.hq")
        #expect(AppIdentity.current.displayName == "Omni")
        #expect(!AppIdentity.current.bundleId.hasPrefix("com.charlesmcdowell"))
    }

    @Test func gplNoticeAndLinks() {
        #expect(OmniLinks.notice.contains("based on Hermes HQ by Charles McDowell"))
        #expect(OmniLinks.notice.contains("AI Enterprise Solutions LLC"))
        #expect(OmniLinks.source.absoluteString == "https://github.com/kaisuupgrades-ship-it/omni-hq-app")
        #expect(OmniLinks.support.host() == "www.omniaiagency.co" && OmniLinks.privacy.host() == "www.omniaiagency.co")
        #expect(!WhatsNewGate.supportsReviewScreen(isMac: false), "no review screen until Omni has its own App Store record")
    }
}
