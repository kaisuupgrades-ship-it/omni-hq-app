// [omni] Omni's fork-specific guarantees: the identity is Omni's, and the edition follows the role the Omni website
// gives the signed-in login (OmniAppRole): a client sees no host-admin tools, no OpenClaw and no fallback ways to
// connect; staff see them. Each test sets its role for itself (`OmniAppRole.testing`), never the phone's saved one.

import Foundation
import Testing
@testable import HermesHQNative

@MainActor struct OmniEditionTests {
    private func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }

    private func asRole(_ role: OmniAppRole, _ body: () throws -> Void) rethrows {
        try OmniAppRole.$testing.withValue(role) { try body() }
    }

    private func entry(_ target: SettingsSearchEntry.Target) -> SettingsSearchEntry {
        SettingsSearchEntry(id: "test", label: "Test", context: "", target: target)
    }

    @Test func theWebsitesRoleDecidesTheEdition() {
        #expect(OmniAppRole.parse(json(["role": "staff", "agents": []])) == .staff)
        #expect(OmniAppRole.parse(json(["role": "client", "agents": []])) == .client)
        #expect(OmniAppRole.parse(json(["role": "STAFF"])) == .client, "exactly \"staff\", nothing looser")
        #expect(OmniAppRole.parse(json(["role": "admin"])) == .client)
        #expect(OmniAppRole.parse(json(["agents": []])) == .client, "an older website without the field: client")
        #expect(OmniAppRole.parse(Data("not json".utf8)) == .client)
        // The agent list still reads with the new field beside it.
        let agents = try? OmniProtocol.agents(status: 200, body: json(["role": "staff", "agents": [
            ["slug": "acme", "name": "Acme", "gateway_url": "https://acme.example.com"],
        ]])).get()
        #expect(agents?.map(\.slug) == ["acme"])
    }

    @Test func onlyAnExactStaffAnswerSavedMakesStaff() {
        let saved = UserDefaults.standard.string(forKey: OmniAppRole.defaultsKey)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: OmniAppRole.defaultsKey) }
            else { UserDefaults.standard.removeObject(forKey: OmniAppRole.defaultsKey) }
        }
        OmniAppRole.$testing.withValue(nil) {
            UserDefaults.standard.removeObject(forKey: OmniAppRole.defaultsKey)
            #expect(OmniAppRole.current == .client, "a phone that never signed in with Omni is a client")
            UserDefaults.standard.set("Staff", forKey: OmniAppRole.defaultsKey)
            #expect(OmniAppRole.current == .client)
            UserDefaults.standard.set("staff", forKey: OmniAppRole.defaultsKey)
            #expect(OmniAppRole.current == .staff)
        }
    }

    @Test func clientSeesNoAdminToolsNoOpenClawAndNoOtherWaysIn() {
        asRole(.client) {
            #expect(OmniEdition.isClient)
            #expect(!OmniEdition.allowsTerminal && !OmniEdition.allowsGatewayMaintenance)
            #expect(!OmniEdition.allowsDiagnostics && !OmniEdition.allowsAgentConfig)
            #expect(!OmniEdition.allowsOtherWaysToConnect && !OmniEdition.allowsProviderAPIKeys)
            #expect(!OmniEdition.allowsOpenClaw)
            // Terminal: the page, the open check and the More row.
            #expect(!TerminalHooks.canOpen)
            #expect(TerminalHooks.page(presented: false) == nil)
            #expect(!OmniEdition.showsMorePage("terminal"), "no More › Terminal row")
            #expect(OmniEdition.showsMorePage("command-center") && OmniEdition.showsMorePage("files"))
            // Agent configuration: model and chat behavior only.
            #expect(OmniEdition.showsConfigSection("model") && OmniEdition.showsConfigSection("chat"))
            for staffOnly in ["workspace", "safety", "browser", "memory", "advanced"] {
                #expect(!OmniEdition.showsConfigSection(staffOnly), "\(staffOnly) is staff-only")
            }
            #expect(ConfigCatalog.sections.contains { OmniEdition.showsConfigSection($0.id) }, "a client's Omni Agent section is never empty")
            // Settings search offers none of it.
            #expect(!SettingsRootModel.searchRowShown(entry(.root("diagnostics"))))
            #expect(!SettingsRootModel.searchRowShown(entry(.root("about:detailed-log"))))
            #expect(!SettingsRootModel.searchRowShown(entry(.page("advanced.terminal"))))
            #expect(!SettingsRootModel.searchRowShown(entry(.field(page: "safety.approvals", key: "approvals.mode"))))
            #expect(SettingsRootModel.searchRowShown(entry(.page("model.main"))))
            #expect(SettingsRootModel.searchRowShown(entry(.root("providers"))) && SettingsRootModel.searchRowShown(entry(.root("keys"))))
            #expect(SettingsRootModel.searchRowShown(entry(.root("vault"))) && SettingsRootModel.searchRowShown(entry(.root("shopping"))))
        }
    }

    @Test func staffSeeEverything() {
        asRole(.staff) {
            #expect(OmniEdition.isAdmin && !OmniEdition.isClient)
            #expect(OmniEdition.allowsTerminal && OmniEdition.allowsGatewayMaintenance && OmniEdition.allowsDiagnostics)
            #expect(OmniEdition.allowsAgentConfig && OmniEdition.allowsOtherWaysToConnect && OmniEdition.allowsProviderAPIKeys)
            #expect(OmniEdition.showsMorePage("terminal"))
            #expect(ConfigCatalog.sections.allSatisfy { OmniEdition.showsConfigSection($0.id) })
            #expect(SettingsRootModel.searchRowShown(entry(.root("diagnostics"))))
            #expect(SettingsRootModel.searchRowShown(entry(.page("advanced.terminal"))))
            #expect(!OmniEdition.allowsOpenClaw, "no OpenClaw for staff either")
        }
    }

    @Test func theTerminalPageIsRegisteredForBothAndOpensOnlyForStaff() {
        MorePages.installTerminal()
        #expect(MorePages.factories["terminal"] != nil, "registered once at launch; the role decides at the row")
        asRole(.client) { #expect(TerminalHooks.page(presented: false) == nil) }
    }

    @Test func theSignInFormIsOmniOnlyForAClient() {
        asRole(.client) {
            let model = SignInModel(driver: OmniDriver(), onSignedIn: {})
            #expect(model.offersOmni && !model.showsAddressForm)
            model.otherWaysOpen = true
            #expect(!model.showsAddressForm, "no address, SSH or setup guide for a client")
            #expect(model.subtitle == OmniSignInCopy.subtitle)
            let linked = SignInModel(driver: OmniDriver(), address: "fleet.example.com", onSignedIn: {})
            #expect(!linked.showsAddressForm, "a connect link doesn't open the address form for a client")
        }
        asRole(.staff) {
            let model = SignInModel(driver: OmniDriver(), onSignedIn: {})
            #expect(!model.showsAddressForm, "Sign in with Omni first for staff too")
            model.otherWaysOpen = true
            #expect(model.showsAddressForm, "staff's fallback: Other Ways to Connect")
            #expect(model.subtitle.contains("address"))
        }
    }

    @Test func nothingSwitchesTheFormToOpenClaw() {
        for role in OmniAppRole.allCases {
            asRole(role) {
                let model = SignInModel(driver: OmniDriver(), onSignedIn: {})
                model.engine = .openclaw
                #expect(model.engine == .hermes, "\(role): OpenClaw is not part of Omni")
            }
        }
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
