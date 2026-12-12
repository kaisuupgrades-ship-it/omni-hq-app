// [omni] Jon (2026-12-11): no "Hermes", "HQ" or "Nous" anywhere a person reads in Omni; the agent is "your Omni
// Agent". Every Swift string literal in the app and every extension target (App, HermesKit, the widget, Live Activity,
// share and notification targets, and the code they share) is scanned for the three names. What may still say one is
// listed below as the exact literal, file by file, with why: the GPL attribution, wire markers and patterns the gateway
// and older chats use, identifiers nothing shows, the Mac helper's real name, real model/provider names, and the Nous
// Portal and Nous account screens the client edition can't reach (OmniEditionTests.clientEditionHasNoNousEntryPoints).
// A literal not on the list fails; so does a listed one that is gone, so the list can't grow stale and loose.
// Debug-only folders are skipped only for files compiled under `#if DEBUG`.

import Foundation
import Testing
@testable import HermesHQNative

@MainActor struct BrandCopyTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let folders = ["App", "HermesKit", "HomeWidgetsKit", "LiveKit", "NotificationService", "ShareExtension",
                                  "ShareKit", "Shared", "TalkActivityKit", "TalkActivityWidget"]
    nonisolated(unsafe) private static let brand = try! NSRegularExpression(pattern: #"\b(?:Hermes|HQ|Nous)\b"#)
    nonisolated(unsafe) private static let nous = try! NSRegularExpression(pattern: #"\bNous\b"#)
    /// Folders of debug-only screens and fixtures: skipped file by file, and only when the file is `#if DEBUG`.
    private static let debugFolders = ["App/Debug/", "App/Chat/Debug/"]

    /// The exact literals that may say an old name, by file.
    private static let allowed: [String: Set<String>] = [
        // MARK: GPL attribution (About, Open-Source Licenses, the edition notice)
        "App/Settings/AboutView.swift": [
            "Your personal agent, based on Hermes Agent by Nous Research (MIT). \\(OmniLinks.notice)",
            "Based on Hermes HQ",
        ],
        "App/Omni/OmniEdition.swift": [
            "Omni is based on Hermes HQ by Charles McDowell, modified by AI Enterprise Solutions LLC, licensed under the GNU General Public License v3.0. Omni is not affiliated with or endorsed by the Hermes HQ project or Nous Research.",
        ],
        "HermesKit/Settings/LicenseNotices.swift": [
            "Omni is based on Hermes HQ (GPL-3.0) and built on Hermes Agent by Nous Research and the open-source software below. \\(DeviceWord.Tap) one to read its license.",
            "Hermes Agent (Nous Research)",
        ],
        // MARK: Wire: chat card markers and patterns the gateway and older chats carry, and the gateway's own sentences the app recognises (never shown as written)
        "App/Chat/ChatRow.swift": [
            "Hermes ended this turn without a reply.",
            "Hermes couldn't finish this turn.",
            "Hermes couldn’t finish this turn.",
        ],
        "HermesKit/Drafts/DraftCards.swift": [
            "[Hermes HQ draft \\(draft.id): send]",
            "[Hermes HQ draft \\(draft.id): skip]\\nDon't send this draft.",
            "[Hermes HQ draft ",
            "^\\s*\\[Hermes HQ draft (d-[0-9a-f]{8}): (send|skip)\\]",
        ],
        "HermesKit/Chat/Hydration.swift": [
            "(?:((?:^|\\r?\\n)(?:\\[(?:image|screenshot(?: detail=(?:low|high|auto))?)\\]|data:image/[A-Za-z0-9.+-]+;base64,[A-Za-z0-9+/=]{64,}))[ \\t]*|(?:^|\\r?\\n)[ \\t]*)(?:\\(Hermes HQ: [^\\n]*\\)|(?i:<\\s*memory-context\\s*>(?:(?!</\\s*memory-context\\s*>)[\\s\\S])*</\\s*memory-context\\s*>)|\\[Proactivity(?: [^\\n\\]]+)?\\][ \\t]*\\r?\\n[\\s\\S]*|\\[Hermes HQ [^\\n\\]]*note, not from the person:[^\\n]*\\]|\\#(surfaceSwitchNote)[\\s\\S]*|\\#(skillsDeltaNote)[\\s\\S]*\\]|Bot Screen: this profile's own headless desktop is [^\\n]*)\\s*$",
            "[Hermes HQ ",
        ],
        "HermesKit/Chat/PromptLogic.swift": [
            "[Hermes HQ question ",
            "^\\s*\\[Hermes HQ question (q-[0-9a-f]{8}): answer\\]",
        ],
        "HermesKit/Chat/Transcript/TurnErrorCopy.swift": [
            "open in another Hermes window|another live owner|SESSION_NOT_OWNED|session has another",
        ],
        "HermesKit/Push/NotificationText.swift": [
            "open in another Hermes window|another live owner|SESSION_NOT_OWNED|session has another",
        ],
        "HermesKit/Proactivity/ProactiveDeckCards.swift": [
            "[Hermes HQ proactive ",
        ],
        "HermesKit/Model/RosterPreview.swift": [
            "^\\s*\\[Hermes HQ\\s+[a-z]+(?:\\s+[^\\]]*)?(?:\\]|\\z)\\s*",
        ],
        "HermesKit/Travel/TravelCards.swift": [
            "[Hermes HQ travel ",
            "^\\s*\\[Hermes HQ travel ([fh]-[0-9a-f]{8}): (book|watch price)\\]",
            "[Hermes HQ travel \\(flight.id): \\(ask.rawValue)]",
            "[Hermes HQ travel \\(hotel.id): \\(ask.rawValue)]",
        ],
        "HermesKit/Alerts/MessageAlertCards.swift": [
            "[Hermes HQ alert ",
            "^\\s*\\[Hermes HQ alert (n-[0-9a-f]{8}): (reply|respond|investigate|follow_up|action)\\]",
        ],
        "HermesKit/Asks/AskCards.swift": [
            "[Hermes HQ ask \\(ask.id): \\(index + 1)]",
            "[Hermes HQ ask \\(ask.id): other]",
            "[Hermes HQ ask \\(ask.id): \\(index + 1) send]",
            "[Hermes HQ ask ",
            "^\\s*\\[Hermes HQ ask (a-[0-9a-f]{8}): ([1-3]( send)?|other)\\]",
        ],
        "HermesKit/Shopping/ShoppingCards.swift": [
            "[Hermes HQ shopping \\(p.id): buy]",
            "[Hermes HQ shopping \\(p.id): watch stock]",
            "[Hermes HQ shopping \\(p.id): watch price]",
            "[Hermes HQ order \\(o.id): pay]\\nPlace this order now: \\(o.store), total \\(total). ",
            "[Hermes HQ order \\(o.id): pay]\\n\\(approveLead)\\(at): \\(o.store), total \\(total). ",
            "[Hermes HQ order \\(o.id): cancel]\\nDon't place this order. Nothing should be charged.",
            "[Hermes HQ shopping ",
            "[Hermes HQ order ",
            "^\\s*\\[Hermes HQ shopping (p-[0-9a-f]{8}): (buy|watch stock|watch price)\\]",
            "^\\s*\\[Hermes HQ order (o-[0-9a-f]{8}): (pay|cancel)\\]",
        ],
        // MARK: Identifiers matched by the gateway or the system, never shown: vault name, OAuth client name, Mac helper markers, the names BrandText rewrites, speech vocabulary, an asset name, -HQ launch arguments, the acronym list and provider id
        "App/WhatsNew/WhatsNewCoordinator.swift": [
            "-HQ",
        ],
        "App/Onboarding/Arrival/FirstRunArrival.swift": [
            "-HQ",
        ],
        "App/Settings/AppIcon/AppIconChoice.swift": [
            "AppIcon-Hermes",
        ],
        "HermesKit/Voice/LiveWordsTidy.swift": [
            "Hermes",
            "HQ",
            "Nous Research",
        ],
        "HermesKit/Screen/ScreenWire.swift": [
            "Hermes HQ Screen",
            "HQ",
        ],
        "HermesKit/Cloud/PortalAuth.swift": [
            "HQ",
        ],
        "HermesKit/Settings/BrandText.swift": [
            "\\bHermes HQ\\b",
            "Hermes",
            "HQ",
        ],
        "HermesKit/Settings/DisplayName.swift": [
            "HQ",
            "Nous",
        ],
        "HermesKit/Settings/OnePasswordAllowWire.swift": [
            "Hermes",
        ],
        // MARK: The Mac helper's real name, shown only in Mac Screen setup
        "HermesKit/Screen/MacScreenHealth.swift": [
            "Allow Screen Recording for Hermes HQ Screen on the Mac.",
            "Allow Accessibility for Hermes HQ Screen on the Mac to use control.",
            "Resume sharing from Hermes HQ Screen’s menu on the Mac.",
        ],
        "HermesKit/Screen/ScreenSession.swift": [
            "Resume sharing from Hermes HQ Screen’s menu on the Mac.",
            "Allow Screen Recording for Hermes HQ Screen on the Mac.",
        ],
        "HermesKit/Screen/ScreenSetup.swift": [
            "The attached hermes-hq-screen-setup source bundle came with Hermes HQ. Verify its SHA-256 against the value below before extracting it to a fresh directory with /usr/bin/ditto -x -k so executable permissions are preserved. Read hermes-hq-screen-setup/SETUP.md and scripts/setup-screen-helper.py, then run the installer by its absolute path with python3 and --control --wait-permissions 60 --json. Run it on the Mac hosting this gateway using an available host execution route; if your terminal runs in Docker or over SSH, verify the host route first and report a missing route as a blocker. If the bundle includes a signed Hermes HQ Screen.app, prefer that app and pass its absolute extracted path with --app so no compiler or signing identity is required on this Mac. The working directory is not assumed to contain the Hermes HQ repository. Use the attached bundle; do not invent a download URL or require a preexisting checkout. If the source attachment is unavailable, explain that exact blocker.",
            "hermes-hq-screen-setup/Hermes HQ Screen.app",
        ],
        // MARK: Real model and provider names (model picker, provider keys, usage, provider OAuth login)
        "HermesKit/Chat/ModelPanelModel.swift": [
            "Hermes-4-405B",
            "Nous Portal",
        ],
        "HermesKit/Chat/SidebarUsage.swift": [
            "Nous",
        ],
        "HermesKit/Model/ModelNames.swift": [
            "Nous Portal",
        ],
        "HermesKit/Settings/CredentialPool.swift": [
            "Nous Account",
        ],
        "HermesKit/Settings/EnvKeys.swift": [
            "Nous Portal",
            "Nous Research’s hosted models",
        ],
        // MARK: Nous Portal hosting: compiled out of reach in the client edition (OmniEdition.allowsNousCloud: CloudGatewayFlow.isCloud and OfflineCopy.nousHosted are false, Add Gateway and onboarding offer no Nous row)
        "App/Gateways/CloudAgentControls.swift": [
            "Nous Portal doesn’t list \\(agent.name) any more.",
            "\\(now.name) didn’t come back on Nous’s side. Check it on Nous Portal.",
            "On. Link chat accounts on Nous Portal.",
            "Nous is stopping it…",
            "Nous is still working on \\(name). \\(refresh) in a minute to see where it is.",
            "Paid from your Nous credit while it runs.",
            "Moves it to Nous’s newest Omni Agent. It restarts.",
            "Nous moves it to the newest Omni Agent and restarts it. This can take a few minutes. Chats, files and settings are kept.",
            "A disk can grow but never shrink. A bigger one can cost more, running or stopped: see Prices on Nous Portal.",
            "Settings Omni Agent reads when it starts, like API keys. Nous keeps the values; Omni shows only the names. Changing one restarts the agent.",
            "Nous may not list every name. Ones you set from this \\(DeviceWord.name) show here.",
            "This can’t be undone. Its chats, memory, files, jobs and settings on Nous are deleted, and Nous stops billing for it.",
            "The name on Nous Portal and in Omni.",
        ],
        "App/Gateways/CloudGatewayFlow.swift": [
            "Nous Portal",
            "Nous Portal…",
            "Nous runs an Omni Agent for you, around the clock. Make one here and Omni signs you in.",
            "Runs on your Nous account",
            "Paid from your Nous credit for the time it runs. \\(CloudPrices.dollars(CloudPrices.stoppedPerDay)) a day while stopped.",
            "Paid from your Nous credit",
            "Nous Portal runs on your Nous account. Its cost is shown in your Nous account.",
            "Continue with Nous",
            "Use the account you sign in to Nous Portal with.",
            "Nous bills your credit once a day for the time each agent ran.",
            "Pick a name and a size. Nous runs it, and Omni signs you in when it’s ready.",
            "Manage on Nous Portal",
            "Prices on Nous Portal",
            "Sign Out of Nous Portal",
            "Nous bills your credit once a day for the time it actually ran; you need \\(CloudPrices.dollars(CloudPrices.minimumCredit)) of credit to start.",
            "Paid from your Nous credit while it runs, and a little for storage while stopped.",
            "About \\(CloudPrices.dollars($0.perDay)) a day while it runs, from your Nous credit.",
            "It’s paid from your Nous credit while it runs.",
            "\\(place). \\(cost) You can stop or delete it anytime in Settings › Gateways or on Nous Portal.",
            "Nous is building it from scratch. This can take up to 20 minutes.",
            "Taking longer than usual. Nous is still on it.",
            "Ask Nous for a machine",
            "Waiting for Nous to answer",
            "You can close this. Nous keeps building, and Nous Portal picks up where it left off.",
            "In Settings › Gateways or on Nous Portal. \\(costNote)",
            "In Settings › Gateways or on Nous Portal. Stopped, it costs \\(CloudPrices.dollars(CloudPrices.stoppedPerDay)) a day and keeps everything.",
            "Signs in with Nous",
            "Your Nous account is the key. There’s no password to keep.",
            "Nous says it failed",
            "Nous is getting a machine ready",
            "Nous says: \\(CloudToolSchema.title(agent.status))",
            "It’s running on Nous, saved with your gateways, and you’re signed in.",
            "It’s taking longer than usual. Check the agent on Nous Portal, or try again in a minute.",
            "no agent at \\(host) on this Nous account",
            "Nous Portal didn’t say which agent it made. Check Nous Portal, then try again.",
            "\\(now.name) didn’t start on Nous’s side. Check it on Nous Portal.",
            "Nous Portal had a problem. Try again.",
        ],
        "App/Gateways/CloudGatewayPanel.swift": [
            "Nous Portal",
            "Stop it, restart it, change its size and more, right here. Sign in to Nous Portal once to turn these on.",
            "Sign In to Nous Portal",
            "Checking Nous…",
            "Not on this Nous account",
            "Nous Portal has no agent at \\(host) for the account you signed in with. It may have been deleted, or it belongs to another account.",
            "Nous plans to delete it (\\(when)).",
            "Deletes it on Nous and stops the billing. This can’t be undone.",
        ],
        "App/Screen/ScreenViewerController.swift": [
            "Nous Portal includes Screen on agents with 8 GB of memory or more. \\(botName)’s agent is smaller, so it can’t be added there.",
        ],
        "App/Onboarding/OnboardingCopy.swift": [
            "Start one on Nous Portal",
            "Nous runs it for you: no computer needed. It runs on your Nous account.",
            "Nous runs it for you: no computer needed. ",
            "From \\(CloudPrices.dollars($0)) a day, paid from your Nous credit.",
            "Paid from your Nous credit.",
            "On Nous Portal",
            "Nous runs it for you. Just sign in.",
        ],
        "App/Pages/More/CommandCenter/HermesUpdate.swift": [
            "Ask Nous",
            "Nous Reinstalls",
            "Nous moves \\(name) to its newest Omni Agent and restarts it.",
            "Nous restarted \\(name) on \\(version.map(HermesUpdateEnd.normalized) ?? \"). Nous hasn’t released a newer Omni Agent yet.",
            "Nous restarted \\(name), but Omni couldn’t read its Omni Agent version, so it can’t say whether it changed.",
            "Nous Portal agent",
        ],
        "HermesKit/Screen/ScreenshotFeed.swift": [
            "Screen isn’t on this Nous Portal release yet",
            "Nous updates Omni Agent on its agents. Meanwhile, \\(name)’s latest screenshot shows here.",
        ],
        "HermesKit/Offline/LaunchGate.swift": [
            "Still connecting. Your Nous agent may be stopped or still starting.",
        ],
        "HermesKit/Offline/OfflineCopy.swift": [
            "Your Nous agent may be stopped or still starting. If it’s stopped, start it on Nous Portal. Omni keeps trying.",
        ],
        "HermesKit/Cloud/HermesCloudClient.swift": [
            "Nous Portal doesn’t offer \\(tool) to this app.",
            "Nous Portal refused that.",
            "Your Nous account can’t manage Nous Portal agents.",
            "Nous Portal is busy. Try again in a minute.",
        ],
        "HermesKit/Cloud/PortalAuth.swift": [
            "Sign in to Nous Portal again.",
            "Nous Portal had a problem. Try again.",
            "Nous Portal refused the sign-in.",
            "Nous Portal took too long to answer.",
            "The connection to Nous Portal dropped.",
            "Couldn’t reach Nous Portal.",
        ],
        // MARK: Nous account services: out of reach in the client edition (OmniEdition.allowsNousServices: no managed apps, no Settings › Billing)
        "App/Settings/Config/VaultBillingPages.swift": [
            "This gateway uses Nous’s free tier\\(RosterText.trimmed(state[\"]).map { \" } ?? \"). There’s no account or balance to show.",
            "Your gateway isn’t signed in to a Nous account, so there’s no billing to show.",
            "Sign in to Nous Portal on \\(HostWord.phrase) to see your balance here.",
            "Nous Portal",
            "Manage on Nous Portal",
            "Your plan and credits are managed in your Nous account.",
        ],
        "App/Capabilities/Managed/ManagedAppController.swift": [
            "Managed by Nous",
            "Follows the Nous account \\(page.parent.botName) is signed in with. Bots on the same account share it.",
            "Sign in to Nous to read the tool list.",
            "Nous apps follow your account, not the bot.",
        ],
        "App/Capabilities/Managed/ManagedAppsModel.swift": [
            "Nous could not remove this sign-in right now. Turn the app off with the switch instead, or try again later.",
        ],
        "App/Capabilities/Managed/ManagedAppsSections.swift": [
            "Connected through \\(model.botName)’s Nous account, so they follow the account, not the bot.",
            "No apps connected yet. Connect Gmail, GitHub, Slack and more through Nous.",
        ],
        "App/Capabilities/Managed/NousAccountSignIn.swift": [
            "The sign-in was turned down on the Nous page.",
            "Nous didn’t finish the sign-in. Try again.",
            "Nous hasn’t turned on managed apps for your account yet. They appear here once it does.",
            "Approve the sign-in on the Nous page.",
            "Opening Nous…",
            "Sign in to Nous to use managed apps.",
            "Gmail, Google Calendar, Slack and more connect through a Nous account. This signs \\(HostWord.phrase) in to Nous, for \\(botName) and your other bots.",
            "Sign In to Nous",
        ],
    ]

    /// Every Swift file the scan covers, with its path from the repository root and its text.
    private static func sources() throws -> [(file: String, text: String)] {
        var out: [(file: String, text: String)] = []
        for folder in folders {
            guard let walker = FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walker where url.pathExtension == "swift" {
                out.append((url.path.replacingOccurrences(of: root.path + "/", with: ""), try String(contentsOf: url, encoding: .utf8)))
            }
        }
        return out
    }

    static func isDebugOnly(_ text: String) -> Bool {
        let code = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.hasPrefix("//") }
        return code?.hasPrefix("#if DEBUG") == true
    }

    @Test func noOldNameInAnySwiftString() throws {
        var found: [String] = []
        var used: [String: Set<String>] = [:]
        let files = try Self.sources()
        for (file, text) in files {
            if Self.debugFolders.contains(where: file.hasPrefix), Self.isDebugOnly(text) { continue }
            for (line, literal) in Self.literals(text) where Self.says(literal) {
                if Self.allowed[file]?.contains(literal) == true { used[file, default: []].insert(literal); continue }
                found.append("\(file):\(line): \(literal.prefix(140))")
            }
        }
        #expect(files.count > 500, "the source tree was found")
        #expect(found.isEmpty, "\(found.count) literal(s) say Hermes/HQ/Nous: say Omni / your Omni Agent, or name it neutrally:\n\(found.joined(separator: "\n"))")
        let stale = Self.allowed.flatMap { file, lits in lits.subtracting(used[file] ?? []).map { "\(file): \($0.prefix(100))" } }
        #expect(stale.isEmpty, "allowed literals no longer in the source (take them off the list):\n\(stale.joined(separator: "\n"))")
    }

    static func saysNous(_ s: String) -> Bool {
        nous.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    /// The three places Jon saw on build 117, by value.
    @Test func jonsBuild117SpotsSayOmni() throws {
        #expect(SkinCatalog.all.first { $0.id == SkinCatalog.defaultID }?.label == "Omni")
        #expect(!SkinCatalog.all.contains { Self.saysNous($0.label) || Self.saysNous($0.description) })
        #expect(AddOnChanges.displayTitle(for: "hermes-mobile-app-connector") == "Omni Mobile Connector")
        #expect(AddOnChanges.displayTitle(for: "hermes-hq-push") == "Omni App Connector")
        #expect(PluginUpdateWords.line(.on(version: nil), [AddOnChanges.displayTitle(for: "hermes-mobile-app-connector")])
                == "Your Omni Agent has the newest Omni Mobile Connector.")
        #expect(GatewayNaming.omniAccountName == "Omni account" && !Self.saysNous(GatewayNaming.nousAccountName))
        #expect(!OmniEdition.isClient || !OmniEdition.allowsNousCloud)
    }

    /// Every string literal in a Swift source (comments skipped), with its line.
    static func literals(_ text: String) -> [(line: Int, text: String)] {
        var out: [(line: Int, text: String)] = []
        let c = Array(text.unicodeScalars)
        var i = 0, line = 1
        func at(_ k: Int, _ s: String) -> Bool {
            let u = Array(s.unicodeScalars); guard k + u.count <= c.count else { return false }
            return Array(c[k..<(k + u.count)]) == u
        }
        while i < c.count {
            if c[i] == "\n" { line += 1; i += 1; continue }
            if at(i, "//") { while i < c.count && c[i] != "\n" { i += 1 }; continue }
            if at(i, "/*") { i += 2; while i < c.count && !at(i, "*/") { if c[i] == "\n" { line += 1 }; i += 1 }; i += 2; continue }
            if c[i] == "#" {   // a raw string: #"…"#, ##"…"## (no escapes; its close is the quote and the hashes)
                var k = i; while k < c.count && c[k] == "#" { k += 1 }
                if k < c.count && c[k] == "\"" {
                    let hashes = String(repeating: "#", count: k - i)
                    let multi = at(k, "\"\"\"")
                    let close = (multi ? "\"\"\"" : "\"") + hashes
                    let start = line
                    i = k + (multi ? 3 : 1)
                    var body = String.UnicodeScalarView()
                    while i < c.count && !at(i, close) {
                        if c[i] == "\n" { line += 1 }
                        body.append(c[i]); i += 1
                    }
                    i += close.unicodeScalars.count
                    out.append((start, String(body)))
                    continue
                }
                i = k; continue
            }
            if c[i] == "\"" {
                let start = line
                let multi = at(i, "\"\"\"")
                let close = multi ? "\"\"\"" : "\""
                i += multi ? 3 : 1
                var body = String.UnicodeScalarView()
                var depth = 0
                while i < c.count {
                    if c[i] == "\\" && i + 1 < c.count {
                        if c[i + 1] == "(" { depth += 1 }
                        body.append(c[i]); body.append(c[i + 1]); i += 2; continue
                    }
                    if depth > 0 {
                        if c[i] == "(" { depth += 1 } else if c[i] == ")" { depth -= 1 }
                        else if c[i] == "\"" {   // a literal inside an interpolation
                            i += 1; while i < c.count && c[i] != "\"" { if c[i] == "\\" { i += 1 }; i += 1 }
                        }
                        body.append(c[i < c.count ? i : c.count - 1]); i += 1; continue
                    }
                    if at(i, close) { i += close.unicodeScalars.count; break }
                    if c[i] == "\n" { line += 1; if !multi { break } }
                    body.append(c[i]); i += 1
                }
                out.append((start, String(body)))
                continue
            }
            i += 1
        }
        return out
    }

    static func says(_ s: String) -> Bool {
        brand.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    @Test func onboardingCopySaysOmni() {
        let w = OnboardingCopy.Welcome.self
        let all = [w.headingLine1, w.headingLine2, w.lead, w.signIn, w.setUpOwn, w.useAddress, OnboardingCopy.Arrival.brand,
                   OnboardingCopy.Arrival.trust] + w.points.flatMap { [$0.title, $0.text] }
        for s in all { #expect(!Self.says(s), "\(s)") }
        #expect(w.headingLine1 + " " + w.headingLine2 == "Your Omni Agent, wherever you are.")
        #expect(w.signIn == "Sign in with Omni")
        #expect(OnboardingCopy.Arrival.brand == "Omni")
    }

    @Test func infoPlistsAndStringsSayOmni() throws {
        let files = ["App/Info.plist", "ShareExtension/Info.plist", "NotificationService/Info.plist", "TalkActivityWidget/Info.plist"]
        let value = try NSRegularExpression(pattern: #"<string>([^<]*)</string>"#)
        var found: [String] = []
        for file in files {
            let text = try String(contentsOf: Self.root.appendingPathComponent(file), encoding: .utf8)
            for m in value.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                let s = (text as NSString).substring(with: m.range(at: 1))
                if Self.says(s) { found.append("\(file): \(s)") }
            }
        }
        // Localized strings and string catalogs: the values (not the comments).
        let entry = try NSRegularExpression(pattern: #"^\s*"(?:[^"\\]|\\.)*"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;"#, options: .anchorsMatchLines)
        for folder in ["App", "ShareExtension", "NotificationService", "TalkActivityWidget"] {
            guard let walker = FileManager.default.enumerator(at: Self.root.appendingPathComponent(folder), includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walker where url.pathExtension == "strings" || url.pathExtension == "xcstrings" {
                let text = try String(contentsOf: url, encoding: .utf8)
                if url.pathExtension == "xcstrings" {
                    if Self.says(text) { found.append(url.lastPathComponent) }
                    continue
                }
                for m in entry.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    let s = (text as NSString).substring(with: m.range(at: 1))
                    if Self.says(s) { found.append("\(url.lastPathComponent): \(s)") }
                }
            }
        }
        #expect(found.isEmpty, "\(found)")
    }

    /// The scanner itself: it finds the old name in copy, and not in comments.
    @Test func scannerFindsCopyNotComments() {
        let sample = """
        // Hermes in a comment
        let a = "Your Hermes, wherever you are."
        /* HQ */ let b = "Omni \\(x("HQ")) agent"
        """
        let lits = Self.literals(sample).map(\.text)
        #expect(lits.contains("Your Hermes, wherever you are."))
        #expect(lits.filter(Self.says).count == 1)
    }
}
