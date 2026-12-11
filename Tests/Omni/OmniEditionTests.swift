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
