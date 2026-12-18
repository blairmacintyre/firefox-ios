// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit
import XCTest
@testable import XRKit

@MainActor
private final class SilentEvaluator: XRScriptEvaluator {
    func evaluateXRScript(_ script: String) {}
}

@MainActor
final class XRWorldSensingTests: XCTestCase {
    private func plane(
        x: Float = 0, polygon: [Float] = [-1, -1, 1, -1, 1, 1], label: String? = "floor"
    ) -> XRPlaneTracker.Plane {
        var transform = matrix_identity_float4x4
        transform.columns.3.x = x
        return XRPlaneTracker.Plane(transform: transform, polygon: polygon, orientation: "horizontal", label: label)
    }

    func testPlaneTrackerSendsOnlyChanges() throws {
        var tracker = XRPlaneTracker()

        let first = try XCTUnwrap(tracker.changes(for: ["a": plane(), "b": plane(x: 2, label: nil)]))
        let added = try XCTUnwrap(first["updated"] as? [[String: Any]])
        XCTAssertEqual(added.compactMap { $0["id"] as? String }, ["a", "b"])
        XCTAssertEqual(added.first?["label"] as? String, "floor")
        XCTAssertNil(added.last?["label"])
        XCTAssertNil(first["removed"])

        XCTAssertNil(tracker.changes(for: ["a": plane(), "b": plane(x: 2, label: nil)]))

        let next = try XCTUnwrap(tracker.changes(for: ["a": plane(polygon: [0, 0, 1, 0, 1, 1])]))
        XCTAssertEqual((next["updated"] as? [[String: Any]])?.compactMap { $0["id"] as? String }, ["a"])
        XCTAssertEqual(next["removed"] as? [String], ["b"])

        tracker.reset()
        XCTAssertNotNil(tracker.changes(for: ["a": plane(polygon: [0, 0, 1, 0, 1, 1])]))
    }

    func testPlaneLabels() {
        XCTAssertEqual(XRPlaneTracker.label(for: .floor), "floor")
        XCTAssertEqual(XRPlaneTracker.label(for: .wall), "wall")
        XCTAssertEqual(XRPlaneTracker.label(for: .seat), "other")
        XCTAssertNil(XRPlaneTracker.label(for: .none(.unknown)))
    }

    func testDepthIsMillimetres() {
        XCTAssertEqual(XRDepthEncoder.millimetres(1.2345), 1235)
        XCTAssertEqual(XRDepthEncoder.millimetres(.nan), 0)
        XCTAssertEqual(XRDepthEncoder.millimetres(-1), 0)
        XCTAssertEqual(XRDepthEncoder.millimetres(100), UInt16.max)
    }

    func testDepthEncodingIsLittleEndianAndDropsLowConfidence() {
        let low = UInt8(ARConfidenceLevel.low.rawValue)
        let high = UInt8(ARConfidenceLevel.high.rawValue)

        let data = XRDepthEncoder.encode(meters: [1, 0.258], confidence: [high, high])
        XCTAssertEqual([UInt8](data), [0xe8, 0x03, 0x02, 0x01])

        XCTAssertEqual([UInt8](XRDepthEncoder.encode(meters: [1, 1], confidence: [low, high])), [0, 0, 0xe8, 0x03])
    }

    func testAffineTransformBecomesColumnMajorMatrix() {
        let transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1, ty: 0)

        XCTAssertEqual(XRDepthEncoder.matrix(for: transform), [0, 1, 0, 0, -1, 0, 0, 0, 0, 0, 1, 0, 1, 0, 0, 1])
    }

    func testWorldFeaturesNeedWorldSensing() {
        XCTAssertTrue(XRProtocolV2.supportedFeatures.isSuperset(of: ["plane-detection", "light-estimation"]))
        XCTAssertEqual(XRProtocolV2.supportedFeatures.contains("depth-sensing"), XRProtocolV2.supportsDepth)
        XCTAssertEqual(
            XRProtocolV2.enabledFeatures(
                required: ["viewer"],
                optional: ["plane-detection", "light-estimation"],
                grant: XRSessionGrant(authorization: .minimal)
            ),
            ["viewer"]
        )
        XCTAssertEqual(XRProtocolV2.requestedAuthorization(required: [], optional: ["light-estimation"]), .worldSensing)
    }

    func testDepthIsSentOnlyWhileThePageAsks() throws {
        let evaluator = SilentEvaluator()
        guard let session = XRPageSession(evaluator: evaluator, origin: { nil }) else {
            throw XCTSkip("Metal is not available")
        }

        session.handleMessage(named: "webxr", body: ["v": 2, "type": "setFeatureOptions", "depth": true])
        XCTAssertTrue(session.sendsDepth)

        session.handleMessage(named: "webxr", body: ["v": 2, "type": "setFeatureOptions", "depth": false])
        XCTAssertFalse(session.sendsDepth)
        withExtendedLifetime(evaluator) {}
    }
}
