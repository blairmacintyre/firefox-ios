// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import UIKit

extension BrowserViewController: XRSessionHosting {
    var xrHostView: UIView {
        return view
    }

    func presentXRAlert(_ alert: UIAlertController) {
        (presentedViewController ?? self).present(alert, animated: true)
    }

    func xrSessionDidEnd() {
        // Rotating or panning the page during a session can leave the toolbars collapsed; bring them all back.
        scrollController.hideToolbars(animated: false)
        scrollController.showToolbars(animated: false)
        updateToolbarStateForTraitCollection(traitCollection)
    }
}
