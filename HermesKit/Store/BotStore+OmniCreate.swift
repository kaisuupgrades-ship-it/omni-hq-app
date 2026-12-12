// [omni-newbot] New Bot on an Omni agent: the agent's own computer makes the bot (another profile there, sharing its
// connected apps, model and tools) as a background job this phone polls, so the sheet shows each step and never spins
// past its deadline. Agents without the Omni backend (its routes answer 404) keep the gateway's `profiles.create`.

import Foundation

/// What New Bot is doing now, for the sheet (set by `BotStore.createBot`).
@MainActor @Observable
final class NewBotProgress {
    static let shared = NewBotProgress()
    var step: String?
}

nonisolated struct OmniBotJob: Decodable, Sendable {
    var id: String
    var name: String?
    var state: String
    var step: String?
    var error: String?
    var refused: Bool?
}

/// The agent's own limits for extra bots (`GET /api/plugins/omni_app_backend/bots/policy`).
nonisolated struct OmniBotPolicy: Decodable, Sendable, Equatable {
    var staff: Bool
    var count: Int
    var limit: Int?
    var remaining: Int?
    var canCreate: Bool
    var archive: Bool

    enum CodingKeys: String, CodingKey {
        case staff, count, limit, remaining, archive
        case canCreate = "can_create"
    }
}

nonisolated enum OmniBotBackend {
    static let base = "/api/plugins/omni_app_backend"
    /// How long New Bot waits for the agent's computer before it says so (it usually takes 10–20 s).
    static let deadline: Duration = .seconds(90)
    /// Without the Omni backend, the gateway's own create: a bounded wait, not the upstream 300 s.
    static let gatewayCreateTimeout: Duration = .seconds(120)
    static let slowReason = "Your agent’s computer is taking longer than usual. The bot may still appear in a minute; pull down on Bots to check before trying again."

    static func path(_ tail: String) -> String { base + tail }
}

extension BotStore {
    /// The agent's limits (nil when it has no Omni backend or it couldn't be read).
    func omniBotPolicy() async -> OmniBotPolicy? {
        guard let data = try? await client.rest("GET", OmniBotBackend.path("/bots/policy"), query: [], body: nil, timeout: 15) else { return nil }
        return try? JSONDecoder().decode(OmniBotPolicy.self, from: data)
    }

    /// Step 1 through the agent's Omni backend. Returns false when the agent has none (fall back to `profiles.create`).
    func createViaOmniBackend(slug: String, description: String, soul: String, failTitle: String) async throws -> Bool {
        let progress = NewBotProgress.shared
        progress.step = "Starting…"
        let body = try JSONSerialization.data(withJSONObject: ["name": slug, "description": description, "soul": soul])
        let startData: Data
        do {
            startData = try await client.rest("POST", OmniBotBackend.path("/bots"), query: [], body: body, timeout: 30)
        } catch let error as HTTPError where error.status == 404 || error.status == 405 {
            return false
        } catch let error as HTTPError where [400, 403, 409].contains(error.status) {
            throw NewBotError.inline(Self.restReason(error))
        } catch let error as HTTPError {
            throw BotWriteError(title: failTitle, reason: Self.restReason(error), detail: "HTTP \(error.status)")
        }
        guard var job = try? JSONDecoder().decode(OmniBotJob.self, from: startData) else { return false }
        let deadline = ContinuousClock.now + OmniBotBackend.deadline
        while job.state == "running" {
            progress.step = (job.step.map { $0 + "…" }) ?? "Working…"
            if ContinuousClock.now >= deadline {
                AppLog.note("bots", "create bot \(slug): omni job past its deadline")
                throw BotWriteError(title: failTitle, reason: OmniBotBackend.slowReason)
            }
            try await Task.sleep(for: .seconds(1))
            do {
                let data = try await client.rest("GET", OmniBotBackend.path("/bots/jobs/\(job.id)"), query: [], body: nil, timeout: 15)
                if let next = try? JSONDecoder().decode(OmniBotJob.self, from: data) { job = next }
            } catch let error as HTTPError where error.status == 404 {
                // The agent restarted mid-job: the folder says whether the bot was made.
                if await profileExists(slug) { return true }
                throw BotWriteError(title: failTitle, reason: "Your agent restarted while making the bot. Try again.")
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                continue   // a dropped poll: the deadline still holds
            }
        }
        if job.state == "failed" {
            let reason = job.error ?? BotWriteError.notSavedReason
            if job.refused == true { throw NewBotError.inline(reason) }
            throw BotWriteError(title: failTitle, reason: reason)
        }
        progress.step = "Opening its chat…"
        return true
    }
}
