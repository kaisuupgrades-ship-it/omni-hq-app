// [omni] Jon (2026-12-11): no "Hermes" or "HQ" anywhere a person reads in Omni; the agent is "your Omni Agent". This
// keeps it so: every Swift string literal in the app's sources, the onboarding copy, the Info.plist strings and the
// localized strings are scanned for the old names. What may still say them is listed here, with why: the GPL
// attribution (About, Open-Source Licenses), technical wire markers and patterns the gateway and older chats use,
// the real names of other software (the Mac's "Hermes HQ Screen" helper, the Hermes-4 model, the 1Password service
// account), speech-recognition vocabulary, and debug-only fixtures.

import Foundation
import Testing
@testable import HermesHQNative

@MainActor struct BrandCopyTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let folders = ["App", "HermesKit", "HomeWidgetsKit", "LiveKit", "NotificationService", "ShareExtension",
                                  "ShareKit", "Shared", "TalkActivityKit", "TalkActivityWidget"]
    nonisolated(unsafe) private static let brand = try! NSRegularExpression(pattern: #"\bHermes\b|\bHQ\b"#)

    /// Whole files that may say it: debug-only screens and fixtures, the GPL attribution, and wire/compat code.
    private static let allowedFiles: Set<String> = [
        "App/Omni/OmniEdition.swift",                   // GPL notice: "based on Hermes HQ by Charles McDowell"
        "App/Settings/AboutView.swift",                 // GPL attribution (Based on Hermes HQ, Hermes Agent by Nous)
        "HermesKit/Settings/LicenseNotices.swift",      // Open-Source Licenses
        "HermesKit/Settings/DisplayName.swift",         // the acronym list that keeps "HQ" upper-case in names
        "HermesKit/Settings/OnePasswordAllowWire.swift",// the 1Password vault name the gateway looks for
        "HermesKit/Cloud/PortalAuth.swift",             // the Portal's client name (wire)
        "HermesKit/Screen/ScreenWire.swift",            // the Mac helper's wire markers
        "HermesKit/Screen/ScreenSetup.swift",           // the Mac helper's real name and bundle
        "HermesKit/Screen/ScreenSession.swift",         // "Hermes HQ Screen", the Mac helper's real name
        "HermesKit/Screen/MacScreenHealth.swift",       // the same
        "HermesKit/Voice/LiveWordsTidy.swift",          // words speech recognition should spell right
        "HermesKit/Chat/ModelPanelModel.swift",         // the Hermes-4 model's name
        "HermesKit/Contracts.swift",                    // a comment after code
        "App/Settings/Config/PasswordsPage.swift",      // the 1Password service account's real name
        "App/Heads/HeadDescribe.swift",                 // a head-shape keyword
        "App/Settings/AppIcon/AppIconChoice.swift",     // the asset name AppIcon-Hermes
        "App/Onboarding/Arrival/FirstRunArrival.swift", // the -HQ launch-argument prefix
        "App/WhatsNew/WhatsNewCoordinator.swift",       // the same
    ]
    private static let allowedFolders = ["App/Debug/", "App/Chat/Debug/"]
    /// Literals that may say it anywhere: the card markers the app writes into a chat and reads back (older chats
    /// carry them), log lines, the gateway's own sentences the app recognises, and the one advanced setup line that
    /// has to name the software a person installs.
    private static let allowedFragments = [
        "[Hermes HQ ", #"\[Hermes HQ"#, "Hermes HQ sign-in renewal", "not by Hermes", "Hermes is back after the restart",
        "for Hermes", "words from Hermes", "a Hermes without a sign-in gate", "another Hermes window",
        "the computer running Hermes", "Hermes ended this turn", "Hermes couldn", "(Hermes Agent)", "-HQ",
    ]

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

    @Test func noOldNameInSwiftStrings() throws {
        var found: [String] = []
        var count = 0
        for folder in Self.folders {
            guard let walker = FileManager.default.enumerator(at: Self.root.appendingPathComponent(folder), includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walker where url.pathExtension == "swift" {
                let file = url.path.replacingOccurrences(of: Self.root.path + "/", with: "")
                count += 1
                if Self.allowedFiles.contains(file) || Self.allowedFolders.contains(where: file.hasPrefix) { continue }
                let text = try String(contentsOf: url, encoding: .utf8)
                for (line, literal) in Self.literals(text) where Self.says(literal) {
                    if Self.allowedFragments.contains(where: literal.contains) { continue }
                    if literal.hasPrefix("^") || literal.contains(#"\s"#) { continue }   // a pattern, not copy
                    found.append("\(file):\(line): \(literal.prefix(120))")
                }
            }
        }
        #expect(count > 500, "the source tree was found")
        #expect(found.isEmpty, "say Omni / your Omni Agent:\n\(found.joined(separator: "\n"))")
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
