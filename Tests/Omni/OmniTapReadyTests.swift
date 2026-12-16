// [tap-ready] Opening a chat from a tapped alert: the return finds a token that still works and a standby ticket that
// is still good (renewed on the way out, and again when a quiet push wakes the app), and each step of the open
// lands on one timeline in the phone's log (TapTimeline).

import Foundation
import Synchronization
import Testing
@testable import HermesHQNative

nonisolated final class TapLines: Sendable {
    private let lines = Mutex<[String]>([])
    func add(_ line: String) { lines.withLock { $0.append(line) } }
    var all: [String] { lines.withLock { $0 } }
}

@Suite struct OmniTapReadyTests {
    private let t0: Double = 1_800_000_000

    private func omniToken(lifetime: Double = 600, refresh: String = "r1", obtained: Bool = true) -> NousTokens {
        NousTokens(accessToken: "a1", refreshToken: refresh, expiresAt: t0 + lifetime, userId: "u1",
                   obtainedAt: obtained ? t0 : nil)
    }

    // MARK: Token rules

    @Test func goingAwayRenewsATokenWithLessThanEightMinutesLeft() {
        let token = omniToken()
        #expect(!token.renewsForAway(now: t0 + 60), "a token a minute old covers the trip")
        #expect(!token.renewsForAway(now: t0 + 119))
        #expect(token.renewsForAway(now: t0 + 121), "two minutes old: it would lapse during a 9-minute trip")
        #expect(token.renewsForAway(now: t0 + 400))
        #expect(token.renewsForAway(now: t0 + 700), "expired")
        #expect(!omniToken(refresh: "").renewsForAway(now: t0 + 400), "nothing to renew with")
        // An hour-long token is renewed on the way out only in its last eight minutes (or past half its life).
        let long = omniToken(lifetime: 3600)
        #expect(!long.renewsForAway(now: t0 + 600))
        #expect(long.renewsForAway(now: t0 + 1800))
    }

    @Test func aReturnStartsTheRenewalWithTwoMinutesLeft() {
        let token = omniToken()
        #expect(!token.renewsOnReturn(now: t0 + 300))
        #expect(!token.renewsOnReturn(now: t0 + 470))
        #expect(token.renewsOnReturn(now: t0 + 490), "under two minutes left")
        #expect(token.renewsOnReturn(now: t0 + 560))
        #expect(token.renewsOnReturn(now: t0 + 900))
    }

    @Test func secondsLeftIsTheTokensOwnExpiry() {
        #expect(omniToken().secondsLeft(now: t0 + 100) == 500)
        #expect(omniToken().secondsLeft(now: t0 + 700) == -100)
        #expect(NousTokens(accessToken: "a", refreshToken: "r", expiresAt: 0, userId: "u").secondsLeft(now: t0) == nil)
    }

    // MARK: Timeline

    @Test func aTapsStepsLogOnceEachOnTheReturnsClock() {
        let sink = TapLines()
        let timeline = TapTimeline(write: { sink.add($0) })
        let start = ContinuousClock.now
        timeline.began("return", at: start)
        // The alert's reply is drawn as the app comes forward, before the tap names the chat: held for the tap.
        timeline.mark("painted", chat: "s1", detail: "alert reply drawn", at: start + .milliseconds(20))
        timeline.mark("painted", chat: "s2", at: start + .milliseconds(21))
        #expect(sink.all.isEmpty)
        timeline.tapped(chat: "s1", alertAge: 412, at: start + .milliseconds(30))
        timeline.mark("token", detail: "renewed in 1690 ms (reads waited)", at: start + .milliseconds(1712))
        timeline.mark("token", detail: "again", at: start + .milliseconds(1800))
        timeline.mark("rows", chat: "s2", at: start + .milliseconds(2000))
        timeline.mark("rows", chat: "s1", detail: "tail read", at: start + .milliseconds(2950))
        timeline.mark("settled", chat: "s1", at: start + .seconds(61))
        let lines = sink.all
        #expect(lines.count == 4, "tap, painted, token, rows: \(lines)")
        #expect(lines.first?.hasPrefix("tap \(AppLog.tag("s1")) (return): 30 ms after the return, alert 412 s old") == true)
        #expect(lines.contains("painted \(AppLog.tag("s1")): 20 ms after the return, alert reply drawn"))
        #expect(lines.contains("token: 1712 ms after the return, renewed in 1690 ms (reads waited)"))
        #expect(lines.contains("rows \(AppLog.tag("s1")): 2950 ms after the return, tail read"))
        #expect(!lines.contains { $0.contains(AppLog.tag("s2")) }, "another chat's steps are not this tap's")
        #expect(timeline.tappedChat == "s1")
    }

    @Test func aPlainReturnLogsTheAppsStepsAndALaunchKeepsItsClock() {
        let sink = TapLines()
        let timeline = TapTimeline(write: { sink.add($0) })
        let start = ContinuousClock.now
        timeline.began("launch", at: start)
        timeline.began("return", at: start + .milliseconds(80))     // the launch's scene coming forward
        timeline.mark("socket", at: start + .milliseconds(900))
        timeline.mark("rows", chat: "s1", at: start + .milliseconds(950))   // no tap: a chat's own steps wait
        #expect(sink.all == ["socket: 900 ms after the launch"])
        // A tap with the app already in front (a banner) starts its own clock.
        timeline.tapped(chat: "s3", at: start + .seconds(30))
        #expect(sink.all.last == "tap \(AppLog.tag("s3")) (tap): 0 ms after the tap")
    }
}

// [tap-ready] A quiet push wakes the app while away: the client mints a fresh standby when the kept one is running
// low (here the gateway grants 200 s, under the 240 s kept), and answers once done; in front it does nothing.
@Suite(.serialized) struct OmniTapReadyStandbyTests {
    nonisolated private static func isTicket(_ r: LoopbackHTTP.Request) -> Bool { r.path == "/api/auth/ws-ticket" }

    @Test func aWakeUpWhileAwayMintsAFreshStandby() async throws {
        let minted = Mutex(0)
        let server = try LoopbackHTTP { request in
            switch (request.method, request.path) {
            case ("POST", "/api/auth/ws-ticket"):
                let n = minted.withLock { n in n += 1; return n }
                let standby = String(decoding: request.body, as: UTF8.self).contains("ttl_seconds")
                return (200, Data("{\"ticket\":\"t-\(n)\",\"ttl_seconds\":\(standby ? 200 : 30)}".utf8))
            default: return (404, Data(#"{"detail":"Not Found"}"#.utf8))
            }
        }
        let port = try await server.start()
        defer { server.stop() }
        let vault = Fixtures.testVault("tap-ready-woken")
        let client = LiveGatewayClient(stored: StoredAccount(url: "http://127.0.0.1:\(port)", username: "tester"),
                                       transport: HTTPTransport(), vault: vault, verified: false, watchNetwork: false)
        defer { client.shutdown(); vault.removeAll() }
        try await eventually(within: 5, "the first dial's ticket") { server.requests.contains { Self.isTicket($0) } }
        // Only standby mints ask for a life (`ttl_seconds`); the dial's own retries (no socket route here) don't count.
        let standbys: @Sendable () -> Int = { server.requests.filter { Self.isTicket($0) && String(decoding: $0.body, as: UTF8.self).contains("ttl_seconds") }.count }

        // In front: nothing to prepare, and it answers at once.
        await client.prepareForReturn()
        #expect(standbys() == 0)

        await client.debugConnection.handle(.enteredBackground(granted: true))
        try await eventually(within: 5, "the standby mint") { standbys() == 1 }
        try await Task.sleep(for: .milliseconds(300))                  // the mint's answer kept as the standby
        await client.debugConnection.handle(.backgroundExpired)

        await client.prepareForReturn()
        #expect(standbys() == 2, "a fresh standby: the kept one had under 240 s of use")
    }
}
