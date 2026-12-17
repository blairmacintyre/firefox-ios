// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Runs JavaScript in the page that owns an XR session. The app implements this with the tab's web view.
@MainActor
public protocol XRScriptEvaluator: AnyObject {
    func evaluateXRScript(_ script: String)
}

/// Builds `functionName(jsonArgument)` calls into the page.
enum XRScriptCall {
    /// Page-supplied callback names are only ever used as a function name, so anything that isn't a plain
    /// JavaScript identifier is rejected rather than spliced into a script.
    static func isValidFunctionName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, !name.isEmpty, name.count <= 256 else { return false }
        let head = CharacterSet.letters.union(CharacterSet(charactersIn: "_$"))
        let tail = head.union(.decimalDigits)
        return head.contains(first) && name.unicodeScalars.allSatisfy { tail.contains($0) && $0.isASCII }
    }

    /// Returns the script for `name(argument)`, or nil if the name is invalid or the argument can't be encoded.
    static func script(function name: String, argument: Any?) -> String? {
        guard isValidFunctionName(name) else { return nil }
        guard let argument else { return "\(name)()" }
        guard let json = encode(argument) else { return nil }
        return "\(name)(\(json))"
    }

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
