// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// How much of the world a page may see during an XR session, from least to most.
public enum XRAuthorization: Int, Comparable, Sendable, CaseIterable {
    /// Not asked yet: nothing is shared.
    case notDetermined
    /// The user refused; no session runs.
    case denied
    /// Camera video is shown behind the page and the device pose is shared, but nothing about the world.
    case minimal
    /// The pose plus hit tests, anchors, planes, lighting and depth.
    case worldSensing
    /// Everything in `worldSensing` plus the camera image itself.
    case videoCameraAccess

    public static func < (lhs: XRAuthorization, rhs: XRAuthorization) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// Whether a session runs at all.
    public var allowsSession: Bool { self >= .minimal }

    /// Whether hit tests, anchors, planes, light estimates and depth reach the page.
    public var allowsWorldSensing: Bool { self >= .worldSensing }

    public var allowsCameraImage: Bool { self == .videoCameraAccess }
}

/// What a page asked for when requesting a session.
public struct XRSessionRequest: Equatable, Sendable {
    public let origin: String
    public let requested: XRAuthorization
    /// Whether the page asked to save and restore maps of the room, which needs its own permission.
    public let wantsWorldMap: Bool

    public init(origin: String, requested: XRAuthorization, wantsWorldMap: Bool = false) {
        self.origin = origin
        self.requested = requested
        self.wantsWorldMap = wantsWorldMap
    }
}

/// What the user allowed for a session.
public struct XRSessionGrant: Equatable, Sendable {
    public let authorization: XRAuthorization
    /// Whether the page may save and restore maps of the room. Only meaningful with world sensing.
    public let worldMap: Bool

    public init(authorization: XRAuthorization, worldMap: Bool = false) {
        self.authorization = authorization
        self.worldMap = worldMap && authorization.allowsWorldSensing
    }

    public static let denied = XRSessionGrant(authorization: .denied)
}
