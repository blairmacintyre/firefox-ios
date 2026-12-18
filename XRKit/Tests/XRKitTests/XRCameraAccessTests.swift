// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import CoreGraphics
import XCTest
@testable import XRKit

final class XRCameraAccessTests: XCTestCase {
    func testOutputSizeKeepsTheViewportShapeWithinTheMaximum() {
        let size = XRCameraJPEGEncoder.outputSize
        XCTAssertEqual(size(CGSize(width: 440, height: 956)), CGSize(width: 440, height: 956))
        XCTAssertEqual(size(CGSize(width: 1920, height: 960)), CGSize(width: 960, height: 480))
        XCTAssertEqual(size(.zero), .zero)
    }

    func testTransformPutsTheViewBottomFirst() {
        let output = CGSize(width: 100, height: 200)
        let transform = XRCameraJPEGEncoder.transform(
            imageSize: CGSize(width: 1920, height: 1440), display: .identity, outputSize: output
        )
        // The image's bottom left is the view's bottom left, which goes to the top of the output: the JPEG's first row.
        XCTAssertEqual(CGPoint.zero.applying(transform), CGPoint(x: 0, y: 200))
        XCTAssertEqual(CGPoint(x: 1920, y: 1440).applying(transform), CGPoint(x: 100, y: 0))
    }

    func testTransformFollowsTheDisplayRotation() {
        // Portrait: ARKit's display transform rotates the landscape image a quarter turn.
        let display = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 1)
        let transform = XRCameraJPEGEncoder.transform(
            imageSize: CGSize(width: 4, height: 3), display: display, outputSize: CGSize(width: 30, height: 40)
        )
        // Normalized image (0, 0), its top left, maps to view (0, 1), the bottom left: the JPEG's first row.
        let topLeft = CGPoint(x: 0, y: 3).applying(transform)
        XCTAssertEqual(topLeft.x, 0, accuracy: 1e-9)
        XCTAssertEqual(topLeft.y, 40, accuracy: 1e-9)
    }

    func testCameraAccessNeedsCameraPermission() {
        XCTAssertEqual(
            XRProtocolV2.requestedAuthorization(required: ["camera-access"], optional: ["hit-test"]), .videoCameraAccess
        )
        let enabled = {
            XRProtocolV2.enabledFeatures(required: ["local"], optional: $0, grant: XRSessionGrant(authorization: $1))
        }
        XCTAssertEqual(enabled(["camera-access", "hit-test"], .worldSensing), ["local", "hit-test"])
        XCTAssertEqual(enabled(["camera-access"], .videoCameraAccess), ["local", "camera-access"])
        XCTAssertFalse(XRProtocolV2.allows(XRSessionGrant(authorization: .worldSensing), "camera-access"))
        XCTAssertTrue(XRProtocolV2.allows(XRSessionGrant(authorization: .videoCameraAccess), "hit-test"))
    }
}
