// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Runs JavaScript in the page that owns an XR session. The app implements this with the tab's web view.
@MainActor
public protocol XRScriptEvaluator: AnyObject {
    func evaluateXRScript(_ script: String)
}

/// Encodes values for scripts sent to the page.
enum XRScriptCall {
    /// JSON text for a dictionary, array, string or finite number. `isValidJSONObject` is checked first
    /// because `JSONSerialization` raises an Objective-C exception (NaN, unsupported types) instead of throwing.
    static func encode(_ value: Any) -> String? {
        let isScalar = value is String || ((value as? NSNumber)?.doubleValue.isFinite ?? false)
        guard isScalar || JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
        else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
