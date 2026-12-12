// [offline] What the offline screen says, by the connection's reason: never an address in a sentence and never a raw
// code (docs/spec/3x-offline.md §3.5, §3.6). Ported from the web app's `OFFLINE_COPY` and `showOffline`
// (`src/main.ts:331-381`), `retryCountdown` and `CONNECTING` (`src/connection-offline.ts:52-55`). Pure.

import Foundation

nonisolated enum OfflineCopy {
    struct Screen: Equatable, Sendable {
        var title: String
        var recovery: String
    }

    /// The card under the words: the gateway as people name it over "host:port · account".
    struct Card: Equatable, Sendable {
        var name: String
        var detail: String
    }

    static let tryAgain = "Try Again"
    /// The sign-in form prefilled with the saved gateway's address and username (UX study #125: the web's "Sign In to a
    /// Different Gateway" promised another gateway, and the form opens on the same one).
    static let differentGateway = "Change Address or Sign In"
    static let signInAgain = "Sign In Again"
    /// Another saved gateway, the switch the title menu makes (UX study #125).
    static func switchTo(_ name: String) -> String { "Switch to \(name)" }
    static let cancel = "Cancel"
    static let connecting = "Connecting…"
    /// VoiceOver hears this once per countdown: a count read later would already be wrong.
    static let retryingSpoken = "Trying again automatically"
    static let unreadableDetail = "Your saved sign-in could not be read."

    static let signInAgainTitle = "Sign In Again?"
    static let signInAgainMessage = "Omni couldn’t read your saved sign-in. Drafts on this \(DeviceWord.name) are kept aside and won’t move to the account you sign in with."

    static let keychainUnreadable = "keychain-unreadable"
    static let keychainLocked = "keychain-locked"
    static let keychainUnavailable = "keychain-unavailable"
    static let keychainReasons: Set<String> = [keychainLocked, keychainUnavailable, keychainUnreadable]

    private static let byReason: [String: Screen] = [
        // Audit 06-10: this phone has no network path (`GatewayFailure.offline`): not the computer's fault.
        "network": Screen(title: "You’re Offline",
                          recovery: "\(DeviceWord.Subject) isn’t connected to the internet. Omni reconnects as soon as it is."),
        "tailscale-off": Screen(title: "Turn On Tailscale",
                                recovery: "Turn on Tailscale to reach \(HostWord.phrase). Omni reconnects as soon as it’s on."),
        "timeout": Screen(title: "Omni Agent Isn’t Answering",
                          recovery: "The computer running Omni Agent may be asleep or on another network. Omni keeps trying."),
        "tls": Screen(title: "Can’t Verify Omni Agent",
                      recovery: "\(DeviceWord.Subject) doesn’t trust the HTTPS certificate of \(HostWord.phrase). Omni keeps trying; if this continues, sign in with a trusted address."),
        "gateway-outdated": Screen(title: "Update Omni Agent",
                                   recovery: "\(HostWord.sentence) has a version of Omni Agent that’s too old for Omni. Update Omni Agent there; Omni keeps trying."),
        "rate-limited": Screen(title: "Omni Agent Is Busy",
                               recovery: "It is limiting sign-ins right now. Omni will try again shortly."),
        "host-rejected": Screen(title: "Omni Agent Isn’t Accepting This Address",
                                recovery: "Your Omni Agent no longer accepts connections at the saved address. On the computer running Omni Agent, check HERMES_DASHBOARD_PUBLIC_URL in ~/.hermes/.env; Omni keeps trying."),
        "not-hermes": Screen(title: "Can’t Reach Omni Agent",
                             recovery: "The saved address answered, but not as Omni Agent. Omni keeps trying; check \(HostWord.phrase), or sign in with its current address."),
        // [kept-session] A proxy, Cloudflare or the network answered for Hermes with a refusal of its own.
        "blocked": Screen(title: "Something Is Blocking Omni Agent",
                          recovery: "The saved address answered, but something in front of Omni Agent turned \(DeviceWord.subject) away: a proxy, a firewall or the network you’re on. You’re still signed in, and Omni keeps trying."),
        keychainLocked: Screen(title: "Unlock Your \(DeviceWord.name)",
                               recovery: "Your saved sign-in is protected until \(DeviceWord.subject) is unlocked. Omni reconnects as soon as it is."),
        keychainUnavailable: Screen(title: "Can’t Open Your Saved Sign-In",
                                    recovery: "\(DeviceWord.Subject) couldn’t open it just now. Omni keeps trying. Your local drafts are being kept."),
        keychainUnreadable: Screen(title: "Can’t Read Your Saved Sign-In",
                                   recovery: "Sign in again to continue. Drafts on this \(DeviceWord.name) are kept aside, not moved to the account you sign in with."),
    ]

    static let defaultTitle = "Can’t Reach Omni Agent"
    static let defaultRecovery = "The computer running Omni Agent may be asleep or on another network. Omni keeps trying."
    static let noAddressRecovery = "\(DeviceWord.Tap) Try Again to recover your saved connection before changing sign-in. Your local drafts are being kept."

    /// Audit 06-11: a Nous agent has no computer to be asleep; it may be stopped (it never starts by itself) or starting.
    static let nousRecovery = "Your Nous agent may be stopped or still starting. If it’s stopped, start it on Nous Portal. Omni keeps trying."
    /// The status line while this phone has no network (nothing dials, so there is no countdown).
    static let waitingForNetwork = "Waiting for a connection…"

    private static let openClawByReason: [String: Screen] = [
        "network": Screen(title: "You’re Offline",
                          recovery: "\(DeviceWord.Subject) isn’t connected to the internet. Omni reconnects as soon as it is."),
        "tailscale-off": Screen(title: "Turn On Tailscale",
                                recovery: "Turn on Tailscale to reach your OpenClaw gateway. Omni reconnects as soon as it’s on."),
        "timeout": Screen(title: "OpenClaw Isn’t Answering",
                          recovery: "Your OpenClaw gateway may be offline, asleep, or on another network. Omni keeps trying."),
        "tls": Screen(title: "Can’t Verify OpenClaw",
                      recovery: "\(DeviceWord.Subject) doesn’t trust the HTTPS certificate of your OpenClaw gateway. Omni keeps trying; if this continues, sign in with a trusted address."),
        "gateway-outdated": Screen(title: "Update OpenClaw",
                                   recovery: "Your OpenClaw gateway is running a version that isn’t compatible with Omni. Update OpenClaw there; Omni keeps trying."),
        "rate-limited": Screen(title: "OpenClaw Is Busy",
                               recovery: "It is limiting connections right now. Omni will try again shortly."),
        "host-rejected": Screen(title: "OpenClaw Isn’t Accepting This Address",
                                recovery: "Your OpenClaw gateway no longer accepts connections at the saved address. Check your gateway address or sign in again; Omni keeps trying."),
        "not-hermes": Screen(title: "Can’t Reach OpenClaw",
                             recovery: "The saved address answered, but not as an OpenClaw gateway. Omni keeps trying; check your gateway or sign in with its current address."),
        "blocked": Screen(title: "Something Is Blocking OpenClaw",
                          recovery: "The saved address answered, but something in front of your OpenClaw gateway turned \(DeviceWord.subject) away: a proxy, a firewall, or the network you’re on. You’re still signed in, and Omni keeps trying."),
        keychainLocked: Screen(title: "Unlock Your \(DeviceWord.name)",
                               recovery: "Your saved sign-in is protected until \(DeviceWord.subject) is unlocked. Omni reconnects as soon as it is."),
        keychainUnavailable: Screen(title: "Can’t Open Your Saved Sign-In",
                                    recovery: "\(DeviceWord.Subject) couldn’t open it just now. Omni keeps trying. Your local drafts are being kept."),
        keychainUnreadable: Screen(title: "Can’t Read Your Saved Sign-In",
                                   recovery: "Sign in again to continue. Drafts on this \(DeviceWord.name) are kept aside, not moved to the account you sign in with."),
    ]

    static let openClawDefaultTitle = "Can’t Reach OpenClaw"
    static let openClawDefaultRecovery = "Your OpenClaw gateway may be offline, asleep, or on another network. Omni keeps trying."

    /// Title and recovery for a reason (`GatewayFailure.code`); any reason without its own words gets the default pair.
    /// `nous`: the gateway is a Nous agent (`nousHosted`): "the computer running Hermes" words don't fit it.
    static func screen(reason: String?, hasAddress: Bool, nous: Bool = false, engine: GatewayEngine = .hermes) -> Screen {
        if engine == .openclaw {
            if let reason, let known = openClawByReason[reason] { return known }
            return Screen(title: openClawDefaultTitle, recovery: hasAddress ? openClawDefaultRecovery : noAddressRecovery)
        }
        if nous, hasAddress, reason == "timeout" { return Screen(title: byReason["timeout"]!.title, recovery: nousRecovery) }
        if let reason, let known = byReason[reason] { return known }
        return Screen(title: defaultTitle, recovery: !hasAddress ? noAddressRecovery : nous ? nousRecovery : defaultRecovery)
    }

    /// A gateway Nous hosts (`<name>.agents.nousresearch.com`, as `CloudGatewayFlow.isCloud`).
    static func nousHosted(_ url: URL?) -> Bool {
        OmniEdition.allowsNousCloud && url?.host?.lowercased().hasSuffix(".agents.nousresearch.com") == true   // [omni]
    }

    /// The card's two lines; nil when it is hidden (no address known and the Keychain is the reason: the title and
    /// words already say what happened, and "could not be read" would contradict "Unlock Your iPhone").
    /// `label` is the name given on this phone; `accountName` is the username, or "Nous account".
    static func card(reason: String?, url: URL?, label: String?, accountName: String?) -> Card? {
        guard let url else {
            return keychainReasons.contains(reason ?? "") ? nil : Card(name: unnamedCard, detail: unreadableDetail)
        }
        let given = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let friendly = GatewayNaming.friendlyName(url)
        let name = !given.isEmpty ? given : friendly == GatewayNaming.unnamed ? unnamedCard : friendly
        var host = GatewayNaming.host(url, port: true)
        if host.isEmpty { host = url.absoluteString.removingPercentEncoding ?? url.absoluteString }
        let detail = [host, accountName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""].filter { !$0.isEmpty }
            .joined(separator: " · ")
        return Card(name: name, detail: detail)
    }

    /// The card's name for a gateway with no name of its own (an IP address, localhost): the computer, not "Your
    /// Gateway" (UX study #24; the switcher and Settings › Gateway keep their own word).
    static let unnamedCard = HostWord.sentence

    /// Failed Keychain reads after which a saved sign-in that still can't be opened offers "Sign In Again" too.
    static let unavailableReadsBeforeSignIn = 3

    /// "Change Address or Sign In" needs an address to start from; "Sign In Again" is for an unreadable sign-in, or
    /// one the Keychain still can't open after `unavailableReadsBeforeSignIn` reads (never a locked phone: unlocking
    /// fixes that). Either way it asks first, drafts kept aside.
    static func showsDifferentGateway(hasAddress: Bool) -> Bool { hasAddress }
    static func showsSignInAgain(reason: String?, failedReads: Int = 0) -> Bool {
        reason == keychainUnreadable || (reason == keychainUnavailable && failedReads >= unavailableReadsBeforeSignIn)
    }

    /// `Trying Again in N s`: a no-break space before `s`, N never below 1.
    static func countdown(_ seconds: TimeInterval) -> String {
        "Trying Again in \(max(1, Int(seconds.rounded(.up))))\u{00A0}s"
    }
}
