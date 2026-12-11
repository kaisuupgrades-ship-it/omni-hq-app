// [omni-sign-in] The welcome has one button, Sign in with Omni; the setup guide and the address form are on its long
// press (App/Onboarding/WelcomeView.swift `WelcomeOtherWays`), under the old buttons' ids.

import XCTest

extension XCTestCase {
    /// Before tapping one of the long press's ways, opens it from the welcome's Sign in with Omni.
    @MainActor func openWelcomeMenu(for id: String, in app: XCUIApplication = XCUIApplication()) {
        guard id == "onboarding.welcome.start" || id == "onboarding.welcome.address", !app.buttons[id].exists else { return }
        let omni = app.buttons["onboarding.welcome.omni"]
        guard omni.waitForExistence(timeout: 8) else { return }
        omni.press(forDuration: 1.2)
        _ = app.buttons[id].waitForExistence(timeout: 4)
    }
}
