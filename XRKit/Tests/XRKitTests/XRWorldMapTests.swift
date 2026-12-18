// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit
import XCTest
@testable import XRKit

@MainActor
private final class RecordingEvaluator: XRScriptEvaluator {
    var scripts: [String] = []

    func evaluateXRScript(_ script: String) {
        scripts.append(script)
    }
}

@MainActor
final class XRWorldMapTests: XCTestCase {
    private let feature = XRProtocolV2.worldMapFeature

    func testGrant_worldMapNeedsWorldSensing() {
        XCTAssertTrue(XRSessionGrant(authorization: .worldSensing, worldMap: true).worldMap)
        XCTAssertFalse(XRSessionGrant(authorization: .minimal, worldMap: true).worldMap)
        XCTAssertFalse(XRSessionGrant(authorization: .videoCameraAccess).worldMap)
    }

    func testWorldMapFeature_isSupportedAndNeedsItsOwnGrant() {
        XCTAssertTrue(XRProtocolV2.supportedFeatures.contains(feature))
        XCTAssertEqual(XRProtocolV2.requestedAuthorization(required: [], optional: [feature]), .worldSensing)
        XCTAssertFalse(XRProtocolV2.allows(XRSessionGrant(authorization: .videoCameraAccess), feature))
        XCTAssertTrue(XRProtocolV2.allows(XRSessionGrant(authorization: .worldSensing, worldMap: true), feature))
        XCTAssertEqual(
            XRProtocolV2.enabledFeatures(
                required: ["local"],
                optional: [feature, "anchors"],
                grant: XRSessionGrant(authorization: .worldSensing)
            ),
            ["local", "anchors"]
        )
    }

    func testMappingStatusNames() {
        XCTAssertEqual(XRWorldMapping.name(of: .notAvailable), "not-available")
        XCTAssertEqual(XRWorldMapping.name(of: .limited), "limited")
        XCTAssertEqual(XRWorldMapping.name(of: .extending), "extending")
        XCTAssertEqual(XRWorldMapping.name(of: .mapped), "mapped")
    }

    func testPersistentAnchor_survivesDeleteAndCanBeRestored() {
        let controller = XRSessionController()
        XCTAssertTrue(controller.addAnchor(id: "a", transform: matrix_identity_float4x4))

        let handle = controller.persistAnchor(id: "a")
        controller.deleteAnchor(id: "a")

        XCTAssertNotNil(handle)
        XCTAssertNil(controller.anchors.arkitID(forUserID: "a"))
        XCTAssertEqual(controller.persistentAnchorIDs, Set([handle].compactMap { $0 }))
        XCTAssertTrue(controller.restoreAnchor(handle: handle!, id: "b"))
        XCTAssertEqual(controller.anchors.arkitID(forUserID: "b"), handle)
        XCTAssertFalse(controller.restoreAnchor(handle: handle!, id: "c"), "already tracked")
    }

    func testPersistAnchor_unknownAnchorFails() {
        XCTAssertNil(XRSessionController().persistAnchor(id: "missing"))
        XCTAssertFalse(XRSessionController().restoreAnchor(handle: UUID(), id: "b"))
    }

    func testDeletePersistentAnchor_forgetsIt() {
        let controller = XRSessionController()
        controller.addAnchor(id: "a", transform: matrix_identity_float4x4)
        let handle = controller.persistAnchor(id: "a")!

        controller.deletePersistentAnchor(handle: handle)

        XCTAssertTrue(controller.persistentAnchorIDs.isEmpty)
        XCTAssertNil(controller.anchors.arkitID(forUserID: "a"))
    }

    func testWorldMapMessages_withoutSession_areRejected() throws {
        let evaluator = RecordingEvaluator()
        guard let session = XRPageSession(evaluator: evaluator, origin: { nil }) else {
            throw XCTSkip("Metal is not available")
        }

        session.handleMessage(named: "webxr", body: ["v": 2, "type": "getWorldMap", "id": 3])

        XCTAssertTrue(evaluator.scripts.last?.contains(#""name":"InvalidStateError""#) ?? false)
    }

    func testWorldMapMessages_withoutFeature_areRejected() throws {
        let evaluator = RecordingEvaluator()
        guard let session = XRPageSession(evaluator: evaluator, origin: { nil }) else {
            throw XCTSkip("Metal is not available")
        }
        session.isActive = true
        session.enabledFeatures = ["local"]

        session.handleMessage(named: "webxr", body: ["v": 2, "type": "loadWorldMap", "id": 4, "data": ""])

        XCTAssertTrue(evaluator.scripts.last?.contains(#""name":"NotSupportedError""#) ?? false)
    }

    func testLoadWorldMap_rejectsDataThatIsNotAMap() throws {
        let evaluator = RecordingEvaluator()
        guard let session = XRPageSession(evaluator: evaluator, origin: { nil }) else {
            throw XCTSkip("Metal is not available")
        }
        session.isActive = true
        session.enabledFeatures = [feature]

        session.handleMessage(named: "webxr", body: [
            "v": 2, "type": "loadWorldMap", "id": 5, "data": Data("nope".utf8).base64EncodedString()
        ])

        XCTAssertTrue(evaluator.scripts.last?.contains(#""name":"TypeError""#) ?? false)
    }
}
