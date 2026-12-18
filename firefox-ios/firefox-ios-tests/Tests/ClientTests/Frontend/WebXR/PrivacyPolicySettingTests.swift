// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import XCTest

@testable import Client

@MainActor
final class PrivacyPolicySettingTests: XCTestCase {
    override func setUp() {
        super.setUp()
        MozillaServices.enabled = false
    }

    override func tearDown() {
        MozillaServices.enabled = false
        super.tearDown()
    }

    func test_url_withoutMozillaServices_isWebXRBrowserPolicy() {
        let setting = PrivacyPolicySetting(theme: LightTheme(), settingsDelegate: nil)

        XCTAssertEqual(setting.url, PrivacyPolicySetting.webXRBrowserPolicy)
        XCTAssertEqual(setting.url?.host, "github.com")
    }

    func test_url_withMozillaServices_isMozillaNotice() {
        MozillaServices.enabled = true
        let setting = PrivacyPolicySetting(theme: LightTheme(), settingsDelegate: nil)

        XCTAssertEqual(setting.url?.host, "www.mozilla.org")
    }
}
