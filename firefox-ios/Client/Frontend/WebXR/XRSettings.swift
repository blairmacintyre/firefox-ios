// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// The user's WebXR preferences, kept in `UserDefaults`.
struct XRSettings {
    static let layerURLKey = "WebXRLayerURL"
    static let videoDelayFramesKey = "WebXRVideoDelayFrames"
    static let defaultVideoDelayFrames = 1
    static let videoDelayChoices = 0...4
    /// A session left in the background longer than this ends when the app returns.
    static let backgroundTimeout: TimeInterval = 60

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Where to load the WebXR JS layer from instead of the copy bundled with the app; `nil` uses the bundled copy.
    var layerURL: URL? {
        get { Self.layerURL(from: defaults.string(forKey: Self.layerURLKey)) }
        nonmutating set {
            if let newValue {
                defaults.set(newValue.absoluteString, forKey: Self.layerURLKey)
            } else {
                defaults.removeObject(forKey: Self.layerURLKey)
            }
        }
    }

    /// Display refreshes each camera image is held after the page draws its frame, so video and graphics match.
    var videoDelayFrames: Int {
        get {
            let frames = defaults.object(forKey: Self.videoDelayFramesKey) as? Int ?? Self.defaultVideoDelayFrames
            return min(max(frames, Self.videoDelayChoices.lowerBound), Self.videoDelayChoices.upperBound)
        }
        nonmutating set { defaults.set(newValue, forKey: Self.videoDelayFramesKey) }
    }

    /// An http or https URL with a host, from text the user typed; `nil` for empty or anything else.
    static func layerURL(from text: String?) -> URL? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              let url = URL(string: text),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host?.isEmpty == false
        else { return nil }
        return url
    }
}
