// [reply-inbox] Every finished reply's alert leaves its reply on the phone as it arrives. The notification extension
// opens each sealed alert before iOS shows it; when it carries the reply's whole text and stored row (`dispatch.text`,
// `dispatch.row`: the hermes-hq-push add-on sends them only with Show Previews on), the extension keeps that reply here,
// newest per chat. The app reads it as it comes forward, at launch and when a chat comes on screen, and draws it in its
// chat at once (PushReplyPeek: matched to the stored row by id once the chat's rows are read), with no network, whether
// or not the alert was tapped, and even after it was cleared from Notification Center.
//
// Where: the Keychain group the app and the extension already share (as PushFaces and BotMutes); the extension has no
// App Group of its own, and the app's transcript cache lives in the app's own container. One item per chat, readable
// after the first unlock (an alert on a locked phone is kept too), this device only. Previews off: the alert carries no
// reply words, so nothing is kept. Never logged (only counts).
// Pure apart from the Keychain calls: unit-tested.

import Foundation
import Security

nonisolated struct PushReplyInbox: Sendable {
    nonisolated struct Entry: Codable, Sendable, Equatable {
        var session: String
        var profile: String?
        var account: String?
        var text: String
        var row: Int
        /// When the alert arrived (seconds since 1970).
        var at: Double
    }

    static let shared = PushReplyInbox(service: "ai.hermes.hq.reply-inbox")

    /// A reply kept longer than this is dropped unread (the chat has long been read since, on this phone or another).
    static let lifetime: TimeInterval = 24 * 60 * 60
    /// The longest reply text kept (an alert's payload is 4 KB at most; this only guards the Keychain).
    static let textLimit = 16_000
    /// The most chats kept; the oldest go first.
    static let maxChats = 48

    let service: String

    // MARK: Pure

    /// The reply a finished-reply alert carries (its opened payload); nil for any other alert, a card's, one without the
    /// whole text or the row (previews off, or a reply too long for the payload), or a session id that isn't one.
    static func entry(from info: [AnyHashable: Any], now: Date = Date()) -> Entry? {
        // [local-first] A quiet message push (kind "sync": a reply that doesn't alert) is kept the same way.
        guard let dispatch = info["dispatch"] as? [String: Any], PushFetch.keepsReply(dispatch["kind"] as? String),
              dispatch["card"] == nil, let session = dispatch["session"] as? String, validSession(session),
              let raw = dispatch["text"] as? String else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= textLimit else { return nil }
        let row = (dispatch["row"] as? Int) ?? (dispatch["row"] as? NSNumber)?.intValue ?? 0
        guard row > 0 else { return nil }
        func named(_ key: String) -> String? { (dispatch[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        return Entry(session: session, profile: named("profile"), account: named("account"), text: text, row: row,
                     at: now.timeIntervalSince1970)
    }

    /// A stored session id as the gateway writes them: short, no path or control characters.
    static func validSession(_ s: String) -> Bool {
        !s.isEmpty && s.count <= 200 && s.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "-_.:".unicodeScalars.contains($0) }
    }

    /// Whether `new` replaces `kept` for the same chat: a later row (a reply the chat wrote after it), or the same row
    /// arriving again (a corrected alert).
    static func replaces(_ new: Entry, _ kept: Entry?) -> Bool {
        guard let kept else { return true }
        return new.row >= kept.row
    }

    /// The entries still worth drawing, newest first, at most `maxChats`.
    static func live(_ entries: [Entry], now: Date = Date()) -> (kept: [Entry], dropped: [Entry]) {
        let sorted = entries.sorted { $0.at > $1.at }
        var kept: [Entry] = [], dropped: [Entry] = []
        for e in sorted {
            if now.timeIntervalSince1970 - e.at >= lifetime || kept.count >= maxChats { dropped.append(e) } else { kept.append(e) }
        }
        return (kept, dropped)
    }

    // MARK: Keychain

    private func item(_ session: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: session]
    }

    /// Keeps the reply `info` carries (the extension, as each alert arrives). True when one was kept.
    @discardableResult func keep(_ info: [AnyHashable: Any], now: Date = Date()) -> Bool {
        guard let entry = Self.entry(from: info, now: now) else { return false }
        return keep(entry)
    }

    @discardableResult func keep(_ entry: Entry) -> Bool {
        guard Self.validSession(entry.session), Self.replaces(entry, read(entry.session)),
              let data = try? JSONEncoder().encode(entry) else { return false }
        let key = item(entry.session)
        if SecItemUpdate(key as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecSuccess { return true }
        var add = key
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    func read(_ session: String) -> Entry? {
        var query = item(session)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Entry.self, from: data)
    }

    /// The chats with a reply kept (their session ids).
    func sessions() -> [String] {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let items = result as? [[String: Any]] else { return [] }
        return items.compactMap { $0[kSecAttrAccount as String] as? String }
    }

    /// Every reply still worth drawing, newest first; old ones (and any past `maxChats`) are removed as they are found.
    func all(now: Date = Date()) -> [Entry] {
        let (kept, dropped) = Self.live(sessions().compactMap { read($0) }, now: now)
        for e in dropped { remove(e.session) }
        return kept
    }

    func remove(_ session: String) {
        SecItemDelete(item(session) as CFDictionary)
    }

    func removeAll() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary)
    }
}
