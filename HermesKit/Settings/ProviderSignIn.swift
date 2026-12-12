// [omni-provider-sign-in] Model providers by their own sign-in, not a pasted key (owner 2026-12-11): the agent runs the
// provider's login itself (`/api/providers/oauth/{id}/start`, device code or browser PKCE), the app shows the page and
// the code the agent was given, and polls until the agent says it is signed in. The decisions here are pure so they
// can be tested; `ProviderSignInPage` (App/Omni) draws them.
//
// What the agent offers decides the list: a provider is offered only when the agent can sign in to it on its own
// (`flow` "device_code" or "pkce"). "external" providers (Anthropic, Claude Code, discontinued logins) need a command
// on the agent's computer, so a client never sees them; API-key-only providers aren't in this list at all.

import Foundation

nonisolated enum ProviderSignIn {
    /// Never offered in Omni (Nous is not part of Omni).
    static let excluded: Set<String> = ["nous"]

    /// Short names for the button ("Sign in with ChatGPT"), where the agent's card name is a description.
    static let shortNames: [String: String] = [
        "openai-codex": "ChatGPT",
        "xai-oauth": "Grok",
        "minimax-oauth": "MiniMax",
        "google-gemini-cli": "Google",
        "qwen-oauth": "Qwen",
    ]

    /// Whether the agent can sign in to this provider by itself, from the app.
    static func canSignIn(_ row: OAuthProviderRow) -> Bool {
        guard !excluded.contains(row.id), !row.isSavedModelCompletion else { return false }
        let flow = row.flow.lowercased()
        return flow == "device_code" || flow == "pkce"
    }

    /// The providers the page lists, in the agent's order.
    static func offered(_ rows: [OAuthProviderRow]) -> [OAuthProviderRow] { rows.filter(canSignIn) }

    static func shortName(_ row: OAuthProviderRow) -> String {
        if let short = shortNames[row.id] { return short }
        let base = row.name.components(separatedBy: " (").first ?? row.name
        let trimmed = base.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? row.id : trimmed
    }

    static func buttonTitle(_ row: OAuthProviderRow) -> String { "Sign in with \(shortName(row))" }

    /// Where a sign-in stands.
    enum Phase: Sendable, Equatable {
        case idle
        case starting
        /// Open `url`, enter `code` there if there is one; `paste` when the page hands back a code to paste here (PKCE).
        case waiting(url: URL?, code: String?, paste: Bool)
        case signedIn
        case failed(String)

        var isWaiting: Bool { if case .waiting = self { true } else { false } }
    }

    /// The agent's answer to start.
    static func phase(started: OAuthStartSession) -> Phase {
        let url = started.authURL.flatMap { URL(string: $0) }.flatMap { ["https", "http"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
        let code = started.userCode.flatMap { $0.isEmpty ? nil : $0 }
        let paste = started.flow.lowercased() == "pkce"
        if url == nil && code == nil { return .failed("The agent didn’t send a sign-in page. Try again in a moment.") }
        return .waiting(url: url, code: code, paste: paste)
    }

    /// The agent's answer to a poll (or a pasted code): nil while it is still waiting.
    static func phase(polled: OAuthPollResult) -> Phase? {
        if polled.isApproved { return .signedIn }
        if polled.isPending { return nil }
        switch polled.status {
        case "expired": return .failed("The code expired before sign-in finished. Start again.")
        case "cancelled": return .failed("Sign-in was cancelled.")
        case "denied": return .failed("The provider turned the sign-in down.")
        default:
            let words = polled.message ?? polled.error
            return .failed(words.map { $0.count <= 180 ? $0 : String($0.prefix(180)) + "…" } ?? "Sign-in didn’t finish. Try again.")
        }
    }

    /// Seconds between polls.
    static let pollInterval: Double = 2
}
