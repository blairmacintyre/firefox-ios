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

    func test_features_listOneItemPerRequestedLevel() {
        XCTAssertEqual(XRPermissionPrompt.features(for: .notDetermined).map(\.text), [XRStrings.featureMinimal])
        XCTAssertEqual(
            XRPermissionPrompt.features(for: .worldSensing).map(\.text),
            [XRStrings.featureMinimal, XRStrings.featureWorldSensing]
        )
        XCTAssertEqual(
            XRPermissionPrompt.features(for: .videoCameraAccess).map(\.text),
            [XRStrings.featureMinimal, XRStrings.featureWorldSensing, XRStrings.featureCamera]
        )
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

        let other = XRSessionRequest(origin: "https://other.example", requested: .minimal)
        XCTAssertNil(subject.authorization(for: other, isPrivate: false))
    }

    func test_savedStore_keepsNormalTabGrantsAcrossInstances() {
        let defaults = makeDefaults()
        var first = XRPermissionStore(defaults: defaults)
        first.remember(.worldSensing, for: request(.worldSensing), isPrivate: false)

        let second = XRPermissionStore(defaults: defaults)

        XCTAssertEqual(second.authorization(for: request(.worldSensing), isPrivate: false), .worldSensing)
        XCTAssertEqual(second.savedSites, [XRSavedSite(origin: origin, granted: .worldSensing)])
    }

    func test_savedStore_keepsPrivateGrantsInMemoryOnly() {
        let defaults = makeDefaults()
        var first = XRPermissionStore(defaults: defaults)
        first.remember(.minimal, for: request(.minimal), isPrivate: true)

        XCTAssertEqual(first.authorization(for: request(.minimal), isPrivate: true), .minimal)
        XCTAssertTrue(first.savedSites.isEmpty)
        XCTAssertNil(XRPermissionStore(defaults: defaults).authorization(for: request(.minimal), isPrivate: true))
    }

    func test_savedStore_refusalRemovesSavedGrant() {
        let defaults = makeDefaults()
        var subject = XRPermissionStore(defaults: defaults)
        subject.remember(.minimal, for: request(.minimal), isPrivate: false)

        subject.remember(.denied, for: request(.minimal), isPrivate: false)

        XCTAssertTrue(subject.savedSites.isEmpty)
    }

    func test_savedStore_forgetAndForgetAll() {
        let defaults = makeDefaults()
        var subject = XRPermissionStore(defaults: defaults)
        subject.remember(.minimal, for: request(.minimal), isPrivate: false)
        let other = XRSessionRequest(origin: "https://other.example", requested: .minimal)
        subject.remember(.minimal, for: other, isPrivate: false)

        subject.forget(origin: origin)
        XCTAssertEqual(subject.savedSites.map(\.origin), ["https://other.example"])

        subject.forgetAll()
        XCTAssertTrue(subject.savedSites.isEmpty)
    }

    func test_name_ofEachGrantedLevel() {
        XCTAssertEqual(XRPermissionPrompt.name(of: .minimal), XRStrings.levelMinimal)
        XCTAssertEqual(XRPermissionPrompt.name(of: .worldSensing), XRStrings.levelWorldSensing)
        XCTAssertEqual(XRPermissionPrompt.name(of: .videoCameraAccess), XRStrings.levelCamera)
    }

    // MARK: - XRPermissionViewController

    func test_prompt_choice_answersWithRememberSwitch() {
        var answers: [XRPermissionAnswer] = []
        let subject = XRPermissionViewController(request: request(.worldSensing), offersRemember: true) {
            answers.append($0)
        }
        subject.loadViewIfNeeded()
        subject.rememberSwitch.isOn = false

        subject.choose(.worldSensing)
        subject.choose(.minimal)

        XCTAssertEqual(answers, [XRPermissionAnswer(authorization: .worldSensing, remember: false)])
    }

    func test_prompt_offersOneButtonPerChoice() {
        let subject = XRPermissionViewController(request: request(.videoCameraAccess), offersRemember: true) { _ in }
        subject.loadViewIfNeeded()

        XCTAssertEqual(subject.choiceButtons.count, XRPermissionPrompt.choices(for: .videoCameraAccess).count)
    }

    func test_prompt_dismissedWithoutChoice_refuses() {
        var answers: [XRPermissionAnswer] = []
        let subject = XRPermissionViewController(request: request(.minimal), offersRemember: true) {
            answers.append($0)
        }
        subject.loadViewIfNeeded()

        subject.viewDidDisappear(false)

        XCTAssertEqual(answers.map(\.authorization), [.denied])
    }

    func test_prompt_inPrivateTab_alwaysRemembersForTheSession() {
        var answers: [XRPermissionAnswer] = []
        let subject = XRPermissionViewController(request: request(.minimal), offersRemember: false) {
            answers.append($0)
        }
        subject.loadViewIfNeeded()
        subject.rememberSwitch.isOn = false

        subject.choose(.minimal)

        XCTAssertEqual(answers, [XRPermissionAnswer(authorization: .minimal, remember: true)])
        XCTAssertNil(subject.rememberSwitch.superview)
    }

    private func makeDefaults() -> UserDefaults {
        let name = "XRPermissionsTests"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    private func request(_ requested: XRAuthorization) -> XRSessionRequest {
        XRSessionRequest(origin: origin, requested: requested)
    }
}
