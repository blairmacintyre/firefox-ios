// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit
import XCTest
@testable import XRKit

@MainActor
final class XRFaceTrackingTests: XCTestCase {
    private let feature = XRProtocolV2.faceTrackingFeature
    private let worldSensing = XRSessionGrant(authorization: .worldSensing, worldMap: true)

    func testFaceTracking_needsWorldSensing() {
        XCTAssertEqual(XRProtocolV2.requestedAuthorization(required: [feature], optional: []), .worldSensing)
        XCTAssertFalse(XRProtocolV2.allows(XRSessionGrant(authorization: .minimal), feature))
    }

    func testFaceTracking_dropsOptionalWorldTrackingFeatures() {
        let enabled = XRProtocolV2.enabledFeatures(
            required: ["local", feature],
            optional: ["hit-test", "anchors", "light-estimation", XRProtocolV2.worldMapFeature],
            grant: worldSensing
        )

        XCTAssertEqual(enabled, ["local", feature, "light-estimation"])
    }

    func testOptionalFaceTracking_alsoDropsWorldTrackingFeatures() {
        let enabled = XRProtocolV2.enabledFeatures(
            required: ["local"],
            optional: [feature, "plane-detection"],
            grant: worldSensing
        )

        XCTAssertEqual(enabled.contains("plane-detection"), !XRProtocolV2.supportedFeatures.contains(feature))
    }

    func testRequiredWorldTrackingFeature_conflictsWithFaceTracking() {
        XCTAssertEqual(XRProtocolV2.conflictingFeature(in: [feature, "hit-test"]), "hit-test")
        XCTAssertNil(XRProtocolV2.conflictingFeature(in: [feature, "light-estimation"]))
        XCTAssertNil(XRProtocolV2.conflictingFeature(in: ["hit-test", "anchors"]))
    }

    func testVertices_arePackedAsFloatTriples() {
        let encoded = XRFaceEncoder.base64(packing: [SIMD3(1, 2, 3), SIMD3(4, 5, 6)])
        let data = Data(base64Encoded: encoded)!
        let floats = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }

        XCTAssertEqual(floats, [1, 2, 3, 4, 5, 6])
    }

    func testBlendShapeNames_useDocumentedNames() {
        XCTAssertEqual(XRFaceEncoder.blendShapeName(ARFaceAnchor.BlendShapeLocation.eyeBlinkLeft.rawValue), "eyeBlinkLeft")
        XCTAssertEqual(XRFaceEncoder.blendShapeName(ARFaceAnchor.BlendShapeLocation.mouthSmileRight.rawValue),
                       "mouthSmileRight")
        XCTAssertEqual(XRFaceEncoder.blendShapeName(ARFaceAnchor.BlendShapeLocation.jawOpen.rawValue), "jawOpen")
        XCTAssertEqual(XRFaceEncoder.blendShapeName(ARFaceAnchor.BlendShapeLocation.mouthLeft.rawValue), "mouthLeft")
    }

    func testIndices_areRawInt16() {
        let data = Data(base64Encoded: XRFaceEncoder.base64([Int16(1), 2, 300]))!

        XCTAssertEqual(data.count, 6)
        XCTAssertEqual(data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }, [1, 2, 300])
    }

    func testFaceConfiguration_tracksFacesWithLight() throws {
        guard ARFaceTrackingConfiguration.isSupported else { throw XCTSkip("No TrueDepth camera") }
        let configuration = XRSessionController.makeFaceTrackingConfiguration()

        XCTAssertTrue(configuration.isLightEstimationEnabled)
        XCTAssertGreaterThanOrEqual(configuration.maximumNumberOfTrackedFaces, 1)
    }
}
