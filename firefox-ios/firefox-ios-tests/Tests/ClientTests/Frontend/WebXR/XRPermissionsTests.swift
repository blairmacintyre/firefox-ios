// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest
import XRKit

@testable import Client

@MainActor
final class XRPermissionsTests: XCTestCase {
    private let origin = "https://example.com"

    // MARK: - choices

    func test_choices_minimalRequest_offersAllowAndDeny() {
        let levels = XRPermissionPrompt.choices(for: .minimal).map(\.authorization)

        XCTAssertEqual(levels, [.minimal, .denied])
    }

    func test_choices_notDeterminedRequest_treatedAsMinimal() {
        let levels = XRPermissionPrompt.choices(for: .notDetermined).map(\.authorization)

        XCTAssertEqual(levels, [.minimal, .denied])
    }

    func test_choices_worldSensingRequest_offersWorldSensingAndBasic() {
        let levels = XRPermissionPrompt.choices(for: .worldSensing).map(\.authorization)

        XCTAssertEqual(levels, [.worldSensing, .minimal, .denied])
    }

    func test_choices_cameraRequest_offersEveryLevel() {
        let levels = XRPermissionPrompt.choices(for: .videoCameraAccess).map(\.authorization)

        XCTAssertEqual(levels, [.videoCameraAccess, .worldSensing, .minimal, .denied])
    }

    func test_message_includesOrigin() {
        let request = XRSessionRequest(origin: origin, requested: .worldSensing, useGeoAlignment: false)

        XCTAssertTrue(XRPermissionPrompt.message(for: request).contains(origin))
    }

    // MARK: - XRPermissionStore

    func test_store_nothingRemembered_returnsNil() {
        let subject = XRPermissionStore()

        XCTAssertNil(subject.authorization(for: request(.minimal), isPrivate: false))
    }

    func test_store_rememberedGrant_coversSameRequest() {
        var subject = XRPermissionStore()

        subject.remember(.worldSensing, for: request(.worldSensing), isPrivate: false)

        XCTAssertEqual(subject.authorization(for: request(.worldSensing), isPrivate: false), .worldSensing)
    }

    func test_store_rememberedGrant_isCappedAtNarrowerRequest() {
        var subject = XRPermissionStore()

        subject.remember(.videoCameraAccess, for: request(.videoCameraAccess), isPrivate: false)

        XCTAssertEqual(subject.authorization(for: request(.minimal), isPrivate: false), .minimal)
    }

    func test_store_partialGrant_isReusedForSameRequest() {
        var subject = XRPermissionStore()

        subject.remember(.minimal, for: request(.worldSensing), isPrivate: false)

        XCTAssertEqual(subject.authorization(for: request(.worldSensing), isPrivate: false), .minimal)
    }

    func test_store_broaderRequest_asksAgain() {
        var subject = XRPermissionStore()

        subject.remember(.minimal, for: request(.minimal), isPrivate: false)

        XCTAssertNil(subject.authorization(for: request(.worldSensing), isPrivate: false))
    }

    func test_store_refusal_isNotRemembered() {
        var subject = XRPermissionStore()
        subject.remember(.minimal, for: request(.minimal), isPrivate: false)

        subject.remember(.denied, for: request(.minimal), isPrivate: false)

        XCTAssertNil(subject.authorization(for: request(.minimal), isPrivate: false))
    }

    func test_store_privateAndNormalTabs_areSeparate() {
        var subject = XRPermissionStore()

        subject.remember(.minimal, for: request(.minimal), isPrivate: true)

        XCTAssertNil(subject.authorization(for: request(.minimal), isPrivate: false))
        XCTAssertEqual(subject.authorization(for: request(.minimal), isPrivate: true), .minimal)
    }

    func test_store_otherOrigin_isNotCovered() {
        var subject = XRPermissionStore()

        subject.remember(.minimal, for: request(.minimal), isPrivate: false)

        let other = XRSessionRequest(origin: "https://other.example", requested: .minimal, useGeoAlignment: false)
        XCTAssertNil(subject.authorization(for: other, isPrivate: false))
    }

    private func request(_ requested: XRAuthorization) -> XRSessionRequest {
        XRSessionRequest(origin: origin, requested: requested, useGeoAlignment: false)
    }
}
