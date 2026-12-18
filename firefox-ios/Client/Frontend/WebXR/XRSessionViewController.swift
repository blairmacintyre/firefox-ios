// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import UIKit

/// Shows an XR session's overlay full screen, above all browser UI, with the status bar and home indicator hidden.
final class XRSessionViewController: UIViewController {
    let overlay: XRSessionOverlayView
    /// Set when the session ends, so a presentation that was waiting for another to finish is skipped.
    private(set) var hasEnded = false

    init(overlay: XRSessionOverlayView) {
        self.overlay = overlay
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = overlay
    }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .allButUpsideDown }

    func end() {
        hasEnded = true
        guard presentingViewController != nil else { return }
        dismiss(animated: false)
    }
}
