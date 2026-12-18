// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation

class PrivacyPolicySetting: Setting {
    private weak var settingsDelegate: PrivacySettingsDelegate?

    static let webXRBrowserPolicy = URL(string: "https://github.com/blairmacintyre/firefox-ios/blob/webxr2026/docs/webxr/PRIVACY.md")

    override var url: URL? {
        return MozillaServices.enabled ? URL(string: "https://www.mozilla.org/privacy/firefox/") : Self.webXRBrowserPolicy
    }

    override var accessibilityIdentifier: String? {
        return AccessibilityIdentifiers.Settings.PrivacyPolicy.title
    }

    init(theme: Theme,
         settingsDelegate: PrivacySettingsDelegate?) {
        self.settingsDelegate = settingsDelegate
        super.init(
            title: NSAttributedString(
                string: .AppSettingsPrivacyNotice,
                attributes: [NSAttributedString.Key.foregroundColor: theme.colors.textPrimary]
            )
        )
    }

    override func onClick(_ navigationController: UINavigationController?) {
        settingsDelegate?.askedToOpen(url: url, withTitle: title)
    }
}
