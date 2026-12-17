// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit

/// ARKit's tracking state, as the page sees it and as the user is told about it.
enum XRTrackingStatus: Equatable {
    case notAvailable
    case normal
    case initializing
    case relocalizing
    case excessiveMotion
    case insufficientFeatures

    init(_ state: ARCamera.TrackingState) {
        switch state {
        case .notAvailable: self = .notAvailable
        case .normal: self = .normal
        case .limited(.initializing): self = .initializing
        case .limited(.relocalizing): self = .relocalizing
        case .limited(.excessiveMotion): self = .excessiveMotion
        case .limited(.insufficientFeatures): self = .insufficientFeatures
        case .limited: self = .initializing
        }
    }

    /// The `arTrackingChanged` event argument.
    var pageValue: String {
        switch self {
        case .notAvailable: return "ar_tracking_not_available"
        case .normal: return "ar_tracking_normal"
        case .initializing: return "ar_tracking_limited_initializing"
        case .relocalizing: return "ar_tracking_limited_relocalizing"
        case .excessiveMotion: return "ar_tracking_limited_excessive_motion"
        case .insufficientFeatures: return "ar_tracking_limited_insufficient_features"
        }
    }

    /// What to tell the user, or nil when tracking is fine. English only, like the rest of the app for now.
    var userMessage: String? {
        switch self {
        case .normal: return nil
        case .notAvailable: return "Tracking is unavailable"
        case .initializing: return "Move your device slowly to start tracking"
        case .relocalizing: return "Relocalizing: slowly scan the space around you"
        case .excessiveMotion: return "Too much movement: slow down"
        case .insufficientFeatures: return "Not enough surface detail: point at a textured surface"
        }
    }
}
