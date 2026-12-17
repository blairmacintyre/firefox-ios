// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// How much of the world a page may see during an XR session, from least to most.
public enum XRAuthorization: Int, Comparable, Sendable, CaseIterable {
    /// Not asked yet: nothing is shared, and system anchors are dropped.
    case notDetermined
    /// The user refused; no session runs.
    case denied
    /// Camera video is shown behind the page and the device pose is shared, but nothing about the world.
    case minimal
    /// The pose plus planes, lighting, faces and images.
    case worldSensing
    /// Everything in `worldSensing` plus the camera image itself.
    case videoCameraAccess

    public static func < (lhs: XRAuthorization, rhs: XRAuthorization) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// Whether a session runs at all.
    public var allowsSession: Bool { self >= .minimal }

    /// Whether planes, light estimates, faces, images and world maps reach the page.
    public var allowsWorldSensing: Bool { self >= .worldSensing }

    public var allowsCameraImage: Bool { self == .videoCameraAccess }
}

/// What a page asked for when requesting a session, derived from its v1 request options.
public struct XRSessionRequest: Equatable, Sendable {
    public let origin: String
    public let requested: XRAuthorization
    public let useGeoAlignment: Bool

    public init(origin: String, requested: XRAuthorization, useGeoAlignment: Bool) {
        self.origin = origin
        self.requested = requested
        self.useGeoAlignment = useGeoAlignment
    }

    /// Reads the `options` object of a `requestSession` or `watchAR` message.
    init(origin: String, options: [String: Any]) {
        let wantsCamera = (options[XRKey.computerVisionData] as? Bool) ?? false
        let wantsWorld = (options[XRKey.worldSensing] as? Bool) ?? false
        let requested: XRAuthorization = wantsCamera ? .videoCameraAccess : (wantsWorld ? .worldSensing : .minimal)
        self.init(origin: origin, requested: requested, useGeoAlignment: (options[XRKey.alignEUS] as? Bool) ?? false)
    }
}

/// Debug overlays and other UI hints a page can turn on with `initAR` / `setUIOptions`.
public struct XRShowOptions: OptionSet, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let browser = XRShowOptions(rawValue: 1 << 0)
    public static let warnings = XRShowOptions(rawValue: 1 << 1)
    public static let focus = XRShowOptions(rawValue: 1 << 2)
    public static let anchors = XRShowOptions(rawValue: 1 << 3)
    public static let debug = XRShowOptions(rawValue: 1 << 4)
    public static let planes = XRShowOptions(rawValue: 1 << 5)
    public static let featurePoints = XRShowOptions(rawValue: 1 << 6)
    public static let statistics = XRShowOptions(rawValue: 1 << 7)
    public static let buildNumber = XRShowOptions(rawValue: 1 << 8)

    private static let keys: [(String, XRShowOptions)] = [
        ("browser", .browser), ("points", .featurePoints), ("debug", .debug), ("statistics", .statistics),
        ("focus", .focus), ("build", .buildNumber), ("plane", .planes), ("warnings", .warnings),
        ("anchors", .anchors)
    ]

    /// Reads a v1 UI options object. A missing object means the browser default.
    init(uiOptions: [String: Any]?) {
        guard let uiOptions else {
            self = .browser
            return
        }
        self = Self.keys.reduce(into: []) { result, entry in
            if (uiOptions[entry.0] as? Bool) == true { result.insert(entry.1) }
        }
    }
}
