// Mac UX stress test #59: ids Hermes sends read as words on screen; the values sent back stay the ids.

import Foundation
import Testing
@testable import HermesHQNative

@Suite struct DisplayNameTests {
    @Test func slugsReadAsWords() {
        #expect(DisplayName.title("web-search") == "Web Search")
        #expect(DisplayName.title("github-pr") == "GitHub PR")
        #expect(DisplayName.title("pdf-reader") == "PDF Reader")
        #expect(DisplayName.title("hermes-hq-browser") == "Browser Add-on")
        #expect(DisplayName.title("server_030") == "Server 030")
        #expect(DisplayName.title("weather") == "Weather")
    }

    /// [omni] Build 117's update sheet said "Hermes Mobile App Connector Is Updated": ids named for the upstream product
    /// read as Omni's, and the id itself is unchanged.
    @Test func upstreamIdsReadAsOmni() {
        #expect(DisplayName.title("hermes-mobile-app-connector") == "Omni Mobile Connector")
        #expect(DisplayName.title("hermes-hq-push") == "Omni App Connector")
        #expect(DisplayName.title("hermes-agent") == "Omni Agent")
        #expect(DisplayName.title("hermes-hq-tiles") == "Omni Tiles")
        #expect(AddOnChanges.displayTitle(for: "hermes-mobile-app-connector") == "Omni Mobile Connector")
        #expect(PluginUpdateWords.headline(.on(version: nil), [AddOnChanges.displayTitle(for: "hermes-mobile-app-connector")])
                == "Omni Mobile Connector Is Updated")
        #expect(BrandText.scrub("Apple push notifications for the Hermes HQ iPhone app; Hermes refuses them otherwise. Run hermes plugins update.")
                == "Apple push notifications for the Omni iPhone app; Omni Agent refuses them otherwise. Run hermes plugins update.")
        #expect(BrandText.scrub("for the Hermes Agent mobile apps") == "for the Omni Agent mobile apps")
    }

    /// Round 2: brand spellings in slugs and in a choice's label.
    @Test func brandsKeepTheirCasing() {
        #expect(DisplayName.title("duckduckgo") == "DuckDuckGo")
        #expect(DisplayName.title("openai-tts") == "OpenAI TTS")
        #expect(ConfigText.pretty("duckduckgo") == "DuckDuckGo")
        #expect(ConfigText.pretty("github_search") == "GitHub Search")
        #expect(ConfigRenderer.optionLabel(key: "timezone", "America/New_York") == "New York (America)")
        #expect(AuxiliaryAssignment.title("mcp") == "Connectors")
        #expect(ConfigCopy.labels["approvals.mcp_reload_confirm"] == "Ask Before Reloading Connectors")
        #expect(ConfigCopy.descriptions["toolsets"]?.contains("toolsets") == false)
    }

    @Test func ownSpellingIsKept() {
        #expect(DisplayName.title("Google Calendar") == "Google Calendar")
        #expect(DisplayName.title("myServer") == "myServer")
        #expect(DisplayName.title("") == "")
    }

    @Test func contextWindowZeroIsAutomatic() {
        var field = ConfigFieldModel(key: "model_context_length", label: "", description: "", control: .number, value: .number(0), defaultValue: nil)
        #expect(ConfigRenderer.summary(field) == "Automatic")
        field.value = .number(200_000)
        #expect(ConfigRenderer.summary(field) == "200000")
        #expect(ConfigCopy.labels["model_context_length"] == "Context Window")
    }
}
