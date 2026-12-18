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
    func testTrackingStatus() {
        XCTAssertNil(XRTrackingStatus(.normal).userMessage)
        XCTAssertEqual(XRTrackingStatus(.limited(.relocalizing)), .relocalizing)
        XCTAssertNotNil(XRTrackingStatus(.limited(.excessiveMotion)).userMessage)
    }
}
