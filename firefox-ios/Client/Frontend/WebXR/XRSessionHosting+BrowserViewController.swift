// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import UIKit

extension BrowserViewController: XRSessionHosting {
    func presentXRPrompt(_ viewController: UIViewController) {
        (presentedViewController ?? self).present(viewController, animated: true)
    }

    func presentXRSession(_ viewController: XRSessionViewController) {
        guard !viewController.hasEnded else { return }
        // The permission prompt may still be animating away; present once it has gone.
        if let presented = presentedViewController, presented.isBeingDismissed,
           let coordinator = presented.transitionCoordinator {
            coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                self?.presentXRSession(viewController)
            }
            return
        }
        (presentedViewController ?? self).present(viewController, animated: false)
    }

    func xrSessionDidEnd() {
        // Rotating or panning the page during a session can leave the toolbars collapsed; bring them all back.
        scrollController.hideToolbars(animated: false)
        scrollController.showToolbars(animated: false)
        updateToolbarStateForTraitCollection(traitCollection)
    }
}
