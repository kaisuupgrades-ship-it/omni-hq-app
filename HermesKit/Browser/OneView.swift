// [one-view] Jon (2026-12-14): one live view, Watch Browser's. When the agent's computer says a bot's browser is the
// Chrome on that bot's own desktop (`GET /api/plugins/omni_app_backend/one-view`), Watch Browser is the only live
// view: its Whole Desktop button shows the rest of that desktop (an app that isn't the browser, keys, Latest
// Screenshots) and the Screen's own entries (Bots menu, chat ⋯, Bot Info) are hidden, every way into the Screen opening
// Watch Browser instead. An agent without the route (404, an older server) keeps both views as before.

import Foundation

nonisolated enum OneView {
    static let path = "/api/plugins/omni_app_backend/one-view"
    /// Watch Browser's button to the whole desktop, and the Screen's button back.
    static let desktopTitle = "Whole Desktop"
    static let browserTitle = "Browser"

    /// The profiles whose browser is the Chrome on their Screen desktop: `{"one_view": true, "profiles": [...]}`.
    /// nil when the answer is not that shape (keep what is known). `one_view: false` is an empty set.
    static func profiles(from data: Data) -> Set<String>? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let on = object["one_view"] as? Bool else { return nil }
        guard on else { return [] }
        guard let list = object["profiles"] as? [Any] else { return nil }
        return Set(list.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
    }

    /// A chat's empty profile is the main bot's.
    static func key(_ profile: String) -> String { profile.isEmpty ? "default" : profile }

    /// The answer to a failed read: a 404/405 (no Omni backend, or one without the route) is "no bot", anything else
    /// (offline, a slow agent) keeps what was known.
    static func profilesAfterFailure(status: Int?) -> Set<String>? {
        guard let status else { return nil }
        return status == 404 || status == 405 ? [] : nil
    }
}

/// What each agent last said, kept across launches so the menus are right before the first read lands.
@MainActor final class OneViewStore {
    static let shared = OneViewStore()
    static let defaultsKey = "omni.oneView.profiles"

    private let defaults: UserDefaults
    private var byAccount: [String: Set<String>]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.dictionary(forKey: Self.defaultsKey) as? [String: [String]] ?? [:]
        byAccount = saved.mapValues(Set.init)
    }

    func isOn(account: String?, profile: String) -> Bool {
        guard let account else { return false }
        return byAccount[account]?.contains(OneView.key(profile)) ?? false
    }

    func profiles(account: String) -> Set<String> { byAccount[account] ?? [] }

    func set(_ profiles: Set<String>, account: String) {
        guard byAccount[account] != profiles else { return }
        byAccount[account] = profiles
        defaults.set(byAccount.mapValues { $0.sorted() }, forKey: Self.defaultsKey)
    }
}
