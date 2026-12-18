// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import UIKit
import XCTest

@testable import Client

@MainActor
final class XRSessionViewControllerTests: XCTestCase {
    func test_init_coversScreenWithoutSystemChrome() {
        let overlay = XRSessionOverlayView(cameraView: UIView())
        let subject = XRSessionViewController(overlay: overlay)

        XCTAssertTrue(subject.view === overlay)
        XCTAssertEqual(subject.modalPresentationStyle, .fullScreen)
        XCTAssertTrue(subject.prefersStatusBarHidden)
        XCTAssertTrue(subject.prefersHomeIndicatorAutoHidden)
    }

    func test_end_whenNotPresented_marksEnded() {
        let subject = XRSessionViewController(overlay: XRSessionOverlayView(cameraView: UIView()))

        subject.end()

        XCTAssertTrue(subject.hasEnded)
    }
}
