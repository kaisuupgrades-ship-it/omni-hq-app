// [omni] App Store screenshots (.github/workflows/appstore-shots.yml) against scripts/fixtures/appstore-gateway.py:
// two chats of everyday business work and the agent list, in the client edition. Every name and amount is invented.
// Skips without the fixture's credentials (TEST_RUNNER_HQN_UI_CREDENTIALS), like the rest of TranscriptEndToEndTests.

import XCTest

extension TranscriptEndToEndTests {
    @MainActor private func storeApp(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-hq.voice.tip.talk", "YES", "-dispatch.notifications.asked", "YES", "-HQDebugDesktopLook", "NO",
                               "-omni.appRole", "client"] + args
        app.launch()
        return app
    }

    @MainActor private func storeChat(_ account: FixtureAccount, preset name: String, waitFor text: String, shotName: String) throws {
        try preset(account, name)
        var app = storeApp(["-HQDebugOpenBot", "default"])
        var table = app.tables["chat.table"]
        if !table.waitForExistence(timeout: 15) {
            let row = app.cells[Self.botRow]
            if row.waitForExistence(timeout: 8) { row.tap() }
        }
        if !table.waitForExistence(timeout: 8) {
            // The client edition may not open a staff-connected fixture: fall back to the staff launch the other tests use.
            app.terminate()
            app = launch(account)
            table = app.tables["chat.table"]
        }
        XCTAssertTrue(labelled(app, containing: text).waitForExistence(timeout: 15), "the \(name) chat shows")
        sleep(2)
        shot(shotName)
        app.terminate()
    }

    @MainActor func testAS1_AppStoreShots() throws {
        let account = try FixtureAccount.load()
        // Signs in once (staff fallback form: the fixture is reached by address), then every shot launches fresh.
        try preset(account, "appstore-email")
        launch(account).terminate()

        try storeChat(account, preset: "appstore-email", waitFor: "Nothing goes out until", shotName: "appstore-2-email")
        try storeChat(account, preset: "appstore-week", waitFor: "Nothing is sent until", shotName: "appstore-3-week")

        let list = storeApp([])
        let row = list.cells[Self.botRow]
        if !row.waitForExistence(timeout: 15) {
            let back = list.navigationBars.buttons.firstMatch
            if back.waitForExistence(timeout: 5) { back.tap() }
        }
        XCTAssertTrue(row.waitForExistence(timeout: 15), "the agent list shows")
        sleep(2)
        shot("appstore-4-agents")
    }
}
