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

        XCTAssertNil(subject.grant(for: request(.minimal), isPrivate: false)?.authorization)
    }

    func test_store_rememberedGrant_coversSameRequest() {
        var subject = XRPermissionStore()

        subject.remember(XRSessionGrant(authorization: .worldSensing), for: request(.worldSensing), isPrivate: false)

        XCTAssertEqual(subject.grant(for: request(.worldSensing), isPrivate: false)?.authorization, .worldSensing)
    }

    func test_store_rememberedGrant_isCappedAtNarrowerRequest() {
        var subject = XRPermissionStore()

        let cameraGrant = XRSessionGrant(authorization: .videoCameraAccess)
        subject.remember(cameraGrant, for: request(.videoCameraAccess), isPrivate: false)

        XCTAssertEqual(subject.grant(for: request(.minimal), isPrivate: false)?.authorization, .minimal)
    }

    func test_store_partialGrant_isReusedForSameRequest() {
        var subject = XRPermissionStore()

        subject.remember(XRSessionGrant(authorization: .minimal), for: request(.worldSensing), isPrivate: false)

        XCTAssertEqual(subject.grant(for: request(.worldSensing), isPrivate: false)?.authorization, .minimal)
    }

    func test_store_broaderRequest_asksAgain() {
        var subject = XRPermissionStore()

        subject.remember(XRSessionGrant(authorization: .minimal), for: request(.minimal), isPrivate: false)

        XCTAssertNil(subject.grant(for: request(.worldSensing), isPrivate: false)?.authorization)
    }

    func test_store_refusal_isNotRemembered() {
        var subject = XRPermissionStore()
        subject.remember(XRSessionGrant(authorization: .minimal), for: request(.minimal), isPrivate: false)

        subject.remember(XRSessionGrant(authorization: .denied), for: request(.minimal), isPrivate: false)

        XCTAssertNil(subject.grant(for: request(.minimal), isPrivate: false)?.authorization)
    }

    func test_store_privateAndNormalTabs_areSeparate() {
        var subject = XRPermissionStore()

        subject.remember(XRSessionGrant(authorization: .minimal), for: request(.minimal), isPrivate: true)

        XCTAssertNil(subject.grant(for: request(.minimal), isPrivate: false)?.authorization)
        XCTAssertEqual(subject.grant(for: request(.minimal), isPrivate: true)?.authorization, .minimal)
    }

    func test_store_otherOrigin_isNotCovered() {
        var subject = XRPermissionStore()

        subject.remember(XRSessionGrant(authorization: .minimal), for: request(.minimal), isPrivate: false)

        let other = XRSessionRequest(origin: "https://other.example", requested: .minimal)
        XCTAssertNil(subject.grant(for: other, isPrivate: false))
    }

    func test_savedStore_keepsNormalTabGrantsAcrossInstances() {
        let defaults = makeDefaults()
        var first = XRPermissionStore(defaults: defaults)
        first.remember(XRSessionGrant(authorization: .worldSensing), for: request(.worldSensing), isPrivate: false)

        let second = XRPermissionStore(defaults: defaults)

        XCTAssertEqual(second.grant(for: request(.worldSensing), isPrivate: false)?.authorization, .worldSensing)
        let expected = XRSavedSite(origin: origin, granted: XRSessionGrant(authorization: .worldSensing))
        XCTAssertEqual(second.savedSites, [expected])
    }

    func test_savedStore_keepsPrivateGrantsInMemoryOnly() {
        let defaults = makeDefaults()
        var first = XRPermissionStore(defaults: defaults)
        first.remember(XRSessionGrant(authorization: .minimal), for: request(.minimal), isPrivate: true)

        XCTAssertEqual(first.grant(for: request(.minimal), isPrivate: true)?.authorization, .minimal)
        XCTAssertTrue(first.savedSites.isEmpty)
        XCTAssertNil(XRPermissionStore(defaults: defaults).grant(for: request(.minimal), isPrivate: true)?.authorization)
    }

    func test_savedStore_refusalRemovesSavedGrant() {
        let defaults = makeDefaults()
        var subject = XRPermissionStore(defaults: defaults)
        subject.remember(XRSessionGrant(authorization: .minimal), for: request(.minimal), isPrivate: false)

        subject.remember(XRSessionGrant(authorization: .denied), for: request(.minimal), isPrivate: false)

        XCTAssertTrue(subject.savedSites.isEmpty)
    }

    func test_savedStore_forgetAndForgetAll() {
        let defaults = makeDefaults()
        var subject = XRPermissionStore(defaults: defaults)
        subject.remember(XRSessionGrant(authorization: .minimal), for: request(.minimal), isPrivate: false)
        let other = XRSessionRequest(origin: "https://other.example", requested: .minimal)
        subject.remember(XRSessionGrant(authorization: .minimal), for: other, isPrivate: false)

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

        XCTAssertEqual(answers, [XRPermissionAnswer(grant: XRSessionGrant(authorization: .worldSensing), remember: false)])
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

        XCTAssertEqual(answers.map(\.grant.authorization), [.denied])
    }

    func test_prompt_inPrivateTab_alwaysRemembersForTheSession() {
        var answers: [XRPermissionAnswer] = []
        let subject = XRPermissionViewController(request: request(.minimal), offersRemember: false) {
            answers.append($0)
        }
        subject.loadViewIfNeeded()
        subject.rememberSwitch.isOn = false

        subject.choose(.minimal)

        XCTAssertEqual(answers, [XRPermissionAnswer(grant: XRSessionGrant(authorization: .minimal), remember: true)])
        XCTAssertNil(subject.rememberSwitch.superview)
    }

    // MARK: - Room maps

    func test_store_worldMapGrant_coversLaterMapRequests() {
        var subject = XRPermissionStore(defaults: makeDefaults())
        let mapRequest = XRSessionRequest(origin: origin, requested: .worldSensing, wantsWorldMap: true)
        subject.remember(XRSessionGrant(authorization: .worldSensing, worldMap: true), for: mapRequest, isPrivate: false)

        let mapGrant = XRSessionGrant(authorization: .worldSensing, worldMap: true)
        XCTAssertEqual(subject.grant(for: mapRequest, isPrivate: false), mapGrant)
        XCTAssertEqual(subject.grant(for: request(.worldSensing), isPrivate: false)?.worldMap, false)
        XCTAssertEqual(subject.savedSites.first?.granted.worldMap, true)
    }

    func test_store_grantWithoutMapRequest_asksAgainForMaps() {
        var subject = XRPermissionStore(defaults: makeDefaults())
        subject.remember(XRSessionGrant(authorization: .worldSensing), for: request(.worldSensing), isPrivate: false)

        let mapRequest = XRSessionRequest(origin: origin, requested: .worldSensing, wantsWorldMap: true)
        XCTAssertNil(subject.grant(for: mapRequest, isPrivate: false))
    }

    func test_store_readsGrantsSavedBeforeRoomMaps() {
        let defaults = makeDefaults()
        defaults.set([origin: [XRAuthorization.minimal.rawValue, XRAuthorization.minimal.rawValue]],
                     forKey: XRPermissionStore.defaultsKey)

        let subject = XRPermissionStore(defaults: defaults)

        XCTAssertEqual(subject.grant(for: request(.minimal), isPrivate: false), XRSessionGrant(authorization: .minimal))
    }

    func test_prompt_worldMapSwitch_decidesMapGrant() {
        var answers: [XRPermissionAnswer] = []
        let mapRequest = XRSessionRequest(origin: origin, requested: .worldSensing, wantsWorldMap: true)
        let subject = XRPermissionViewController(request: mapRequest, offersRemember: true) { answers.append($0) }
        subject.loadViewIfNeeded()

        XCTAssertNotNil(subject.worldMapSwitch.superview)
        subject.worldMapSwitch.isOn = false
        subject.choose(.worldSensing)

        XCTAssertEqual(answers.first?.grant, XRSessionGrant(authorization: .worldSensing, worldMap: false))
    }

    func test_prompt_basicChoice_neverGrantsMaps() {
        var answers: [XRPermissionAnswer] = []
        let mapRequest = XRSessionRequest(origin: origin, requested: .worldSensing, wantsWorldMap: true)
        let subject = XRPermissionViewController(request: mapRequest, offersRemember: true) { answers.append($0) }
        subject.loadViewIfNeeded()

        subject.choose(.minimal)

        XCTAssertEqual(answers.first?.grant.worldMap, false)
    }

    func test_prompt_withoutMapRequest_hidesSwitchAndListsNoMap() {
        let subject = XRPermissionViewController(request: request(.worldSensing), offersRemember: true) { _ in }
        subject.loadViewIfNeeded()

        XCTAssertNil(subject.worldMapSwitch.superview)
        XCTAssertFalse(XRPermissionPrompt.features(for: .worldSensing).map(\.text).contains(XRStrings.featureWorldMap))
        XCTAssertTrue(
            XRPermissionPrompt.features(for: .worldSensing, wantsWorldMap: true)
                .map(\.text)
                .contains(XRStrings.featureWorldMap)
        )
    }

    func test_name_ofGrantWithRoomMaps() {
        XCTAssertEqual(
            XRPermissionPrompt.name(of: XRSessionGrant(authorization: .worldSensing, worldMap: true)),
            String(format: XRStrings.levelWithWorldMap, XRStrings.levelWorldSensing)
        )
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
