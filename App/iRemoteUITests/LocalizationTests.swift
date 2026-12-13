// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// The app in a language other than the one it is written in.
final class LocalizationTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// The app and each package have a catalog of their own, so one text of each is checked: the
    /// library's title is the app's, the failure's message and button are iRemoteKit's.
    @MainActor
    func testGermanComesFromTheAppAndFromItsPackages() throws {
        let library = XCUIApplication.iRemote(language: "de")
        library.staticTexts["In diesem Netzwerk"].waitToExist()
        library.terminate()

        let session = XCUIApplication.iRemote(scenario: "vpn-failed", autoConnect: true, language: "de")
        session.staticTexts["Der VPN-Server hat nicht geantwortet."].waitToExist()
        session.buttons["Erneut versuchen"].waitToExist()
    }
}
