// [omni-sign-in] The words of Sign in with Omni on the sign-in form (HermesKit/Net/OmniSignIn.swift does the work).

import Foundation

nonisolated enum OmniSignInCopy {
    /// Every Omni build offers it (the client edition and the operator one): the website decides which agents a login gets.
    static let offered = true
    static let button = "Sign in with Omni"
    /// The form's subtitle while the address fields are folded away under Other Ways (the address wording returns once
    /// they open).
    static let subtitle = "Use your Omni account to connect to your agents."
    static var lead: String { "Use your Omni account. Your agents are added to this \(DeviceWord.name) automatically." }
    static let otherWays = "Other Ways to Connect"
    static let hideOtherWays = "Hide Other Ways"
}
