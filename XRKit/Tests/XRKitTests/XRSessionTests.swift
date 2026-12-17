// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit
import XCTest
@testable import XRKit

final class XRFrameSyncTests: XCTestCase {
    func testUnsynchronizedPageGetsEveryNewFrameAndSeesTheLatest() {
        var sync = XRFrameSync()
        XCTAssertTrue(sync.shouldSend(frameTimestamp: 1, now: 0))
        sync.didSend(frameTimestamp: 1, now: 0)
        XCTAssertFalse(sync.shouldSend(frameTimestamp: 1, now: 0.01))
        XCTAssertTrue(sync.shouldSend(frameTimestamp: 2, now: 0.02))
        XCTAssertEqual(sync.timestampToDisplay(latest: 2, now: 0.02), 2)
        XCTAssertFalse(sync.isSynchronized)
    }

    func testSynchronizedPageWaitsForAcknowledgement() {
        var sync = XRFrameSync()
        sync.didSend(frameTimestamp: 1, now: 0)
        sync.acknowledge()
        XCTAssertTrue(sync.isSynchronized)
        XCTAssertEqual(sync.timestampToDisplay(latest: 3, now: 0.01), 1)

        sync.didSend(frameTimestamp: 2, now: 0.02)
        XCTAssertFalse(sync.shouldSend(frameTimestamp: 3, now: 0.05))
        XCTAssertEqual(sync.timestampToDisplay(latest: 3, now: 0.05), 1)

        sync.acknowledge()
        XCTAssertEqual(sync.timestampToDisplay(latest: 3, now: 0.06), 2)
        XCTAssertTrue(sync.shouldSend(frameTimestamp: 3, now: 0.06))
    }

    func testStalledPageIsSentTheNextFrameAfterTimeout() {
        var sync = XRFrameSync(timeout: 0.25)
        sync.didSend(frameTimestamp: 1, now: 0)
        sync.acknowledge()
        sync.didSend(frameTimestamp: 2, now: 1)
        XCTAssertFalse(sync.shouldSend(frameTimestamp: 3, now: 1.1))
        XCTAssertTrue(sync.shouldSend(frameTimestamp: 3, now: 1.3))
        XCTAssertEqual(sync.timestampToDisplay(latest: 3, now: 1.3), 2)
    }

    func testResetForgetsSynchronization() {
        var sync = XRFrameSync()
        sync.didSend(frameTimestamp: 1, now: 0)
        sync.acknowledge()
        sync.reset()
        XCTAssertFalse(sync.isSynchronized)
        XCTAssertNil(sync.lastSentTimestamp)
    }
}

final class XRSessionHelperTests: XCTestCase {
    func testCameraImageDownscaling() {
        let full = XRCameraImageEncoder.downscaledSize(for: CGSize(width: 1920, height: 1440))
        XCTAssertEqual(full.size, CGSize(width: 480, height: 360))
        XCTAssertEqual(full.scaleFactor, 4)
        let odd = XRCameraImageEncoder.downscaledSize(for: CGSize(width: 1282, height: 722))
        XCTAssertEqual(odd.size, CGSize(width: 641, height: 361))
        XCTAssertEqual(odd.scaleFactor, 2)
        XCTAssertEqual(XRCameraImageEncoder.downscaledSize(for: CGSize(width: 400, height: 300)).scaleFactor, 1)
    }

    func testWorldMapCompressionRoundTrip() throws {
        let original = Data((0..<10_000).map { UInt8($0 % 17) })
        let compressed = try XCTUnwrap(XRWorldMapCoding.compress(original))
        XCTAssertLessThan(compressed.count, original.count)
        XCTAssertEqual(XRWorldMapCoding.decompress(compressed), original)
        XCTAssertNil(XRWorldMapCoding.decode("not a world map"))
    }

    func testHitTestTypeMapping() {
        let geometry = XRHitTestTarget.targets(for: XRHitTestTarget.existingPlaneUsingGeometry)
        XCTAssertEqual(geometry.map(\.typeBit), [XRHitTestTarget.existingPlaneUsingGeometry])
        XCTAssertEqual(geometry.first?.target, .existingPlaneGeometry)

        let all = XRHitTestTarget.targets(for: 63)
        XCTAssertEqual(all.map(\.typeBit), [32, 8, 2, 4])

        let featureOnly = XRHitTestTarget.targets(for: XRHitTestTarget.featurePoint)
        XCTAssertEqual(featureOnly.first?.target, .estimatedPlane)
        XCTAssertEqual(featureOnly.first?.alignment, .any)
        XCTAssertTrue(XRHitTestTarget.targets(for: 0).isEmpty)
    }

    func testWorldMappingStatusNames() {
        XCTAssertEqual(XRSessionController.worldMappingStatusName(.mapped), "ar_worldmapping_mapped")
        XCTAssertEqual(XRSessionController.worldMappingStatusName(.notAvailable), "ar_worldmapping_not_available")
    }

    func testTrackingStatus() {
        XCTAssertNil(XRTrackingStatus(.normal).userMessage)
        XCTAssertEqual(XRTrackingStatus(.limited(.relocalizing)).pageValue, "ar_tracking_limited_relocalizing")
        XCTAssertNotNil(XRTrackingStatus(.limited(.excessiveMotion)).userMessage)
    }
}

final class XRAnchorPayloadTests: XCTestCase {
    func testPageCreatedAnchorPayload() {
        var store = XRAnchorStore()
        let anchor = ARAnchor(name: "cube", transform: matrix_identity_float4x4)
        store.mapUserID("cube", toARKitID: anchor.identifier)
        let id = XRAnchorPayload.pageID(for: anchor, store: store)
        XCTAssertEqual(id, "cube")
        let payload = XRAnchorPayload.make(for: anchor, id: id, geometryArrays: false)
        XCTAssertEqual(payload["type"] as? String, "anchor")
        XCTAssertEqual(payload["mustSend"] as? Bool, true)
        XCTAssertEqual((payload["transform"] as? [Float])?.count, 16)
    }

    func testUnmappedAnchorUsesARKitIdentifier() {
        let anchor = ARAnchor(transform: matrix_identity_float4x4)
        XCTAssertEqual(XRAnchorPayload.pageID(for: anchor, store: XRAnchorStore()), anchor.identifier.uuidString)
    }

    func testBlendShapesAreInV1Order() {
        XCTAssertEqual(XRAnchorPayload.blendShapeOrder.count, 51)
        XCTAssertEqual(Set(XRAnchorPayload.blendShapeOrder).count, 51)
        let values = XRAnchorPayload.blendShapeArray([.jawOpen: 0.5])
        XCTAssertEqual(values[24], 0.5)
        XCTAssertEqual(values.reduce(0, +), 0.5)
    }

    func testPointFormats() {
        let points: [SIMD3<Float>] = [SIMD3(1, 2, 3), SIMD3(4, 5, 6)]
        XCTAssertEqual(XRAnchorPayload.points(points, geometryArrays: true) as? [Float], [1, 2, 3, 4, 5, 6])
        let objects = XRAnchorPayload.points(points, geometryArrays: false) as? [[String: Float]]
        XCTAssertEqual(objects?.last?["z"], 6)
    }
}
