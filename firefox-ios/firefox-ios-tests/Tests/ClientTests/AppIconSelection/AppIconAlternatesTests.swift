// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest
@testable import Client

final class AppIconAlternatesTests: XCTestCase {
    func testBundleDeclaresAlternateIcons_withAlternates_returnsTrue() {
        let info: [String: Any] = ["CFBundleIcons": ["CFBundleAlternateIcons": ["AppIcon_Alt": [:]]]]
        XCTAssertTrue(AppIcon.bundleDeclaresAlternateIcons(infoDictionary: info))
    }

    func testBundleDeclaresAlternateIcons_withoutAlternates_returnsFalse() {
        XCTAssertFalse(AppIcon.bundleDeclaresAlternateIcons(infoDictionary: ["CFBundleIcons": [:]]))
        XCTAssertFalse(AppIcon.bundleDeclaresAlternateIcons(infoDictionary: nil))
    }

    func testMainBundle_shipsNoAlternateIcons() {
        XCTAssertFalse(AppIcon.bundleDeclaresAlternateIcons())
    }
}
