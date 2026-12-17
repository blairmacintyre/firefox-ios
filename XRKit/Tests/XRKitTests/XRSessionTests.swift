// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit
import XCTest
@testable import XRKit

final class XRFrameSyncTests: XCTestCase {
    /// Frames are identified by their timestamp; `step` returns what was sent and what is drawn.
    private func step(
        _ sync: inout XRFrameSync<Int>,
        latest: Int,
        now: TimeInterval
    ) -> (sent: Int?, drawn: Int) {
        var sent: Int?
        let drawn = sync.update(latest: latest, timestamp: TimeInterval(latest), now: now) { sent = $0 }
        return (sent, drawn)
    }

    func testUnsynchronizedPageGetsEveryNewFrameAndSeesTheLatest() {
        var sync = XRFrameSync<Int>()
        XCTAssertEqual(step(&sync, latest: 1, now: 0).sent, 1)
        XCTAssertNil(step(&sync, latest: 1, now: 0.01).sent)
        let second = step(&sync, latest: 2, now: 0.02)
        XCTAssertEqual(second.sent, 2)
        XCTAssertEqual(second.drawn, 2)
        XCTAssertFalse(sync.isSynchronized)
    }

    func testSynchronizedPageDrawsEachAcknowledgedFrame() {
        var sync = XRFrameSync<Int>()
        _ = step(&sync, latest: 1, now: 0)
        sync.acknowledge()

        for frame in 2...10 {
            let now = Double(frame) / 60
            let result = step(&sync, latest: frame, now: now)
            XCTAssertEqual(result.sent, frame)
            XCTAssertEqual(result.drawn, frame - 1, "draws the frame the page last drew")
            sync.acknowledge()
            XCTAssertEqual(sync.displayed, frame)
        }
    }

    func testSynchronizedPageWaitsForAcknowledgementAndKeepsDrawnFrame() {
        var sync = XRFrameSync<Int>()
        _ = step(&sync, latest: 1, now: 0)
        sync.acknowledge()
        XCTAssertEqual(step(&sync, latest: 2, now: 0.02).sent, 2)

        let waiting = step(&sync, latest: 3, now: 0.05)
        XCTAssertNil(waiting.sent)
        XCTAssertEqual(waiting.drawn, 1)

        sync.acknowledge()
        let next = step(&sync, latest: 4, now: 0.06)
        XCTAssertEqual(next.drawn, 2)
        XCTAssertEqual(next.sent, 4)
    }

    func testRepeatedAcknowledgementOfOldFrameDoesNotAdvanceVideo() {
        var sync = XRFrameSync<Int>()
        _ = step(&sync, latest: 1, now: 0)
        XCTAssertTrue(sync.acknowledge(pageTimestamp: 1000))
        XCTAssertEqual(step(&sync, latest: 2, now: 0.02).sent, 2)

        XCTAssertFalse(sync.acknowledge(pageTimestamp: 1000), "the page drew frame 1 again")
        let waiting = step(&sync, latest: 3, now: 0.03)
        XCTAssertNil(waiting.sent)
        XCTAssertEqual(waiting.drawn, 1)

        XCTAssertTrue(sync.acknowledge(pageTimestamp: 2000))
        XCTAssertEqual(step(&sync, latest: 4, now: 0.04).drawn, 2)
    }

    func testDisplayDelayHoldsAcknowledgedFrame() {
        var sync = XRFrameSync<Int>()
        sync.displayDelay = 2.0 / 60
        _ = step(&sync, latest: 1, now: 0)
        XCTAssertFalse(sync.acknowledge(pageTimestamp: 1000, now: 0.01))
        _ = step(&sync, latest: 2, now: 0.01)
        XCTAssertFalse(sync.acknowledge(pageTimestamp: 1000, now: 0.01))

        XCTAssertEqual(step(&sync, latest: 3, now: 0.02).drawn, 1, "frame 1 was the first drawn")
        sync.acknowledge(pageTimestamp: 2000, now: 0.03)
        XCTAssertEqual(step(&sync, latest: 4, now: 0.04).drawn, 1, "frame 2 is held")
        XCTAssertEqual(step(&sync, latest: 5, now: 0.03 + 2.0 / 60).drawn, 2)
    }

    func testDisplayDelayHoldsAtMostFourFrames() {
        var sync = XRFrameSync<Int>()
        sync.displayDelay = 10
        for frame in 1...6 {
            _ = step(&sync, latest: frame, now: Double(frame))
            sync.acknowledge(now: Double(frame))
        }
        XCTAssertEqual(sync.displayed, 2)
    }

    func testPageTimestampIsWholeMilliseconds() {
        XCTAssertEqual(XRFrameSync<Int>.pageTimestamp(12.3456), 12345)
    }

    func testStalledPageGetsLiveVideoAndAFramePerTimeout() {
        var sync = XRFrameSync<Int>(timeout: 0.25)
        _ = step(&sync, latest: 1, now: 0)
        sync.acknowledge()
        _ = step(&sync, latest: 2, now: 1)
        XCTAssertNil(step(&sync, latest: 3, now: 1.1).sent)

        let stalled = step(&sync, latest: 4, now: 1.3)
        XCTAssertTrue(sync.isStalled)
        XCTAssertEqual(stalled.sent, 4)
        XCTAssertEqual(stalled.drawn, 4)
        let live = step(&sync, latest: 5, now: 1.35)
        XCTAssertNil(live.sent)
        XCTAssertEqual(live.drawn, 5)

        sync.acknowledge()
        XCTAssertFalse(sync.isStalled)
        XCTAssertEqual(step(&sync, latest: 6, now: 1.4).drawn, 4)
    }

    func testResetForgetsSynchronization() {
        var sync = XRFrameSync<Int>()
        _ = step(&sync, latest: 1, now: 0)
        sync.acknowledge()
        sync.reset()
        XCTAssertFalse(sync.isSynchronized)
        XCTAssertNil(sync.lastSentTimestamp)
        XCTAssertNil(sync.displayed)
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
