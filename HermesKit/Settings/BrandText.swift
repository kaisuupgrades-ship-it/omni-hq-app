// [omni] Jon 2026-12-11, on build 117's plugin update sheet ("Hermes Mobile App Connector Is Updated", "Your Omni Agent
// has the newest Hermes Mobile App Connector."): words the gateway sends (plugin and skill names, plugin descriptions)
// carry the upstream product's name, and the app showed them as they came. Only what is shown changes here; every id
// sent back to the gateway stays as it is, so installs, updates and saved choices keep working.

import Foundation

nonisolated enum BrandText {
    /// Known add-on ids, by the name Omni gives them (the gateway's folder names stay).
    static let pluginNames: [String: String] = [
        "hermes-hq-push": "Omni App Connector",
        "hermes-hq-browser": "Browser Add-on",
        "hermes-mobile-app-connector": "Omni Mobile Connector",
        "hermes-mobile-push": "Omni Mobile Push",
        "hermes-mobile-device-access": "Omni Device Access",
    ]

    /// An id's words with the upstream product named as Omni: ["hermes", "hq", "push"] → ["Omni", "push"],
    /// ["hermes", "agent"] → ["Omni", "agent"]. Words are still to be capitalised by the caller.
    static func idWords(_ parts: [String]) -> [String] {
        var out: [String] = []
        var i = 0
        while i < parts.count {
            if parts[i] == "hermes" {
                out.append("Omni")
                if i + 1 < parts.count, parts[i + 1] == "hq" { i += 1 }
            } else {
                out.append(parts[i])
            }
            i += 1
        }
        return out
    }

    nonisolated(unsafe) private static let phrases: [(NSRegularExpression, String)] = [
        (#"\bHermes HQ\b"#, "Omni"),
        (#"\bHermes Agent\b"#, "Omni Agent"),
        (#"\bHermes Mobile\b"#, "Omni Mobile"),
        (#"\bHermes\b"#, "Omni Agent"),
        (#"\bHQ\b"#, "Omni"),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    /// A sentence the gateway sent (a plugin's description) with the upstream product named as Omni: "for the Hermes HQ
    /// iPhone app" → "for the Omni iPhone app", "Hermes refuses" → "Omni Agent refuses". Command lines
    /// (`hermes plugins update`) are lower case and stay as they are.
    static func scrub(_ text: String) -> String {
        guard text.contains("Hermes") || text.contains("HQ") else { return text }
        var out = text
        for (pattern, word) in phrases {
            out = pattern.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: word)
        }
        return out.replacingOccurrences(of: "Omni Omni", with: "Omni")
    }
}
