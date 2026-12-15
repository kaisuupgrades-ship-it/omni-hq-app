// [local-first] A reply too long for its alert still reaches the phone whole, before the alert shows. The hermes-hq-push
// add-on (localFirst, 0.9.103+) seals a reply's whole text into its alert when it fits Apple's 4 KB; when it doesn't, the
// alert says so (`dispatch.long`) and carries a fetch pass (`dispatch.fetch`): a short-lived bearer that opens only the
// add-on's GET /fetch route, only for this phone's own alerts, for a day. The notification extension reads the reply's
// stored row with it inside its ~30 s, sealed with this phone's own key, and keeps it in the reply inbox
// (PushReplyInbox), so the chat shows the whole reply with no network when it opens. A pass that expired, a gateway this
// extension can't reach, or no answer in time: the alert shows as it came and the chat keeps the alert's preview
// until the app reads the row itself.
//
// Where the gateway is: the app writes each account's address here when it registers for push (PushFetchHosts), in the
// Keychain group the app and the extension share. Never a credential: the pass rides in the sealed alert.
// Pure apart from the Keychain and the one request: unit-tested. Never logs words, passes or addresses.

import Foundation
import Security

nonisolated enum PushFetchHosts {
    nonisolated struct Host: Codable, Equatable, Sendable {
        var url: String
        var route: String
    }

    static let service = "ai.hermes.hq.push-fetch-host"

    private static func item(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    /// Keeps (or updates) where `account`'s gateway is. True when kept.
    @discardableResult static func save(_ host: Host, account: String) -> Bool {
        guard !account.isEmpty, let data = try? JSONEncoder().encode(host) else { return false }
        if read(account) == host { return true }
        let key = item(account)
        if SecItemUpdate(key as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecSuccess { return true }
        var add = key
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func read(_ account: String) -> Host? {
        guard !account.isEmpty else { return nil }
        var query = item(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Host.self, from: data)
    }

    static func remove(_ account: String) { SecItemDelete(item(account) as CFDictionary) }

    static func removeAll() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary)
    }
}

nonisolated enum PushFetch {
    /// How long the extension waits for the row: well inside the ~30 s iOS gives it, with room to show the alert after.
    static let timeout: TimeInterval = 12

    nonisolated struct Plan: Equatable, Sendable {
        var url: URL
        var pass: String
        var session: String
        var profile: String?
        var account: String?
        var row: Int
    }

    /// The message kinds whose reply the phone keeps (a finished reply's alert, or a quiet message push).
    static func keepsReply(_ kind: String?) -> Bool { kind == "turnDone" || kind == "sync" }

    /// What to read for a message push whose reply didn't fit (`long`), from the opened payload; nil for any other push,
    /// one that already carries the whole text, a card's, previews off (no row or pass), or an account with no address.
    static func plan(_ info: [AnyHashable: Any], host: (String) -> PushFetchHosts.Host? = PushFetchHosts.read) -> Plan? {
        guard let dispatch = info["dispatch"] as? [String: Any], keepsReply(dispatch["kind"] as? String),
              dispatch["card"] == nil, dispatch["long"] != nil,
              ChatTextLite.blank(dispatch["text"] as? String),
              let session = dispatch["session"] as? String, PushReplyInbox.validSession(session),
              let pass = dispatch["fetch"] as? String, validPass(pass),
              let account = dispatch["account"] as? String, !account.isEmpty, let found = host(account) else { return nil }
        let row = (dispatch["row"] as? Int) ?? (dispatch["row"] as? NSNumber)?.intValue ?? 0
        guard row > 0 else { return nil }
        let profile = (dispatch["profile"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        guard let url = url(found, session: session, profile: profile, row: row) else { return nil }
        return Plan(url: url, pass: pass, session: session, profile: profile, account: account, row: row)
    }

    /// A pass as the add-on mints them: `hqpf1.<device>.<expiry>.<signature>`, nothing that could break a header.
    static func validPass(_ pass: String) -> Bool {
        let parts = pass.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts[0] == "hqpf1" && pass.count <= 160
            && pass.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "." || $0 == "-" }
    }

    /// `<gateway><route>/fetch?profile=&session=&row=`; nil for an address that isn't http(s).
    static func url(_ host: PushFetchHosts.Host, session: String, profile: String?, row: Int) -> URL? {
        var base = host.url
        while base.hasSuffix("/") { base.removeLast() }
        guard var parts = URLComponents(string: base + host.route + "/fetch"),
              let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http", parts.host?.isEmpty == false else { return nil }
        parts.queryItems = [URLQueryItem(name: "profile", value: profile ?? "default"), URLQueryItem(name: "session", value: session),
                            URLQueryItem(name: "row", value: String(row))]
        return parts.url
    }

    static func request(_ plan: Plan) -> URLRequest {
        var request = URLRequest(url: plan.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "GET"
        request.setValue("Bearer " + plan.pass, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// The reply's whole text from the add-on's sealed answer (`{"seal": …}` → `{"rows": [{row, session, text}]}`),
    /// only when it is the row asked for, in the chat asked for.
    static func text(from data: Data, plan: Plan, keys: [Data]) -> String? {
        guard let outer = (try? JSONSerialization.jsonObject(with: data)) as? [AnyHashable: Any],
              let inner = PushSeal.open(outer, keys: keys), let rows = inner["rows"] as? [[String: Any]] else { return nil }
        for row in rows {
            let id = (row["row"] as? Int) ?? (row["row"] as? NSNumber)?.intValue ?? 0
            guard id == plan.row, row["session"] as? String == plan.session, let text = row["text"] as? String else { continue }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty || trimmed.count > PushReplyInbox.textLimit ? nil : trimmed
        }
        return nil
    }

    /// The inbox entry for a fetched reply.
    static func entry(_ plan: Plan, text: String, now: Date = Date()) -> PushReplyInbox.Entry {
        PushReplyInbox.Entry(session: plan.session, profile: plan.profile, account: plan.account, text: text, row: plan.row,
                             at: now.timeIntervalSince1970)
    }

    nonisolated enum Outcome: String, Sendable { case kept, expired, refused, unreachable, unreadable }

    /// Reads the row and keeps it in the reply inbox. Never throws; bounded by `timeout`.
    static func run(_ plan: Plan, keys: [Data], inbox: PushReplyInbox = .shared, session: URLSession = .shared) async -> Outcome {
        do {
            let (data, response) = try await session.data(for: request(plan))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { return status == 401 ? .expired : .refused }
            guard let text = text(from: data, plan: plan, keys: keys) else { return .unreadable }
            return inbox.keep(entry(plan, text: text)) ? .kept : .unreadable
        } catch {
            return .unreachable
        }
    }
}

/// The one text rule the extension needs (ChatText lives in the app only).
nonisolated enum ChatTextLite {
    static func blank(_ text: String?) -> Bool { (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
